#!/usr/bin/env python3
"""Embed obfuscated build-time relay configuration for Apple targets without logging secrets."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import secrets
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_BUILD_CONFIG = ROOT / ".local" / "build-config.json"
LEGACY_RELAY_CONFIG = ROOT / ".local" / "doki-relay.json"
OUTPUT_FILENAME = "DokiBuiltInConfig.bin"

MAGIC = b"DKBC"
FORMAT_VERSION = b"\x01"
SALT_LENGTH = 32
PEPPER = b"doki-built-in-config-v1-keystream-pepper"

VALID_PROFILES = ("auto", "none", "personal", "friends", "public")
FORBIDDEN_PUBLIC_KEYS = (
    "progressSyncServerURL",
    "progressSyncToken",
    "bangumiToken",
    "tmdbToken",
    "tmdb",
    "dandanID",
    "dandanSecret",
    "TMDB_READ_ACCESS_TOKEN",
    "DANDANPLAY_APP_ID",
    "DANDANPLAY_APP_SECRET",
)


def xor_transform(payload: bytes, salt: bytes) -> bytes:
    out = bytearray(len(payload))
    block_index = 0
    key_block = b""
    offset = 32
    for idx, byte in enumerate(payload):
        if offset >= len(key_block):
            key_block = hashlib.sha256(
                salt + PEPPER + struct.pack(">I", block_index)
            ).digest()
            block_index += 1
            offset = 0
        out[idx] = byte ^ key_block[offset]
        offset += 1
    return bytes(out)


def encode_envelope(payload_obj: dict[str, object], salt: bytes | None = None) -> bytes:
    if salt is None:
        salt = secrets.token_bytes(SALT_LENGTH)
    elif len(salt) != SALT_LENGTH:
        raise ValueError(f"salt must be {SALT_LENGTH} bytes")
    raw_json = json.dumps(payload_obj, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return MAGIC + FORMAT_VERSION + salt + xor_transform(raw_json, salt)


def decode_envelope(blob: bytes) -> dict[str, object]:
    header_len = len(MAGIC) + 1 + SALT_LENGTH
    if len(blob) <= header_len or blob[:4] != MAGIC or blob[4:5] != FORMAT_VERSION:
        raise ValueError("Invalid built-in config envelope")
    salt = blob[5 : 5 + SALT_LENGTH]
    plaintext = xor_transform(blob[header_len:], salt)
    return json.loads(plaintext.decode("utf-8"))


def clean_optional_str(value: object) -> str | None:
    if not isinstance(value, str):
        return None
    trimmed = value.strip()
    return trimmed if trimmed else None


def load_source_document(config_path: Path | None) -> tuple[dict[str, object], bool]:
    if config_path is not None:
        if not config_path.is_file():
            return {}, False
        if config_path.stat().st_mode & 0o077:
            print(f"warning: build config {config_path} should have mode 0600.", file=sys.stderr)
        return json.loads(config_path.read_text(encoding="utf-8")), False

    env_path = clean_optional_str(os.environ.get("DOKI_BUILD_CONFIG"))
    if env_path is not None:
        p = Path(env_path)
        if not p.is_file():
            raise SystemExit(f"DOKI_BUILD_CONFIG does not exist: {p}")
        if p.stat().st_mode & 0o077:
            print(f"warning: build config {p} should have mode 0600.", file=sys.stderr)
        return json.loads(p.read_text(encoding="utf-8")), False

    if DEFAULT_BUILD_CONFIG.is_file():
        if DEFAULT_BUILD_CONFIG.stat().st_mode & 0o077:
            print(f"warning: build config {DEFAULT_BUILD_CONFIG} should have mode 0600.", file=sys.stderr)
        return json.loads(DEFAULT_BUILD_CONFIG.read_text(encoding="utf-8")), False

    if LEGACY_RELAY_CONFIG.is_file():
        if LEGACY_RELAY_CONFIG.stat().st_mode & 0o077:
            print(f"warning: relay config {LEGACY_RELAY_CONFIG} should have mode 0600.", file=sys.stderr)
        return json.loads(LEGACY_RELAY_CONFIG.read_text(encoding="utf-8")), True

    return {}, False


def resolve_profile_section(doc: dict[str, object], is_legacy_relay: bool, requested_profile: str) -> tuple[str, dict[str, object]]:
    profile = requested_profile.strip().lower() or "auto"
    if profile not in VALID_PROFILES:
        raise SystemExit(f"Invalid DOKI_BUILD_PROFILE '{requested_profile}'; expected one of {VALID_PROFILES}")

    if profile == "auto":
        if is_legacy_relay:
            profile = "personal"
        else:
            default_profile = clean_optional_str(doc.get("defaultProfile"))
            if default_profile in ("none", "personal", "friends", "public"):
                profile = default_profile
            elif isinstance(doc.get("profiles"), dict) and doc["profiles"]:
                profile = "personal"
            else:
                profile = "none"

    if profile == "none" or not doc:
        return "none", {}

    if is_legacy_relay:
        if profile != "personal":
            return profile, {}
        section = {
            "tmdbRelayHost": doc.get("tmdbHost"),
            "tmdbRelayKey": doc.get("relayKey"),
            "danmakuRelayHost": doc.get("danmakuHost"),
            "danmakuRelayKey": doc.get("relayKey"),
            "bangumiCustomRoot": doc.get("bangumiCustomRoot"),
        }
        return "personal", section

    profiles = doc.get("profiles")
    if isinstance(profiles, dict):
        raw_section = profiles.get(profile)
        return profile, raw_section if isinstance(raw_section, dict) else {}

    # Flat config document fallback.
    return profile, doc


def build_payload(profile: str, section: dict[str, object]) -> dict[str, object] | None:
    if profile == "none" or not section:
        return None

    if profile == "public":
        for forbidden in FORBIDDEN_PUBLIC_KEYS:
            val = section.get(forbidden)
            if isinstance(val, str) and val.strip():
                raise SystemExit(
                    f"Refusing public build: forbidden private key '{forbidden}' is set in public profile."
                )

    tmdb_host = clean_optional_str(section.get("tmdbRelayHost"))
    tmdb_key = clean_optional_str(section.get("tmdbRelayKey"))
    danmaku_host = clean_optional_str(section.get("danmakuRelayHost"))
    danmaku_key = clean_optional_str(section.get("danmakuRelayKey"))
    bgm_root = clean_optional_str(section.get("bangumiCustomRoot"))
    default_sub_url = clean_optional_str(section.get("defaultSourceSubscriptionURL"))
    default_sub_name = clean_optional_str(section.get("defaultSourceSubscriptionName"))

    sync_url: str | None = None
    sync_token: str | None = None
    if profile == "personal":
        raw_url = clean_optional_str(section.get("progressSyncServerURL"))
        raw_token = clean_optional_str(section.get("progressSyncToken"))
        if raw_url and raw_token:
            sync_url = raw_url
            sync_token = raw_token

    if not any((tmdb_host, danmaku_host, bgm_root, sync_url, default_sub_url)):
        return None

    payload: dict[str, object] = {"profile": profile}
    if tmdb_host:
        payload["tmdbRelayHost"] = tmdb_host
        if tmdb_key:
            payload["tmdbRelayKey"] = tmdb_key
    if danmaku_host:
        payload["danmakuRelayHost"] = danmaku_host
        if danmaku_key:
            payload["danmakuRelayKey"] = danmaku_key
    if bgm_root:
        payload["bangumiCustomRoot"] = bgm_root
    if sync_url and sync_token:
        payload["progressSyncServerURL"] = sync_url
        payload["progressSyncToken"] = sync_token
    if default_sub_url:
        payload["defaultSourceSubscriptionURL"] = default_sub_url
        if default_sub_name:
            payload["defaultSourceSubscriptionName"] = default_sub_name
    return payload


def default_output_path() -> Path:
    target_dir = os.environ.get("TARGET_BUILD_DIR", "").strip()
    res_folder = os.environ.get("UNLOCALIZED_RESOURCES_FOLDER_PATH", "").strip()
    if not target_dir or not res_folder:
        raise SystemExit("TARGET_BUILD_DIR and UNLOCALIZED_RESOURCES_FOLDER_PATH are required without --output.")
    return Path(target_dir) / res_folder / OUTPUT_FILENAME


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", default=os.environ.get("DOKI_BUILD_PROFILE", "auto"))
    parser.add_argument("--config", type=Path, default=None)
    parser.add_argument("--output", type=Path, default=None)
    args = parser.parse_args()

    destination = args.output if args.output is not None else default_output_path()
    doc, is_legacy_relay = load_source_document(args.config)
    profile, section = resolve_profile_section(doc, is_legacy_relay, args.profile)
    payload = build_payload(profile, section)

    if payload is None:
        destination.unlink(missing_ok=True)
        print(f"No built-in relay config embedded (profile={profile}).")
        return 0

    if destination.is_file() and (destination.stat().st_mode & 0o777) == 0o600:
        try:
            if decode_envelope(destination.read_bytes()) == payload:
                print(
                    "Up-to-date Doki built-in relay config "
                    f"(profile={profile}, "
                    f"tmdb={'yes' if 'tmdbRelayHost' in payload else 'no'}, "
                    f"danmaku={'yes' if 'danmakuRelayHost' in payload else 'no'}, "
                    f"bgmRoot={'yes' if 'bangumiCustomRoot' in payload else 'no'}, "
                    f"sync={'yes' if 'progressSyncServerURL' in payload else 'no'}, "
                    f"sourceSub={'yes' if 'defaultSourceSubscriptionURL' in payload else 'no'})."
                )
                return 0
        except (OSError, ValueError, json.JSONDecodeError):
            pass

    encoded = encode_envelope(payload)
    destination.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = destination.with_suffix(".bin.tmp")
    tmp_path.unlink(missing_ok=True)
    fd = os.open(tmp_path, os.O_CREAT | os.O_WRONLY | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "wb") as handle:
        handle.write(encoded)
    os.replace(tmp_path, destination)
    os.chmod(destination, 0o600)

    print(
        "Embedded Doki built-in relay config "
        f"(profile={profile}, "
        f"tmdb={'yes' if 'tmdbRelayHost' in payload else 'no'}, "
        f"danmaku={'yes' if 'danmakuRelayHost' in payload else 'no'}, "
        f"bgmRoot={'yes' if 'bangumiCustomRoot' in payload else 'no'}, "
        f"sync={'yes' if 'progressSyncServerURL' in payload else 'no'}, "
        f"sourceSub={'yes' if 'defaultSourceSubscriptionURL' in payload else 'no'})."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
