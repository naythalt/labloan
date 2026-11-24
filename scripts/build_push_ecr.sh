#!/usr/bin/env bash
# Build image loan-service lalu push ke Amazon ECR.
# Jalankan di terminal Cloud9 (EC2), dari root repo:  ./scripts/build_push_ecr.sh
set -euo pipefail
export AWS_PAGER=""   # supaya output aws tidak berhenti di layar (END)

REGION="us-east-1"
REPO="loan-service"
TAG="${1:-v1}"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com"

echo ">> 1. Pastikan repository ECR '$REPO' ada"
aws ecr describe-repositories --region "$REGION" --repository-names "$REPO" >/dev/null 2>&1 \
  || aws ecr create-repository --region "$REGION" --repository-name "$REPO" >/dev/null

echo ">> 2. Login Docker ke ECR"
aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "$REGISTRY"

echo ">> 3. Build image"
docker build -t "$REPO:$TAG" services/loan-service

echo ">> 4. Tag & push"
docker tag "$REPO:$TAG" "$REGISTRY/$REPO:$TAG"
docker push "$REGISTRY/$REPO:$TAG"

echo ">> 5. Bukti: daftar image di ECR"
aws ecr describe-images --region "$REGION" --repository-name "$REPO" \
  --query 'imageDetails[].{tags:imageTags[0],pushed:imagePushedAt,sizeMB:imageSizeInBytes}' --output table

echo
echo "Image siap: $REGISTRY/$REPO:$TAG"
