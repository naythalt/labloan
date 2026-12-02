#!/usr/bin/env bash
# Skenario failure & recovery LabLoan. Jalankan di terminal Cloud9 (butuh akses docker).
#
# Skenario 1 - dependency mati: item-service dihentikan.
#   Harapan: loan-service TIDAK ikut crash; GET /loans tetap 200, POST /loans dibalas 503
#   dengan pesan jelas, /health melaporkan item-service "unreachable".
#   Recovery: item-service dinyalakan lagi -> POST /loans kembali 201.
# Skenario 2 - proses loan-service crash (dibunuh dari dalam container).
#   Harapan: Docker restart policy (unless-stopped) menyalakan container lagi otomatis,
#   RestartCount bertambah, dan data tetap ada.
set -uo pipefail

LOAN_URL="http://localhost:8080"
ITEM_URL="http://localhost:8081"
PASS=0; FAIL=0
check() { # check <judul> <kode harapan> <kode didapat>
  if [ "$3" = "$2" ]; then echo "  -> HTTP $3 [PASS] $1"; PASS=$((PASS+1));
  else echo "  -> HTTP $3 [FAIL, harusnya $2] $1"; FAIL=$((FAIL+1)); fi
}
code() { curl -s -o /tmp/fail_body -w '%{http_code}' "$@"; }
wait_healthy() {
  for _ in $(seq 1 30); do curl -fs "$1/health" >/dev/null && return 0; sleep 1; done; return 1
}

echo "Uji failure/recovery LabLoan  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo
echo ">> Persiapan: buat 1 alat untuk dipinjam"
ITEM_ID=$(curl -sf -X POST "$ITEM_URL/items" -H 'Content-Type: application/json' \
  -d "{\"name\":\"Function Generator\",\"inventoryCode\":\"FG-FAIL-$(date +%s)\",\"location\":\"Lab Elektronika\",\"totalQuantity\":5}" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["itemId"])')
echo "itemId = $ITEM_ID"
LOAN_BODY="{\"itemId\":\"$ITEM_ID\",\"borrowerName\":\"Uji Failure\",\"borrowerNim\":\"24/000000/TK/00000\",\"loanDate\":\"$(date +%F)\",\"dueDate\":\"$(date +%F)\"}"

echo
echo "=============== SKENARIO 1: item-service mati ==============="
echo ">> docker stop item-service"
docker stop item-service >/dev/null
docker ps -a --filter name=item-service --format '{{.Names}}  {{.Status}}'
echo ">> GET /health loan-service:"
curl -s "$LOAN_URL/health"; echo
check "GET /loans tetap jalan walau item-service mati" 200 "$(code "$LOAN_URL/loans")"
c=$(code -X POST "$LOAN_URL/loans" -H 'Content-Type: application/json' -d "$LOAN_BODY")
cat /tmp/fail_body; echo
check "POST /loans ditolak dengan 503 (bukan crash / 500)" 503 "$c"
echo ">> Log error yang tercatat di loan-service:"
docker logs --tail 20 loan-service 2>&1 | grep -E 'item_service_unreachable|"status": 503' | tail -n 3

echo
echo ">> RECOVERY: docker start item-service"
docker start item-service >/dev/null
wait_healthy "$ITEM_URL" && echo "item-service sehat lagi"
curl -s "$LOAN_URL/health"; echo
c=$(code -X POST "$LOAN_URL/loans" -H 'Content-Type: application/json' -d "$LOAN_BODY")
cat /tmp/fail_body; echo
check "POST /loans berhasil lagi setelah item-service pulih" 201 "$c"
LOAN_ID=$(python3 -c 'import json; print(json.load(open("/tmp/fail_body"))["loanId"])' 2>/dev/null || echo "")

echo
echo "=============== SKENARIO 2: loan-service crash ==============="
BEFORE=$(docker inspect -f '{{.RestartCount}}' loan-service)
echo "RestartCount sebelum: $BEFORE"
echo ">> Bunuh proses utama di dalam container (simulasi crash)"
docker exec loan-service sh -c 'kill 1'
sleep 3
wait_healthy "$LOAN_URL" && echo "loan-service hidup lagi otomatis"
AFTER=$(docker inspect -f '{{.RestartCount}}' loan-service)
echo "RestartCount sesudah: $AFTER"
docker ps --filter name=loan-service --format '{{.Names}}  {{.Status}}'
if [ "$AFTER" -gt "$BEFORE" ]; then echo "  -> [PASS] Docker me-restart container otomatis"; PASS=$((PASS+1));
else echo "  -> [FAIL] container tidak di-restart"; FAIL=$((FAIL+1)); fi
if [ -n "$LOAN_ID" ]; then
  check "Data peminjaman sebelum crash masih ada" 200 "$(code "$LOAN_URL/loans/$LOAN_ID")"
  curl -s -X DELETE "$LOAN_URL/loans/$LOAN_ID" >/dev/null
fi
curl -s -X DELETE "$ITEM_URL/items/$ITEM_ID" >/dev/null

echo
echo "========================================"
echo "HASIL: $PASS PASS, $FAIL FAIL"
[ "$FAIL" -eq 0 ]
