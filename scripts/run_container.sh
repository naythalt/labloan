#!/usr/bin/env bash
# Jalankan LabLoan (item-service + loan-service) dari image di ECR, di EC2/Cloud9.
# Pemakaian:
#   ./scripts/run_container.sh            # loan-service v2, item-service v1
#   ./scripts/run_container.sh v2 v1      # [tag loan-service] [tag item-service]
# Untuk tes tanpa AWS (image lokal hasil docker build): SKIP_ECR=1 ./scripts/run_container.sh
set -euo pipefail
export AWS_PAGER=""   # supaya output aws tidak berhenti di layar (END)

LOAN_TAG="${1:-v2}"
ITEM_TAG="${2:-v1}"
REGION="us-east-1"
NETWORK="labloan-net"

if [ "${SKIP_ECR:-0}" = "1" ]; then
  REGISTRY=""
else
  ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
  REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com/"
  aws ecr get-login-password --region "$REGION" \
    | docker login --username AWS --password-stdin "${REGISTRY%/}" >/dev/null
fi
ITEM_IMAGE="${REGISTRY}item-service:${ITEM_TAG}"
LOAN_IMAGE="${REGISTRY}loan-service:${LOAN_TAG}"

echo ">> 1. Network internal '$NETWORK' (container saling panggil lewat nama)"
docker network inspect "$NETWORK" >/dev/null 2>&1 || docker network create "$NETWORK" >/dev/null

echo ">> 2. Pull image"
if [ -n "$REGISTRY" ]; then
  docker pull "$ITEM_IMAGE"
  docker pull "$LOAN_IMAGE"
fi

echo ">> 3. Siapkan volume data (jalan sebagai user 10001, bukan root)"
for pair in "item-data:$ITEM_IMAGE" "loan-data:$LOAN_IMAGE"; do
  vol="${pair%%:*}"; img="${pair#*:}"
  docker volume create "$vol" >/dev/null
  # Volume lama dari v1 dibuat oleh root; samakan pemiliknya supaya data lama tetap terbaca.
  docker run --rm --user root --entrypoint chown -v "$vol:/data" "$img" -R 10001:10001 /data
done

echo ">> 4. Jalankan container (restart otomatis kalau crash)"
docker rm -f item-service loan-service >/dev/null 2>&1 || true
# item-service hanya dibuka di 127.0.0.1 (localhost EC2), jadi TIDAK bisa diakses dari internet.
# loan-service memanggilnya lewat network internal labloan-net (http://item-service:8081).
docker run -d --name item-service --network "$NETWORK" --restart unless-stopped \
  -p 127.0.0.1:8081:8081 -v item-data:/data "$ITEM_IMAGE" >/dev/null
docker run -d --name loan-service --network "$NETWORK" --restart unless-stopped \
  -e ITEM_SERVICE_URL=http://item-service:8081 \
  -p 8080:8080 -v loan-data:/data "$LOAN_IMAGE" >/dev/null

echo ">> 5. Tunggu service siap"
for i in $(seq 1 20); do
  if curl -fs http://localhost:8080/health >/dev/null && curl -fs http://localhost:8081/health >/dev/null; then
    break
  fi
  sleep 1
done

docker ps --filter name=item-service --filter name=loan-service \
  --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
echo
curl -s http://localhost:8081/health && echo
curl -s http://localhost:8080/health && echo
