#!/usr/bin/env bash
# Uji API LabLoan: CRUD item-service, CRUD loan-service, dan integrasi keduanya.
# Output-nya dipakai sebagai bukti (simpan dengan `| tee evidence/test-api-output.txt`).
# Pemakaian:
#   ./tests/test_api.sh                                   # localhost:8080 & :8081
#   ./tests/test_api.sh http://<IP-publik>:8080 http://<IP-publik>:8081
set -uo pipefail

LOAN_URL="${1:-http://localhost:8080}"; LOAN_URL="${LOAN_URL%/}"
ITEM_URL="${2:-${LOAN_URL%:*}:8081}";    ITEM_URL="${ITEM_URL%/}"
PASS=0; FAIL=0
TODAY=$(date +%F)
DUE=$(date -d '+3 days' +%F 2>/dev/null || date -v+3d +%F)
SUFFIX=$(date +%s)

# call <judul> <kode yang diharapkan> <curl args...>
call() {
  local title="$1" expect="$2"; shift 2
  echo "=== $title ==="
  RESP=$(curl -s -w '\n%{http_code}' "$@")
  CODE=$(echo "$RESP" | tail -n1)
  BODY=$(echo "$RESP" | sed '$d')
  [ -n "$BODY" ] && echo "$BODY"
  if [ "$CODE" = "$expect" ]; then
    echo "HTTP $CODE  [PASS]"; PASS=$((PASS+1))
  else
    echo "HTTP $CODE  [FAIL, harusnya $expect]"; FAIL=$((FAIL+1))
  fi
  echo
}
# ambil nilai field dari JSON tanpa python/jq (supaya jalan juga di Git Bash / MSYS2)
json_field() { grep -o "\"$1\":\"[^\"]*\"" | head -n1 | cut -d'"' -f4; }

echo "LabLoan API test  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "loan-service: $LOAN_URL   item-service: $ITEM_URL"
echo

call "0a. HEALTH item-service  GET /health" 200 "$ITEM_URL/health"
call "0b. HEALTH loan-service  GET /health (cek koneksi ke item-service)" 200 "$LOAN_URL/health"

echo "########## item-service: CRUD katalog alat ##########"
call "1. CREATE item  POST /items" 201 -X POST "$ITEM_URL/items" -H 'Content-Type: application/json' \
  -d "{\"name\":\"Osiloskop Rigol DS1054Z\",\"inventoryCode\":\"OSC-$SUFFIX\",\"location\":\"Lab Elektronika Dasar\",\"totalQuantity\":1}"
ITEM_ID=$(echo "$BODY" | json_field itemId)
call "2. LIST items  GET /items" 200 "$ITEM_URL/items"
call "3. READ item  GET /items/$ITEM_ID" 200 "$ITEM_URL/items/$ITEM_ID"
call "4. UPDATE item  PUT /items/$ITEM_ID (pindah lokasi)" 200 -X PUT "$ITEM_URL/items/$ITEM_ID" \
  -H 'Content-Type: application/json' -d '{"location":"Lab Instrumentasi"}'

echo "########## loan-service: CRUD peminjaman + integrasi ##########"
LOAN_BODY="{\"itemId\":\"$ITEM_ID\",\"borrowerName\":\"Nayla Thalita\",\"borrowerNim\":\"24/535820/TK/59467\",\"loanDate\":\"$TODAY\",\"dueDate\":\"$DUE\"}"
call "5. CREATE loan  POST /loans (loan-service cek alat ke item-service)" 201 -X POST "$LOAN_URL/loans" \
  -H 'Content-Type: application/json' -d "$LOAN_BODY"
LOAN_ID=$(echo "$BODY" | json_field loanId)
call "6. Integrasi: stok habis, pinjam alat yang sama lagi (harus 409)" 409 -X POST "$LOAN_URL/loans" \
  -H 'Content-Type: application/json' -d "$LOAN_BODY"
call "7. Integrasi: itemId tidak ada (harus 400)" 400 -X POST "$LOAN_URL/loans" \
  -H 'Content-Type: application/json' -d "${LOAN_BODY/$ITEM_ID/item-tidak-ada}"
call "8. LIST loans  GET /loans?status=BORROWED" 200 "$LOAN_URL/loans?status=BORROWED"
call "9. READ loan  GET /loans/$LOAN_ID" 200 "$LOAN_URL/loans/$LOAN_ID"
call "10. UPDATE loan  PUT /loans/$LOAN_ID (tandai RETURNED)" 200 -X PUT "$LOAN_URL/loans/$LOAN_ID" \
  -H 'Content-Type: application/json' -d '{"status":"RETURNED"}'
call "11. Setelah dikembalikan, alat bisa dipinjam lagi (harus 201)" 201 -X POST "$LOAN_URL/loans" \
  -H 'Content-Type: application/json' -d "$LOAN_BODY"
LOAN_ID2=$(echo "$BODY" | json_field loanId)
call "12. Validasi input loan tidak lengkap (harus 400)" 400 -X POST "$LOAN_URL/loans" \
  -H 'Content-Type: application/json' -d '{"borrowerName":"Tanpa Alat"}'
call "13. Validasi input item tidak lengkap (harus 400)" 400 -X POST "$ITEM_URL/items" \
  -H 'Content-Type: application/json' -d '{"name":"Multimeter"}'

echo "########## DELETE (bersih-bersih data uji) ##########"
call "14. DELETE loan  DELETE /loans/$LOAN_ID" 204 -X DELETE "$LOAN_URL/loans/$LOAN_ID"
call "15. DELETE loan kedua" 204 -X DELETE "$LOAN_URL/loans/$LOAN_ID2"
call "16. READ loan yang sudah dihapus (harus 404)" 404 "$LOAN_URL/loans/$LOAN_ID"
call "17. DELETE item  DELETE /items/$ITEM_ID" 204 -X DELETE "$ITEM_URL/items/$ITEM_ID"
call "18. READ item yang sudah dihapus (harus 404)" 404 "$ITEM_URL/items/$ITEM_ID"

echo "========================================"
echo "HASIL: $PASS PASS, $FAIL FAIL"
[ "$FAIL" -eq 0 ]
