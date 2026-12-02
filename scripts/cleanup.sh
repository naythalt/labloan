#!/usr/bin/env bash
# Hapus semua resource LabLoan SETELAH tugas selesai dinilai.
# Yang dihapus: 2 container, network, 2 volume (data hilang!), 2 repository ECR.
# Environment Cloud9 dihapus manual dari console Cloud9.
# Resource bawaan lab (MonolithicAppServer, MicroservicesIDE, dll.) TIDAK disentuh.
set -euo pipefail
export AWS_PAGER=""   # supaya output aws tidak berhenti di layar (END)

read -r -p "Yakin hapus semua resource LabLoan (data ikut hilang)? Ketik ya: " jawab
[ "$jawab" = "ya" ] || { echo "Dibatalkan."; exit 0; }

docker rm -f loan-service item-service 2>/dev/null || true
docker network rm labloan-net 2>/dev/null || true
docker volume rm loan-data item-data 2>/dev/null || true
for repo in loan-service item-service; do
  aws ecr delete-repository --region us-east-1 --repository-name "$repo" --force >/dev/null 2>&1 \
    && echo "Repository ECR $repo dihapus." || echo "Repository ECR $repo tidak ada / sudah dihapus."
done
echo "Selesai. Langkah terakhir: hapus environment Cloud9 labloan-dev dari console Cloud9."
