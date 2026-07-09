#!/usr/bin/env bash
# Full system + ecosystem update. Safe for cron. Logs to ~/logs/.
set -euo pipefail
LOG="$HOME/logs/update-$(date +%F).log"; mkdir -p "$HOME/logs"
echo "=== System update $(date) ===" | tee -a "$LOG"
sudo apt update            2>&1 | tee -a "$LOG"
sudo apt full-upgrade -y   2>&1 | tee -a "$LOG"
sudo apt autoremove --purge -y 2>&1 | tee -a "$LOG"
sudo apt autoclean         2>&1 | tee -a "$LOG"
command -v snap >/dev/null && sudo snap refresh 2>&1 | tee -a "$LOG" || true
command -v flatpak >/dev/null && flatpak update -y 2>&1 | tee -a "$LOG" || true
if [ -f /var/run/reboot-required ]; then echo "REBOOT REQUIRED" | tee -a "$LOG"; else echo "No reboot needed" | tee -a "$LOG"; fi
