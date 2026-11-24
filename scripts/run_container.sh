#!/usr/bin/env bash
# Jalankan loan-service dari image di ECR (pull lalu run) di EC2/Cloud9.
# Pemakaian:  ./scripts/run_container.sh [tag]
set -euo pipefail
export AWS_PAGER=""   # supaya output aws tidak berhenti di layar (END)

REGION="us-east-1"
REPO="loan-service"
TAG="${1:-v1}"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
IMAGE="${ACCOUNT_ID}.dkr.ecr.${REGION}.amazonaws.com/${REPO}:${TAG}"

aws ecr get-login-password --region "$REGION" \
  | docker login --username AWS --password-stdin "${IMAGE%%/*}" >/dev/null

docker rm -f loan-service 2>/dev/null || true
docker pull "$IMAGE"
docker run -d --name loan-service --restart unless-stopped \
  -p 8080:8080 -v loan-data:/data "$IMAGE"

sleep 3
docker ps --filter name=loan-service
echo
curl -s http://localhost:8080/health && echo
