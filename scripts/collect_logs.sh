#!/usr/bin/env bash
# Simpan log terbaru kedua container sebagai bukti observability.
# Pemakaian: ./scripts/collect_logs.sh [jumlah_baris]   (default 50)
set -euo pipefail
LINES="${1:-50}"
mkdir -p evidence
for svc in loan-service item-service; do
  out="evidence/logs-$svc.txt"
  {
    echo "# docker logs --tail $LINES $svc  ($(date -u +%Y-%m-%dT%H:%M:%SZ))"
    docker inspect -f 'status={{.State.Status}} health={{.State.Health.Status}} restartCount={{.RestartCount}} startedAt={{.State.StartedAt}}' "$svc"
    docker logs --tail "$LINES" "$svc" 2>&1
  } > "$out"
  echo "Tersimpan: $out"
done
echo
echo "Ringkasan error (status >= 500) di loan-service:"
grep '"level": "ERROR"' evidence/logs-loan-service.txt || echo "(tidak ada)"
