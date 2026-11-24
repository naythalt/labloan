"""
loan-service - microservice pencatatan peminjaman alat lab (Track B: EC2 + Docker + ECR)

Endpoint CRUD:
    POST   /loans            -> catat peminjaman baru
    GET    /loans/<loan_id>  -> lihat detail peminjaman
    PUT    /loans/<loan_id>  -> ubah data (mis. status RETURNED)
    DELETE /loans/<loan_id>  -> hapus catatan
    GET    /health           -> cek service hidup (untuk bukti konektivitas)

Data disimpan di SQLite (file di Docker volume, default /data/loans.db).
"""

import os
import sqlite3
import uuid
from datetime import date, datetime, timezone

from flask import Flask, g, jsonify, request

DB_PATH = os.environ.get("DB_PATH", "/data/loans.db")
REQUIRED_FIELDS = ["itemName", "borrowerName", "borrowerNim", "loanDate", "dueDate"]
UPDATABLE_FIELDS = REQUIRED_FIELDS + ["status"]
VALID_STATUS = {"BORROWED", "RETURNED"}

app = Flask(__name__)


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
                updatedAt    TEXT NOT NULL
            )
            """
        )


def find_loan(loan_id):
    row = get_db().execute("SELECT * FROM loans WHERE loanId = ?", (loan_id,)).fetchone()
    return dict(row) if row else None


# ---------- helpers ----------

def now_iso():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def bad_request(message):
    return jsonify({"message": message}), 400


def not_found(loan_id):
    return jsonify({"message": f"Loan {loan_id} tidak ditemukan"}), 404


def validate(data, partial=False):
    if not partial:
        missing = [f for f in REQUIRED_FIELDS if not str(data.get(f, "")).strip()]
        if missing:
            raise ValueError(f"Field wajib belum diisi: {', '.join(missing)}")
    for field in ("loanDate", "dueDate"):
        if field in data:
            try:
                date.fromisoformat(str(data[field]))
            except ValueError:
                raise ValueError(f"{field} harus berformat YYYY-MM-DD")
    if "loanDate" in data and "dueDate" in data and str(data["dueDate"]) < str(data["loanDate"]):
        raise ValueError("dueDate tidak boleh sebelum loanDate")
    if "status" in data and data["status"] not in VALID_STATUS:
        raise ValueError(f"status harus salah satu dari: {', '.join(sorted(VALID_STATUS))}")


def json_body():
    data = request.get_json(silent=True)
    if not isinstance(data, dict):
        raise ValueError("Body harus berupa objek JSON")
    return data


# ---------- routes ----------

@app.get("/health")
def health():
    return jsonify({"service": "loan-service", "status": "ok"})


@app.post("/loans")
def create_loan():
    try:
        data = json_body()
        validate(data)
        status = data.get("status", "BORROWED")
        validate({"status": status}, partial=True)
    except ValueError as err:
        return bad_request(str(err))

    ts = now_iso()
    loan = {
        "loanId": str(uuid.uuid4()),
        "itemName": str(data["itemName"]).strip(),
        "borrowerName": str(data["borrowerName"]).strip(),
        "borrowerNim": str(data["borrowerNim"]).strip(),
        "loanDate": str(data["loanDate"]),
        "dueDate": str(data["dueDate"]),
        "status": status,
        "createdAt": ts,
        "updatedAt": ts,
    }
    db = get_db()
    db.execute(
        "INSERT INTO loans VALUES (:loanId, :itemName, :borrowerName, :borrowerNim,"
        " :loanDate, :dueDate, :status, :createdAt, :updatedAt)",
        loan,
    )
    db.commit()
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
        validate(merged)
    except ValueError as err:
        return bad_request(str(err))

    merged["updatedAt"] = now_iso()
    db = get_db()
    db.execute(
        "UPDATE loans SET itemName=:itemName, borrowerName=:borrowerName, borrowerNim=:borrowerNim,"
        " loanDate=:loanDate, dueDate=:dueDate, status=:status, updatedAt=:updatedAt"
        " WHERE loanId=:loanId",
        merged,
    )
    db.commit()
    return jsonify(merged), 200


@app.delete("/loans/<loan_id>")
def delete_loan(loan_id):
    db = get_db()
    cur = db.execute("DELETE FROM loans WHERE loanId = ?", (loan_id,))
    db.commit()
    if cur.rowcount == 0:
        return not_found(loan_id)
    return "", 204


init_db()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 8080)))
