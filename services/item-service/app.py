"""
item-service - katalog alat lab LabLoan (Track B: EC2 + Docker + ECR)

Endpoint CRUD:
    POST   /items            -> tambah alat baru
    GET    /items            -> daftar semua alat
    GET    /items/<item_id>  -> detail alat
    PUT    /items/<item_id>  -> ubah data alat
    DELETE /items/<item_id>  -> hapus alat
    GET    /health           -> cek service hidup

Data disimpan di SQLite (file di Docker volume, default /data/items.db).
loan-service memanggil GET /items/<item_id> sebelum mencatat peminjaman.
"""

import json
import logging
import os
import re
import sqlite3
import sys
import time
import uuid
from datetime import datetime, timezone

from flask import Flask, g, jsonify, request
from werkzeug.exceptions import HTTPException

SERVICE = "item-service"
DB_PATH = os.environ.get("DB_PATH", "/data/items.db")
REQUIRED_FIELDS = ["name", "inventoryCode", "location", "totalQuantity"]
UPDATABLE_FIELDS = REQUIRED_FIELDS + ["condition"]
VALID_CONDITION = {"GOOD", "NEEDS_REPAIR", "BROKEN"}

# Batas input (uji keamanan: input berbahaya/aneh ditolak dengan 4xx, bukan 5xx)
MAX_BODY_BYTES = 16 * 1024          # body lebih besar -> 413
MAX_TEXT_LEN = 100                  # name, location
MAX_QUANTITY = 10000
CODE_PATTERN = re.compile(r"[A-Za-z0-9._-]{1,40}")      # inventoryCode
FORBIDDEN_CHARS = re.compile(r"[<>\x00-\x1f\x7f]")      # tag HTML / karakter kontrol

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
            CREATE TABLE IF NOT EXISTS items (
                itemId        TEXT PRIMARY KEY,
                name          TEXT NOT NULL,
                inventoryCode TEXT NOT NULL UNIQUE,
                location      TEXT NOT NULL,
                condition     TEXT NOT NULL DEFAULT 'GOOD',
                totalQuantity INTEGER NOT NULL,
                createdAt     TEXT NOT NULL,
                updatedAt     TEXT NOT NULL
            )
            """
        )


def find_item(item_id):
    row = get_db().execute("SELECT * FROM items WHERE itemId = ?", (item_id,)).fetchone()
    return dict(row) if row else None


# ---------- helpers ----------

def now_iso():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def bad_request(message):
    return jsonify({"message": message}), 400


def not_found(item_id):
    return jsonify({"message": f"Item {item_id} tidak ditemukan"}), 404


def check_text(field, value, max_len=MAX_TEXT_LEN):
    if not isinstance(value, str):
        raise ValueError(f"{field} harus berupa teks")
    if len(value.strip()) > max_len:
        raise ValueError(f"{field} maksimal {max_len} karakter")
    if FORBIDDEN_CHARS.search(value):
        raise ValueError(f"{field} mengandung karakter yang tidak diizinkan (< > atau karakter kontrol)")


def validate(data):
    missing = [f for f in REQUIRED_FIELDS if not str(data.get(f, "")).strip()]
    if missing:
        raise ValueError(f"Field wajib belum diisi: {', '.join(missing)}")
    check_text("name", data["name"])
    check_text("location", data["location"])
    if not isinstance(data["inventoryCode"], str) or not CODE_PATTERN.fullmatch(data["inventoryCode"].strip()):
        raise ValueError("inventoryCode hanya boleh huruf, angka, titik, minus, garis bawah (maks. 40)")
    qty = data["totalQuantity"]
    if isinstance(qty, bool) or not isinstance(qty, int) or not 0 <= qty <= MAX_QUANTITY:
        raise ValueError(f"totalQuantity harus bilangan bulat 0 sampai {MAX_QUANTITY}")
    if data.get("condition", "GOOD") not in VALID_CONDITION:
        raise ValueError(f"condition harus salah satu dari: {', '.join(sorted(VALID_CONDITION))}")


def clean(data):
    return {
        "name": str(data["name"]).strip(),
        "inventoryCode": str(data["inventoryCode"]).strip(),
        "location": str(data["location"]).strip(),
        "condition": data.get("condition", "GOOD"),
        "totalQuantity": data["totalQuantity"],
    }


def json_body():
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        raise ValueError("Body harus berupa objek JSON")
    return data


def duplicate_code(code):
    return jsonify({"message": f"inventoryCode {code} sudah dipakai alat lain"}), 409


# ---------- routes ----------

@app.get("/health")
def health():
    get_db().execute("SELECT 1")
    return jsonify({"service": SERVICE, "status": "ok"})


@app.get("/items")
def list_items():
    rows = get_db().execute("SELECT * FROM items ORDER BY createdAt, name").fetchall()
    return jsonify([dict(r) for r in rows]), 200


@app.post("/items")
def create_item():
    try:
        data = json_body()
        validate(data)
    except ValueError as err:
        return bad_request(str(err))

    ts = now_iso()
    item = {"itemId": str(uuid.uuid4()), **clean(data), "createdAt": ts, "updatedAt": ts}
    db = get_db()
    try:
        db.execute(
            "INSERT INTO items VALUES (:itemId, :name, :inventoryCode, :location,"
            " :condition, :totalQuantity, :createdAt, :updatedAt)",
            item,
        )
        db.commit()
    except sqlite3.IntegrityError:
        return duplicate_code(item["inventoryCode"])
    log_event("INFO", "item_created", itemId=item["itemId"], inventoryCode=item["inventoryCode"])
    return jsonify(item), 201


@app.get("/items/<item_id>")
def get_item(item_id):
    item = find_item(item_id)
    return (jsonify(item), 200) if item else not_found(item_id)


@app.put("/items/<item_id>")
def update_item(item_id):
    item = find_item(item_id)
    if not item:
        return not_found(item_id)
    try:
        data = json_body()
        fields = {k: v for k, v in data.items() if k in UPDATABLE_FIELDS}
        if not fields:
            raise ValueError(f"Tidak ada field yang bisa diubah. Pilihan: {', '.join(UPDATABLE_FIELDS)}")
        merged = {**item, **fields}
        validate(merged)
    except ValueError as err:
        return bad_request(str(err))

    updated = {**item, **clean(merged), "updatedAt": now_iso()}
    db = get_db()
    try:
        db.execute(
            "UPDATE items SET name=:name, inventoryCode=:inventoryCode, location=:location,"
            " condition=:condition, totalQuantity=:totalQuantity, updatedAt=:updatedAt"
            " WHERE itemId=:itemId",
            updated,
        )
        db.commit()
    except sqlite3.IntegrityError:
        return duplicate_code(updated["inventoryCode"])
    return jsonify(updated), 200


@app.delete("/items/<item_id>")
def delete_item(item_id):
    db = get_db()
    cur = db.execute("DELETE FROM items WHERE itemId = ?", (item_id,))
    db.commit()
    if cur.rowcount == 0:
        return not_found(item_id)
    log_event("INFO", "item_deleted", itemId=item_id)
    return "", 204


init_db()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 8081)))
