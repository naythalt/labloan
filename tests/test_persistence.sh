#!/usr/bin/env bash
# Uji persistensi data: data tetap ada setelah container DIHAPUS lalu dibuat ulang
# dari image ECR (data ada di Docker volume item-data & loan-data, bukan di container).
# Jalankan di terminal Cloud9 (butuh akses docker).
#
# Pemakaian:
#   ./tests/test_persistence.sh              # lengkap: buat data -> hapus container -> jalankan ulang -> cek
#   ./tests/test_persistence.sh create       # hanya buat data & simpan ID-nya
#   ./tests/test_persistence.sh check        # hanya cek ID yang tersimpan (mis. setelah End Lab -> Start Lab)
# Tag image bisa diatur: LOAN_TAG=v3 ITEM_TAG=v1 ./tests/test_persistence.sh
set -euo pipefail

MODE="${1:-full}"
LOAN_URL="http://localhost:8080"
ITEM_URL="http://localhost:8081"
IDS_FILE="evidence/persistence-ids.env"
mkdir -p evidence

create() {
  echo ">> Buat 1 alat + 1 peminjaman"
  ITEM=$(curl -sf -X POST "$ITEM_URL/items" -H 'Content-Type: application/json' \
    -d "{\"name\":\"Multimeter Fluke 87V\",\"inventoryCode\":\"MM-PERSIST-$(date +%s)\",\"location\":\"Lab Pengukuran\",\"totalQuantity\":2}")
  echo "$ITEM"
  ITEM_ID=$(echo "$ITEM" | python3 -c 'import sys,json; print(json.load(sys.stdin)["itemId"])')
  LOAN=$(curl -sf -X POST "$LOAN_URL/loans" -H 'Content-Type: application/json' \
    -d "{\"itemId\":\"$ITEM_ID\",\"borrowerName\":\"Uji Persistensi\",\"borrowerNim\":\"24/000000/TK/00000\",\"loanDate\":\"$(date +%F)\",\"dueDate\":\"$(date +%F)\"}")
  echo "$LOAN"
  LOAN_ID=$(echo "$LOAN" | python3 -c 'import sys,json; print(json.load(sys.stdin)["loanId"])')
  printf 'ITEM_ID=%s\nLOAN_ID=%s\nCREATED_AT=%s\n' "$ITEM_ID" "$LOAN_ID" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$IDS_FILE"
  echo "ID disimpan di $IDS_FILE"
}

check() {
  # shellcheck disable=SC1090
  source "$IDS_FILE"
  echo ">> Cek data yang dibuat pada $CREATED_AT masih ada"
  ok=0
  for url in "$ITEM_URL/items/$ITEM_ID" "$LOAN_URL/loans/$LOAN_ID"; do
    code=$(curl -s -o /tmp/persist_body -w '%{http_code}' "$url")
    echo "GET $url -> HTTP $code"
    cat /tmp/persist_body; echo
    [ "$code" = "200" ] && ok=$((ok+1))
  done
  if [ "$ok" -eq 2 ]; then
    echo "HASIL: PASS, data tetap ada setelah restart"
  else
    echo "HASIL: FAIL, data hilang"; exit 1
  fi
}

case "$MODE" in
  create) create ;;
  check)  check ;;
  full)
    echo "Uji persistensi LabLoan  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    create
    echo
    echo ">> Container sebelum dihapus:"
    docker ps --filter name=item-service --filter name=loan-service --format '{{.Names}}  {{.ID}}  {{.Status}}'
    echo ">> HAPUS kedua container (docker rm -f). Volume tidak dihapus."
    docker rm -f loan-service item-service
    echo
    echo ">> Jalankan ulang dari image ECR"
    ./scripts/run_container.sh "${LOAN_TAG:-v3}" "${ITEM_TAG:-v1}"
    echo ">> Container baru (ID berbeda):"
    docker ps --filter name=item-service --filter name=loan-service --format '{{.Names}}  {{.ID}}  {{.Status}}'
    echo
    check
    ;;
  *) echo "Mode tidak dikenal: $MODE (pilih full, create, atau check)"; exit 1 ;;
esac
