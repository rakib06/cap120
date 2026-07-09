#!/usr/bin/env bash
# GPU snapshot + VRAM/thermal guard (tight on 4 GB).
set -euo pipefail
read -r UTIL MUSED MTOTAL TEMP < <(nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader,nounits | tr ',' ' ')
echo "GPU util=${UTIL}%  VRAM=${MUSED}/${MTOTAL}MiB  temp=${TEMP}C"
[ "$MUSED" -ge $((MTOTAL*90/100)) ] && echo "WARN: VRAM >90% - expect CPU offload/slowdown" || true
[ "$TEMP" -ge 80 ] && echo "WARN: GPU temp high (${TEMP}C)" || true
