#!/usr/bin/env bash
# Cek cepat: pastikan tidak ada kredensial AWS / secret yang ikut ter-commit ke Git.
# Pemakaian (dari root repo): ./scripts/check_secrets.sh
set -uo pipefail

PATTERN='(AKIA|ASIA)[0-9A-Z]{16}|aws_secret_access_key|aws_session_token|BEGIN (RSA |OPENSSH )?PRIVATE KEY|password[[:space:]]*='
echo ">> Cari pola secret di semua file yang dilacak Git"
if git grep -nIE "$PATTERN" -- . ':!scripts/check_secrets.sh'; then
  echo "PERINGATAN: ada kemungkinan secret di atas. Hapus sebelum submit." >&2
  exit 1
fi
echo "OK: tidak ada pola kredensial di file yang dilacak."

echo ">> Cari file sensitif yang ikut ter-commit"
if git ls-files | grep -E '(^|/)(\.env|credentials|\.aws/|.*\.pem|.*\.key)$'; then
  echo "PERINGATAN: file sensitif di atas ikut ter-commit." >&2
  exit 1
fi
echo "OK: tidak ada file .env / .pem / credentials di repo."

echo ">> Cari pola secret di seluruh riwayat commit"
if git log -p --all -- . ':!scripts/check_secrets.sh' | grep -nIE "^\+.*($PATTERN)"; then
  echo "PERINGATAN: secret pernah ter-commit di riwayat Git. Hapus dari riwayat sebelum submit." >&2
  exit 1
fi
echo "OK: riwayat commit juga bersih."
