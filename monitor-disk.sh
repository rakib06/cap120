#!/usr/bin/env bash
# Alert when root partition usage >= THRESHOLD.
set -euo pipefail
THRESHOLD=85
USE=$(df / | awk 'NR==2{gsub("%","",$5); print $5}')
if [ "$USE" -ge "$THRESHOLD" ]; then
  MSG="[$(hostname)] Disk at ${USE}% (>=${THRESHOLD}%)"
  echo "$MSG" | tee -a "$HOME/logs/disk-alerts.log"
  command -v notify-send >/dev/null && notify-send "Disk warning" "$MSG" || true
fi
