from __future__ import annotations

import importlib.util
import json
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "embed-build-config.py"


def load_module():
    spec = importlib.util.spec_from_file_location("embed_build_config", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(mod)
    return mod


class EmbedBuildConfigTests(unittest.TestCase):
    def setUp(self):
        self.mod = load_module()
        self.tmp = tempfile.TemporaryDirectory()
        self.tmp_path = Path(self.tmp.name)
        self.config_path = self.tmp_path / "build-config.json"
        self.output_path = self.tmp_path / "DokiBuiltInConfig.bin"

        doc = {
            "defaultProfile": "personal",
            "profiles": {
                "personal": {
                    "tmdbRelayHost": "tmdb.example.com",
                    "tmdbRelayKey": "personal-relay-key-123",
                    "danmakuRelayHost": "dandan.example.com",
                    "danmakuRelayKey": "personal-relay-key-123",
                    "bangumiCustomRoot": "bgm.example.com",
                    "progressSyncServerURL": "http://10.0.0.10:8790",
                    "progressSyncToken": "home-sync-secret-456",
                    "defaultSourceSubscriptionURL": "https://sources.example.com/personal.json",
                    "defaultSourceSubscriptionName": "自用聚合",
                },
                "friends": {
                    "tmdbRelayHost": "tmdb.example.com",
                    "tmdbRelayKey": "friend-relay-key-789",
                    "danmakuRelayHost": "dandan.example.com",
                    "danmakuRelayKey": "friend-relay-key-789",
                    "bangumiCustomRoot": "bgm.example.com",
                    "progressSyncServerURL": "http://10.0.0.10:8790",
                    "progressSyncToken": "should-be-stripped",
                    "defaultSourceSubscriptionURL": "https://sources.example.com/friends.json",
                    "defaultSourceSubscriptionName": "亲友聚合",
                },
                "public": {
                    "tmdbRelayHost": "tmdb.example.com",
                    "tmdbRelayKey": "public-relay-key-abc",
                    "danmakuRelayHost": "dandan.example.com",
                    "danmakuRelayKey": "public-relay-key-abc",
                    "defaultSourceSubscriptionURL": "https://sources.example.com/public.json",
                    "defaultSourceSubscriptionName": "公开聚合",
                },
            },
        }
        self.config_path.write_text(json.dumps(doc), encoding="utf-8")
        os.chmod(self.config_path, 0o600)

    def tearDown(self):
        self.tmp.cleanup()

    def run_cli(self, profile: str, config: Path | None = None) -> subprocess.CompletedProcess:
        cmd = [
            sys.executable,
            str(SCRIPT),
            "--profile",
            profile,
            "--config",
            str(config or self.config_path),
            "--output",
            str(self.output_path),
        ]
        return subprocess.run(cmd, capture_output=True, text=True, check=False)

    def test_personal_profile_embeds_obfuscated_payload(self):
        proc = self.run_cli("personal")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertNotIn("personal-relay-key-123", proc.stdout)
        self.assertNotIn("home-sync-secret-456", proc.stdout)
        self.assertTrue(self.output_path.is_file())
        self.assertEqual(stat.S_IMODE(self.output_path.stat().st_mode), 0o600)

        blob = self.output_path.read_bytes()
        self.assertTrue(blob.startswith(b"DKBC\x01"))
        self.assertNotIn(b"tmdb.example.com", blob)
        self.assertNotIn(b"personal-relay-key-123", blob)
        self.assertNotIn(b"home-sync-secret-456", blob)

        decoded = self.mod.decode_envelope(blob)
        self.assertEqual(decoded["profile"], "personal")
        self.assertEqual(decoded["tmdbRelayHost"], "tmdb.example.com")
        self.assertEqual(decoded["progressSyncServerURL"], "http://10.0.0.10:8790")
        self.assertEqual(decoded["progressSyncToken"], "home-sync-secret-456")
        self.assertEqual(decoded["defaultSourceSubscriptionURL"], "https://sources.example.com/personal.json")
        self.assertEqual(decoded["defaultSourceSubscriptionName"], "自用聚合")
        self.assertNotIn(b"sources.example.com", blob)
        self.assertNotIn("sources.example.com", proc.stdout)

    def test_friends_profile_strips_sync_server(self):
        proc = self.run_cli("friends")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        decoded = self.mod.decode_envelope(self.output_path.read_bytes())
        self.assertEqual(decoded["profile"], "friends")
        self.assertNotIn("progressSyncServerURL", decoded)
        self.assertNotIn("progressSyncToken", decoded)
        self.assertEqual(decoded["bangumiCustomRoot"], "bgm.example.com")
        self.assertEqual(decoded["defaultSourceSubscriptionURL"], "https://sources.example.com/friends.json")
        self.assertEqual(decoded["defaultSourceSubscriptionName"], "亲友聚合")

    def test_public_profile_succeeds_without_private_fields(self):
        proc = self.run_cli("public")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        decoded = self.mod.decode_envelope(self.output_path.read_bytes())
        self.assertEqual(decoded["profile"], "public")
        self.assertEqual(decoded["tmdbRelayKey"], "public-relay-key-abc")
        self.assertNotIn("progressSyncServerURL", decoded)
        self.assertNotIn("progressSyncToken", decoded)
        self.assertNotIn("bangumiCustomRoot", decoded)
        self.assertEqual(decoded["defaultSourceSubscriptionURL"], "https://sources.example.com/public.json")
        self.assertEqual(decoded["defaultSourceSubscriptionName"], "公开聚合")

    def test_public_profile_hard_rejects_forbidden_keys(self):
        bad_cfg = self.tmp_path / "bad-public.json"
        bad_cfg.write_text(
            json.dumps({
                "profiles": {
                    "public": {
                        "tmdbRelayHost": "tmdb.example.com",
                        "tmdbRelayKey": "pub",
                        "progressSyncToken": "oops-leaked",
                    }
                }
            }),
            encoding="utf-8",
        )
        os.chmod(bad_cfg, 0o600)
        proc = self.run_cli("public", config=bad_cfg)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("progressSyncToken", proc.stderr)

    def test_none_and_missing_file_remove_stale_output(self):
        self.output_path.write_bytes(b"stale")
        proc = self.run_cli("none")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertFalse(self.output_path.exists())

        self.output_path.write_bytes(b"stale")
        missing = self.tmp_path / "does-not-exist.json"
        proc_missing = self.run_cli("personal", config=missing)
        self.assertEqual(proc_missing.returncode, 0, proc_missing.stderr)
        self.assertFalse(self.output_path.exists())

    def test_unchanged_payload_preserves_output_mtime(self):
        first = self.run_cli("personal")
        self.assertEqual(first.returncode, 0, first.stderr)
        first_bytes = self.output_path.read_bytes()
        os.utime(self.output_path, (1_700_000_000, 1_700_000_000))
        second = self.run_cli("personal")
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertIn("Up-to-date", second.stdout)
        self.assertEqual(self.output_path.read_bytes(), first_bytes)
        self.assertEqual(int(self.output_path.stat().st_mtime), 1_700_000_000)


if __name__ == "__main__":
    unittest.main()
