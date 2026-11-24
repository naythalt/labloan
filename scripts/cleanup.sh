#!/usr/bin/env bash
# Hapus container & repository ECR setelah tugas selesai dinilai.
# Environment Cloud9 dihapus manual dari console Cloud9.
set -euo pipefail
export AWS_PAGER=""   # supaya output aws tidak berhenti di layar (END)
docker rm -f loan-service 2>/dev/null || true
docker volume rm loan-data 2>/dev/null || true
aws ecr delete-repository --region us-east-1 --repository-name loan-service --force >/dev/null
echo "Container, volume, dan repository ECR loan-service sudah dihapus."
