#!/usr/bin/env bash
# Pull the latest Doki sync snapshot from a remote SyncServer host over SSH.
# Required environment variables:
#   DOKI_BACKUP_SSH_HOST  e.g. backup@sync.example.com (key restricted to reading latest.db)
# Optional environment variables:
#   DOKI_BACKUP_SSH_KEY   path to SSH private key (default: ~/.ssh/doki_backup)
#   DOKI_BACKUP_DEST      local backup directory (default: /opt/doki-sync/backups)
set -euo pipefail

SSH_HOST="${DOKI_BACKUP_SSH_HOST:?Set DOKI_BACKUP_SSH_HOST (e.g. backup@sync.example.com)}"
SSH_KEY="${DOKI_BACKUP_SSH_KEY:-$HOME/.ssh/doki_backup}"
DEST="${DOKI_BACKUP_DEST:-/opt/doki-sync/backups}"
mkdir -p "$DEST"

TMP=$(mktemp "$DEST/.latest.XXXXXX")
trap 'rm -f "$TMP"' EXIT

ssh -i "$SSH_KEY" \
    -o BatchMode=yes \
    -o StrictHostKeyChecking=yes \
    -o ConnectTimeout=15 \
    "$SSH_HOST" > "$TMP"

python3 - "$TMP" <<'PY'
import sqlite3
import sys

conn = sqlite3.connect(sys.argv[1])
try:
    result = conn.execute("PRAGMA integrity_check").fetchone()[0]
finally:
    conn.close()
if result != "ok":
    raise SystemExit(f"integrity_check failed: {result}")
PY

mv "$TMP" "$DEST/doki-sync-$(date -u +%Y%m%dT%H%M%SZ).db"
ln -sfn "$(ls -t "$DEST"/doki-sync-*.db | head -1)" "$DEST/latest.db"
find "$DEST" -name 'doki-sync-*.db' -mtime +30 -delete
echo "[doki-sync] pulled $(readlink -f "$DEST/latest.db")"
