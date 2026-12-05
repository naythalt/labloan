#!/usr/bin/env bash
# Isi katalog dengan beberapa alat lab contoh (untuk demo). Jalankan di Cloud9.
# Pemakaian: ./scripts/seed_items.sh
# Alat yang kodenya sudah ada akan dilewati (item-service membalas 409).
set -uo pipefail
ITEM_URL="${ITEM_URL:-http://localhost:8081}"

add() { # add <nama> <kode> <lokasi> <jumlah> <kondisi>
  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$ITEM_URL/items" -H 'Content-Type: application/json' \
    -d "{\"name\":\"$1\",\"inventoryCode\":\"$2\",\"location\":\"$3\",\"totalQuantity\":$4,\"condition\":\"$5\"}")
  echo "$2  $1  -> HTTP $code"
}

add "Osiloskop Rigol DS1054Z"        OSC-001 "Lab Elektronika Dasar" 3 GOOD
add "Multimeter Fluke 87V"           MM-001  "Lab Pengukuran"        5 GOOD
add "Function Generator GW Instek"   FG-001  "Lab Elektronika Dasar" 2 GOOD
add "Power Supply DC Keysight E3631A" PSU-001 "Lab Elektronika Dasar" 4 GOOD
add "Logic Analyzer Saleae Logic 8"  LA-001  "Lab Sistem Digital"    2 GOOD
add "Solder Station Hakko FX-888D"   SLD-001 "Lab Prototyping"       6 NEEDS_REPAIR
