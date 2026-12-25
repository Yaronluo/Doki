#!/usr/bin/env python3
"""Build and validate an external Doki source aggregation JSON from a standalone rules directory.

Doki no longer bundles real streaming site rules inside the main repository or app binaries.
Use this tool against your external rules folder (for example `.local/exported-sources/rules`
or a separate Git repository) to produce a hostable HTTPS aggregation JSON file.
"""
import argparse
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
VALID_FACTORIES = ("web-selector", "anime1-native", "xifan-next-native", "maccms-json-api")
FORBIDDEN_KEYS = ('"authorization"', '"appsecret"', '"password"')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source-dir",
        type=pathlib.Path,
        default=ROOT / ".local/exported-sources/rules",
        help="Directory containing individual site rule *.json files.",
    )
    parser.add_argument(
        "--output",
        type=pathlib.Path,
        default=ROOT / ".local/exported-sources/doki-sources.json",
        help="Output aggregated subscription JSON path.",
    )
    parser.add_argument("--name", default="Doki 聚合片源", help="Catalog display name.")
    parser.add_argument("--check", action="store_true", help="Verify output matches source-dir without writing.")
    args = parser.parse_args()

    if not args.source_dir.is_dir():
        print(f"SKIP: source directory not found ({args.source_dir}); main repo ships zero bundled site rules.")
        return 0

    rules = []
    ids: set[str] = set()
    for file in sorted(args.source_dir.glob("*.json")):
        rule = json.loads(file.read_text(encoding="utf-8"))
        identity = (rule.get("stableID") or rule.get("id") or "").strip()
        assert identity and identity not in ids, f"Missing or duplicate stableID/id in {file}"
        assert rule.get("factoryId") in VALID_FACTORIES, f"Unsupported factoryId in {file}"
        serialized = json.dumps(rule, ensure_ascii=False).lower()
        assert all(key not in serialized for key in FORBIDDEN_KEYS), f"Forbidden credential key in {file}"
        ids.add(identity)
        rules.append(rule)

    assert 0 < len(rules) <= 150, f"Expected 1..150 rules, got {len(rules)}"
    body = json.dumps({"name": args.name, "version": 1, "rules": rules}, ensure_ascii=False, indent=2) + "\n"

    if args.check:
        assert args.output.is_file() and args.output.read_text(encoding="utf-8") == body, (
            f"Run python3 scripts/build-source-catalog.py --source-dir {args.source_dir} --output {args.output}"
        )
        status = "matches"
    elif not args.output.exists() or args.output.read_text(encoding="utf-8") != body:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(body, encoding="utf-8")
        status = "generated"
    else:
        status = "up-to-date"

    print(f"PASS: {len(rules)} external rules; catalog {status} ({args.output})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
