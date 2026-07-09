#!/usr/bin/env bash
# CPU/GPU thermal check.
set -euo pipefail
CPU=$(sensors 2>/dev/null | grep -m1 -iE 'Package id 0|Tctl' | grep -oE '[0-9]+\.[0-9]+' | head -1)
GPU=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -1)
echo "CPU=${CPU:-n/a}C  GPU=${GPU:-n/a}C"
awk -v c="${CPU:-0}" 'BEGIN{ if (c+0 >= 90) print "WARN: CPU hot" }'
[ "${GPU:-0}" -ge 85 ] 2>/dev/null && echo "WARN: GPU hot" || true
