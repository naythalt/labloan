#!/usr/bin/env bash
# Build image satu service lalu push ke Amazon ECR.
# Jalankan di terminal Cloud9 (EC2), dari root repo:
#   ./scripts/build_push_ecr.sh item-service v1
#   ./scripts/build_push_ecr.sh loan-service v2
set -euo pipefail
export AWS_PAGER=""   # supaya output aws tidak berhenti di layar (END)

SERVICE="${1:?Pemakaian: ./scripts/build_push_ecr.sh <loan-service|item-service> <tag>}"
TAG="${2:?Tag wajib diisi, mis. v2. Jangan pakai latest supaya versi jelas.}"
REGION="us-east-1"

if [ ! -f "services/$SERVICE/Dockerfile" ]; then
  echo "Service '$SERVICE' tidak dikenal. Pilihan: loan-service, item-service" >&2
  exit 1
fi

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"

echo ">> 1. Pastikan repository ECR '$SERVICE' ada (scan on push aktif)"
if ! aws ecr describe-repositories --region "$REGION" --repository-names "$SERVICE" >/dev/null 2>&1; then
  aws ecr create-repository --region "$REGION" --repository-name "$SERVICE" \
    --image-scanning-configuration scanOnPush=true >/dev/null
else
  aws ecr put-image-scanning-configuration --region "$REGION" --repository-name "$SERVICE" \
    --image-scanning-configuration scanOnPush=true >/dev/null
fi

echo ">> 2. Login Docker ke ECR"
aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "$REGISTRY"

echo ">> 3. Build image $SERVICE:$TAG"
docker build -t "$SERVICE:$TAG" "services/$SERVICE"

echo ">> 4. Tag & push"
docker tag "$SERVICE:$TAG" "$REGISTRY/$SERVICE:$TAG"
docker push "$REGISTRY/$SERVICE:$TAG"

echo ">> 5. Bukti: daftar image di ECR"
aws ecr describe-images --region "$REGION" --repository-name "$SERVICE" \
  --query 'imageDetails[].{tag:imageTags[0],pushed:imagePushedAt,sizeBytes:imageSizeInBytes}' --output table

echo
echo "Image siap: $REGISTRY/$SERVICE:$TAG"
