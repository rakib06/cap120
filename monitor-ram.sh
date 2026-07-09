#!/usr/bin/env bash
# Alert when RAM usage >= THRESHOLD.
set -euo pipefail
THRESHOLD=90
USE=$(free | awk '/Mem:/ {printf "%.0f", $3/$2*100}')
echo "RAM used: ${USE}%"
if [ "$USE" -ge "$THRESHOLD" ]; then
  echo "[$(hostname)] RAM at ${USE}%" | tee -a "$HOME/logs/ram-alerts.log"
  command -v notify-send >/dev/null && notify-send "RAM warning" "RAM at ${USE}%" || true
fi
