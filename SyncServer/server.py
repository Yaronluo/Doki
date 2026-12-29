#!/usr/bin/env python3
"""Lightweight progress, history & preference sync server for Doki.

Uses only the Python 3 standard library (http.server + sqlite3) so it can run
directly on a home Ubuntu server over LAN / WireGuard without extra packages.
"""

from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import math
import os
import re
import secrets
import signal
import sqlite3
import sys
import threading
import time
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlparse
from uuid import uuid4

USER_KEY_RE = re.compile(r"^[A-Za-z0-9:._-]{1,64}$")
MAX_BODY_BYTES = 4 * 1024 * 1024
MAX_SYNC_ENTRIES = 5000
DEVICE_TOKEN_PREFIX = "doki_"
DEVICE_LABEL_MAX = 64
DEVICE_USER_KEYS_MAX = 16


def _opt_str(value: Any, max_len: int = 512) -> str | None:
    if not isinstance(value, str):
        return None
    trimmed = value.strip()
    if not trimmed:
        return None
    return trimmed[:max_len]


def _opt_int(value: Any) -> int | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    return None


def _opt_float(value: Any) -> float | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        f = float(value)
        if math.isfinite(f):
            return f
    return None


class SyncStore:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        if db_path != ":memory:":
            Path(db_path).expanduser().resolve().parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(db_path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        self._init_schema()

    def _init_schema(self) -> None:
        with self._lock:
            self._conn.execute("PRAGMA journal_mode=WAL")
            self._conn.execute("PRAGMA synchronous=NORMAL")
            self._conn.execute("CREATE TABLE IF NOT EXISTS sync_metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
            self._conn.execute("INSERT OR IGNORE INTO sync_metadata VALUES ('server_id', ?)", (str(uuid4()),))
            self.server_id = self._conn.execute("SELECT value FROM sync_metadata WHERE key = 'server_id'").fetchone()[0]
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS sync_state (
                    user_key TEXT PRIMARY KEY,
                    next_seq INTEGER NOT NULL DEFAULT 0,
                    clear_before_ms INTEGER
                )
                """
            )
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS progress_records (
                    user_key TEXT NOT NULL,
                    episode_id TEXT NOT NULL,
                    subject_id TEXT NOT NULL,
                    position_seconds REAL NOT NULL,
                    duration_seconds REAL NOT NULL,
                    updated_at_ms INTEGER NOT NULL,
                    deleted_at_ms INTEGER,
                    source_id TEXT,
                    subject_title TEXT,
                    episode_title TEXT,
                    episode_number INTEGER,
                    episode_sort REAL,
                    poster_url TEXT,
                    bgm_subject_id INTEGER,
                    bgm_episode_id INTEGER,
                    server_seq INTEGER NOT NULL,
                    PRIMARY KEY (user_key, episode_id)
                )
                """
            )
            with self._conn:
                columns = {row["name"] for row in self._conn.execute("PRAGMA table_info(progress_records)")}
                if "playback_session_id" not in columns:
                    self._conn.execute("ALTER TABLE progress_records ADD COLUMN playback_session_id TEXT")
            self._conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_progress_user_seq
                ON progress_records (user_key, server_seq)
                """
            )
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS preference_sync_state (
                    user_key TEXT PRIMARY KEY,
                    next_seq INTEGER NOT NULL DEFAULT 0
                )
                """
            )
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS preference_records (
                    user_key TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    record_key TEXT NOT NULL,
                    payload_json TEXT NOT NULL,
                    updated_at_ms INTEGER NOT NULL,
                    deleted_at_ms INTEGER,
                    server_seq INTEGER NOT NULL,
                    PRIMARY KEY (user_key, kind, record_key)
                )
                """
            )
            self._conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_preference_user_seq
                ON preference_records (user_key, server_seq)
                """
            )
            self._conn.execute(
                """
                CREATE TABLE IF NOT EXISTS device_tokens (
                    token_hash TEXT PRIMARY KEY,
                    label TEXT NOT NULL,
                    user_keys TEXT NOT NULL,
                    created_at_ms INTEGER NOT NULL,
                    last_seen_at_ms INTEGER,
                    revoked_at_ms INTEGER
                )
                """
            )
            self._conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_device_tokens_label
                ON device_tokens (label)
                """
            )
            self._conn.commit()

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    def stats(self) -> dict[str, int]:
        with self._lock:
            users = self._conn.execute("SELECT COUNT(*) FROM sync_state").fetchone()[0]
            pref_users = self._conn.execute(
                "SELECT COUNT(*) FROM preference_sync_state"
            ).fetchone()[0]
            records = self._conn.execute(
                "SELECT COUNT(*) FROM progress_records WHERE deleted_at_ms IS NULL"
            ).fetchone()[0]
            preferences = self._conn.execute(
                "SELECT COUNT(*) FROM preference_records WHERE deleted_at_ms IS NULL"
            ).fetchone()[0]
            devices = self._conn.execute(
                "SELECT COUNT(*) FROM device_tokens WHERE revoked_at_ms IS NULL"
            ).fetchone()[0]
            return {
                "users": int(max(users, pref_users)),
                "records": int(records),
                "preferences": int(preferences),
                "devices": int(devices),
            }

    @staticmethod
    def hash_device_token(token: str) -> str:
        return hashlib.sha256(token.encode("utf-8")).hexdigest()

    def add_device(self, label: str, user_keys: list[str]) -> str:
        normalized_label = label.strip()
        if not normalized_label or len(normalized_label) > DEVICE_LABEL_MAX:
            raise ValueError(f"label must be 1-{DEVICE_LABEL_MAX} characters")
        keys = sorted({key.strip() for key in user_keys if key.strip()})
        if not keys or len(keys) > DEVICE_USER_KEYS_MAX:
            raise ValueError(f"provide 1-{DEVICE_USER_KEYS_MAX} user keys")
        for key in keys:
            if key != "*" and not USER_KEY_RE.fullmatch(key):
                raise ValueError(f"invalid user key: {key}")
        token = DEVICE_TOKEN_PREFIX + secrets.token_urlsafe(32)
        now_ms = int(time.time() * 1000)
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO device_tokens (
                    token_hash, label, user_keys, created_at_ms, last_seen_at_ms, revoked_at_ms
                ) VALUES (?, ?, ?, ?, NULL, NULL)
                """,
                (self.hash_device_token(token), normalized_label, json.dumps(keys, ensure_ascii=False), now_ms),
            )
            self._conn.commit()
        return token

    def list_devices(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT label, user_keys, created_at_ms, last_seen_at_ms, revoked_at_ms
                FROM device_tokens
                ORDER BY created_at_ms ASC, label ASC
                """
            ).fetchall()
        devices: list[dict[str, Any]] = []
        for row in rows:
            try:
                keys = json.loads(row["user_keys"])
            except Exception:
                keys = []
            devices.append(
                {
                    "label": row["label"],
                    "userKeys": keys if isinstance(keys, list) else [],
                    "createdAtMs": int(row["created_at_ms"]),
                    "lastSeenAtMs": int(row["last_seen_at_ms"]) if row["last_seen_at_ms"] is not None else None,
                    "revokedAtMs": int(row["revoked_at_ms"]) if row["revoked_at_ms"] is not None else None,
                }
            )
        return devices

    def revoke_device(self, selector: str) -> int:
        normalized = selector.strip()
        if not normalized:
            raise ValueError("label or token prefix is required")
        now_ms = int(time.time() * 1000)
        with self._lock:
            by_label = self._conn.execute(
                """
                UPDATE device_tokens SET revoked_at_ms = ?
                WHERE label = ? AND revoked_at_ms IS NULL
                """,
                (now_ms, normalized),
            ).rowcount
            if by_label:
                self._conn.commit()
                return int(by_label)
            by_hash = self._conn.execute(
                """
                UPDATE device_tokens SET revoked_at_ms = ?
                WHERE token_hash LIKE ? AND revoked_at_ms IS NULL
                """,
                (
                    now_ms,
                    (self.hash_device_token(normalized) if normalized.startswith(DEVICE_TOKEN_PREFIX) else normalized)
                    + "%",
                ),
            ).rowcount
            self._conn.commit()
            return int(by_hash)

    def authenticate_device(self, token: str) -> dict[str, Any] | None:
        if not token:
            return None
        digest = self.hash_device_token(token)
        now_ms = int(time.time() * 1000)
        with self._lock:
            row = self._conn.execute(
                """
                SELECT label, user_keys, last_seen_at_ms, revoked_at_ms
                FROM device_tokens WHERE token_hash = ?
                """,
                (digest,),
            ).fetchone()
            if row is None or row["revoked_at_ms"] is not None:
                return None
            last_seen = row["last_seen_at_ms"]
            if last_seen is None or now_ms - int(last_seen) >= 60_000:
                self._conn.execute(
                    "UPDATE device_tokens SET last_seen_at_ms = ? WHERE token_hash = ?",
                    (now_ms, digest),
                )
                self._conn.commit()
        try:
            keys = json.loads(row["user_keys"])
        except Exception:
            keys = []
        return {
            "label": row["label"],
            "userKeys": [key for key in keys if isinstance(key, str)],
        }

    def pull(self, user_key: str, since_seq: int) -> dict[str, Any]:
        with self._lock:
            return self._read_changes(user_key, since_seq)

    def push_and_pull(
        self,
        user_key: str,
        since_seq: int,
        entries: list[dict[str, Any]],
        deletions: list[dict[str, Any]],
        clear_before_ms: int | None,
    ) -> dict[str, Any]:
        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE")
            try:
                self._ensure_user(user_key)
                accepted = 0
                conflicts: set[str] = set()
                rejected: set[str] = set()
                state_row = self._conn.execute(
                    "SELECT next_seq, clear_before_ms FROM sync_state WHERE user_key = ?",
                    (user_key,),
                ).fetchone()
                next_seq = int(state_row["next_seq"])
                stored_clear_before = (
                    int(state_row["clear_before_ms"])
                    if state_row["clear_before_ms"] is not None
                    else None
                )

                if clear_before_ms is not None and (
                    stored_clear_before is None or clear_before_ms > stored_clear_before
                ):
                    stored_clear_before = clear_before_ms
                    self._conn.execute(
                        "UPDATE sync_state SET clear_before_ms = ? WHERE user_key = ?",
                        (stored_clear_before, user_key),
                    )
                    rows_to_clear = self._conn.execute(
                        """
                        SELECT episode_id, updated_at_ms, deleted_at_ms
                        FROM progress_records
                        WHERE user_key = ? AND deleted_at_ms IS NULL AND updated_at_ms <= ?
                        """,
                        (user_key, stored_clear_before),
                    ).fetchall()
                    for row in rows_to_clear:
                        next_seq += 1
                        self._conn.execute(
                            """
                            UPDATE progress_records
                            SET deleted_at_ms = ?, server_seq = ?, playback_session_id = NULL
                            WHERE user_key = ? AND episode_id = ?
                            """,
                            (stored_clear_before, next_seq, user_key, row["episode_id"]),
                        )
                        accepted += 1

                for raw in entries:
                    parsed = self._parse_entry(raw)
                    if parsed is None:
                        if isinstance(raw, dict) and (key := _opt_str(raw.get("episodeID"), 128)):
                            rejected.add(key)
                        continue
                    versioned = parsed["playback_session_id"] is not None and parsed["base_revision"] is not None
                    if (
                        stored_clear_before is not None
                        and parsed["updated_at_ms"] <= stored_clear_before
                    ):
                        continue

                    existing = self._conn.execute(
                        """
                        SELECT * FROM progress_records
                        WHERE user_key = ? AND episode_id = ?
                        """,
                        (user_key, parsed["episode_id"]),
                    ).fetchone()

                    if existing is None:
                        next_seq += 1
                        self._conn.execute(
                            """
                            INSERT INTO progress_records (
                                user_key, episode_id, subject_id,
                                position_seconds, duration_seconds,
                                updated_at_ms, deleted_at_ms,
                                source_id, subject_title, episode_title,
                                episode_number, episode_sort, poster_url,
                                bgm_subject_id, bgm_episode_id, server_seq, playback_session_id
                            ) VALUES (?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                            """,
                            (
                                user_key,
                                parsed["episode_id"],
                                parsed["subject_id"],
                                parsed["position_seconds"],
                                parsed["duration_seconds"],
                                parsed["updated_at_ms"],
                                parsed["source_id"],
                                parsed["subject_title"],
                                parsed["episode_title"],
                                parsed["episode_number"],
                                parsed["episode_sort"],
                                parsed["poster_url"],
                                parsed["bgm_subject_id"],
                                parsed["bgm_episode_id"],
                                next_seq,
                                parsed["playback_session_id"],
                            ),
                        )
                        accepted += 1
                        continue

                    existing_deleted = existing["deleted_at_ms"]
                    existing_updated = int(existing["updated_at_ms"])
                    if versioned:
                        same_session = parsed["playback_session_id"] == existing["playback_session_id"]
                        if not same_session and parsed["base_revision"] != int(existing["server_seq"]):
                            conflicts.add(parsed["episode_id"])
                            continue
                        if same_session and parsed["updated_at_ms"] <= existing_updated:
                            continue
                    else:
                        if existing_deleted is not None and parsed["updated_at_ms"] <= int(existing_deleted):
                            continue
                        if parsed["updated_at_ms"] < existing_updated:
                            continue
                        if parsed["updated_at_ms"] == existing_updated and not self._has_new_metadata(existing, parsed):
                            continue

                    next_seq += 1
                    self._conn.execute(
                        """
                        UPDATE progress_records
                        SET subject_id = ?,
                            position_seconds = ?,
                            duration_seconds = ?,
                            updated_at_ms = ?,
                            deleted_at_ms = NULL,
                            source_id = COALESCE(?, source_id),
                            subject_title = COALESCE(?, subject_title),
                            episode_title = COALESCE(?, episode_title),
                            episode_number = COALESCE(?, episode_number),
                            episode_sort = COALESCE(?, episode_sort),
                            poster_url = COALESCE(?, poster_url),
                            bgm_subject_id = COALESCE(?, bgm_subject_id),
                            bgm_episode_id = COALESCE(?, bgm_episode_id),
                            server_seq = ?, playback_session_id = ?
                        WHERE user_key = ? AND episode_id = ?
                        """,
                        (
                            parsed["subject_id"],
                            parsed["position_seconds"],
                            parsed["duration_seconds"],
                            parsed["updated_at_ms"],
                            parsed["source_id"],
                            parsed["subject_title"],
                            parsed["episode_title"],
                            parsed["episode_number"],
                            parsed["episode_sort"],
                            parsed["poster_url"],
                            parsed["bgm_subject_id"],
                            parsed["bgm_episode_id"],
                            next_seq,
                            parsed["playback_session_id"],
                            user_key,
                            parsed["episode_id"],
                        ),
                    )
                    accepted += 1

                for raw in deletions:
                    parsed_del = self._parse_deletion(raw)
                    if parsed_del is None:
                        if isinstance(raw, dict) and (key := _opt_str(raw.get("episodeID"), 128)):
                            rejected.add(key)
                        continue
                    episode_id = parsed_del["episode_id"]
                    deleted_at_ms = parsed_del["deleted_at_ms"]

                    existing = self._conn.execute(
                        """
                        SELECT updated_at_ms, deleted_at_ms
                        FROM progress_records
                        WHERE user_key = ? AND episode_id = ?
                        """,
                        (user_key, episode_id),
                    ).fetchone()

                    if existing is None:
                        next_seq += 1
                        self._conn.execute(
                            """
                            INSERT INTO progress_records (
                                user_key, episode_id, subject_id,
                                position_seconds, duration_seconds,
                                updated_at_ms, deleted_at_ms, server_seq
                            ) VALUES (?, ?, '', 0, 0, ?, ?, ?)
                            """,
                            (user_key, episode_id, deleted_at_ms, deleted_at_ms, next_seq),
                        )
                        accepted += 1
                        continue

                    existing_updated = int(existing["updated_at_ms"])
                    existing_deleted = existing["deleted_at_ms"]
                    if deleted_at_ms < existing_updated:
                        continue
                    if existing_deleted is not None and deleted_at_ms <= int(existing_deleted):
                        continue

                    next_seq += 1
                    self._conn.execute(
                        """
                        UPDATE progress_records
                        SET updated_at_ms = ?, deleted_at_ms = ?, server_seq = ?, playback_session_id = NULL
                        WHERE user_key = ? AND episode_id = ?
                        """,
                        (
                            max(existing_updated, deleted_at_ms),
                            deleted_at_ms,
                            next_seq,
                            user_key,
                            episode_id,
                        ),
                    )
                    accepted += 1

                self._conn.execute(
                    "UPDATE sync_state SET next_seq = ? WHERE user_key = ?",
                    (next_seq, user_key),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

            payload = self._read_changes(user_key, since_seq, conflicts)
            payload["accepted"] = accepted
            payload["conflicts"] = sorted(conflicts)
            payload["rejectedEpisodeIDs"] = sorted(rejected)
            return payload

    def _ensure_user(self, user_key: str) -> None:
        self._conn.execute(
            "INSERT OR IGNORE INTO sync_state (user_key, next_seq, clear_before_ms) VALUES (?, 0, NULL)",
            (user_key,),
        )

    def _read_changes(
        self, user_key: str, since_seq: int, conflicts: set[str] | None = None
    ) -> dict[str, Any]:
        state = self._conn.execute(
            "SELECT next_seq, clear_before_ms FROM sync_state WHERE user_key = ?",
            (user_key,),
        ).fetchone()
        server_seq = int(state["next_seq"]) if state is not None else 0
        clear_before_ms = (
            int(state["clear_before_ms"])
            if state is not None and state["clear_before_ms"] is not None
            else None
        )

        rows = self._conn.execute(
            """
            SELECT * FROM progress_records
            WHERE user_key = ? AND server_seq > ?
            ORDER BY server_seq ASC
            """,
            (user_key, since_seq),
        ).fetchall()

        present = {row["episode_id"] for row in rows}
        for episode_id in (conflicts or set()) - present:
            row = self._conn.execute(
                "SELECT * FROM progress_records WHERE user_key = ? AND episode_id = ?",
                (user_key, episode_id),
            ).fetchone()
            if row is not None:
                rows.append(row)

        entries: list[dict[str, Any]] = []
        deletions: list[dict[str, Any]] = []
        for row in rows:
            if row["deleted_at_ms"] is not None:
                deletions.append(
                    {
                        "episodeID": row["episode_id"],
                        "deletedAtMs": int(row["deleted_at_ms"]),
                        "serverRevision": int(row["server_seq"]),
                    }
                )
            else:
                entries.append(
                    {
                        "subjectID": row["subject_id"],
                        "episodeID": row["episode_id"],
                        "positionSeconds": float(row["position_seconds"]),
                        "durationSeconds": float(row["duration_seconds"]),
                        "updatedAtMs": int(row["updated_at_ms"]),
                        "sourceID": row["source_id"],
                        "subjectTitle": row["subject_title"],
                        "episodeTitle": row["episode_title"],
                        "episodeNumber": row["episode_number"],
                        "episodeSort": row["episode_sort"],
                        "posterURL": row["poster_url"],
                        "bgmSubjectID": row["bgm_subject_id"],
                        "bgmEpisodeID": row["bgm_episode_id"],
                        "serverRevision": int(row["server_seq"]),
                    }
                )

        return {
            "userKey": user_key,
            "serverID": self.server_id,
            "serverSeq": server_seq,
            "clearBeforeMs": clear_before_ms,
            "entries": entries,
            "deletions": deletions,
        }

    @staticmethod
    def _parse_entry(raw: Any) -> dict[str, Any] | None:
        if not isinstance(raw, dict):
            return None
        episode_id = _opt_str(raw.get("episodeID"), 128)
        subject_id = _opt_str(raw.get("subjectID"), 128)
        position = _opt_float(raw.get("positionSeconds"))
        duration = _opt_float(raw.get("durationSeconds"))
        updated_at_ms = _opt_int(raw.get("updatedAtMs"))
        if (
            episode_id is None
            or subject_id is None
            or position is None
            or duration is None
            or updated_at_ms is None
            or duration <= 0
            or updated_at_ms < 0
        ):
            return None
        clamped_position = min(max(position, 0.0), duration)
        return {
            "episode_id": episode_id,
            "subject_id": subject_id,
            "position_seconds": clamped_position,
            "duration_seconds": duration,
            "updated_at_ms": updated_at_ms,
            "source_id": _opt_str(raw.get("sourceID"), 128),
            "subject_title": _opt_str(raw.get("subjectTitle"), 256),
            "episode_title": _opt_str(raw.get("episodeTitle"), 256),
            "episode_number": _opt_int(raw.get("episodeNumber")),
            "episode_sort": _opt_float(raw.get("episodeSort")),
            "poster_url": _opt_str(raw.get("posterURL"), 1024),
            "bgm_subject_id": _opt_int(raw.get("bgmSubjectID")),
            "bgm_episode_id": _opt_int(raw.get("bgmEpisodeID")),
            "playback_session_id": _opt_str(raw.get("playbackSessionID"), 64),
            "base_revision": _opt_int(raw.get("baseRevision")),
        }

    @staticmethod
    def _parse_deletion(raw: Any) -> dict[str, Any] | None:
        if not isinstance(raw, dict):
            return None
        episode_id = _opt_str(raw.get("episodeID"), 128)
        deleted_at_ms = _opt_int(raw.get("deletedAtMs"))
        if episode_id is None or deleted_at_ms is None or deleted_at_ms < 0:
            return None
        return {"episode_id": episode_id, "deleted_at_ms": deleted_at_ms}

    @staticmethod
    def _has_new_metadata(existing: sqlite3.Row, parsed: dict[str, Any]) -> bool:
        fields = (
            "source_id",
            "subject_title",
            "episode_title",
            "episode_number",
            "episode_sort",
            "poster_url",
            "bgm_subject_id",
            "bgm_episode_id",
        )
        return any(existing[field] is None and parsed[field] is not None for field in fields)


    PREFERENCE_KINDS = frozenset(
        {
            "manual_memory",
            "danmaku_mapping",
            "danmaku_offset",
            "blocklist",
            "blocklist_item",
            "custom_source_rule",
            "source_subscription",
            "source_policy",
            "playback_behavior",
            "danmaku_logic",
            "subject_track",
            "hidden_continue",
            "search_history",
            "collection_state",
            "watched_episode",
            "ai_settings",
            "ai_persona",
            "ai_memory",
            "ai_translation",
            "ai_message",
            "ai_timeline_meta",
            "ai_api_key",
        }
    )

    @classmethod
    def _parse_exclude_kinds(cls, raw: Any) -> set[str]:
        if raw is None:
            return set()
        items: list[str] = []
        if isinstance(raw, str):
            items = [part.strip() for part in raw.split(",") if part.strip()]
        elif isinstance(raw, list):
            items = [item.strip() for item in raw if isinstance(item, str) and item.strip()]
        return {k for k in items if k in cls.PREFERENCE_KINDS}

    @staticmethod
    def _parse_max_entries(raw: Any) -> int | None:
        val = _opt_int(raw)
        if val is None or val <= 0:
            return None
        return min(val, 2000)

    def pull_v2(
        self,
        user_key: str,
        progress_since_seq: int | None = None,
        preferences_since_seq: int | None = None,
        exclude_kinds: set[str] | None = None,
        max_entries: int | None = None,
    ) -> dict[str, Any]:
        with self._lock:
            result: dict[str, Any] = {
                "userKey": user_key,
                "serverID": self.server_id,
                "version": 4,
            }
            if progress_since_seq is not None:
                result["progress"] = self._read_changes(user_key, progress_since_seq)
            if preferences_since_seq is not None:
                result["preferences"] = self._read_preference_changes(
                    user_key,
                    preferences_since_seq,
                    exclude_kinds=exclude_kinds,
                    max_entries=max_entries,
                )
            return result

    def sync_v2(
        self,
        user_key: str,
        progress_req: dict[str, Any] | None = None,
        preferences_req: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        with self._lock:
            result: dict[str, Any] = {
                "userKey": user_key,
                "serverID": self.server_id,
                "version": 4,
            }
            if progress_req is not None:
                result["progress"] = self.push_and_pull(
                    user_key=user_key,
                    since_seq=progress_req["since_seq"],
                    entries=progress_req["entries"],
                    deletions=progress_req["deletions"],
                    clear_before_ms=progress_req["clear_before_ms"],
                )
            if preferences_req is not None:
                result["preferences"] = self.push_and_pull_preferences(
                    user_key=user_key,
                    since_seq=preferences_req["since_seq"],
                    entries=preferences_req["entries"],
                    deletions=preferences_req["deletions"],
                    exclude_kinds=preferences_req.get("exclude_kinds"),
                    max_entries=preferences_req.get("max_entries"),
                )
            return result

    def pull_preferences(
        self,
        user_key: str,
        since_seq: int,
        exclude_kinds: set[str] | None = None,
        max_entries: int | None = None,
    ) -> dict[str, Any]:
        with self._lock:
            return self._read_preference_changes(
                user_key,
                since_seq,
                exclude_kinds=exclude_kinds,
                max_entries=max_entries,
            )

    def _current_ai_timeline_clear_ms(self, user_key: str) -> int | None:
        row = self._conn.execute(
            """
            SELECT payload_json FROM preference_records
            WHERE user_key = ? AND kind = 'ai_timeline_meta' AND record_key = 'global' AND deleted_at_ms IS NULL
            """,
            (user_key,),
        ).fetchone()
        if row is None:
            return None
        try:
            payload = json.loads(row["payload_json"])
        except Exception:
            return None
        if isinstance(payload, dict):
            val = _opt_int(payload.get("clearedBeforeMs"))
            if val is not None and val > 0:
                return val
        return None

    def push_and_pull_preferences(
        self,
        user_key: str,
        since_seq: int,
        entries: list[dict[str, Any]],
        deletions: list[dict[str, Any]],
        exclude_kinds: set[str] | None = None,
        max_entries: int | None = None,
    ) -> dict[str, Any]:
        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE")
            try:
                self._ensure_preference_user(user_key)
                accepted = 0
                rejected: set[str] = set()
                touched: set[tuple[str, str]] = set()
                state_row = self._conn.execute(
                    "SELECT next_seq FROM preference_sync_state WHERE user_key = ?",
                    (user_key,),
                ).fetchone()
                next_seq = int(state_row["next_seq"])
                timeline_clear_ms = self._current_ai_timeline_clear_ms(user_key)
                accepted_timeline_clear_ms: int | None = None

                for raw in entries:
                    parsed = self._parse_preference_entry(raw)
                    if parsed is None:
                        if isinstance(raw, dict) and isinstance(raw.get("kind"), str) and isinstance(raw.get("recordKey"), str):
                            rejected.add(raw["kind"] + "|" + raw["recordKey"])
                        continue
                    # Do not let stale AI chat messages resurrect past an active timeline clear watermark.
                    if (
                        parsed["kind"] == "ai_message"
                        and timeline_clear_ms is not None
                        and parsed["updated_at_ms"] <= timeline_clear_ms
                    ):
                        continue
                    touched.add((parsed["kind"], parsed["record_key"]))
                    existing = self._conn.execute(
                        """
                        SELECT updated_at_ms, deleted_at_ms
                        FROM preference_records
                        WHERE user_key = ? AND kind = ? AND record_key = ?
                        """,
                        (user_key, parsed["kind"], parsed["record_key"]),
                    ).fetchone()

                    did_accept_entry = False
                    if existing is None:
                        next_seq += 1
                        self._conn.execute(
                            """
                            INSERT INTO preference_records (
                                user_key, kind, record_key, payload_json,
                                updated_at_ms, deleted_at_ms, server_seq
                            ) VALUES (?, ?, ?, ?, ?, NULL, ?)
                            """,
                            (
                                user_key,
                                parsed["kind"],
                                parsed["record_key"],
                                parsed["payload_json"],
                                parsed["updated_at_ms"],
                                next_seq,
                            ),
                        )
                        accepted += 1
                        did_accept_entry = True
                    else:
                        existing_deleted = existing["deleted_at_ms"]
                        existing_updated = int(existing["updated_at_ms"])
                        if existing_deleted is not None:
                            if parsed["updated_at_ms"] <= int(existing_deleted):
                                continue
                        elif parsed["updated_at_ms"] <= existing_updated:
                            continue

                        next_seq += 1
                        self._conn.execute(
                            """
                            UPDATE preference_records
                            SET payload_json = ?, updated_at_ms = ?, deleted_at_ms = NULL, server_seq = ?
                            WHERE user_key = ? AND kind = ? AND record_key = ?
                            """,
                            (
                                parsed["payload_json"],
                                parsed["updated_at_ms"],
                                next_seq,
                                user_key,
                                parsed["kind"],
                                parsed["record_key"],
                            ),
                        )
                        accepted += 1
                        did_accept_entry = True

                    if did_accept_entry and parsed["kind"] == "ai_timeline_meta":
                        try:
                            meta_obj = json.loads(parsed["payload_json"])
                        except Exception:
                            meta_obj = None
                        if isinstance(meta_obj, dict):
                            cleared_ms = _opt_int(meta_obj.get("clearedBeforeMs"))
                            if cleared_ms is not None and cleared_ms > 0:
                                if timeline_clear_ms is None or cleared_ms > timeline_clear_ms:
                                    timeline_clear_ms = cleared_ms
                                if accepted_timeline_clear_ms is None or cleared_ms > accepted_timeline_clear_ms:
                                    accepted_timeline_clear_ms = cleared_ms

                # Server-side privacy scrub: once a timeline clear watermark is accepted, wipe
                # payload_json for all older ai_message rows so cleared chat history never stays
                # on disk or floods newly joined devices over the wire.
                if accepted_timeline_clear_ms is not None:
                    rows_to_scrub = self._conn.execute(
                        """
                        SELECT record_key FROM preference_records
                        WHERE user_key = ? AND kind = 'ai_message' AND deleted_at_ms IS NULL AND updated_at_ms <= ?
                        """,
                        (user_key, accepted_timeline_clear_ms),
                    ).fetchall()
                    for scrub_row in rows_to_scrub:
                        next_seq += 1
                        self._conn.execute(
                            """
                            UPDATE preference_records
                            SET payload_json = '{}', deleted_at_ms = ?, server_seq = ?
                            WHERE user_key = ? AND kind = 'ai_message' AND record_key = ?
                            """,
                            (accepted_timeline_clear_ms, next_seq, user_key, scrub_row["record_key"]),
                        )

                for raw in deletions:
                    parsed_del = self._parse_preference_deletion(raw)
                    if parsed_del is None:
                        if isinstance(raw, dict) and isinstance(raw.get("kind"), str) and isinstance(raw.get("recordKey"), str):
                            rejected.add(raw["kind"] + "|" + raw["recordKey"])
                        continue
                    kind = parsed_del["kind"]
                    record_key = parsed_del["record_key"]
                    deleted_at_ms = parsed_del["deleted_at_ms"]
                    touched.add((kind, record_key))

                    existing = self._conn.execute(
                        """
                        SELECT updated_at_ms, deleted_at_ms
                        FROM preference_records
                        WHERE user_key = ? AND kind = ? AND record_key = ?
                        """,
                        (user_key, kind, record_key),
                    ).fetchone()

                    if existing is None:
                        next_seq += 1
                        self._conn.execute(
                            """
                            INSERT INTO preference_records (
                                user_key, kind, record_key, payload_json,
                                updated_at_ms, deleted_at_ms, server_seq
                            ) VALUES (?, ?, ?, '{}', ?, ?, ?)
                            """,
                            (user_key, kind, record_key, deleted_at_ms, deleted_at_ms, next_seq),
                        )
                        accepted += 1
                        continue

                    existing_updated = int(existing["updated_at_ms"])
                    existing_deleted = existing["deleted_at_ms"]
                    if deleted_at_ms < existing_updated:
                        continue
                    if existing_deleted is not None and deleted_at_ms <= int(existing_deleted):
                        continue

                    next_seq += 1
                    self._conn.execute(
                        """
                        UPDATE preference_records
                        SET payload_json = '{}', updated_at_ms = ?, deleted_at_ms = ?, server_seq = ?
                        WHERE user_key = ? AND kind = ? AND record_key = ?
                        """,
                        (
                            max(existing_updated, deleted_at_ms),
                            deleted_at_ms,
                            next_seq,
                            user_key,
                            kind,
                            record_key,
                        ),
                    )
                    accepted += 1

                self._conn.execute(
                    "UPDATE preference_sync_state SET next_seq = ? WHERE user_key = ?",
                    (next_seq, user_key),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

            payload = self._read_preference_changes(
                user_key,
                since_seq,
                touched,
                exclude_kinds=exclude_kinds,
                max_entries=max_entries,
            )
            payload["accepted"] = accepted
            payload["rejectedKeys"] = sorted(rejected)
            return payload

    def _ensure_preference_user(self, user_key: str) -> None:
        self._conn.execute(
            "INSERT OR IGNORE INTO preference_sync_state (user_key, next_seq) VALUES (?, 0)",
            (user_key,),
        )

    def _read_preference_changes(
        self,
        user_key: str,
        since_seq: int,
        touched: set[tuple[str, str]] | None = None,
        exclude_kinds: set[str] | None = None,
        max_entries: int | None = None,
    ) -> dict[str, Any]:
        state = self._conn.execute(
            "SELECT next_seq FROM preference_sync_state WHERE user_key = ?",
            (user_key,),
        ).fetchone()
        server_seq = int(state["next_seq"]) if state is not None else 0
        excluded = exclude_kinds or set()

        rows = self._conn.execute(
            """
            SELECT * FROM preference_records
            WHERE user_key = ? AND server_seq > ?
            ORDER BY server_seq ASC
            """,
            (user_key, since_seq),
        ).fetchall()

        present = {(row["kind"], row["record_key"]) for row in rows}
        for kind, record_key in sorted((touched or set()) - present):
            if kind in excluded:
                continue
            row = self._conn.execute(
                "SELECT * FROM preference_records WHERE user_key = ? AND kind = ? AND record_key = ?",
                (user_key, kind, record_key),
            ).fetchone()
            if row is not None:
                rows.append(row)

        if excluded:
            rows = [row for row in rows if row["kind"] not in excluded]

        has_more = False
        if max_entries is not None and max_entries > 0 and len(rows) > max_entries:
            rows = rows[:max_entries]
            server_seq = int(rows[-1]["server_seq"])
            has_more = True

        entries: list[dict[str, Any]] = []
        deletions: list[dict[str, Any]] = []
        for row in rows:
            if row["deleted_at_ms"] is not None:
                deletions.append(
                    {
                        "kind": row["kind"],
                        "recordKey": row["record_key"],
                        "deletedAtMs": int(row["deleted_at_ms"]),
                    }
                )
            else:
                try:
                    payload = json.loads(row["payload_json"])
                except Exception:
                    payload = {}
                entries.append(
                    {
                        "kind": row["kind"],
                        "recordKey": row["record_key"],
                        "payload": payload,
                        "updatedAtMs": int(row["updated_at_ms"]),
                    }
                )

        result: dict[str, Any] = {
            "userKey": user_key,
            "serverID": self.server_id,
            "serverSeq": server_seq,
            "entries": entries,
            "deletions": deletions,
        }
        if has_more:
            result["hasMore"] = True
        if "ai_api_key" in excluded:
            key_rows = self._conn.execute(
                """
                SELECT record_key FROM preference_records
                WHERE user_key = ? AND kind = 'ai_api_key' AND deleted_at_ms IS NULL
                ORDER BY record_key ASC
                """,
                (user_key,),
            ).fetchall()
            result["remoteAPIKeyAccounts"] = [str(r["record_key"]) for r in key_rows]
        return result

    def _parse_preference_entry(self, raw: Any) -> dict[str, Any] | None:
        if not isinstance(raw, dict):
            return None
        kind = _opt_str(raw.get("kind"), 64)
        record_key = _opt_str(raw.get("recordKey"), 256)
        updated_at_ms = _opt_int(raw.get("updatedAtMs"))
        payload = raw.get("payload")
        if (
            kind is None
            or kind not in self.PREFERENCE_KINDS
            or record_key is None
            or updated_at_ms is None
            or updated_at_ms < 0
            or not isinstance(payload, (dict, list))
        ):
            return None
        try:
            payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
        except Exception:
            return None
        if len(payload_json.encode("utf-8")) > 512 * 1024:
            return None
        return {
            "kind": kind,
            "record_key": record_key,
            "payload_json": payload_json,
            "updated_at_ms": updated_at_ms,
        }

    def _parse_preference_deletion(self, raw: Any) -> dict[str, Any] | None:
        if not isinstance(raw, dict):
            return None
        kind = _opt_str(raw.get("kind"), 64)
        record_key = _opt_str(raw.get("recordKey"), 256)
        deleted_at_ms = _opt_int(raw.get("deletedAtMs"))
        if (
            kind is None
            or kind not in self.PREFERENCE_KINDS
            or record_key is None
            or deleted_at_ms is None
            or deleted_at_ms < 0
        ):
            return None
        return {"kind": kind, "record_key": record_key, "deleted_at_ms": deleted_at_ms}



class SyncHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, server_address: tuple[str, int], store: SyncStore, token: str) -> None:
        self.store = store
        self.token = token
        super().__init__(server_address, SyncRequestHandler)


class SyncRequestHandler(BaseHTTPRequestHandler):
    server_version = "DokiSync/4.0"
    protocol_version = "HTTP/1.1"

    def log_message(self, format: str, *args: Any) -> None:
        # Avoid logging authorization headers or user payloads.
        sys.stderr.write(f"[doki-sync] {self.address_string()} - {format % args}\n")

    def _authenticate(self) -> tuple[str, set[str] | None] | None:
        expected = self.server.token  # type: ignore[attr-defined]
        header = self.headers.get("Authorization", "")
        provided = header[7:].strip() if header.startswith("Bearer ") else ""
        if not expected and not provided:
            return ("open", None)
        if expected and provided and hmac.compare_digest(provided, expected):
            return ("legacy", None)
        device = self.server.store.authenticate_device(provided)  # type: ignore[attr-defined]
        if device is None:
            return None
        return (str(device["label"]), set(device["userKeys"]))

    @staticmethod
    def _user_allowed(auth: tuple[str, set[str] | None], user_key: str) -> bool:
        _, allowed = auth
        return allowed is None or "*" in allowed or user_key in allowed

    def _require_auth(self) -> tuple[str, set[str] | None] | None:
        auth = self._authenticate()
        if auth is None:
            self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "unauthorized"})
        return auth

    def _send_json(self, status: int, payload: Any) -> None:
        body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        parsed = urlparse(self.path)
        if parsed.path == "/healthz":
            self._send_json(
                HTTPStatus.OK,
                {"ok": True, "service": "doki-progress-sync", "version": 4},
            )
            return

        auth = self._require_auth()
        if auth is None:
            return

        if parsed.path == "/health":
            stats = self.server.store.stats()  # type: ignore[attr-defined]
            self._send_json(
                HTTPStatus.OK,
                {
                    "ok": True,
                    "service": "doki-progress-sync",
                    "version": 4,
                    "serverID": self.server.store.server_id,  # type: ignore[attr-defined]
                    "device": auth[0],
                    "users": stats["users"],
                    "records": stats["records"],
                    "preferences": stats.get("preferences", 0),
                    "devices": stats.get("devices", 0),
                },
            )
            return

        if parsed.path == "/v1/devices":
            self._send_json(
                HTTPStatus.OK,
                {
                    "devices": self.server.store.list_devices(),  # type: ignore[attr-defined]
                },
            )
            return

        if parsed.path == "/v1/sync/progress":
            qs = parse_qs(parsed.query)
            user_key = (qs.get("user_key") or [""])[0].strip()
            if not USER_KEY_RE.fullmatch(user_key):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_user_key"})
                return
            if not self._user_allowed(auth, user_key):
                self._send_json(HTTPStatus.FORBIDDEN, {"error": "user_key_not_allowed"})
                return
            since_raw = (qs.get("since_seq") or ["0"])[0].strip()
            try:
                since_seq = max(0, int(since_raw))
            except ValueError:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_since_seq"})
                return
            payload = self.server.store.pull(user_key, since_seq)  # type: ignore[attr-defined]
            self._send_json(HTTPStatus.OK, payload)
            return

        if parsed.path == "/v1/sync/preferences":
            qs = parse_qs(parsed.query)
            user_key = (qs.get("user_key") or [""])[0].strip()
            if not USER_KEY_RE.fullmatch(user_key):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_user_key"})
                return
            if not self._user_allowed(auth, user_key):
                self._send_json(HTTPStatus.FORBIDDEN, {"error": "user_key_not_allowed"})
                return
            since_raw = (qs.get("since_seq") or ["0"])[0].strip()
            try:
                since_seq = max(0, int(since_raw))
            except ValueError:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_since_seq"})
                return
            exclude_raw = (qs.get("exclude_kinds") or [""])[0]
            exclude_kinds = SyncStore._parse_exclude_kinds(exclude_raw)
            max_entries_raw = (qs.get("max_entries") or [""])[0].strip()
            max_entries: int | None = None
            if max_entries_raw:
                try:
                    max_entries = SyncStore._parse_max_entries(int(max_entries_raw))
                except ValueError:
                    max_entries = None
            payload = self.server.store.pull_preferences(  # type: ignore[attr-defined]
                user_key,
                since_seq,
                exclude_kinds=exclude_kinds,
                max_entries=max_entries,
            )
            self._send_json(HTTPStatus.OK, payload)
            return

        if parsed.path == "/v2/sync":
            qs = parse_qs(parsed.query)
            user_key = (qs.get("user_key") or [""])[0].strip()
            if not USER_KEY_RE.fullmatch(user_key):
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_user_key"})
                return
            if not self._user_allowed(auth, user_key):
                self._send_json(HTTPStatus.FORBIDDEN, {"error": "user_key_not_allowed"})
                return
            prog_raw = qs.get("progress_since_seq")
            pref_raw = qs.get("preferences_since_seq")
            progress_since: int | None = None
            preferences_since: int | None = None
            try:
                if prog_raw is not None:
                    progress_since = max(0, int(prog_raw[0].strip()))
                if pref_raw is not None:
                    preferences_since = max(0, int(pref_raw[0].strip()))
                if progress_since is None and preferences_since is None:
                    progress_since = 0
                    preferences_since = 0
            except ValueError:
                self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_since_seq"})
                return
            exclude_kinds = SyncStore._parse_exclude_kinds((qs.get("exclude_kinds") or [""])[0])
            max_entries_raw = (qs.get("max_entries") or [""])[0].strip()
            max_entries_v2: int | None = None
            if max_entries_raw:
                try:
                    max_entries_v2 = SyncStore._parse_max_entries(int(max_entries_raw))
                except ValueError:
                    max_entries_v2 = None
            payload = self.server.store.pull_v2(  # type: ignore[attr-defined]
                user_key=user_key,
                progress_since_seq=progress_since,
                preferences_since_seq=preferences_since,
                exclude_kinds=exclude_kinds,
                max_entries=max_entries_v2,
            )
            self._send_json(HTTPStatus.OK, payload)
            return

        self._send_json(HTTPStatus.NOT_FOUND, {"error": "not_found"})

    def do_POST(self) -> None:
        auth = self._require_auth()
        if auth is None:
            return
        expected_server = self.headers.get("X-Doki-Sync-Server")
        if expected_server and expected_server != self.server.store.server_id:  # type: ignore[attr-defined]
            self._send_json(HTTPStatus.CONFLICT, {"error": "wrong_sync_server"})
            return

        parsed = urlparse(self.path)
        if parsed.path not in ("/v1/sync/progress", "/v1/sync/preferences", "/v2/sync"):
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "not_found"})
            return

        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_content_length"})
            return
        if length <= 0 or length > MAX_BODY_BYTES:
            self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "payload_too_large"})
            return

        raw_bytes = self.rfile.read(length)
        try:
            body = json.loads(raw_bytes.decode("utf-8"))
        except Exception:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_json"})
            return
        if not isinstance(body, dict):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_body"})
            return

        user_key = _opt_str(body.get("userKey"), 64) or ""
        if not USER_KEY_RE.fullmatch(user_key):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_user_key"})
            return
        if not self._user_allowed(auth, user_key):
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "user_key_not_allowed"})
            return

        if parsed.path == "/v2/sync":
            raw_progress = body.get("progress")
            raw_preferences = body.get("preferences")
            progress_req: dict[str, Any] | None = None
            preferences_req: dict[str, Any] | None = None
            if raw_progress is not None:
                if not isinstance(raw_progress, dict):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_progress"})
                    return
                p_entries = raw_progress.get("entries") or []
                p_deletions = raw_progress.get("deletions") or []
                if not isinstance(p_entries, list) or not isinstance(p_deletions, list):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_progress"})
                    return
                if len(p_entries) > MAX_SYNC_ENTRIES or len(p_deletions) > MAX_SYNC_ENTRIES:
                    self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "too_many_entries"})
                    return
                p_since = _opt_int(raw_progress.get("sinceSeq"))
                p_clear = _opt_int(raw_progress.get("clearBeforeMs"))
                if p_clear is not None and p_clear < 0:
                    p_clear = None
                progress_req = {
                    "since_seq": p_since if p_since is not None and p_since >= 0 else 0,
                    "entries": p_entries,
                    "deletions": p_deletions,
                    "clear_before_ms": p_clear,
                }
            if raw_preferences is not None:
                if not isinstance(raw_preferences, dict):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_preferences"})
                    return
                pref_entries = raw_preferences.get("entries") or []
                pref_deletions = raw_preferences.get("deletions") or []
                if not isinstance(pref_entries, list) or not isinstance(pref_deletions, list):
                    self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_preferences"})
                    return
                if len(pref_entries) > MAX_SYNC_ENTRIES or len(pref_deletions) > MAX_SYNC_ENTRIES:
                    self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "too_many_entries"})
                    return
                pref_since = _opt_int(raw_preferences.get("sinceSeq"))
                preferences_req = {
                    "since_seq": pref_since if pref_since is not None and pref_since >= 0 else 0,
                    "entries": pref_entries,
                    "deletions": pref_deletions,
                    "exclude_kinds": SyncStore._parse_exclude_kinds(raw_preferences.get("excludeKinds")),
                    "max_entries": SyncStore._parse_max_entries(raw_preferences.get("maxEntries")),
                }
            payload = self.server.store.sync_v2(  # type: ignore[attr-defined]
                user_key=user_key,
                progress_req=progress_req,
                preferences_req=preferences_req,
            )
            self._send_json(HTTPStatus.OK, payload)
            return

        since_seq = _opt_int(body.get("sinceSeq"))
        if since_seq is None or since_seq < 0:
            since_seq = 0

        entries = body.get("entries")
        if entries is None:
            entries = []
        if not isinstance(entries, list):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_entries"})
            return
        if len(entries) > MAX_SYNC_ENTRIES:
            self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "too_many_entries"})
            return

        deletions = body.get("deletions")
        if deletions is None:
            deletions = []
        if not isinstance(deletions, list):
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid_deletions"})
            return
        if len(deletions) > MAX_SYNC_ENTRIES:
            self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "too_many_deletions"})
            return

        if parsed.path == "/v1/sync/preferences":
            payload = self.server.store.push_and_pull_preferences(  # type: ignore[attr-defined]
                user_key=user_key,
                since_seq=since_seq,
                entries=entries,
                deletions=deletions,
                exclude_kinds=SyncStore._parse_exclude_kinds(body.get("excludeKinds")),
                max_entries=SyncStore._parse_max_entries(body.get("maxEntries")),
            )
            self._send_json(HTTPStatus.OK, payload)
            return

        clear_before_ms = _opt_int(body.get("clearBeforeMs"))
        if clear_before_ms is not None and clear_before_ms < 0:
            clear_before_ms = None

        payload = self.server.store.push_and_pull(  # type: ignore[attr-defined]
            user_key=user_key,
            since_seq=since_seq,
            entries=entries,
            deletions=deletions,
            clear_before_ms=clear_before_ms,
        )
        self._send_json(HTTPStatus.OK, payload)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Doki lightweight progress & preference sync server")
    parser.add_argument("--host", default=os.environ.get("DOKI_SYNC_HOST", "0.0.0.0"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("DOKI_SYNC_PORT", "8790")))
    parser.add_argument("--db", default=os.environ.get("DOKI_SYNC_DB", "./doki-sync.db"))
    parser.add_argument("--token", default=os.environ.get("DOKI_SYNC_TOKEN", ""))
    return parser.parse_args(argv)


def device_cli(argv: list[str]) -> int:
    default_db = os.environ.get("DOKI_SYNC_DB", "./doki-sync.db")
    parser = argparse.ArgumentParser(prog="server.py device", description="Manage per-device sync tokens")
    sub = parser.add_subparsers(dest="action", required=True)

    add = sub.add_parser("add", help="create a device token")
    add.add_argument("--label", required=True, help="device name shown in the device list")
    add.add_argument(
        "--user",
        action="append",
        default=[],
        help="allowed user key such as bgm:12345; repeat for multiple accounts, or pass * for all",
    )
    add.add_argument("--db", default=default_db)

    listing = sub.add_parser("list", help="list devices without revealing tokens")
    listing.add_argument("--db", default=default_db)

    revoke = sub.add_parser("revoke", help="revoke a device by label, token or token hash prefix")
    revoke.add_argument("selector")
    revoke.add_argument("--db", default=default_db)

    args = parser.parse_args(argv)
    store = SyncStore(args.db)
    try:
        if args.action == "add":
            token = store.add_device(args.label, args.user)
            sys.stderr.write("[doki-sync] store this token now; it cannot be shown again\n")
            print(token)
            return 0
        if args.action == "list":
            print(json.dumps(store.list_devices(), ensure_ascii=False, indent=2))
            return 0
        if args.action == "revoke":
            count = store.revoke_device(args.selector)
            print(json.dumps({"revoked": count}, ensure_ascii=False))
            return 0 if count else 1
    except ValueError as error:
        sys.stderr.write(f"[doki-sync] {error}\n")
        return 2
    finally:
        store.close()
    return 0


def main() -> int:
    argv = sys.argv[1:]
    if argv and argv[0] == "device":
        return device_cli(argv[1:])
    args = parse_args(argv)
    store = SyncStore(args.db)
    server = SyncHTTPServer((args.host, args.port), store, args.token.strip())

    def shutdown_handler(_signum: int, _frame: Any) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, shutdown_handler)
    signal.signal(signal.SIGINT, shutdown_handler)
    sys.stderr.write(
        f"[doki-sync] listening on {args.host}:{args.port} (db={args.db}, token={'set' if args.token.strip() else 'none'})\n"
    )
    try:
        server.serve_forever()
    finally:
        server.server_close()
        store.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
