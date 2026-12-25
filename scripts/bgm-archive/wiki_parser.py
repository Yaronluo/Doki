"""Pure-stdlib parser for Bangumi Wiki {{Infobox ...}} strings.

Produces the same structured JSON array returned by Bangumi's public /v0 API:
    [{"key": "中文名", "value": "..."}, {"key": "别名", "value": [{"k": "...", "v": "..."}]}]
"""

from __future__ import annotations

import re
from typing import Any


_FIELD_RE = re.compile(r"^\|([^=]+?)=(.*)$")
_BRACKET_RE = re.compile(r"^\[(.*)\]$")
_EPS_INT_RE = re.compile(r"(\d+)")


def parse_infobox(raw: str | None) -> list[dict[str, Any]]:
    """Parse raw Bangumi wiki infobox text into /v0 API infobox items."""
    if not raw or not isinstance(raw, str):
        return []
    text = raw.replace("\r\n", "\n").replace("\r", "\n")
    lines = text.split("\n")
    items: list[dict[str, Any]] = []
    idx = 0
    total = len(lines)

    while idx < total:
        line = lines[idx].strip()
        idx += 1
        if not line.startswith("|"):
            continue
        match = _FIELD_RE.match(line)
        if not match:
            continue
        key = match.group(1).strip()
        val = match.group(2).strip()
        if not key:
            continue

        if val == "{":
            pairs: list[dict[str, str]] = []
            while idx < total:
                sub = lines[idx].strip()
                idx += 1
                if sub == "}" or sub.startswith("}}"):
                    break
                if not sub:
                    continue
                bmatch = _BRACKET_RE.match(sub)
                inner = bmatch.group(1).strip() if bmatch else sub
                if not inner:
                    continue
                if "|" in inner:
                    sub_k, sub_v = inner.split("|", 1)
                    sub_k = sub_k.strip()
                    sub_v = sub_v.strip()
                    if sub_v:
                        entry: dict[str, str] = {"v": sub_v}
                        if sub_k:
                            entry["k"] = sub_k
                        pairs.append(entry)
                else:
                    pairs.append({"v": inner})
            if pairs:
                items.append({"key": key, "value": pairs})
        else:
            if val.endswith("}}"):
                val = val[:-2].strip()
            if val:
                items.append({"key": key, "value": val})

    return items


def extract_infobox_aliases(infobox: list[dict[str, Any]]) -> list[str]:
    """Extract normalized alias strings for search indexing."""
    alias_keys = {
        "别名",
        "別名",
        "中文名",
        "简体中文名",
        "第二中文名",
        "英文名",
        "英文简写",
        "日文名",
        "罗马字",
        "罗马音",
        "昵称",
        "alias",
        "Alias",
    }
    seen: set[str] = set()
    result: list[str] = []
    for item in infobox:
        if item.get("key") not in alias_keys:
            continue
        val = item.get("value")
        candidates: list[str] = []
        if isinstance(val, str):
            candidates.append(val)
        elif isinstance(val, list):
            for pair in val:
                if isinstance(pair, dict):
                    v = pair.get("v")
                    if isinstance(v, str):
                        candidates.append(v)
                elif isinstance(pair, str):
                    candidates.append(pair)
        for cand in candidates:
            cleaned = cand.strip()
            if not cleaned:
                continue
            low = cleaned.lower()
            if low not in seen:
                seen.add(low)
                result.append(cleaned)
    return result


def extract_infobox_eps(infobox: list[dict[str, Any]]) -> int:
    """Extract declared episode count from |话数= if present."""
    for item in infobox:
        if item.get("key") in ("话数", "話數"):
            val = item.get("value")
            if isinstance(val, str):
                m = _EPS_INT_RE.search(val)
                if m:
                    try:
                        count = int(m.group(1))
                        if 0 < count < 10000:
                            return count
                    except ValueError:
                        pass
    return 0
