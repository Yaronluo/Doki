#!/usr/bin/env python3
"""Scan env-gated opt-in XCTest cases and keep scripts/*-opt-in-tests.txt synchronized."""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]

ENV_GATE_RE = re.compile(
    r"DOKI_LIVE_UI|DOKI_LIVE_ACCOUNT|DOKI_AUTH_RELEASE_UI|DOKI_SOURCE_AUDIT|"
    r"DOKI_ENHANCE_LIVE|DOKI_RELIABILITY_LIVE|DOKI_SOURCE_QUALITY_LIVE|DOKI_CANDIDATE_SURVEY"
)

LANE_CONFIG = {
    "tv": {
        "file": ROOT / "scripts/tv-opt-in-tests.txt",
        "header": (
            "# Env-gated live/network/playback tests excluded by:",
            "#   scripts/tv-lane.sh --task <id> verify --skip-opt-in -- -only-testing:DokiTVTests",
            "# Auto-synced by: python3 scripts/sync-opt-in-tests.py --write",
        ),
        "targets": [
            (ROOT / "App/tvOSTests", "DokiTVTests"),
            (ROOT / "App/tvOSUITests", "DokiTVUITests"),
        ],
    },
    "ios": {
        "file": ROOT / "scripts/ios-opt-in-tests.txt",
        "header": (
            "# Env-gated live/network/playback tests excluded by:",
            "#   scripts/ios-lane.sh --task <id> verify --skip-opt-in -- -only-testing:DokiiOSUITests",
            "# Auto-synced by: python3 scripts/sync-opt-in-tests.py --write",
        ),
        "targets": [
            (ROOT / "App/iOSTests", "DokiiOSTests"),
            (ROOT / "App/iOSUITests", "DokiiOSUITests"),
        ],
    },
    "mac": {
        "file": ROOT / "scripts/mac-opt-in-tests.txt",
        "header": (
            "# Env-gated live/network/playback tests excluded by:",
            "#   scripts/mac-lane.sh --task <id> verify --skip-opt-in -- -only-testing:DokiMacTests",
            "# Auto-synced by: python3 scripts/sync-opt-in-tests.py --write",
        ),
        "targets": [
            (ROOT / "App/macOSTests", "DokiMacTests"),
            (ROOT / "App/macOSUITests", "DokiMacUITests"),
        ],
    },
}


def extract_block(lines: list[str], start: int) -> tuple[str, int]:
    depth = 0
    started = False
    collected: list[str] = []
    idx = start
    while idx < len(lines):
        line = lines[idx]
        collected.append(line)
        for ch in line:
            if ch == "{":
                depth += 1
                started = True
            elif ch == "}":
                depth -= 1
        if started and depth == 0:
            break
        idx += 1
    return "\n".join(collected), idx


def scan_target(directory: pathlib.Path, target_name: str) -> list[str]:
    if not directory.is_dir():
        return []
    found: set[str] = set()
    for swift_file in sorted(directory.rglob("*.swift")):
        lines = swift_file.read_text(encoding="utf-8", errors="ignore").splitlines()
        idx = 0
        while idx < len(lines):
            cls_match = re.match(r"^\s*(?:final\s+)?class\s+(\w+)\s*:\s*XCTestCase\b", lines[idx])
            if not cls_match:
                idx += 1
                continue
            cls_name = cls_match.group(1)
            cls_body, cls_end = extract_block(lines, idx)
            cls_lines = cls_body.splitlines()

            # Detect class-level env-gated skip inside setUpWithError / setUp
            class_gated = False
            j = 0
            while j < len(cls_lines):
                if re.match(r"^\s*override\s+func\s+setUp(?:WithError)?\s*\(", cls_lines[j]):
                    setup_body, j = extract_block(cls_lines, j)
                    if "XCTSkip" in setup_body and (
                        ENV_GATE_RE.search(setup_body) or "ProcessInfo.processInfo.environment" in setup_body
                    ):
                        class_gated = True
                j += 1

            # Also check helper methods in the class that gate on DOKI_LIVE_* / XCTSkipUnless
            helper_gated_names: set[str] = set()
            j = 0
            while j < len(cls_lines):
                hm = re.match(r"^\s*(?:private\s+|fileprivate\s+)?func\s+([a-z]\w*)\s*\(", cls_lines[j])
                if hm and not hm.group(1).startswith("test"):
                    hbody, j = extract_block(cls_lines, j)
                    if "XCTSkip" in hbody and (
                        ENV_GATE_RE.search(hbody) or "ProcessInfo.processInfo.environment" in hbody
                    ):
                        helper_gated_names.add(hm.group(1))
                j += 1

            j = 0
            while j < len(cls_lines):
                fm = re.match(r"^\s*(?:@MainActor\s+)?func\s+(test\w+)\s*\(", cls_lines[j])
                if fm:
                    method = fm.group(1)
                    body, j = extract_block(cls_lines, j)
                    direct_env_skip = (
                        "XCTSkip" in body
                        and (
                            ENV_GATE_RE.search(body) is not None
                            or "ProcessInfo.processInfo.environment" in body
                            or "opt-in" in body.lower()
                        )
                    )
                    calls_helper = any(f"{h}(" in body for h in helper_gated_names)
                    if class_gated or direct_env_skip or calls_helper:
                        found.add(f"{target_name}/{cls_name}/{method}")
                j += 1
            idx = cls_end + 1
    return sorted(found)


def expected_entries(lane: str) -> list[str]:
    entries: list[str] = []
    for directory, target_name in LANE_CONFIG[lane]["targets"]:
        entries.extend(scan_target(directory, target_name))
    return sorted(set(entries))


def format_file(lane: str, entries: list[str]) -> str:
    header = "\n".join(LANE_CONFIG[lane]["header"])
    return header + "\n" + "\n".join(entries) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="exit nonzero if any opt-in list is out of sync")
    parser.add_argument("--write", action="store_true", help="rewrite scripts/{tv,ios,mac}-opt-in-tests.txt")
    args = parser.parse_args()
    if not args.check and not args.write:
        args.check = True

    errors: list[str] = []
    for lane in ("tv", "ios", "mac"):
        entries = expected_entries(lane)
        target_file = LANE_CONFIG[lane]["file"]
        expected_text = format_file(lane, entries)
        if args.write:
            target_file.write_text(expected_text, encoding="utf-8")
            print(f"WROTE {target_file.relative_to(ROOT)}: {len(entries)} opt-in tests")
        else:
            if not target_file.is_file():
                errors.append(f"missing {target_file.relative_to(ROOT)}")
                continue
            current = [
                line.strip()
                for line in target_file.read_text(encoding="utf-8").splitlines()
                if line.strip() and not line.strip().startswith("#")
            ]
            if sorted(set(current)) != entries:
                missing = sorted(set(entries) - set(current))
                extra = sorted(set(current) - set(entries))
                errors.append(
                    f"{target_file.relative_to(ROOT)} out of sync "
                    f"(missing={len(missing)}, extra={len(extra)}): "
                    f"run python3 scripts/sync-opt-in-tests.py --write"
                )
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    if not args.write:
        print("PASS: tv/ios/mac opt-in test lists match code.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
