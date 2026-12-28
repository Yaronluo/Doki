"""Unit tests for cross-platform secret file handling in Cloudflare Relay scripts."""

from __future__ import annotations

import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]


def _load_module(name: str, rel_path: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / rel_path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


deploy_relay = _load_module("doki_deploy_relay", "scripts/cloudflare/deploy-relay.py")
upload_secrets = _load_module("doki_upload_relay_secrets", "scripts/cloudflare/upload-relay-secrets.py")


class CloudflareScriptPermissionTests(unittest.TestCase):
    def test_posix_rejects_world_readable_files_and_accepts_0600_utf8(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env_path = Path(tmp) / ".env"
            relay_path = Path(tmp) / "doki-relay.json"
            env_path.write_text("# 中文注释\nTMDB_READ_ACCESS_TOKEN=eyJtest\n", encoding="utf-8")
            relay_path.write_text('{"worker":"doki-relay","note":"中文"}\n', encoding="utf-8")
            os.chmod(env_path, 0o644)
            os.chmod(relay_path, 0o644)

            with mock.patch.object(deploy_relay.os, "name", "posix"):
                with self.assertRaises(SystemExit):
                    deploy_relay.parse_env_file(env_path)
                with self.assertRaises(SystemExit):
                    deploy_relay.load_relay(relay_path)

            with mock.patch.object(upload_secrets.os, "name", "posix"):
                with self.assertRaises(SystemExit):
                    upload_secrets.parse_env_file(env_path)
                with self.assertRaises(SystemExit):
                    upload_secrets._check_private_mode(relay_path, "Relay file")

            os.chmod(env_path, 0o600)
            os.chmod(relay_path, 0o600)

            with mock.patch.object(deploy_relay.os, "name", "posix"):
                self.assertEqual(deploy_relay.parse_env_file(env_path)["TMDB_READ_ACCESS_TOKEN"], "eyJtest")
                self.assertEqual(deploy_relay.load_relay(relay_path)["note"], "中文")

            with mock.patch.object(upload_secrets.os, "name", "posix"):
                self.assertEqual(upload_secrets.parse_env_file(env_path)["TMDB_READ_ACCESS_TOKEN"], "eyJtest")
                upload_secrets._check_private_mode(relay_path, "Relay file")

    def test_windows_skips_posix_0600_guard_and_reads_utf8(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env_path = Path(tmp) / ".env"
            relay_path = Path(tmp) / "doki-relay.json"
            env_path.write_text("# 注释\nCLOUDFLARE_ACCOUNT_ID=acc123\n", encoding="utf-8")
            relay_path.write_text('{"worker":"doki-relay","label":"测试"}\n', encoding="utf-8")
            os.chmod(env_path, 0o644)
            os.chmod(relay_path, 0o644)

            with mock.patch.object(deploy_relay.os, "name", "nt"):
                self.assertEqual(deploy_relay.parse_env_file(env_path)["CLOUDFLARE_ACCOUNT_ID"], "acc123")
                self.assertEqual(deploy_relay.load_relay(relay_path)["label"], "测试")

            with mock.patch.object(upload_secrets.os, "name", "nt"):
                self.assertEqual(upload_secrets.parse_env_file(env_path)["CLOUDFLARE_ACCOUNT_ID"], "acc123")
                upload_secrets._check_private_mode(relay_path, "Relay file")


if __name__ == "__main__":
    unittest.main()
