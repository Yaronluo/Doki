#!/usr/bin/env python3
"""Deploy the Doki relay Worker and verify the TMDB company-search endpoint.

This is the option-A deployment path. It reads the existing Worker settings
(compatibility date), rebuilds the script with the local relay bindings and
secrets, and uploads it through the Cloudflare API without echoing any secret.
The `.env` and `.local/doki-relay.json` files must already be private (0600).

Required in `.env` (or the environment):
  CLOUDFLARE_API_TOKEN
  CLOUDFLARE_ACCOUNT_ID
  TMDB_READ_ACCESS_TOKEN
  DANDANPLAY_APP_ID
  DANDANPLAY_APP_SECRET

`--check` only runs the live checks and does not deploy.
"""

from __future__ import annotations

import argparse
import json
import os
import secrets
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_ENV = ROOT / ".env"
DEFAULT_RELAY = ROOT / ".local" / "doki-relay.json"
WORKER_FILE = ROOT / "scripts" / "cloudflare" / "doki-relay-worker.js"
API = "https://api.cloudflare.com/client/v4"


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


def load_relay(path: Path) -> dict[str, object]:
    if not path.is_file():
        raise SystemExit(f"Missing relay file: {path}")
    _check_private_mode(path, "Relay file")
    return json.loads(path.read_text(encoding="utf-8"))


def request_json(url: str, token: str, method: str = "GET", data: bytes | None = None,
                 content_type: str | None = None) -> tuple[int, dict]:
    headers = {
        "Authorization": f"Bearer {token}",
        "User-Agent": "doki-relay-deployer/1.0",
        "Accept": "application/json",
    }
    if content_type:
        headers["Content-Type"] = content_type
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            body = resp.read()
            return resp.status, json.loads(body.decode("utf-8")) if body else {}
    except urllib.error.HTTPError as err:
        body = err.read().decode("utf-8", errors="replace")
        return err.code, {"error": body[:2000]}


def worker_settings(account: str, worker: str, token: str) -> dict:
    status, body = request_json(
        f"{API}/accounts/{account}/workers/scripts/{worker}/settings", token
    )
    if status != 200 or not body.get("success"):
        raise SystemExit(f"Could not read Worker settings (HTTP {status}): {body.get('error', '')}")
    return body.get("result") or {}


def deploy(account: str, worker: str, token: str, relay: dict, env: dict) -> None:
    settings = worker_settings(account, worker, token)
    compatibility_date = str(
        settings.get("compatibility_date") or settings.get("compatibilityDate") or "2026-12-01"
    )

    bindings: list[dict] = []

    def plain(name: str, value: object) -> None:
        text = str(value or "").strip()
        if text:
            bindings.append({"type": "plain_text", "name": name, "text": text})

    def secret(name: str, value: str | None) -> None:
        text = (value or "").strip()
        if not text:
            raise SystemExit(f"Missing local value for {name}")
        bindings.append({"type": "secret_text", "name": name, "text": text})

    plain("TMDB_HOST", relay.get("tmdbHost"))
    plain("DANDAN_HOST", relay.get("danmakuHost"))
    plain("BGM_ROOT_HOST", relay.get("bangumiCustomRoot"))
    secret("RELAY_KEY", str(relay.get("relayKey") or ""))
    secret("PUBLIC_RELAY_KEY", str(relay.get("publicRelayKey") or ""))
    secret("TMDB_READ_ACCESS_TOKEN", env.get("TMDB_READ_ACCESS_TOKEN"))
    secret("DANDANPLAY_APP_ID", env.get("DANDANPLAY_APP_ID"))
    secret("DANDANPLAY_APP_SECRET", env.get("DANDANPLAY_APP_SECRET"))

    metadata = {
        "main_module": "worker.js",
        "compatibility_date": compatibility_date,
        "bindings": bindings,
    }
    script = WORKER_FILE.read_bytes()
    boundary = "----DokiRelay" + secrets.token_hex(12)
    parts: list[bytes] = []

    def field(name: str, value: bytes, content_type: str, filename: str | None = None) -> None:
        disposition = f'form-data; name="{name}"'
        if filename:
            disposition += f'; filename="{filename}"'
        parts.append(f"--{boundary}\r\n".encode())
        parts.append(f"Content-Disposition: {disposition}\r\n".encode())
        parts.append(f"Content-Type: {content_type}\r\n\r\n".encode())
        parts.append(value)
        parts.append(b"\r\n")

    field("metadata", json.dumps(metadata, separators=(",", ":")).encode(), "application/json")
    field("worker.js", script, "application/javascript+module", "worker.js")
    parts.append(f"--{boundary}--\r\n".encode())
    body = b"".join(parts)

    status, result = request_json(
        f"{API}/accounts/{account}/workers/scripts/{worker}",
        token,
        method="PUT",
        data=body,
        content_type=f"multipart/form-data; boundary={boundary}",
    )
    if status != 200 or not result.get("success"):
        raise SystemExit(f"Worker upload failed (HTTP {status}): {result.get('error', '')}")
    print(f"Worker uploaded: {worker} (compatibility_date={compatibility_date})")


def live_check(relay: dict) -> int:
    host = str(relay.get("tmdbHost") or "").strip()
    key = str(relay.get("relayKey") or "").strip()
    if not host or not key:
        raise SystemExit("Missing tmdbHost/relayKey in .local/doki-relay.json")
    headers = {
        "X-Doki-Relay-Key": key,
        "X-Doki-No-Cache": "1",
        "User-Agent": "DokiRelayCheck/1.0",
        "Accept": "application/json",
    }

    def get(path: str) -> tuple[int, dict | None, str]:
        req = urllib.request.Request(f"https://{host}{path}", headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                body = resp.read().decode("utf-8", errors="replace")
                try:
                    return resp.status, json.loads(body), ""
                except json.JSONDecodeError:
                    return resp.status, None, body[:300]
        except urllib.error.HTTPError as err:
            return err.code, None, err.read().decode("utf-8", errors="replace")[:300]

    failed = False
    status, body, error = get("/3/configuration")
    print(f"TMDB /3/configuration -> HTTP {status}")
    if status != 200:
        failed = True
        if error:
            print(f"  {error}")

    query = urllib.parse.urlencode({"query": "Kyoto Animation", "language": "zh-CN"})
    status, body, error = get(f"/3/search/company?{query}")
    print(f"TMDB /3/search/company -> HTTP {status}")
    if status != 200 or not body:
        failed = True
        if error:
            print(f"  {error}")
    else:
        results = body.get("results") or []
        with_logo = next((x for x in results if x.get("logo_path")), None)
        print(f"  results={len(results)} first_logo={with_logo.get('name') if with_logo else 'none'}")
        if not with_logo:
            failed = True
    return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--env-file", type=Path, default=DEFAULT_ENV)
    parser.add_argument("--relay-file", type=Path, default=DEFAULT_RELAY)
    parser.add_argument("--account-id", default="")
    parser.add_argument("--check", action="store_true", help="Only run the live checks")
    args = parser.parse_args()

    relay = load_relay(args.relay_file)
    env = parse_env_file(args.env_file)
    if args.check:
        return live_check(relay)

    token = (env.get("CLOUDFLARE_API_TOKEN") or os.environ.get("CLOUDFLARE_API_TOKEN") or "").strip()
    account = (args.account_id or env.get("CLOUDFLARE_ACCOUNT_ID")
               or os.environ.get("CLOUDFLARE_ACCOUNT_ID") or "").strip()
    if not token or not account:
        raise SystemExit("Set CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID in .env before deploying.")
    worker = str(relay.get("worker") or "doki-relay").strip()
    deploy(account, worker, token, relay, env)
    return live_check(relay)


if __name__ == "__main__":
    raise SystemExit(main())
