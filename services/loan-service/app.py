"""
loan-service - microservice pencatatan peminjaman alat lab (Track B: EC2 + Docker + ECR)

Endpoint CRUD:
    POST   /loans            -> catat peminjaman baru (cek alat ke item-service dulu)
    GET    /loans            -> daftar peminjaman (filter opsional ?status= & ?itemId=)
    GET    /loans/<loan_id>  -> lihat detail peminjaman
    PUT    /loans/<loan_id>  -> ubah data (mis. status RETURNED)
    DELETE /loans/<loan_id>  -> hapus catatan
    GET    /health           -> cek service hidup + status koneksi ke item-service
    GET    /catalog          -> daftar alat dari item-service (read-only, untuk halaman web)
    GET    /                 -> halaman web sederhana (static/index.html)

Integrasi: sebelum peminjaman dicatat, loan-service memanggil
GET {ITEM_SERVICE_URL}/items/<itemId> untuk memastikan alat ada, kondisinya GOOD,
dan stok masih cukup (totalQuantity dikurangi peminjaman yang masih BORROWED).
Kalau item-service mati, POST/PUT yang butuh cek alat dibalas 503, sedangkan
GET tetap jalan (graceful degradation).

Data disimpan di SQLite (file di Docker volume, default /data/loans.db).
"""

import json
import logging
import os
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from datetime import date, datetime, timezone

from flask import Flask, g, jsonify, request
from werkzeug.exceptions import HTTPException

SERVICE = "loan-service"
DB_PATH = os.environ.get("DB_PATH", "/data/loans.db")
ITEM_SERVICE_URL = os.environ.get("ITEM_SERVICE_URL", "http://item-service:8081").rstrip("/")
ITEM_SERVICE_TIMEOUT = float(os.environ.get("ITEM_SERVICE_TIMEOUT", "2"))

REQUIRED_FIELDS = ["itemId", "borrowerName", "borrowerNim", "loanDate", "dueDate"]
UPDATABLE_FIELDS = REQUIRED_FIELDS + ["status"]
VALID_STATUS = {"BORROWED", "RETURNED"}
COLUMNS = ["loanId", "itemId", "itemName", "borrowerName", "borrowerNim",
           "loanDate", "dueDate", "status", "createdAt", "updatedAt"]

# Batas input (uji keamanan: input berbahaya/aneh ditolak dengan 4xx, bukan 5xx)
MAX_BODY_BYTES = 16 * 1024                                  # body lebih besar -> 413
MAX_NAME_LEN = 100
ID_PATTERN = re.compile(r"[A-Za-z0-9-]{1,64}")           # itemId (UUID); cegah ../ atau ?x= ke item-service
NIM_PATTERN = re.compile(r"[A-Za-z0-9/.-]{1,30}")        # contoh: 24/535820/TK/59467
FORBIDDEN_CHARS = re.compile(r"[<>\x00-\x1f\x7f]")       # tag HTML / karakter kontrol
DATE_PATTERN = re.compile(r"\d{4}-\d{2}-\d{2}")

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = MAX_BODY_BYTES

# ---------- logging (1 baris JSON per request, ke stdout -> `docker logs`) ----------

log = logging.getLogger(SERVICE)
log.setLevel(logging.INFO)
_handler = logging.StreamHandler(sys.stdout)
_handler.setFormatter(logging.Formatter("%(message)s"))
log.addHandler(_handler)
log.propagate = False


def log_event(level, event, **fields):
    record = {"time": now_iso(), "service": SERVICE, "level": level, "event": event, **fields}
    log.info(json.dumps(record))


@app.before_request
def _start_timer():
    g.start = time.perf_counter()


@app.after_request
def _log_request(response):
    duration_ms = round((time.perf_counter() - g.get("start", time.perf_counter())) * 1000, 1)
    log_event(
        "ERROR" if response.status_code >= 500 else "INFO",
        "request",
        method=request.method,
        path=request.path,
        status=response.status_code,
        durationMs=duration_ms,
        remoteAddr=request.headers.get("X-Forwarded-For", request.remote_addr),
    )
    # Header keamanan dasar
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["X-Frame-Options"] = "DENY"
    response.headers["Cache-Control"] = "no-store"
    # Halaman web hanya boleh memuat script/style dari server ini sendiri
    response.headers["Content-Security-Policy"] = "default-src 'self'; frame-ancestors 'none'"
    return response


@app.errorhandler(HTTPException)
def _http_error(err):
    # 404/405/413 dll. dibalas JSON singkat, bukan halaman HTML bawaan
    return jsonify({"message": err.description}), err.code


@app.errorhandler(Exception)
def _unexpected_error(err):
    # Detail error hanya masuk log, tidak dikirim ke klien
    log_event("ERROR", "unhandled_error", error=repr(err))
    return jsonify({"message": "Terjadi kesalahan di server"}), 500


# ---------- database ----------

def get_db():
    if "db" not in g:
        g.db = sqlite3.connect(DB_PATH)
        g.db.row_factory = sqlite3.Row
    return g.db


@app.teardown_appcontext
def close_db(_exc):
    db = g.pop("db", None)
    if db is not None:
        db.close()


def init_db():
    os.makedirs(os.path.dirname(DB_PATH) or ".", exist_ok=True)
    with sqlite3.connect(DB_PATH) as db:
        db.execute(
            """
            CREATE TABLE IF NOT EXISTS loans (
                loanId       TEXT PRIMARY KEY,
                itemName     TEXT NOT NULL,
                borrowerName TEXT NOT NULL,
                borrowerNim  TEXT NOT NULL,
                loanDate     TEXT NOT NULL,
                dueDate      TEXT NOT NULL,
                status       TEXT NOT NULL DEFAULT 'BORROWED',
                createdAt    TEXT NOT NULL,
                updatedAt    TEXT NOT NULL,
                itemId       TEXT
            )
            """
        )
        # Migrasi dari v1: tabel lama belum punya kolom itemId.
        cols = {row[1] for row in db.execute("PRAGMA table_info(loans)")}
        if "itemId" not in cols:
            db.execute("ALTER TABLE loans ADD COLUMN itemId TEXT")


def to_dict(row):
    return {c: row[c] for c in COLUMNS}


def find_loan(loan_id):
    row = get_db().execute("SELECT * FROM loans WHERE loanId = ?", (loan_id,)).fetchone()
    return to_dict(row) if row else None


def active_loans(item_id, exclude_loan_id=None):
    row = get_db().execute(
        "SELECT COUNT(*) FROM loans WHERE itemId = ? AND status = 'BORROWED' AND loanId != ?",
        (item_id, exclude_loan_id or ""),
    ).fetchone()
    return row[0]


# ---------- integrasi dengan item-service ----------

class ItemServiceDown(Exception):
    """item-service tidak bisa dihubungi (mati, timeout, atau error 5xx)."""


class LoanConflict(Exception):
    """Alat tidak bisa dipinjam (rusak atau stok habis)."""


def fetch_item(item_id):
    """Ambil data alat dari item-service. Return dict, atau None kalau 404."""
    url = f"{ITEM_SERVICE_URL}/items/{urllib.parse.quote(str(item_id), safe='')}"
    started = time.perf_counter()
    try:
        with urllib.request.urlopen(url, timeout=ITEM_SERVICE_TIMEOUT) as resp:
            item = json.loads(resp.read())
        log_event("INFO", "item_service_call", url=url, status=200,
                  durationMs=round((time.perf_counter() - started) * 1000, 1))
        return item
    except urllib.error.HTTPError as err:
        log_event("INFO" if err.code == 404 else "ERROR", "item_service_call", url=url, status=err.code)
        if err.code == 404:
            return None
        raise ItemServiceDown(f"item-service membalas HTTP {err.code}")
    except (urllib.error.URLError, TimeoutError, OSError) as err:
        log_event("ERROR", "item_service_unreachable", url=url, error=str(err))
        raise ItemServiceDown("item-service tidak bisa dihubungi")


def check_item_available(item_id, exclude_loan_id=None):
    """Pastikan alat ada, kondisinya GOOD, dan stoknya cukup. Return data alat."""
    item = fetch_item(item_id)
    if item is None:
        raise ValueError(f"itemId {item_id} tidak ada di item-service")
    if item.get("condition") != "GOOD":
        raise LoanConflict(f"Alat {item['name']} berkondisi {item.get('condition')}, tidak bisa dipinjam")
    borrowed = active_loans(item_id, exclude_loan_id)
    if borrowed >= int(item.get("totalQuantity", 0)):
        raise LoanConflict(
            f"Stok {item['name']} habis ({borrowed} dari {item['totalQuantity']} sedang dipinjam)"
        )
    return item


def item_service_status():
    try:
        with urllib.request.urlopen(f"{ITEM_SERVICE_URL}/health", timeout=ITEM_SERVICE_TIMEOUT):
            return "ok"
    except Exception:  # noqa: BLE001 - apa pun errornya, artinya dependency tidak sehat
        return "unreachable"


# ---------- helpers ----------

def now_iso():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def bad_request(message):
    return jsonify({"message": message}), 400


def not_found(loan_id):
    return jsonify({"message": f"Loan {loan_id} tidak ditemukan"}), 404


def unavailable(message):
    return jsonify({"message": f"{message}. Coba lagi nanti."}), 503


def validate(data):
    missing = [f for f in REQUIRED_FIELDS if not str(data.get(f) or "").strip()]
    if missing:
        raise ValueError(f"Field wajib belum diisi: {', '.join(missing)}")
    for field in REQUIRED_FIELDS + ["status"]:
        if field in data and not isinstance(data[field], str):
            raise ValueError(f"{field} harus berupa teks")
    if not ID_PATTERN.fullmatch(data["itemId"]):
        raise ValueError("itemId hanya boleh huruf, angka, dan tanda minus (maks. 64)")
    name = data["borrowerName"]
    if len(name.strip()) > MAX_NAME_LEN or FORBIDDEN_CHARS.search(name):
        raise ValueError(f"borrowerName maksimal {MAX_NAME_LEN} karakter, tanpa < > atau karakter kontrol")
    if not NIM_PATTERN.fullmatch(data["borrowerNim"].strip()):
        raise ValueError("borrowerNim hanya boleh huruf, angka, / . - (maks. 30)")
    for field in ("loanDate", "dueDate"):
        try:
            if not DATE_PATTERN.fullmatch(data[field]):
                raise ValueError
            date.fromisoformat(data[field])
        except ValueError:
            raise ValueError(f"{field} harus berformat YYYY-MM-DD")
    if str(data["dueDate"]) < str(data["loanDate"]):
        raise ValueError("dueDate tidak boleh sebelum loanDate")
    if data.get("status", "BORROWED") not in VALID_STATUS:
        raise ValueError(f"status harus salah satu dari: {', '.join(sorted(VALID_STATUS))}")


def json_body():
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        raise ValueError("Body harus berupa objek JSON")
    return data


def save(loan, insert):
    db = get_db()
    if insert:
        db.execute(
            "INSERT INTO loans (loanId, itemId, itemName, borrowerName, borrowerNim, loanDate,"
            " dueDate, status, createdAt, updatedAt) VALUES (:loanId, :itemId, :itemName,"
            " :borrowerName, :borrowerNim, :loanDate, :dueDate, :status, :createdAt, :updatedAt)",
            loan,
        )
    else:
        db.execute(
            "UPDATE loans SET itemId=:itemId, itemName=:itemName, borrowerName=:borrowerName,"
            " borrowerNim=:borrowerNim, loanDate=:loanDate, dueDate=:dueDate, status=:status,"
            " updatedAt=:updatedAt WHERE loanId=:loanId",
            loan,
        )
    db.commit()


# ---------- routes ----------

@app.get("/health")
def health():
    get_db().execute("SELECT 1")
    return jsonify({
        "service": SERVICE,
        "status": "ok",
        "dependencies": {"item-service": item_service_status()},
    })


@app.get("/")
def index():
    return app.send_static_file("index.html")


@app.get("/catalog")
def catalog():
    """Daftar alat dari item-service, supaya halaman web tidak perlu akses port 8081."""
    try:
        with urllib.request.urlopen(f"{ITEM_SERVICE_URL}/items", timeout=ITEM_SERVICE_TIMEOUT) as resp:
            items = json.loads(resp.read())
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as err:
        log_event("ERROR", "item_service_unreachable", url=f"{ITEM_SERVICE_URL}/items", error=str(err))
        return unavailable("item-service tidak bisa dihubungi")
    return jsonify(items), 200


@app.get("/loans")
def list_loans():
    query, params = "SELECT * FROM loans", []
    filters = []
    status = request.args.get("status")
    if status:
        if status not in VALID_STATUS:
            return bad_request(f"status harus salah satu dari: {', '.join(sorted(VALID_STATUS))}")
        filters.append("status = ?")
        params.append(status)
    if request.args.get("itemId"):
        filters.append("itemId = ?")
        params.append(request.args["itemId"])
    if filters:
        query += " WHERE " + " AND ".join(filters)
    rows = get_db().execute(query + " ORDER BY createdAt DESC", params).fetchall()
    return jsonify([to_dict(r) for r in rows]), 200


@app.post("/loans")
def create_loan():
    try:
        data = json_body()
        data.setdefault("status", "BORROWED")
        validate(data)
        item = check_item_available(data["itemId"]) if data["status"] == "BORROWED" else fetch_item(data["itemId"])
        if item is None:
            raise ValueError(f"itemId {data['itemId']} tidak ada di item-service")
    except ValueError as err:
        return bad_request(str(err))
    except LoanConflict as err:
        return jsonify({"message": str(err)}), 409
    except ItemServiceDown as err:
        return unavailable(str(err))

    ts = now_iso()
    loan = {
        "loanId": str(uuid.uuid4()),
        "itemId": str(data["itemId"]),
        "itemName": item["name"],
        "borrowerName": str(data["borrowerName"]).strip(),
        "borrowerNim": str(data["borrowerNim"]).strip(),
        "loanDate": str(data["loanDate"]),
        "dueDate": str(data["dueDate"]),
        "status": data["status"],
        "createdAt": ts,
        "updatedAt": ts,
    }
    save(loan, insert=True)
    log_event("INFO", "loan_created", loanId=loan["loanId"], itemId=loan["itemId"])
    return jsonify(loan), 201


@app.get("/loans/<loan_id>")
def get_loan(loan_id):
    loan = find_loan(loan_id)
    return (jsonify(loan), 200) if loan else not_found(loan_id)


@app.put("/loans/<loan_id>")
def update_loan(loan_id):
    loan = find_loan(loan_id)
    if not loan:
        return not_found(loan_id)
    try:
        data = json_body()
        fields = {k: v for k, v in data.items() if k in UPDATABLE_FIELDS}
        if not fields:
            raise ValueError(f"Tidak ada field yang bisa diubah. Pilihan: {', '.join(UPDATABLE_FIELDS)}")
        merged = {**loan, **fields}
        if not merged.get("itemId"):
            # Data lama dari v1 belum punya itemId; boleh diubah tanpa cek alat.
            missing = [f for f in REQUIRED_FIELDS if f != "itemId" and not str(merged.get(f) or "").strip()]
            if missing:
                raise ValueError(f"Field wajib belum diisi: {', '.join(missing)}")
            validate({**merged, "itemId": "legacy"})
        else:
            validate(merged)
            item_changed = merged["itemId"] != loan["itemId"]
            reborrowed = merged["status"] == "BORROWED" and loan["status"] != "BORROWED"
            if merged["status"] == "BORROWED" and (item_changed or reborrowed):
                merged["itemName"] = check_item_available(merged["itemId"], exclude_loan_id=loan_id)["name"]
            elif item_changed:
                item = fetch_item(merged["itemId"])
                if item is None:
                    raise ValueError(f"itemId {merged['itemId']} tidak ada di item-service")
                merged["itemName"] = item["name"]
    except ValueError as err:
        return bad_request(str(err))
    except LoanConflict as err:
        return jsonify({"message": str(err)}), 409
    except ItemServiceDown as err:
        return unavailable(str(err))

    merged["updatedAt"] = now_iso()
    save(merged, insert=False)
    if merged["status"] != loan["status"]:
        log_event("INFO", "loan_status_changed", loanId=loan_id, status=merged["status"])
    return jsonify(merged), 200


@app.delete("/loans/<loan_id>")
def delete_loan(loan_id):
    db = get_db()
    cur = db.execute("DELETE FROM loans WHERE loanId = ?", (loan_id,))
    db.commit()
    if cur.rowcount == 0:
        return not_found(loan_id)
    log_event("INFO", "loan_deleted", loanId=loan_id)
    return "", 204


init_db()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 8080)))
