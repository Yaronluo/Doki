#!/usr/bin/env python3
"""Rename xcresulttool-exported attachments using manifest.json."""
import json
from pathlib import Path
import re
import sys

UUID_SUFFIX = re.compile(r"_0_[0-9A-Fa-f-]+(?=\.[A-Za-z0-9]+$)")


def readable_name(name: str) -> str:
    return UUID_SUFFIX.sub("", name)


def rename_exported(directory: Path) -> list[tuple[str, str]]:
    manifest = directory / "manifest.json"
    if not manifest.is_file():
        raise ValueError(f"missing {manifest}")
    groups = json.loads(manifest.read_text())
    renamed = []
    for group in groups:
        for attachment in group.get("attachments", []):
            source = directory / attachment["exportedFileName"]
            target = directory / readable_name(attachment["suggestedHumanReadableName"])
            if not source.is_file() or (target.exists() and target != source):
                continue
            source.rename(target)
            renamed.append((attachment["exportedFileName"], target.name))
    return renamed


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: xcresult_attachments.py <export-dir>", file=sys.stderr)
        return 2
    directory = Path(sys.argv[1]).resolve()
    if not directory.is_dir():
        print(f"not a directory: {directory}", file=sys.stderr)
        return 2
    for source, target in rename_exported(directory):
        print(f"{source} -> {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
