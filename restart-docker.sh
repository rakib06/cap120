#!/usr/bin/env bash
# Restart the Docker daemon, or a specific compose stack: restart-docker.sh ~/docker/data-stack
set -euo pipefail
if [ "${1:-daemon}" = "daemon" ]; then
  sudo systemctl restart docker; echo "Docker daemon restarted."
else
  cd "$1"; docker compose down && docker compose up -d; echo "Restarted stack in $1"
fi
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
