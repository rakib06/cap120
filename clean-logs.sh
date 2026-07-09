#!/usr/bin/env bash
# Reclaim space from journal, apt cache, docker, old script logs.
set -euo pipefail
LOG="$HOME/logs/clean-$(date +%F).log"; mkdir -p "$HOME/logs"
echo "=== Cleanup $(date) ===" | tee -a "$LOG"
sudo journalctl --vacuum-time=14d 2>&1 | tee -a "$LOG"
sudo apt clean 2>&1 | tee -a "$LOG"
if command -v docker >/dev/null; then
  docker system prune -f 2>&1 | tee -a "$LOG"
  docker builder prune -f 2>&1 | tee -a "$LOG"
fi
find "$HOME/logs" -name '*.log' -mtime +30 -delete
echo "Done." | tee -a "$LOG"
