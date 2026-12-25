#!/usr/bin/env python3
"""Create a consistent SQLite backup for the Doki sync server.

The backup uses SQLite's online backup API so it is safe while the server is
running. Every snapshot is integrity-checked before it replaces ``latest``.
"""

from __future__ import annotations

import os
import pwd
import grp
import shutil
import sqlite3
import time
from pathlib import Path


def backup(db_path: str, dest_dir: str, keep_days: int = 14) -> Path:
    source = Path(db_path)
    dest_root = Path(dest_dir)
    dest_root.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
    dest = dest_root / f"doki-sync-{stamp}.db"

    src = sqlite3.connect(f"file:{source}?mode=ro", uri=True)
    dst = sqlite3.connect(dest)
    try:
        with dst:
            src.backup(dst)
    finally:
        src.close()
        dst.close()

    check = sqlite3.connect(dest)
    try:
        result = check.execute("PRAGMA integrity_check").fetchone()[0]
    finally:
        check.close()
    if result != "ok":
        dest.unlink(missing_ok=True)
        raise SystemExit(f"integrity_check failed: {result}")

    os.chmod(dest, 0o600)
    cutoff = time.time() - keep_days * 86400
    for path in dest_root.glob("doki-sync-*.db"):
        if path.stat().st_mtime < cutoff:
            path.unlink()
    return dest


def export_latest(snapshot: Path, export_path: str, owner: str | None) -> None:
    target = Path(export_path)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_suffix(target.suffix + ".tmp")
    shutil.copyfile(snapshot, temp)
    os.chmod(temp, 0o600)
    if owner:
        user, _, group = owner.partition(":")
        uid = pwd.getpwnam(user).pw_uid
        gid = grp.getgrnam(group).gr_gid if group else pwd.getpwnam(user).pw_gid
        os.chown(temp, uid, gid)
    os.replace(temp, target)


def main() -> int:
    db_path = os.environ.get("DOKI_SYNC_DB", "/var/lib/doki-sync/doki-sync.db")
    dest_dir = os.environ.get("DOKI_SYNC_BACKUP_DIR", "/var/backups/doki-sync")
    keep_days = int(os.environ.get("DOKI_SYNC_BACKUP_KEEP_DAYS", "14"))
    snapshot = backup(db_path, dest_dir, keep_days)
    export_path = os.environ.get("DOKI_SYNC_EXPORT_PATH")
    if export_path:
        export_latest(snapshot, export_path, os.environ.get("DOKI_SYNC_EXPORT_OWNER"))
    print(f"[doki-sync] backup ok: {snapshot} ({snapshot.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
