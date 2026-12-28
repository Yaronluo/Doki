#!/usr/bin/env python3
"""Upload local service secrets to Cloudflare Worker `doki-relay` without echoing secret values."""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_ENV = ROOT / ".env"
DEFAULT_RELAY = ROOT / ".local" / "doki-relay.json"


def _check_private_mode(path: Path, label: str) -> None:
    if os.name != "nt" and (path.stat().st_mode & 0o077):
        raise SystemExit(f"{label} must be private (mode 0600): {path}")


def parse_env_file(path: Path) -> dict[str, str]:
    if not path.is_file():
        raise SystemExit(f"Missing env file: {path}")
    _check_private_mode(path, "Env file")
    values: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if line and not line.startswith("#") and "=" in line:
            name, value = line.removeprefix("export ").split("=", 1)
            values[name.strip()] = value.strip().strip("\"'")
    return values


def upload_secret(account_id: str, worker: str, token: str, name: str, text: str) -> None:
    url = f"https://api.cloudflare.com/client/v4/accounts/{account_id}/workers/scripts/{worker}/secrets"
    payload = json.dumps({"name": name, "text": text, "type": "secret_text"}).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=payload,
        method="PUT",
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
            "User-Agent": "doki-relay-provisioner/1.0",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            body = json.loads(resp.read().decode("utf-8"))
            if not body.get("success"):
                raise SystemExit(f"Cloudflare API rejected secret {name}")
            print(f"{name}: uploaded (HTTP {resp.status})")
    except urllib.error.HTTPError as err:
        raise SystemExit(f"Failed uploading {name}: HTTP {err.code}") from err


def check_live(relay: dict[str, object]) -> int:
    tmdb_host = str(relay.get("tmdbHost") or "").strip()
    danmaku_host = str(relay.get("danmakuHost") or "").strip()
    bgm_root = str(relay.get("bangumiCustomRoot") or "").strip()
    keys = [
        ("personal", str(relay.get("relayKey") or "").strip()),
        ("public", str(relay.get("publicRelayKey") or "").strip()),
    ]
    failed = False
    for label, key in keys:
        if not key:
            print(f"[{label}] missing relay key in .local/doki-relay.json")
            failed = True
            continue
        if tmdb_host:
            req = urllib.request.Request(
                f"https://{tmdb_host}/3/configuration",
                headers={"X-Doki-Relay-Key": key, "X-Doki-No-Cache": "1", "User-Agent": "DokiCheck/1.0"},
            )
            try:
                with urllib.request.urlopen(req, timeout=15) as resp:
                    print(f"[{label}] TMDB /3/configuration -> HTTP {resp.status}")
            except urllib.error.HTTPError as err:
                print(f"[{label}] TMDB /3/configuration -> HTTP {err.code}")
                failed = True
        if danmaku_host:
            req = urllib.request.Request(
                f"https://{danmaku_host}/api/v2/search/episodes?anime=%E8%91%AC%E9%80%81%E7%9A%84%E8%8A%99%E8%8E%89%E8%8E%B2",
                headers={"X-Doki-Relay-Key": key, "X-Doki-No-Cache": "1", "User-Agent": "DokiCheck/1.0"},
            )
            try:
                with urllib.request.urlopen(req, timeout=15) as resp:
                    body = json.loads(resp.read().decode("utf-8"))
                    count = len(body.get("animes") or [])
                    print(f"[{label}] Dandanplay search -> HTTP {resp.status} (animes={count})")
                    if count == 0:
                        failed = True
            except urllib.error.HTTPError as err:
                print(f"[{label}] Dandanplay search -> HTTP {err.code}")
                failed = True
    if bgm_root:
        req = urllib.request.Request(f"https://{bgm_root}/login", headers={"User-Agent": "DokiCheck/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                print(f"[bangumi] {bgm_root}/login -> HTTP {resp.status}")
        except urllib.error.HTTPError as err:
            print(f"[bangumi] {bgm_root}/login -> HTTP {err.code}")
            failed = True
    return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--env-file", type=Path, default=DEFAULT_ENV)
    parser.add_argument("--relay-file", type=Path, default=DEFAULT_RELAY)
    parser.add_argument("--account-id", default=os.environ.get("CLOUDFLARE_ACCOUNT_ID", ""))
    parser.add_argument("--check", action="store_true", help="Only run live non-secret HTTP checks")
    args = parser.parse_args()

    if not args.relay_file.is_file():
        raise SystemExit(f"Missing relay file: {args.relay_file}")
    _check_private_mode(args.relay_file, "Relay file")
    relay = json.loads(args.relay_file.read_text(encoding="utf-8"))

    if args.check:
        return check_live(relay)

    token = os.environ.get("CLOUDFLARE_API_TOKEN", "").strip()
    account_id = args.account_id.strip()
    if not token or not account_id:
        raise SystemExit("Set CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID in environment before running.")

    env_values = parse_env_file(args.env_file)
    worker = str(relay.get("worker") or "doki-relay").strip()
    secrets_map = {
        "TMDB_READ_ACCESS_TOKEN": env_values.get("TMDB_READ_ACCESS_TOKEN", "").strip(),
        "DANDANPLAY_APP_ID": env_values.get("DANDANPLAY_APP_ID", "").strip(),
        "DANDANPLAY_APP_SECRET": env_values.get("DANDANPLAY_APP_SECRET", "").strip(),
        "PUBLIC_RELAY_KEY": str(relay.get("publicRelayKey") or "").strip(),
    }
    missing = [k for k, v in secrets_map.items() if not v]
    if missing:
        raise SystemExit(f"Missing required local secrets: {', '.join(missing)}")

    for name, value in secrets_map.items():
        upload_secret(account_id, worker, token, name, value)

    print("All relay secrets uploaded. Running live verification...")
    return check_live(relay)


if __name__ == "__main__":
    raise SystemExit(main())
