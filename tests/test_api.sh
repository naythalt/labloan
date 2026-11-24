#!/usr/bin/env bash
# Uji loan-service (4 endpoint CRUD). Output-nya dipakai sebagai bukti.
# Pemakaian:
#   ./tests/test_api.sh                         # default http://localhost:8080
#   ./tests/test_api.sh http://<IP-publik-EC2>:8080
set -euo pipefail

API_URL="${1:-http://localhost:8080}"
API_URL="${API_URL%/}"

echo "=== 0. HEALTH  GET /health ==="
curl -s -w '\nHTTP %{http_code}\n' "$API_URL/health"
echo

echo "=== 1. CREATE  POST /loans ==="
CREATE=$(curl -s -w '\nHTTP %{http_code}\n' -X POST "$API_URL/loans" \
  -H 'Content-Type: application/json' \
  -d '{"itemName":"Osiloskop Rigol DS1054Z","borrowerName":"Nayla Thalita","borrowerNim":"24/535820/TK/59467","loanDate":"2026-11-24","dueDate":"2026-11-27"}')
echo "$CREATE"
LOAN_ID=$(echo "$CREATE" | head -n1 | python3 -c 'import sys,json; print(json.load(sys.stdin)["loanId"])')
echo "loanId = $LOAN_ID"
echo

echo "=== 2. READ    GET /loans/$LOAN_ID ==="
curl -s -w '\nHTTP %{http_code}\n' "$API_URL/loans/$LOAN_ID"
echo

echo "=== 3. UPDATE  PUT /loans/$LOAN_ID  (tandai RETURNED) ==="
curl -s -w '\nHTTP %{http_code}\n' -X PUT "$API_URL/loans/$LOAN_ID" \
  -H 'Content-Type: application/json' -d '{"status":"RETURNED"}'
echo

echo "=== 4. DELETE  DELETE /loans/$LOAN_ID ==="
curl -s -w 'HTTP %{http_code}\n' -X DELETE "$API_URL/loans/$LOAN_ID"
echo

echo "=== 5. Cek sudah terhapus (harus 404) ==="
curl -s -w '\nHTTP %{http_code}\n' "$API_URL/loans/$LOAN_ID"
echo

echo "=== 6. Validasi input (harus 400) ==="
curl -s -w '\nHTTP %{http_code}\n' -X POST "$API_URL/loans" \
  -H 'Content-Type: application/json' -d '{"itemName":"Multimeter"}'
