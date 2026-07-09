#!/usr/bin/env bash
# One-screen system dashboard.
set -uo pipefail
line(){ printf '\n\033[1;36m== %s ==\033[0m\n' "$1"; }
line "Uptime / Load";      uptime
line "Memory";             free -h
line "Disk (root)";        df -h / | tail -1
line "Top 5 RAM procs";    ps -eo pid,comm,%mem --sort=-%mem | head -6
line "Disk health (NVMe)"; sudo smartctl -H /dev/nvme0n1 2>/dev/null | grep -i 'overall\|used\|spare' || echo "smartctl n/a"
line "Temperatures";       sensors 2>/dev/null | grep -iE 'Package|Core 0|Tctl|temp1' || echo "sensors n/a"
line "GPU";                nvidia-smi --query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu --format=csv,noheader 2>/dev/null || echo "nvidia-smi n/a"
line "Docker containers";  docker ps --format 'table {{.Names}}\t{{.Status}}' 2>/dev/null || echo "docker n/a"
line "Failed services";    systemctl --failed --no-legend || true
line "Listening ports";    ss -tulpn 2>/dev/null | grep LISTEN | awk '{print $1,$5}'
