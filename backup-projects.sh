#!/usr/bin/env bash
# Restic backup of code + DB dumps. Set RESTIC_REPOSITORY or edit the default.
set -euo pipefail
export RESTIC_REPOSITORY="${RESTIC_REPOSITORY:-/media/$USER/BACKUP/restic}"
export RESTIC_PASSWORD_FILE="$HOME/.restic-pass"
LOG="$HOME/logs/backup-$(date +%F).log"; mkdir -p "$HOME/logs" "$HOME/backups/db"
echo "=== Backup $(date) ===" | tee -a "$LOG"
if docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^postgres$'; then
  docker exec postgres pg_dumpall -U "$USER" > "$HOME/backups/db/all-$(date +%F).sql" || true
fi
restic backup "$HOME/projects" "$HOME/university" "$HOME/scripts" "$HOME/backups/db" \
  --exclude-file="$HOME/.restic-excludes" 2>&1 | tee -a "$LOG"
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune 2>&1 | tee -a "$LOG"
restic check 2>&1 | tee -a "$LOG"
