#!/usr/bin/env python3
"""Read-only checks for all Markdown docs: links, structure, budgets, privacy, and code-to-doc parity."""

import json
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit


ROOT = Path(__file__).resolve().parents[1]
TOP_LEVEL_DOCS = [
    ROOT / "README.md",
    ROOT / "README.en.md",
    ROOT / "CONTRIBUTING.md",
    ROOT / "SECURITY.md",
    ROOT / "AGENTS.md",
    ROOT / "NOTICE.md",
    ROOT / "Sources/OnlineRules/README.md",
    ROOT / "SyncServer/README.md",
    ROOT / "Server/README.md",
]
DOCUMENTS = [p for p in TOP_LEVEL_DOCS if p.is_file()] + sorted(
    (ROOT / "docs").rglob("*.md")
)
ACTIVE_DOCS = {
    ROOT / "README.md",
    ROOT / "README.en.md",
    ROOT / "CONTRIBUTING.md",
    ROOT / "SECURITY.md",
    ROOT / "AGENTS.md",
    ROOT / "NOTICE.md",
    ROOT / "Sources/OnlineRules/README.md",
    ROOT / "SyncServer/README.md",
    ROOT / "docs/README.md",
    ROOT / "docs/PROJECT_SPEC.md",
    ROOT / "docs/SETUP.md",
    ROOT / "docs/handoff/CURRENT_STATE.md",
}
PRIVATE_PATTERNS = (
    (re.compile(r"\bbgm:\d{5,}\b"), "real numeric Bangumi UID (use bgm:<YOUR_UID>)"),
    (re.compile(r"\b0000\d{4}-[0-9A-F]{16}\b"), "physical Apple device UDID"),
    (re.compile(r"[A-Za-z]+'s\s+(?:iPhone|Apple TV|MacBook|iPad)\b"), "personal Apple device name"),
    (re.compile(r"(?<![A-Za-z0-9_])/(?:Users|home)/[A-Za-z0-9._-]+/"), "personal home absolute path (use ~/ or $PWD)"),
    (re.compile(r"\b(?:root|ubuntu|admin|ec2-user|debian)@(?!127\.|192\.0\.2\.|198\.51\.100\.|203\.0\.113\.)\d{1,3}(?:\.\d{1,3}){3}\b"), "hardcoded SSH IP address (use an env var or example.com)"),
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:ghp|gho)_[A-Za-z0-9]{20,}\b|\bAKIA[0-9A-Z]{16}\b"), "hardcoded secret or private key"),
)
CODE_PRIVACY_PATTERNS = (
    (re.compile(r"(?<![A-Za-z0-9_])/(?:Users|home)/[A-Za-z0-9._-]+/"), "personal home absolute path (use ~/ or env var)"),
    (re.compile(r"\b(?:root|ubuntu|admin|ec2-user|debian)@(?!127\.|192\.0\.2\.|198\.51\.100\.|203\.0\.113\.)\d{1,3}(?:\.\d{1,3}){3}\b"), "hardcoded SSH IP address"),
    (re.compile(r"\b0000\d{4}-[0-9A-F]{16}\b"), "physical Apple device UDID"),
    (re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(?:ghp|gho)_[A-Za-z0-9]{20,}\b|\bAKIA[0-9A-Z]{16}\b"), "hardcoded secret or private key"),
)
STALE_ACTIVE_PATTERNS = (
    (re.compile(r"iPhone/Mac\s*客户端后置|iPhone/Mac\s*后置"), "stale claim that iPhone/Mac clients are deferred"),
    (re.compile(r"M0\s*完成前"), "stale pre-M0 milestone gate"),
    (re.compile(r"不建立\s*Mac\s*客户端"), "stale claim that Mac client is not built"),
    (re.compile(r"tvOS\s*原型和\s*Hub\s*骨架"), "stale prototype/Hub skeleton wording"),
    (re.compile(r"实时发送弹幕|发送功能后置|属于首版，发送后置"), "stale danmaku-sending claim (removed across all platforms)"),
    (re.compile(r"9\s*个独立站点[（(]10\s*条规则|现为\s*10\s*条"), "stale 10-rule source catalog count"),
    (re.compile(r"不做\s*iPad、iPhone SE/mini/Pro Max"), "stale single-iPhone exclusion wording (open-source supports all iOS 26+ iPhones)"),
)

# Size & line budgets to prevent unbounded doc rot and force rolling archival.
DOC_BUDGETS = {
    ROOT / "docs/handoff/CURRENT_STATE.md": (250, 25 * 1024, "move batch details to WORK_LOG.md"),
    ROOT / "docs/PROJECT_SPEC.md": (800, 120 * 1024, "edit specs in place instead of appending patches"),
    ROOT / "docs/handoff/WORK_LOG.md": (1000, 350 * 1024, "archive older entries to docs/archive/WORK_LOG-archive.md"),
    ROOT / "docs/architecture/DECISIONS.md": (900, 320 * 1024, "archive older ADRs to docs/archive/"),
}
CURRENT_STATE_MAX_LINE_CHARS = 1000
CURRENT_STATE_MAX_BLOCKQUOTES = 5

ERRORS = []
ANCHOR_CACHE = {}


def markdown_anchors(path):
    """Recognize generated section slugs and explicit historical anchors."""
    if path in ANCHOR_CACHE:
        return ANCHOR_CACHE[path]
    anchors = set()
    counts = {}
    fence = None
    for line in path.read_text(encoding="utf-8").splitlines():
        marker = re.match(r"^\s*(`{3,}|~{3,})", line)
        if marker:
            if fence is None:
                fence = marker.group(1)[0]
            elif fence == marker.group(1)[0]:
                fence = None
            continue
        if fence is not None:
            continue
        anchors.update(re.findall(r'<a\s+(?:id|name)=["\']([^"\']+)["\']', line))
        heading = re.match(r"^#{1,6}\s+(.+?)\s*#*$", line)
        if heading:
            title = re.sub(r"<[^>]*>", "", heading.group(1))
            slug = re.sub(r"[^\w\- ]", "", title.lower()).replace(" ", "-")
            index = counts.get(slug, 0)
            counts[slug] = index + 1
            anchors.add(slug + (f"-{index}" if index else ""))
    ANCHOR_CACHE[path] = anchors
    return anchors


def fail(path, line, message):
    ERRORS.append(f"{path.relative_to(ROOT)}:{line}: {message}")


for path in DOCUMENTS:
    raw_bytes = path.read_bytes()
    text = raw_bytes.decode("utf-8")
    lines = text.splitlines()
    fence = None
    fence_line = 0
    fence_language = ""
    body = []
    prose = []
    table_width = None
    definitions = set()
    references = set()

    if path in DOC_BUDGETS:
        max_lines, max_bytes, hint = DOC_BUDGETS[path]
        if len(lines) > max_lines:
            fail(path, 1, f"exceeds {max_lines} lines ({len(lines)}); {hint}")
        if len(raw_bytes) > max_bytes:
            fail(path, 1, f"exceeds {max_bytes // 1024}KB ({len(raw_bytes) // 1024}KB); {hint}")

    if path == ROOT / "docs/handoff/CURRENT_STATE.md":
        quotes = sum(1 for l in lines if l.startswith("> "))
        if quotes > CURRENT_STATE_MAX_BLOCKQUOTES:
            fail(path, 1, f"CURRENT_STATE has {quotes} stacked blockquotes (max {CURRENT_STATE_MAX_BLOCKQUOTES}); keep summary concise")

    for number, line in enumerate(lines, 1):
        if line.rstrip() != line:
            fail(path, number, "trailing whitespace")
        if path == ROOT / "docs/handoff/CURRENT_STATE.md" and len(line) > CURRENT_STATE_MAX_LINE_CHARS:
            fail(path, number, f"CURRENT_STATE line exceeds {CURRENT_STATE_MAX_LINE_CHARS} chars ({len(line)})")
        for pattern, label in PRIVATE_PATTERNS:
            if pattern.search(line):
                fail(path, number, f"tracked doc contains {label}; use a placeholder")
        if path in ACTIVE_DOCS:
            for pattern, label in STALE_ACTIVE_PATTERNS:
                if pattern.search(line):
                    fail(path, number, f"active doc contains {label}; update to current project state")
        marker = re.match(r"^\s*(`{3,}|~{3,})(.*)$", line)
        if marker:
            delimiter, language = marker.groups()
            if fence is None:
                fence = delimiter
                fence_line = number
                fence_language = language.strip()
                body = []
            elif delimiter[0] == fence[0] and len(delimiter) >= len(fence) and not language.strip():
                if fence_language == "json":
                    try:
                        json.loads("\n".join(body))
                    except json.JSONDecodeError as error:
                        fail(path, fence_line, f"invalid JSON example: {error}")
                fence = None
            table_width = None
            continue
        if fence is not None:
            body.append(line)
            continue
        prose.append((number, line))
        if line.startswith("|"):
            width = len(re.findall(r"(?<!\\)\|", line))
            if table_width is not None and width != table_width:
                fail(path, number, "inconsistent Markdown table columns")
            table_width = width
        else:
            table_width = None
        definition = re.match(r"^\[([^\]]+)\]:\s*(\S+)", line)
        if definition:
            definitions.add(definition.group(1))
        references.update(re.findall(r"\[(参考 S\d+)\](?!:)", line))

    if fence is not None:
        fail(path, fence_line, "unclosed code fence")
    for reference in sorted(references - definitions):
        fail(path, 1, f"undefined source reference: {reference}")

    for number, line in prose:
        for match in re.finditer(r"!?\[[^\]]*\]\(([^)]+)\)", line):
            target = match.group(1).strip().strip("<>")
            url = urlsplit(target)
            if url.scheme:
                continue
            resolved = (path.parent / unquote(url.path)).resolve() if url.path else path
            if not resolved.exists():
                fail(path, number, f"missing local link: {target}")
            elif resolved.suffix == ".md" and url.fragment:
                fragment = unquote(url.fragment)
                if fragment not in markdown_anchors(resolved):
                    fail(path, number, f"missing local section: {target}")

# Code-to-doc parity checks: ensure the main repository ships zero bundled streaming site rules.
rules_dir = ROOT / "Sources/OnlineRules"
bundled_catalog = ROOT / "App/SharedResources/maintained-sources.json"
if rules_dir.is_dir():
    leaked_rules = sorted(rules_dir.glob("*.json"))
    if leaked_rules:
        fail(
            rules_dir / "README.md",
            1,
            f"main repo must not ship bundled site rules under Sources/OnlineRules/*.json (found {len(leaked_rules)})",
        )
if bundled_catalog.exists():
    fail(
        bundled_catalog,
        1,
        "App/SharedResources/maintained-sources.json must not be bundled in the main repository; use external subscription URLs",
    )

packages_dir = ROOT / "Packages"
spec_path = ROOT / "docs/PROJECT_SPEC.md"
if packages_dir.is_dir() and spec_path.is_file():
    spec_text = spec_path.read_text(encoding="utf-8")
    for pkg in sorted(p.name for p in packages_dir.iterdir() if (p / "Package.swift").is_file()):
        if pkg not in spec_text:
            fail(spec_path, 1, f"Swift package 'Packages/{pkg}' is missing from PROJECT_SPEC.md architecture table")

setup_path = ROOT / "docs/SETUP.md"
project_yml = ROOT / "project.yml"
if setup_path.is_file() and project_yml.is_file():
    setup_text = setup_path.read_text(encoding="utf-8")
    yml_text = project_yml.read_text(encoding="utf-8")
    for scheme in ("DokiMacApp", "DokiTV", "DokiiOS"):
        if f"  {scheme}:" in yml_text and scheme not in setup_text:
            fail(setup_path, 1, f"project.yml scheme '{scheme}' is missing from docs/SETUP.md")

required = [
    "AGENTS.md",
    "docs/README.md",
    "docs/PROJECT_SPEC.md",
    "docs/SETUP.md",
    "docs/HISTORY.md",
    "docs/architecture/DECISIONS.md",
    "docs/handoff/CURRENT_STATE.md",
    "docs/handoff/WORK_LOG.md",
    ".env.example",
]
for relative in required:
    if not (ROOT / relative).is_file():
        ERRORS.append(f"missing required handoff file: {relative}")

# Code & script privacy guard: block hardcoded personal paths, SSH IPs, UDIDs, and keys.
CODE_SCAN_ROOTS = (ROOT / "App", ROOT / "Packages", ROOT / "SyncServer", ROOT / "scripts")
CODE_SCAN_SUFFIXES = {".swift", ".py", ".sh", ".js", ".ts", ".service", ".xcconfig"}
for scan_root in CODE_SCAN_ROOTS:
    if not scan_root.is_dir():
        continue
    for code_path in sorted(scan_root.rglob("*")):
        if not code_path.is_file() or code_path.suffix not in CODE_SCAN_SUFFIXES:
            continue
        if code_path == Path(__file__).resolve() or "/.build/" in str(code_path):
            continue
        try:
            code_lines = code_path.read_text(encoding="utf-8").splitlines()
        except UnicodeDecodeError:
            continue
        for line_no, code_line in enumerate(code_lines, 1):
            for pattern, label in CODE_PRIVACY_PATTERNS:
                if pattern.search(code_line):
                    fail(code_path, line_no, f"tracked source/script contains {label}; use a placeholder or env var")

if ERRORS:
    print("\n".join(ERRORS))
    sys.exit(1)
print(
    f"PASS: {len(DOCUMENTS)} Markdown files; local links/sections, tables, fences, "
    "budgets, privacy, stale-claim guard, code-to-doc parity, source references and JSON examples."
)
print("Documentation checks only; no build, authenticated API, deployment or playback verification.")
