#!/usr/bin/env python3
"""Build the bundled Bangumi alias seed used by catalog search.

The upstream data is bangumi-data (CC BY 4.0), the same public dataset already
used for broadcast times. Only titles that carry a numeric `bangumi` site ID are
kept. The generated JSON is a build artifact: search normalizes these names at
runtime, so it stores display spellings rather than pre-folded keys.

Examples:
  python3 scripts/build-alias-seed.py --write
  python3 scripts/build-alias-seed.py --input /tmp/bangumi-data.json --write
  python3 scripts/build-alias-seed.py --check
"""

from __future__ import annotations

import argparse
import json
import sys
import unicodedata
import urllib.request
from datetime import date
from pathlib import Path

SOURCE_URL = "https://raw.githubusercontent.com/bangumi-data/bangumi-data/master/dist/data.json"
OUTPUT = Path("Packages/DokiCore/Sources/DokiCore/Resources/SubjectAliasSeed.json")


def simple_key(value: str) -> str:
    folded = unicodedata.normalize("NFKC", value).casefold()
    return "".join(ch for ch in folded if ch.isalnum())


def names_for(item: dict) -> list[str]:
    raw: list[str] = []
    title = item.get("title")
    if isinstance(title, str):
        raw.append(title)
    translations = item.get("titleTranslate")
    if isinstance(translations, dict):
        # Keep the source's language order stable so generated diffs are small.
        for language in ("en", "zh-Hans", "zh-Hant"):
            value = translations.get(language)
            if isinstance(value, str):
                raw.append(value)
            elif isinstance(value, list):
                raw.extend(v for v in value if isinstance(v, str))
    seen: set[str] = set()
    result: list[str] = []
    for value in raw:
        name = " ".join(value.split()).strip()
        if not name or len(name) > 200:
            continue
        key = simple_key(name)
        if not key or key in seen:
            continue
        seen.add(key)
        result.append(name)
    return result


def bangumi_id(item: dict) -> int | None:
    for site in item.get("sites") or []:
        if not isinstance(site, dict) or site.get("site") != "bangumi":
            continue
        try:
            value = int(str(site.get("id", "")))
        except (TypeError, ValueError):
            continue
        if value > 0:
            return value
    return None


def load_source(path: str | None) -> dict:
    if path:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    request = urllib.request.Request(SOURCE_URL, headers={"User-Agent": "DokiAliasSeed/1.0"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.loads(response.read().decode("utf-8"))


def build(source: dict, source_date: str) -> dict:
    entries: dict[int, list[str]] = {}
    for item in source.get("items") or []:
        if not isinstance(item, dict):
            continue
        identifier = bangumi_id(item)
        if identifier is None:
            continue
        names = names_for(item)
        if names:
            entries[identifier] = names
    return {
        "source": "bangumi-data",
        "sourceURL": "https://github.com/bangumi-data/bangumi-data",
        "sourceDate": source_date,
        "license": "CC BY 4.0",
        "count": len(entries),
        "entries": {str(key): entries[key] for key in sorted(entries)},
    }


def write(payload: dict, output: Path) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    lines = ["{"]
    for field in ("source", "sourceURL", "sourceDate", "license", "count"):
        lines.append(f'  "{field}": {json.dumps(payload[field], ensure_ascii=False)},')
    lines.append('  "entries": {')
    identifiers = sorted(payload["entries"], key=lambda value: int(value))
    for index, identifier in enumerate(identifiers):
        suffix = "," if index + 1 < len(identifiers) else ""
        value = json.dumps(payload["entries"][identifier], ensure_ascii=False, separators=(", ", ": "))
        lines.append(f'    "{identifier}": {value}{suffix}')
    lines.extend(["  }", "}"])
    output.write_text("\n".join(lines) + "\n", encoding="utf-8")


def check(output: Path) -> int:
    if not output.exists():
        print(f"missing {output}", file=sys.stderr)
        return 1
    try:
        payload = json.loads(output.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        print(f"invalid {output}: {error}", file=sys.stderr)
        return 1
    entries = payload.get("entries")
    if not isinstance(entries, dict) or not entries:
        print("entries are missing", file=sys.stderr)
        return 1
    if payload.get("license") != "CC BY 4.0" or payload.get("source") != "bangumi-data":
        print("source/license metadata is missing", file=sys.stderr)
        return 1
    expected = payload.get("count")
    if expected != len(entries):
        print(f"count mismatch: metadata={expected} actual={len(entries)}", file=sys.stderr)
        return 1
    # Stable samples from the real upstream feed. They protect the runtime
    # path from a truncated or wrongly filtered seed.
    for identifier, expected_name in (("1424", "K-ON!"), ("127563", "One Punch Man")):
        names = entries.get(identifier)
        if not isinstance(names, list) or expected_name not in names:
            print(f"sample {identifier}/{expected_name} is missing", file=sys.stderr)
            return 1
    print(f"ok: {len(entries)} entries, sourceDate={payload.get('sourceDate')}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", help="read a local bangumi-data dist/data.json")
    parser.add_argument("--output", type=Path, default=OUTPUT)
    parser.add_argument("--source-date", default=date.today().isoformat())
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--write", action="store_true", help="regenerate the bundled seed")
    mode.add_argument("--check", action="store_true", help="validate the bundled seed")
    args = parser.parse_args()

    if args.check:
        return check(args.output)
    if not args.write:
        parser.error("choose --write or --check")
    source = load_source(args.input)
    payload = build(source, args.source_date)
    write(payload, args.output)
    print(f"wrote {args.output} ({payload['count']} entries)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
