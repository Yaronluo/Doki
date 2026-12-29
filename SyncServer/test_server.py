from __future__ import annotations

import json
import sqlite3
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path
from tempfile import TemporaryDirectory

from server import SyncHTTPServer, SyncStore


class SyncServerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmpdir = TemporaryDirectory()
        db_path = str(Path(self.tmpdir.name) / "test-sync.db")
        self.store = SyncStore(db_path)
        self.server = SyncHTTPServer(("127.0.0.1", 0), self.store, token="secret-123")
        self.port = self.server.server_port
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.store.close()
        self.tmpdir.cleanup()

    def _request(self, path: str, method: str = "GET", body: dict | None = None, token: str | None = "secret-123"):
        data = None if body is None else json.dumps(body).encode("utf-8")
        req = urllib.request.Request(f"http://127.0.0.1:{self.port}{path}", data=data, method=method)
        if token is not None:
            req.add_header("Authorization", f"Bearer {token}")
        if data is not None:
            req.add_header("Content-Type", "application/json")
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))

    def test_late_checkpoint_cannot_replace_rewind_from_another_session(self) -> None:
        def write(session: str, revision: int, seconds: int, stamp: int, cursor: int) -> dict:
            return self._request("/v1/sync/progress", method="POST", body={
                "userKey": "bgm:42", "sinceSeq": cursor, "entries": [{
                    "episodeID": "bgm-ep-1", "subjectID": "bgm-1", "durationSeconds": 1440,
                    "positionSeconds": seconds, "updatedAtMs": stamp,
                    "playbackSessionID": session, "baseRevision": revision,
                }],
            })[1]

        first = write("phone", 0, 900, 1000, 0)
        current_revision = first["entries"][0]["serverRevision"]
        rewind = write("television", current_revision, 180, 900, current_revision)
        self.assertEqual(rewind["entries"][0]["positionSeconds"], 180)
        stale = write("phone", 0, 910, 5000, rewind["serverSeq"])
        self.assertEqual(stale["conflicts"], ["bgm-ep-1"])
        self.assertEqual(stale["entries"][0]["positionSeconds"], 180)

    def test_stale_preference_returns_canonical_value_even_past_cursor(self) -> None:
        def write(words: list[str], stamp: int, cursor: int) -> dict:
            return self._request("/v1/sync/preferences", method="POST", body={
                "userKey": "bgm:42", "sinceSeq": cursor, "entries": [{
                    "kind": "blocklist", "recordKey": "global", "updatedAtMs": stamp,
                    "payload": {"blockedKeywords": words},
                }],
            })[1]

        first = write(["keep"], 1000, 0)
        stale = write(["wrong"], 900, first["serverSeq"])
        self.assertEqual(stale["accepted"], 0)
        self.assertEqual(stale["entries"][0]["payload"]["blockedKeywords"], ["keep"])

    def test_rejected_rows_are_reported_and_database_id_is_durable(self) -> None:
        _, health = self._request("/health")
        second_connection = SyncStore(self.store.db_path)
        try:
            self.assertEqual(second_connection.server_id, health["serverID"])
        finally:
            second_connection.close()
        _, response = self._request("/v1/sync/preferences", method="POST", body={
            "userKey": "bgm:42", "entries": [
                {"kind": "blocklist", "recordKey": "global", "payload": {}, "updatedAtMs": -1},
            ],
        })
        self.assertEqual(response["rejectedKeys"], ["blocklist|global"])
        self.assertEqual(response["accepted"], 0)

    def test_auth_required_when_token_set(self) -> None:
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self._request("/health", token=None)
        self.assertEqual(ctx.exception.code, 401)
        status, payload = self._request("/health")
        self.assertEqual(status, 200)
        self.assertTrue(payload["ok"])

    def test_two_devices_sync_rewind_deletion_and_account_isolation(self) -> None:
        # Device A pushes ep-1 at 600s (t=1000) and ep-2 at 120s (t=1000)
        status, res_a = self._request(
            "/v1/sync/progress",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 0,
                "entries": [
                    {
                        "subjectID": "bgm-42",
                        "episodeID": "bgm-ep-1",
                        "positionSeconds": 600,
                        "durationSeconds": 1440,
                        "updatedAtMs": 1000,
                        "subjectTitle": "Frieren",
                        "episodeNumber": 1,
                        "bgmSubjectID": 42,
                        "bgmEpisodeID": 1,
                    },
                    {
                        "subjectID": "bgm-42",
                        "episodeID": "bgm-ep-2",
                        "positionSeconds": 120,
                        "durationSeconds": 1440,
                        "updatedAtMs": 1000,
                    },
                ],
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(res_a["serverSeq"], 2)
        self.assertEqual(len(res_a["entries"]), 2)

        # Different Bangumi account stays isolated
        _, other = self._request("/v1/sync/progress?user_key=bgm:2002&since_seq=0")
        self.assertEqual(other["entries"], [])

        # Device B pulls and sees both records
        _, res_b = self._request("/v1/sync/progress?user_key=bgm:1001&since_seq=0")
        self.assertEqual(len(res_b["entries"]), 2)
        self.assertEqual(res_b["serverSeq"], 2)

        # Device B rewinds ep-1 to 180s at newer t=2000 (lower position must win!)
        _, res_b2 = self._request(
            "/v1/sync/progress",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 2,
                "entries": [
                    {
                        "subjectID": "bgm-42",
                        "episodeID": "bgm-ep-1",
                        "positionSeconds": 180,
                        "durationSeconds": 1440,
                        "updatedAtMs": 2000,
                    }
                ],
            },
        )
        self.assertEqual(res_b2["serverSeq"], 3)
        self.assertEqual(res_b2["entries"][0]["positionSeconds"], 180)
        # Existing metadata is preserved via COALESCE
        self.assertEqual(res_b2["entries"][0]["subjectTitle"], "Frieren")

        # Device A deletes ep-2 at t=3000; Device B pulls tombstone
        _, res_a2 = self._request(
            "/v1/sync/progress",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 2,
                "deletions": [{"episodeID": "bgm-ep-2", "deletedAtMs": 3000}],
            },
        )
        self.assertEqual(res_a2["serverSeq"], 4)
        self.assertEqual(len(res_a2["deletions"]), 1)
        self.assertEqual(res_a2["deletions"][0]["episodeID"], "bgm-ep-2")

        # Stale update for deleted ep-2 at t=2500 must NOT resurrect it
        _, res_stale = self._request(
            "/v1/sync/progress",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 4,
                "entries": [
                    {
                        "subjectID": "bgm-42",
                        "episodeID": "bgm-ep-2",
                        "positionSeconds": 500,
                        "durationSeconds": 1440,
                        "updatedAtMs": 2500,
                    }
                ],
            },
        )
        self.assertEqual(res_stale["accepted"], 0)
        self.assertEqual(res_stale["serverSeq"], 4)

        # Newer playback at t=4000 resurrects ep-2
        _, res_rewatch = self._request(
            "/v1/sync/progress",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 4,
                "entries": [
                    {
                        "subjectID": "bgm-42",
                        "episodeID": "bgm-ep-2",
                        "positionSeconds": 45,
                        "durationSeconds": 1440,
                        "updatedAtMs": 4000,
                    }
                ],
            },
        )
        self.assertEqual(res_rewatch["accepted"], 1)
        self.assertEqual(res_rewatch["entries"][0]["positionSeconds"], 45)

    def test_preferences_lww_tombstone_and_progress_isolation(self) -> None:
        _, health = self._request("/health")
        self.assertEqual(health["version"], 4)
        self.assertIn("preferences", health)

        status, res_a = self._request(
            "/v1/sync/preferences",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 0,
                "entries": [
                    {
                        "kind": "manual_memory",
                        "recordKey": "bgm-42",
                        "payload": {"ruleID": "7sefun", "episodeIndex": 0},
                        "updatedAtMs": 1000,
                    },
                    {
                        "kind": "danmaku_offset",
                        "recordKey": "src-a",
                        "payload": {"seconds": -2.5},
                        "updatedAtMs": 1000,
                    },
                ],
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(res_a["serverSeq"], 2)
        self.assertEqual(len(res_a["entries"]), 2)

        # Progress lane stays empty / independent
        _, progress = self._request("/v1/sync/progress?user_key=bgm:1001&since_seq=0")
        self.assertEqual(progress["entries"], [])
        self.assertEqual(progress["serverSeq"], 0)

        # Newer LWW wins for the same key
        _, res_b = self._request(
            "/v1/sync/preferences",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 2,
                "entries": [
                    {
                        "kind": "danmaku_offset",
                        "recordKey": "src-a",
                        "payload": {"seconds": -1.0},
                        "updatedAtMs": 2000,
                    }
                ],
            },
        )
        self.assertEqual(res_b["serverSeq"], 3)
        offset = next(e for e in res_b["entries"] if e["recordKey"] == "src-a")
        self.assertEqual(offset["payload"]["seconds"], -1.0)

        # Tombstone then stale resurrection rejected
        _, res_del = self._request(
            "/v1/sync/preferences",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 3,
                "deletions": [
                    {
                        "kind": "manual_memory",
                        "recordKey": "bgm-42",
                        "deletedAtMs": 3000,
                    }
                ],
            },
        )
        self.assertEqual(res_del["serverSeq"], 4)
        self.assertEqual(len(res_del["deletions"]), 1)

        _, res_stale = self._request(
            "/v1/sync/preferences",
            method="POST",
            body={
                "userKey": "bgm:1001",
                "sinceSeq": 4,
                "entries": [
                    {
                        "kind": "manual_memory",
                        "recordKey": "bgm-42",
                        "payload": {"ruleID": "stale"},
                        "updatedAtMs": 2500,
                    }
                ],
            },
        )
        self.assertEqual(res_stale["accepted"], 0)
        self.assertEqual(res_stale["serverSeq"], 4)

        # Account isolation
        _, other = self._request("/v1/sync/preferences?user_key=bgm:2002&since_seq=0")
        self.assertEqual(other["entries"], [])

    def test_healthz_is_public(self) -> None:
        status, payload = self._request("/healthz", token=None)
        self.assertEqual(status, 200)
        self.assertTrue(payload["ok"])

    def test_device_token_scopes_user_keys_and_revoke(self) -> None:
        device_token = self.store.add_device("Apple TV", ["bgm:42"])

        status, health = self._request("/health", token=device_token)
        self.assertEqual(status, 200)
        self.assertEqual(health["device"], "Apple TV")

        _, response = self._request(
            "/v1/sync/progress",
            method="POST",
            token=device_token,
            body={
                "userKey": "bgm:42",
                "sinceSeq": 0,
                "entries": [
                    {
                        "episodeID": "bgm-ep-1",
                        "subjectID": "bgm-1",
                        "positionSeconds": 120,
                        "durationSeconds": 1440,
                        "updatedAtMs": 1000,
                    }
                ],
            },
        )
        self.assertEqual(response["accepted"], 1)

        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self._request(
                "/v1/sync/progress",
                method="POST",
                token=device_token,
                body={"userKey": "bgm:99", "sinceSeq": 0, "entries": []},
            )
        self.assertEqual(ctx.exception.code, 403)

        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self._request("/v1/sync/progress?user_key=bgm:99&since_seq=0", token=device_token)
        self.assertEqual(ctx.exception.code, 403)

        self.assertEqual(self.store.revoke_device("Apple TV"), 1)
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self._request("/health", token=device_token)
        self.assertEqual(ctx.exception.code, 401)

    def test_device_list_does_not_expose_tokens(self) -> None:
        device_token = self.store.add_device("iPhone", ["bgm:42"])
        status, payload = self._request("/v1/devices")
        self.assertEqual(status, 200)
        self.assertEqual(len(payload["devices"]), 1)
        self.assertEqual(payload["devices"][0]["label"], "iPhone")
        serialized = json.dumps(payload)
        self.assertNotIn(device_token, serialized)
        self.assertNotIn("token_hash", serialized)

    def test_device_requires_valid_user_key(self) -> None:
        with self.assertRaises(ValueError):
            self.store.add_device("bad", ["not a key!"])

    def test_backup_snapshot_is_consistent(self) -> None:
        from backup import backup

        dest = Path(self.tmpdir.name) / "backups"
        snapshot = backup(self.store.db_path, str(dest), keep_days=14)
        self.assertTrue(snapshot.exists())
        conn = sqlite3.connect(snapshot)
        try:
            self.assertEqual(conn.execute("PRAGMA integrity_check").fetchone()[0], "ok")
        finally:
            conn.close()

    def test_v2_unified_sync_post_get_and_extended_preference_kinds(self) -> None:
        status, health = self._request("/health")
        self.assertEqual(status, 200)
        self.assertEqual(health["version"], 4)

        status, res = self._request(
            "/v2/sync",
            method="POST",
            body={
                "userKey": "bgm:42",
                "progress": {
                    "sinceSeq": 0,
                    "entries": [
                        {
                            "subjectID": "bgm-400602",
                            "episodeID": "bgm-ep-1",
                            "positionSeconds": 512,
                            "durationSeconds": 1440,
                            "updatedAtMs": 2000,
                        }
                    ],
                },
                "preferences": {
                    "sinceSeq": 0,
                    "entries": [
                        {
                            "kind": "blocklist_item",
                            "recordKey": "kw:aaa",
                            "payload": {"kind": "keyword", "pattern": "剧透"},
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "source_policy",
                            "recordKey": "global",
                            "payload": {"disabledRuleIDs": ["bad-src"], "orderedRuleIDs": ["xifan"]},
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "source_subscription",
                            "recordKey": "sub-abc123",
                            "payload": {
                                "id": "sub-abc123",
                                "name": "示例聚合源",
                                "url": "https://sources.example.com/doki.json",
                                "enabled": True,
                                "autoUpdate": True,
                            },
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "playback_behavior",
                            "recordKey": "global",
                            "payload": {"opEdSkipSeconds": 90, "autoPlayNext": True},
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "danmaku_logic",
                            "recordKey": "global",
                            "payload": {"showsTop": False},
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "subject_track",
                            "recordKey": "bgm-400602",
                            "payload": {"audioLanguageCode": "ja"},
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "hidden_continue",
                            "recordKey": "bgm-99",
                            "payload": {"hiddenAtMs": 2000},
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "search_history",
                            "recordKey": "global",
                            "payload": {"items": [{"query": "芙莉莲", "updatedAtMs": 2000}]},
                            "updatedAtMs": 2000,
                        },
                    ],
                },
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(res["version"], 4)
        self.assertEqual(res["progress"]["accepted"], 1)
        self.assertEqual(res["preferences"]["accepted"], 8)
        self.assertEqual(res["preferences"]["rejectedKeys"], [])

        # Lightweight GET /v2/sync pull (used for pre-play micro-sync)
        status, pulled = self._request(
            "/v2/sync?user_key=bgm:42&progress_since_seq=0&preferences_since_seq=0"
        )
        self.assertEqual(status, 200)
        self.assertEqual(len(pulled["progress"]["entries"]), 1)
        self.assertEqual(pulled["progress"]["entries"][0]["positionSeconds"], 512)
        self.assertEqual(len(pulled["preferences"]["entries"]), 8)

        # Incremental pull with up-to-date cursors returns empty deltas
        p_seq = pulled["progress"]["serverSeq"]
        pref_seq = pulled["preferences"]["serverSeq"]
        status, empty = self._request(
            f"/v2/sync?user_key=bgm:42&progress_since_seq={p_seq}&preferences_since_seq={pref_seq}"
        )
        self.assertEqual(status, 200)
        self.assertEqual(empty["progress"]["entries"], [])
        self.assertEqual(empty["preferences"]["entries"], [])

    def test_v2_sync_accepts_independent_collection_and_watched_states(self):
        status, res = self._request(
            "/v2/sync",
            method="POST",
            body={
                "userKey": "bgm:42",
                "preferences": {
                    "sinceSeq": 0,
                    "entries": [
                        {
                            "kind": "collection_state",
                            "recordKey": "tmdb-tv-209867",
                            "payload": {
                                "subjectID": "tmdb-tv-209867",
                                "state": "watching",
                                "title": "葬送的芙莉莲",
                                "updatedAt": 2000,
                            },
                            "updatedAtMs": 2000,
                        },
                        {
                            "kind": "watched_episode",
                            "recordKey": "provisional-tmdb-tv-209867-sort-1",
                            "payload": {
                                "subjectID": "tmdb-tv-209867",
                                "episodeID": "provisional-tmdb-tv-209867-sort-1",
                                "episodeSort": 1,
                                "watched": True,
                                "updatedAt": 2100,
                            },
                            "updatedAtMs": 2100,
                        },
                    ],
                },
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(res["preferences"]["accepted"], 2)
        self.assertEqual(res["preferences"]["rejectedKeys"], [])
        kinds = {entry["kind"] for entry in res["preferences"]["entries"]}
        self.assertEqual(kinds, {"collection_state", "watched_episode"})

    def test_v2_sync_accepts_ai_kinds_and_wipes_deleted_api_key_payload(self):
        status, res = self._request(
            "/v2/sync",
            method="POST",
            body={
                "userKey": "bgm:42",
                "preferences": {
                    "sinceSeq": 0,
                    "entries": [
                        {
                            "kind": "ai_settings",
                            "recordKey": "global",
                            "payload": {"activeProfileID": "profile-deepseek", "aiSearchEnabled": True},
                            "updatedAtMs": 3000,
                        },
                        {
                            "kind": "ai_persona",
                            "recordKey": "persona-char-1",
                            "payload": {"id": "persona-char-1", "name": "芙莉莲"},
                            "updatedAtMs": 3001,
                        },
                        {
                            "kind": "ai_memory",
                            "recordKey": "mem-1",
                            "payload": {"id": "mem-1", "content": "喜欢京阿尼作品", "category": "口味偏好"},
                            "updatedAtMs": 3002,
                        },
                        {
                            "kind": "ai_translation",
                            "recordKey": "subjectSummary|bgm-1|abc123",
                            "payload": {
                                "entityType": "subjectSummary",
                                "entityID": "bgm-1",
                                "sourceHash": "abc123",
                                "translatedText": "译文内容",
                            },
                            "updatedAtMs": 3003,
                        },
                        {
                            "kind": "ai_message",
                            "recordKey": "msg-1",
                            "payload": {"id": "msg-1", "role": "user", "content": "你好"},
                            "updatedAtMs": 3004,
                        },
                        {
                            "kind": "ai_timeline_meta",
                            "recordKey": "global",
                            "payload": {"clearedBeforeMs": 1000},
                            "updatedAtMs": 3005,
                        },
                        {
                            "kind": "ai_api_key",
                            "recordKey": "ai.key.profile-deepseek",
                            "payload": {"account": "ai.key.profile-deepseek", "secret": "sk-test-secret-123"},
                            "updatedAtMs": 3006,
                        },
                    ],
                },
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(res["preferences"]["accepted"], 7)
        self.assertEqual(res["preferences"]["rejectedKeys"], [])
        kinds = {entry["kind"] for entry in res["preferences"]["entries"]}
        self.assertEqual(
            kinds,
            {
                "ai_settings",
                "ai_persona",
                "ai_memory",
                "ai_translation",
                "ai_message",
                "ai_timeline_meta",
                "ai_api_key",
            },
        )

        # Delete the API key and verify the underlying SQLite row wipes payload_json completely.
        seq = res["preferences"]["serverSeq"]
        status, del_res = self._request(
            "/v2/sync",
            method="POST",
            body={
                "userKey": "bgm:42",
                "preferences": {
                    "sinceSeq": seq,
                    "entries": [],
                    "deletions": [
                        {
                            "kind": "ai_api_key",
                            "recordKey": "ai.key.profile-deepseek",
                            "deletedAtMs": 3100,
                        }
                    ],
                },
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(del_res["preferences"]["accepted"], 1)
        self.assertEqual(len(del_res["preferences"]["deletions"]), 1)

        row = self.store._conn.execute(
            "SELECT payload_json, deleted_at_ms FROM preference_records WHERE user_key = ? AND kind = ? AND record_key = ?",
            ("bgm:42", "ai_api_key", "ai.key.profile-deepseek"),
        ).fetchone()
        self.assertIsNotNone(row)
        self.assertEqual(row["payload_json"], "{}")
        self.assertEqual(row["deleted_at_ms"], 3100)

    def test_exclude_kinds_hides_api_key_secrets_and_returns_slot_names(self) -> None:
        self._request(
            "/v2/sync",
            method="POST",
            body={
                "userKey": "bgm:77",
                "preferences": {
                    "sinceSeq": 0,
                    "entries": [
                        {
                            "kind": "ai_settings",
                            "recordKey": "global",
                            "payload": {"activeProfileID": "profile-deepseek"},
                            "updatedAtMs": 1000,
                        },
                        {
                            "kind": "ai_api_key",
                            "recordKey": "ai.key.profile-deepseek",
                            "payload": {"account": "ai.key.profile-deepseek", "secret": "sk-do-not-leak"},
                            "updatedAtMs": 1001,
                        },
                    ],
                },
            },
        )
        # Device with api key sync disabled sends excludeKinds: ["ai_api_key"].
        status, res = self._request(
            "/v2/sync",
            method="POST",
            body={
                "userKey": "bgm:77",
                "preferences": {
                    "sinceSeq": 0,
                    "entries": [],
                    "deletions": [],
                    "excludeKinds": ["ai_api_key"],
                },
            },
        )
        self.assertEqual(status, 200)
        pref = res["preferences"]
        returned_kinds = {e["kind"] for e in pref["entries"]}
        self.assertNotIn("ai_api_key", returned_kinds)
        self.assertIn("ai_settings", returned_kinds)
        self.assertEqual(pref["remoteAPIKeyAccounts"], ["ai.key.profile-deepseek"])

    def test_ai_timeline_meta_scrubs_old_messages_and_pagination_works(self) -> None:
        # Push 3 AI messages at t=100, t=200, t=500
        self._request(
            "/v1/sync/preferences",
            method="POST",
            body={
                "userKey": "bgm:88",
                "sinceSeq": 0,
                "entries": [
                    {"kind": "ai_message", "recordKey": "m1", "payload": {"content": "old-1"}, "updatedAtMs": 100},
                    {"kind": "ai_message", "recordKey": "m2", "payload": {"content": "old-2"}, "updatedAtMs": 200},
                    {"kind": "ai_message", "recordKey": "m3", "payload": {"content": "keep-3"}, "updatedAtMs": 500},
                ],
            },
        )
        # Push ai_timeline_meta clearing <= 300
        self._request(
            "/v1/sync/preferences",
            method="POST",
            body={
                "userKey": "bgm:88",
                "sinceSeq": 3,
                "entries": [
                    {
                        "kind": "ai_timeline_meta",
                        "recordKey": "global",
                        "payload": {"clearedBeforeMs": 300},
                        "updatedAtMs": 400,
                    }
                ],
            },
        )
        # m1 & m2 must be scrubbed on disk; m3 intact.
        m1 = self.store._conn.execute(
            "SELECT payload_json, deleted_at_ms FROM preference_records WHERE user_key = 'bgm:88' AND record_key = 'm1'"
        ).fetchone()
        m3 = self.store._conn.execute(
            "SELECT payload_json, deleted_at_ms FROM preference_records WHERE user_key = 'bgm:88' AND record_key = 'm3'"
        ).fetchone()
        self.assertEqual(m1["payload_json"], "{}")
        self.assertEqual(m1["deleted_at_ms"], 300)
        self.assertIsNone(m3["deleted_at_ms"])

        # Stale message at t=250 must not resurrect past clearedBeforeMs=300
        _, stale_res = self._request(
            "/v1/sync/preferences",
            method="POST",
            body={
                "userKey": "bgm:88",
                "sinceSeq": 999,
                "entries": [
                    {"kind": "ai_message", "recordKey": "m-stale", "payload": {"content": "nope"}, "updatedAtMs": 250}
                ],
            },
        )
        self.assertEqual(stale_res["accepted"], 0)

        # Pagination with maxEntries=2 splits results cleanly with hasMore=True
        _, page1 = self._request(
            "/v1/sync/preferences",
            method="POST",
            body={"userKey": "bgm:88", "sinceSeq": 0, "entries": [], "deletions": [], "maxEntries": 2},
        )
        self.assertTrue(page1.get("hasMore"))
        self.assertEqual(len(page1["entries"]) + len(page1["deletions"]), 2)
        _, page2 = self._request(
            "/v1/sync/preferences",
            method="POST",
            body={"userKey": "bgm:88", "sinceSeq": page1["serverSeq"], "entries": [], "deletions": [], "maxEntries": 10},
        )
        self.assertFalse(page2.get("hasMore", False))


if __name__ == "__main__":
    unittest.main()
