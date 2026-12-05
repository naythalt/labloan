#!/usr/bin/env bash
# Uji keamanan LabLoan. Ada 3 mode, dijalankan di tempat yang berbeda:
#
#   ./tests/test_security.sh local              # di Cloud9
#       A. port item-service (8081) hanya terbuka di localhost EC2, bukan ke internet
#       B. security group: 8080 hanya dari /32 (My IP), tidak ada rule 8081, tidak ada 0.0.0.0/0
#       C. input berbahaya / tidak valid ditolak dengan 4xx (bukan 5xx), data tidak rusak
#       D. tidak ada kredensial di repo (scripts/check_secrets.sh)
#
#   ./tests/test_security.sh public <IP-publik> # di laptop (IP kamu = IP yang diizinkan)
#       8080 bisa diakses, 8081 TIDAK bisa diakses dari internet
#
#   ./tests/test_security.sh other-ip [IP]      # di Cloud9 (IP publik Cloud9 bukan My IP)
#       akses dari IP lain ditolak security group: 8080 dan 8081 sama-sama tidak tersambung
#
# Simpan output sebagai bukti: ... | tee evidence/test-security-<mode>.txt
set -uo pipefail

MODE="${1:-local}"
PASS=0; FAIL=0; SKIP=0
LOAN_URL="http://localhost:8080"
ITEM_URL="http://localhost:8081"

pass() { echo "  [PASS] $1"; PASS=$((PASS+1)); }
fail() { echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
skip() { echo "  [SKIP] $1"; SKIP=$((SKIP+1)); }

# expect <judul> <kode harapan> <curl args...>  -> cek kode HTTP
expect() {
  local title="$1" want="$2"; shift 2
  local got
  got=$(curl -s -o /tmp/sec_body -w '%{http_code}' --max-time 10 "$@")
  echo "=== $title"
  echo "  respons: $(head -c 200 /tmp/sec_body)"
  if [ "$got" = "$want" ]; then pass "HTTP $got"; else fail "HTTP $got, harusnya $want"; fi
}

# reach <url> -> cetak kode HTTP, atau 000 kalau tidak tersambung (diblokir / timeout)
reach() { curl -s -o /dev/null -w '%{http_code}' --connect-timeout 5 --max-time 8 "$1"; }

summary() {
  echo "========================================"
  echo "HASIL: $PASS PASS, $FAIL FAIL, $SKIP SKIP"
  [ "$FAIL" -eq 0 ]
}

imds() { # imds <path> -> metadata EC2 (IMDSv2)
  local token
  token=$(curl -s -X PUT --max-time 2 http://169.254.169.254/latest/api/token \
    -H "X-aws-ec2-metadata-token-ttl-seconds: 60") || return 1
  curl -sf --max-time 2 -H "X-aws-ec2-metadata-token: $token" "http://169.254.169.254/latest/meta-data/$1"
}

echo "Uji keamanan LabLoan, mode: $MODE   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo

case "$MODE" in
# ---------------------------------------------------------------------------
local)
  echo "########## A. Port yang dibuka container ##########"
  ITEM_PORT=$(docker port item-service 8081/tcp 2>/dev/null | head -n1)
  LOAN_PORT=$(docker port loan-service 8080/tcp 2>/dev/null | head -n1)
  echo "  item-service 8081 -> ${ITEM_PORT:-tidak ada}"
  echo "  loan-service 8080 -> ${LOAN_PORT:-tidak ada}"
  case "$ITEM_PORT" in
    127.0.0.1:*) pass "item-service hanya di 127.0.0.1 (tidak bisa diakses dari luar EC2)" ;;
    *)           fail "item-service harus di-publish ke 127.0.0.1:8081 saja" ;;
  esac
  [ -n "$LOAN_PORT" ] && pass "loan-service dipublish di port 8080" || fail "loan-service tidak dipublish"
  echo

  echo "########## B. Security group instance ##########"
  IID=$(imds instance-id 2>/dev/null || true)
  if [ -z "$IID" ]; then
    skip "bukan di EC2, cek security group dilewati"
  elif ! SG_JSON=$(aws ec2 describe-security-groups --region us-east-1 --output json \
        --group-ids $(aws ec2 describe-instances --region us-east-1 --instance-ids "$IID" \
          --query 'Reservations[0].Instances[0].SecurityGroups[].GroupId' --output text) 2>/dev/null); then
    skip "tidak punya izin membaca security group, cek manual di console (screenshot 14)"
  else
    SG_JSON="$SG_JSON" python3 - <<'PY'
import json, os, sys
sgs = json.loads(os.environ["SG_JSON"])["SecurityGroups"]
bad = 0

def covers(p, port):
    return p.get("IpProtocol") == "-1" or (p.get("FromPort", 0) <= port <= p.get("ToPort", -1))

for sg in sgs:
    print("  %s (%s)" % (sg["GroupId"], sg["GroupName"]))
    for p in sg["IpPermissions"]:
        srcs = [r["CidrIp"] for r in p.get("IpRanges", [])] + [r["CidrIpv6"] for r in p.get("Ipv6Ranges", [])] \
            + [r["GroupId"] for r in p.get("UserIdGroupPairs", [])] + [r["PrefixListId"] for r in p.get("PrefixListIds", [])]
        port = "semua" if p.get("IpProtocol") == "-1" else "%s-%s" % (p.get("FromPort"), p.get("ToPort"))
        print("    inbound %s port %s dari %s" % (p.get("IpProtocol"), port, ", ".join(srcs)))
        if covers(p, 8081):
            print("    [FAIL] port 8081 dibuka di security group")
            bad += 1
        if covers(p, 8080):
            for s in srcs:
                if s in ("0.0.0.0/0", "::/0") or (s.count(".") == 3 and not s.endswith("/32")):
                    print("    [FAIL] port 8080 dibuka untuk %s (harusnya hanya My IP /32)" % s)
                    bad += 1
sys.exit(1 if bad else 0)
PY
    if [ $? -eq 0 ]; then
      pass "8080 hanya dari /32, tidak ada rule 8081, tidak ada 0.0.0.0/0"
    else
      fail "security group terlalu terbuka (lihat baris FAIL di atas)"
    fi
  fi
  echo

  echo "########## C. Input berbahaya / tidak valid (harus 4xx, bukan 5xx) ##########"
  J='Content-Type: application/json'
  TODAY=$(date +%F)
  expect "C1. SQL injection di path  GET /items/' OR '1'='1" 404 "$ITEM_URL/items/%27%20OR%20%271%27%3D%271"
  expect "C2. SQL injection di query  GET /loans?status=BORROWED' OR '1'='1" 400 \
    "$LOAN_URL/loans?status=BORROWED%27%20OR%20%271%27%3D%271"
  expect "C3. SQL injection di filter  GET /loans?itemId=x' OR '1'='1 (harus 200 dengan daftar kosong)" 200 \
    "$LOAN_URL/loans?itemId=x%27%20OR%20%271%27%3D%271"
  if [ "$(tr -d ' \n' < /tmp/sec_body)" = "[]" ]; then pass "tidak ada data yang bocor"; else fail "filter mengembalikan data"; fi
  expect "C4. XSS: name berisi <script>  POST /items" 400 -X POST "$ITEM_URL/items" -H "$J" \
    -d '{"name":"<script>alert(1)</script>","inventoryCode":"XSS-1","location":"Lab","totalQuantity":1}'
  expect "C5. inventoryCode berisi SQL  POST /items" 400 -X POST "$ITEM_URL/items" -H "$J" \
    -d "{\"name\":\"Alat\",\"inventoryCode\":\"X'; DROP TABLE items;--\",\"location\":\"Lab\",\"totalQuantity\":1}"
  expect "C6. totalQuantity bukan angka  POST /items" 400 -X POST "$ITEM_URL/items" -H "$J" \
    -d '{"name":"Alat","inventoryCode":"Q-1","location":"Lab","totalQuantity":"1; DROP TABLE items"}'
  expect "C7. totalQuantity negatif / terlalu besar  POST /items" 400 -X POST "$ITEM_URL/items" -H "$J" \
    -d '{"name":"Alat","inventoryCode":"Q-2","location":"Lab","totalQuantity":99999999}'
  expect "C8. Path traversal: itemId ../health  POST /loans (tidak diteruskan ke item-service)" 400 \
    -X POST "$LOAN_URL/loans" -H "$J" \
    -d "{\"itemId\":\"../health\",\"borrowerName\":\"A\",\"borrowerNim\":\"1\",\"loanDate\":\"$TODAY\",\"dueDate\":\"$TODAY\"}"
  expect "C9. NoSQL-style object di borrowerName  POST /loans" 400 -X POST "$LOAN_URL/loans" -H "$J" \
    -d "{\"itemId\":\"abc\",\"borrowerName\":{\"\$ne\":null},\"borrowerNim\":\"1\",\"loanDate\":\"$TODAY\",\"dueDate\":\"$TODAY\"}"
  expect "C10. JSON rusak  POST /loans" 400 -X POST "$LOAN_URL/loans" -H "$J" -d '{"itemId": "abc",'
  expect "C11. Body bukan JSON  POST /items" 400 -X POST "$ITEM_URL/items" -H 'Content-Type: text/plain' -d 'hello'
  BIG=$(head -c 20000 /dev/zero | tr '\0' 'a')
  expect "C12. Body terlalu besar (20 KB)  POST /items" 413 -X POST "$ITEM_URL/items" -H "$J" \
    -d "{\"name\":\"$BIG\",\"inventoryCode\":\"BIG-1\",\"location\":\"Lab\",\"totalQuantity\":1}"
  expect "C13. Method tidak diizinkan  DELETE /loans" 405 -X DELETE "$LOAN_URL/loans"
  expect "C14. Setelah semua serangan, tabel masih utuh  GET /items" 200 "$ITEM_URL/items"
  echo "=== C15. Header keamanan di respons"
  if curl -sI "$LOAN_URL/health" | grep -qi '^x-content-type-options: nosniff'; then
    pass "X-Content-Type-Options: nosniff ada"
  else
    fail "header X-Content-Type-Options tidak ada"
  fi
  echo

  echo "########## D. Tidak ada kredensial di repo ##########"
  if ./scripts/check_secrets.sh | sed 's/^/  /'; then pass "scan secret bersih"; else fail "ada kemungkinan secret"; fi
  echo
  summary
  ;;
# ---------------------------------------------------------------------------
public)
  IP="${2:?Pemakaian: ./tests/test_security.sh public <IP-publik-EC2>}"
  echo "IP kamu sekarang: $(curl -s --max-time 5 https://checkip.amazonaws.com)"
  echo "Target EC2      : $IP"
  echo
  code=$(reach "http://$IP:8080/health")
  echo "=== 1. loan-service http://$IP:8080/health -> $code"
  [ "$code" = "200" ] && pass "8080 bisa diakses dari IP yang diizinkan" || fail "8080 harusnya 200"
  code=$(reach "http://$IP:8081/health")
  echo "=== 2. item-service http://$IP:8081/health -> $code (000 = tidak tersambung)"
  [ "$code" = "000" ] && pass "8081 tertutup dari internet" || fail "8081 masih bisa diakses dari internet"
  echo
  summary
  ;;
# ---------------------------------------------------------------------------
other-ip)
  IP="${2:-$(imds public-ipv4 2>/dev/null || true)}"
  [ -n "$IP" ] || { echo "Pemakaian: ./tests/test_security.sh other-ip <IP-publik-EC2>"; exit 2; }
  echo "IP asal tes ini (bukan My IP): $(curl -s --max-time 5 https://checkip.amazonaws.com)"
  echo "Target EC2                   : $IP"
  echo
  for port in 8080 8081; do
    code=$(reach "http://$IP:$port/health")
    echo "=== http://$IP:$port/health -> $code (000 = ditolak/tidak tersambung)"
    [ "$code" = "000" ] && pass "port $port menolak IP lain" || fail "port $port bisa diakses dari IP lain"
  done
  echo
  summary
  ;;
*)
  echo "Mode tidak dikenal: $MODE (pilih: local, public, other-ip)"; exit 2 ;;
esac
