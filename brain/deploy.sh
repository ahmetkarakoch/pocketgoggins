#!/usr/bin/env zsh
set -euo pipefail

REMOTE="${1:-homeserver@YOUR-SERVER-IP}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_ed25519_m1air}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "Syncing brain/ to $REMOTE:~/jealous-ai/..."
scp -i "$SSH_KEY" \
  "$SCRIPT_DIR"/*.py \
  "$SCRIPT_DIR/Dockerfile" \
  "$SCRIPT_DIR/docker-compose.yml" \
  "$SCRIPT_DIR/requirements.txt" \
  "$SCRIPT_DIR/RUNBOOK.md" \
  "$REMOTE:~/jealous-ai/"

echo "Rebuilding jealous-ai-brain on M1 Air..."
ssh -i "$SSH_KEY" "$REMOTE" \
  'export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.orbstack/bin:$PATH"; cd ~/jealous-ai && docker compose up -d --build'

echo "Done! Waiting for Brain startup..."
sleep 2
curl -s http://YOUR-SERVER-IP:8000/health
echo ""
