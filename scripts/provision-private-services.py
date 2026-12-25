#!/usr/bin/env python3
"""Provision a personal Debug install from existing local and home-server secrets."""

import argparse
import json
import os
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
PAYLOAD_NAME = ".doki-private-services.json"
SERVICES = {
    "tmdb": "TMDB_READ_ACCESS_TOKEN",
    "dandanID": "DANDANPLAY_APP_ID",
    "dandanSecret": "DANDANPLAY_APP_SECRET",
}


def env_values(text):
    result = {}
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if line and not line.startswith("#") and "=" in line:
            name, value = line.removeprefix("export ").split("=", 1)
            result[name.strip()] = value.strip().strip("\"'")
    return result


def write_private(path, payload):
    fd = os.open(path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "w") as file:
        json.dump(payload, file)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sync-host", required=True, help="Known SSH host of the home SyncServer")
    parser.add_argument("--sync-url", required=True, help="Device-reachable SyncServer URL, e.g. https://sync.example.com")
    parser.add_argument("--mac", action="store_true")
    parser.add_argument("--iphone", help="Paired iPhone device identifier")
    parser.add_argument("--tv", help="Paired Apple TV device identifier")
    args = parser.parse_args()
    if not any((args.mac, args.iphone, args.tv)):
        parser.error("Select at least one personal Debug install.")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._@:\-]*", args.sync_host):
        parser.error("Invalid SSH host.")
    local = ROOT / ".env"
    if not local.is_file() or local.stat().st_mode & 0o077:
        parser.error("Existing .env must be private (mode 0600).")
    values = env_values(local.read_text())
    remote = subprocess.run(
        ["ssh", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", args.sync_host,
         "sudo -n cat /etc/doki-sync/sync.env 2>/dev/null || "
         "sudo -n cat /opt/doki-sync/sync.env 2>/dev/null || "
         "cat /opt/doki-sync/sync.env"],
        check=True, capture_output=True, text=True, timeout=12,
    )
    payload = {field: values.get(name, "") for field, name in SERVICES.items()}
    payload.update(serverURL=args.sync_url, token=env_values(remote.stdout).get("DOKI_SYNC_TOKEN", ""))
    if not all(payload.values()):
        parser.error("A required service credential is missing.")
    scratch = ROOT / ".local"
    scratch.mkdir(exist_ok=True)
    if args.mac:
        directory = Path.home() / "Library/Caches/com.doki.mac"
        directory.mkdir(mode=0o700, exist_ok=True, parents=True)
        write_private(directory / PAYLOAD_NAME, payload)
        print("Mac package staged for import on the next normal launch.")

    failed = False
    with TemporaryDirectory(prefix="private-service-provision-", dir=scratch) as temporary:
        bundle = Path(temporary) / PAYLOAD_NAME
        write_private(bundle, payload)
        for name, device, identifier in (("iPhone", args.iphone, "com.doki.ios"), ("Apple TV", args.tv, "com.doki.tv")):
            if not device:
                continue
            destination = f"Library/Caches/{identifier}/{PAYLOAD_NAME}"
            result = subprocess.run(
                ["xcrun", "devicectl", "device", "copy", "to", "--device", device,
                 "--domain-type", "appDataContainer", "--domain-identifier", identifier,
                 "--source", str(bundle), "--destination", destination],
                capture_output=True, text=True, timeout=45,
            )
            failed |= result.returncode != 0
            print(f"{name}: {'staged for import on the next normal launch' if result.returncode == 0 else 'transfer failed'}")
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
