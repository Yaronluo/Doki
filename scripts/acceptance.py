#!/usr/bin/env python3
"""Task acceptance plans and evidence. No third-party dependencies.

This checks recorded evidence, not whether a human/agent really watched a video.
Manual reviews remain explicit attestations and are never inferred from files.
"""
import argparse
import datetime as dt
import fnmatch
import hashlib
import json
import math
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import uuid
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ROOT / ".local/artifacts"
UI = "DokiTVUITests/"
PROFILES = {
    "docs": [],
    "tooling": [],
    "logic": [],
    "refactor": [],
    "ui": [UI + "InteractionUITests/testEveryRootPageKeepsFocusedControlsOnScreen"],
    "focus": [UI + "NativeWallUITests/testDiscoverSidebarCloseDoesNotJitterViewportThroughHero",
              UI + "NativeWallUITests/testHeroLeftRightAndRapidSidebarBoundary",
              UI + "InteractionUITests/testLibrarySidebarRestoresFilterRatherThanOldCard",
              UI + "InteractionUITests/testCalendarSidebarRestoresDateRatherThanOldCard"],
    "preview": [UI + "PosterInteractionUITests/test" + page + "Posters"
                for page in ("Discover", "Catalog", "Library", "Calendar", "Search", "Profile")],
    "cache": ["DokiTVTests/CatalogLibraryModelTests/testRapidConditionChangeIgnoresTheOlderResponse",
              "DokiTVTests/CatalogLibraryModelTests/testSoftRefreshFailureKeepsWallAndSetsNotice",
              UI + "CatalogLibraryUITests/testTabSwitchKeepsCatalogWallWithoutReloading",
              UI + "CatalogLibraryUITests/testSnapshotRelaunchPaintsWallWithoutEmptyLoading"],
    "player": [UI + "PlayerFlowUITests/testNativePauseResumeAndExit",
               UI + "NativePlayerControlsUITests/testPlayerUXNextEpisodeInPlace",
               UI + "NativePlayerControlsUITests/testPreparationFailureStopsLoadingAndAllowsManualChoice"],
}
# Keep executable selection here; product acceptance requirements live in PROJECT_SPEC.
PATH_PROFILES = {
    "scripts/*": ["tooling"],
    "App/tvOS/Views/*": ["ui"],
    "App/tvOS/Screens/*": ["ui"],
    "App/tvOS/Components/*": ["ui"],
    "App/tvOS/*View.swift": ["ui"],
    "App/tvOS/*Screen.swift": ["ui"],
    "App/tvOS/Adapters/TV*": ["ui", "focus"],
    "App/iOS/*": ["ui"],
    "App/macOS/*": ["ui"],
    "App/AppleShared/*": ["ui"],
    "*TVContentWall*": ["ui", "focus"],
    "*TVNavigation*": ["ui", "focus"],
    "*PosterPreview*": ["ui", "preview"],
    "*CatalogLibraryModel*": ["ui", "cache"],
    "*CatalogLibrarySession*": ["ui", "cache"],
    "*ResourceCache.swift": ["ui", "cache"],
    "*PlayerScreen.swift": ["ui", "player"],
    "*AppModelPlayback.swift": ["ui", "player"],
    "*DirectPlaybackModel.swift": ["ui", "player"],
}

LANE_SCRIPTS = {
    "tv": "scripts/tv-lane.sh",
    "ios": "scripts/ios-lane.sh",
    "mac": "scripts/mac-lane.sh",
}

SCOPE_PATTERNS = {
    "pkg:DokiCore": ("Packages/DokiCore/",),
    "pkg:DokiAI": ("Packages/DokiAI/",),
    "pkg:DokiDanmaku": ("Packages/DokiDanmaku/",),
    "pkg:DokiPlayback": ("Packages/DokiPlayback/", "Packages/DokiCore/"),
    "pkg:DokiUI": ("Packages/DokiUI/", "Packages/DokiCore/", "Packages/DokiDanmaku/"),
    "pkg:DokiAppCore": ("Packages/DokiAppCore/", "Packages/DokiCore/", "Packages/DokiAI/", "Packages/DokiPlayback/", "Packages/DokiDanmaku/"),
    "pkg:DokiVideoEnhance": ("Packages/DokiVideoEnhance/",),
    "tv": (
        "App/tvOS/", "App/tvOSTests/", "App/tvOSUITests/", "App/TopShelf/", "App/SharedResources/",
        "App/AppleShared/Adapters/BangumiArtworkRouting.swift",
        "App/AppleShared/Shaders/DokiCelReveal.metal",
        "Packages/", "Sources/OnlineRules/", "project.yml",
        "scripts/build-source-catalog.py",
        "scripts/embed-build-config.py", "scripts/tv-opt-in-tests.txt",
    ),
    "ios": (
        "App/iOS/", "App/iOSTests/", "App/iOSUITests/", "App/AppleShared/", "App/Widget/",
        "App/SharedResources/",
        "App/tvOS/Screens/Player/DanmakuOverlayView.swift",
        "App/tvOS/Screens/Player/PlayerDanmakuMenu.swift",
        "App/tvOS/Screens/Player/PlayerSourceMenu.swift",
        "App/tvOS/Screens/Player/PlayerEnhanceMenu.swift",
        "App/tvOS/Screens/Player/PlayerMenuPresenter.swift",
        "Packages/", "Sources/OnlineRules/", "project.yml",
        "scripts/build-source-catalog.py",
        "scripts/embed-build-config.py", "scripts/ios-opt-in-tests.txt",
    ),
    "mac": (
        "App/macOS/", "App/macOSTests/", "App/macOSUITests/", "App/AppleShared/",
        "App/SharedResources/", "Packages/", "Sources/OnlineRules/", "project.yml",
        "scripts/build-source-catalog.py",
        "scripts/embed-build-config.py", "scripts/mac-opt-in-tests.txt",
    ),
    "scripts": ("scripts/", "SyncServer/"),
}

PACKAGE_DEPENDENTS = {
    "DokiCore": ("Packages/DokiCore", "Packages/DokiPlayback", "Packages/DokiUI", "Packages/DokiAppCore"),
    "DokiAI": ("Packages/DokiAI", "Packages/DokiAppCore"),
    "DokiDanmaku": ("Packages/DokiDanmaku", "Packages/DokiUI", "Packages/DokiAppCore"),
    "DokiPlayback": ("Packages/DokiPlayback", "Packages/DokiAppCore"),
    "DokiUI": ("Packages/DokiUI",),
    "DokiAppCore": ("Packages/DokiAppCore",),
    "DokiVideoEnhance": ("Packages/DokiVideoEnhance",),
}

# Production entry points. For paths with ambiguous intent, name the chain in
# the plan with --live SERVICE:LANE.
LIVE_PATHS = {
    "bangumi": ("DirectBangumi.swift", "CatalogClient.swift", "CatalogLibrary*.swift", "ResourceCache.swift"),
    "account": ("BangumiLogin*.swift", "BangumiAuthView.swift", "BangumiRoute*.swift", "AccountSync.swift"),
    "artwork": ("DirectTMDB.swift", "*EpisodeArtwork.swift", "ArtworkLoader.swift"),
    "danmaku": ("DirectDanmaku.swift", "AppModelDanmaku.swift", "*DanmakuMatching.swift",
                "*DanmakuOverlay*.swift", "MediaClockSmoother.swift"),
    "playback": ("DirectPlaybackModel*.swift", "AppModelPlayback.swift", "*SourceResolver*.swift",
                 "SourceAvailabilityModel.swift", "SourceMatching.swift",
                 "OnlineSource.swift", "OnlinePlaybackCoordinator.swift", "PlayerSourceMenu.swift",
                 "Sources/OnlineRules/*.json"),
    "sync": ("ProgressSync*.swift", "PreferenceSync*.swift", "UnifiedSyncModel.swift", "SyncServer/server.py"),
}
LIVE_TV_TESTS = {
    "bangumi": UI + "PosterInteractionUITests/testLiveCatalogDetailPlayAndEpisodes",
    "artwork": UI + "DirectStandaloneUITests/testLiveStudentCouncilEpisodeArtwork",
    "danmaku": UI + "DirectStandaloneUITests/testLiveDirectVideoActuallyAdvancesWithoutHub",
    "playback": UI + "DirectStandaloneUITests/testLiveDirectVideoActuallyAdvancesWithoutHub",
}


def lane_for_selector(selector: str) -> str:
    if selector.startswith("DokiiOS"):
        return "ios"
    if selector.startswith("DokiMac"):
        return "mac"
    return "tv"


def group_selectors_by_lane(selectors):
    groups = {"tv": [], "ios": [], "mac": []}
    for selector in selectors:
        groups[lane_for_selector(selector)].append(selector)
    return {lane: values for lane, values in groups.items() if values}


def now():
    return dt.datetime.now(dt.timezone.utc).isoformat()


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def changed_paths():
    return sorted(set(p for p in (git("diff", "HEAD", "--name-only", "-z") +
                                 git("ls-files", "--others", "--exclude-standard", "-z"))
                      .decode().split("\0") if p))


def path_in_scope(name, scope):
    patterns = SCOPE_PATTERNS[scope]
    for pattern in patterns:
        if pattern.endswith("/"):
            if name.startswith(pattern):
                return True
        elif fnmatch.fnmatch(name, pattern):
            return True
    return False


def fingerprint(scope=None):
    """Content identity independent of commits; optionally scoped to one platform/package."""
    if scope is not None and scope != "all" and scope not in SCOPE_PATTERNS:
        raise ValueError(f"unknown fingerprint scope: {scope}")
    paths = git("ls-files", "-z", "--cached", "--others", "--exclude-standard").decode().split("\0")
    digest = hashlib.sha256()
    if scope is not None and scope != "all":
        digest.update(f"scope:{scope}\0".encode())
    for name in sorted(set(paths) - {""}):
        if name.endswith(".md"):
            continue
        if scope is not None and scope != "all" and not path_in_scope(name, scope):
            continue
        path = ROOT / name
        digest.update(name.encode() + b"\0")
        if path.is_symlink():
            digest.update(os.readlink(path).encode())
        elif path.is_file():
            digest.update(path.read_bytes())
        else:
            digest.update(b"<deleted>")
        digest.update(b"\0")
    return digest.hexdigest()


def affected_swift_packages(paths):
    affected = set()
    for path in paths:
        if not path.startswith("Packages/"):
            continue
        parts = path.split("/")
        if len(parts) < 3:
            continue
        pkg = parts[1]
        if pkg not in PACKAGE_DEPENDENTS:
            continue
        if parts[2] == "Tests":
            if PACKAGE_DEPENDENTS[pkg]:
                affected.add(f"Packages/{pkg}")
        else:
            affected.update(PACKAGE_DEPENDENTS[pkg])
    return sorted(affected)


def profiles_for(paths):
    found = set()
    for path in paths:
        if path.endswith(".md"):
            continue
        for pattern, profiles in PATH_PROFILES.items():
            if fnmatch.fnmatch(path, pattern):
                found.update(profiles)
        if path.startswith("App/tvOS/") and path.endswith(".swift"):
            found.add("ui" if "/Views/" in path or "/UI/" in path else "logic")
        if path.startswith("Packages/") and "/Sources/" in path:
            found.add("logic")
    return found or {"docs"}


def app_lanes(path):
    if path.startswith("App/AppleShared/"):
        return {"ios", "mac"}
    for folder, lane in (("tvOS", "tv"), ("iOS", "ios"), ("macOS", "mac")):
        if path.startswith(f"App/{folder}/"):
            return {lane}
    return set()


def ui_lanes(paths):
    return {lane for path in paths if "ui" in profiles_for([path]) for lane in app_lanes(path)}


def default_selectors(plan, profiles):
    if plan.get("schema", 1) == 1:
        return {case for profile in profiles for case in PROFILES[profile]}
    if plan.get("mode") == "targeted":
        requested = set(plan.get("requested_profiles", [])) - {"ui", "logic", "tooling"}
        return {case for profile in (profiles & requested) for case in PROFILES[profile]}
    lanes = set(plan["lanes"]) | ui_lanes(plan["paths"])
    if lanes and "tv" not in lanes:
        return set()
    tv_paths = [path for path in plan["paths"] if not app_lanes(path) or "tv" in app_lanes(path)]
    tv_profiles = profiles_for(tv_paths) | set(plan.get("requested_profiles", []))
    return {case for profile in (profiles & tv_profiles) - {"ui"} for case in PROFILES[profile]}


def live_items(plan, paths):
    if plan.get("schema", 1) == 1:
        return []
    lanes = set(plan["lanes"])
    representative = "tv" if "tv" in lanes or not lanes else min(lanes)
    pairs = {tuple(entry.split(":")) for entry in plan["live"]}
    for path in set(paths) | set(plan["paths"]):
        if not (app_lanes(path) or path.startswith(("Packages/", "Sources/OnlineRules/"))
                or path == "SyncServer/server.py"):
            continue
        if path.startswith("Packages/") and "/Sources/" not in path:
            continue
        for service, patterns in LIVE_PATHS.items():
            if any(fnmatch.fnmatch(Path(path).name, p) or fnmatch.fnmatch(path, p) for p in patterns):
                pairs.update((service, lane) for lane in app_lanes(path) or {representative})
    skipped = set(plan.get("skipped_live", {}))
    return [{"id": f"live-{service}-{lane}", "description": "当前 App 用真实数据复验原操作",
             "media": "any", "lane": lane, "test": LIVE_TV_TESTS.get(service) if lane == "tv" else None}
            for service, lane in sorted(pairs) if f"{service}:{lane}" not in skipped]


def review_items(plan, profiles, paths):
    schema = plan.get("schema", 1)
    if schema >= 4:
        is_refactor = bool(plan.get("refactor")) or "refactor" in profiles
        requested = set(plan.get("requested_profiles", []))
        effective_profiles = set(profiles)
        if is_refactor:
            # Pure structural/build refactors suppress path-inferred visual/playback gates
            # unless the plan explicitly requested UI/player review.
            effective_profiles -= ({"ui", "focus", "preview", "player"} - requested)
        lanes = set(plan.get("lanes", [])) | ui_lanes(set(plan.get("paths", [])) | set(paths))
        items = manual_requirements(effective_profiles, schema=schema, lanes=lanes) + plan["manual"]
    else:
        items = manual_requirements(profiles) + plan["manual"]
    if schema >= 2:
        items = [item for item in items if item["id"] != "live-cache"]
    return {item["id"]: item for item in items + live_items(plan, paths)}


def task_dir(task):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", task) or ".." in task:
        raise ValueError("invalid task ID")
    directory = ARTIFACTS / task
    if not directory.resolve().is_relative_to(ROOT.resolve() / ".local/artifacts"):
        raise ValueError("task directory escapes artifacts")
    directory.mkdir(parents=True, exist_ok=True)
    return directory


def save(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".new")
    temporary.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")
    temporary.replace(path)


def load(path):
    return json.loads(path.read_text())


def evidence_file(directory, name):
    path = Path(name)
    path = path if path.is_absolute() else directory / path
    path = path.resolve()
    if not path.is_relative_to(directory.resolve()) or not path.is_file() or not path.stat().st_size:
        raise ValueError(f"evidence must be a nonempty file in {directory}: {name}")
    return path


def file_proof(directory, name):
    path = evidence_file(directory, name)
    return {"path": str(path.relative_to(directory.resolve())),
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}


def normalize(identifier):
    return identifier.removesuffix("()")


def test_cases(tree):
    cases = []

    def walk(node, target=""):
        if node.get("nodeType") in ("UI test bundle", "Unit test bundle", "Test Bundle"):
            target = node["name"]
        if node.get("nodeType") == "Test Case":
            url = node.get("nodeIdentifierURL", "")
            parts = unquote(urlsplit(url).path).strip("/").split("/")
            # Xcode: test://com.apple.xcode/Project/Target/Class/method
            identifier = "/".join(parts[-3:]) if len(parts) >= 4 else target + "/" + node.get("nodeIdentifier", "")
            cases.append({"id": normalize(identifier), "result": node.get("result", "Unknown")})
        for child in node.get("children", []):
            walk(child, target)

    for node in tree.get("testNodes", []):
        walk(node)
    return cases


def selection_matches(selector, identifier):
    selector = normalize(selector)
    return identifier == selector or identifier.startswith(selector + "/")


def xctest_errors(summary, cases, expected, returncode):
    errors = []
    if returncode != 0:
        errors.append(f"xcodebuild exited {returncode}")
    if summary.get("result") != "Passed":
        errors.append("xcresult session did not pass")
    if not cases or summary.get("totalTestCount", 0) <= 0:
        errors.append("zero tests executed")
    if summary.get("failedTests", 0) or summary.get("expectedFailures", 0):
        errors.append("summary contains failures/expected failures")
    if summary.get("totalTestCount") != len(cases):
        errors.append("test tree and summary counts disagree; inspect the result format")
    if any(c["result"] not in ("Passed", "Skipped") for c in cases):
        errors.append("failed, interrupted, expected-failure or unknown test result")
    for selector in expected:
        matches = [c for c in cases if selection_matches(selector, c["id"])]
        if not matches or any(c["result"] != "Passed" for c in matches):
            errors.append(f"required selection absent, skipped or unsuccessful: {selector}")
    if not expected and any(c["result"] != "Passed" for c in cases):
        errors.append("unplanned skipped cases; select required tests explicitly")
    return errors


def record_xctest(args):
    directory = task_dir(args.task)
    lane = getattr(args, "lane", None) or (lane_for_selector(args.expected[0]) if args.expected else "tv")
    diagnostic = bool(getattr(args, "diagnostic", False))
    scope_fp_arg = getattr(args, "scope_fingerprint", None)
    current_scope_fp = fingerprint(lane)
    record = {"kind": "xctest", "time": now(), "fingerprint": args.fingerprint,
              "lane": lane, "scope": lane, "scope_fingerprint": scope_fp_arg or current_scope_fp,
              "diagnostic": diagnostic,
              "head": git("rev-parse", "HEAD").decode().strip(), "bundle": args.bundle,
              "returncode": args.exit_code, "expected": args.expected, "tests": []}
    errors = []
    try:
        bundle = Path(args.bundle).resolve()
        if not bundle.is_relative_to(directory.resolve()):
            raise ValueError("xcresult must belong to this task")
        for section in ("summary", "tests"):
            raw = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", section,
                                           "--path", str(bundle), "--format", "json"], timeout=45)
            record[section] = json.loads(raw)
        record["tests"] = test_cases(record["tests"])
        errors.extend(xctest_errors(record["summary"], record["tests"], args.expected, args.exit_code))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        errors.append(f"cannot read completed xcresult: {error}")
    if scope_fp_arg:
        if scope_fp_arg != current_scope_fp:
            errors.append(f"implementation in scope '{lane}' changed during build/test")
    elif args.fingerprint != fingerprint():
        errors.append("implementation changed during build/test")
    record["errors"] = errors
    record["status"] = "passed" if not errors else "failed"
    name = "xctest-" + uuid.uuid4().hex[:12] + ".json"
    save(directory / "runs" / name, record)
    print(json.dumps({"record": str(directory / "runs" / name), "status": record["status"],
                      "tests": len(record["tests"]), "scope": lane, "diagnostic": diagnostic,
                      "errors": errors}, ensure_ascii=False))
    return bool(errors)


def visual_review_description(lanes):
    notes = []
    if "tv" in lanes or not lanes:
        notes.append("tvOS: 浅/深色、空/加载/失败态与遥控器焦点")
    if "ios" in lanes:
        notes.append("iOS: 浅/深色、空/加载/失败态与触控/安全区")
    if "mac" in lanes:
        notes.append("macOS: 浅/深色、空/加载/失败态与窗口缩放/键盘流（优先 cua-driver 后台截屏）")
    return "实看受影响入口终图（" + "；".join(notes) + "）"


def manual_requirements(profiles, schema=1, lanes=None):
    manual = []
    if schema >= 4:
        if set(profiles) & {"ui", "focus", "preview", "cache", "player"}:
            manual.append({
                "id": "visual",
                "description": visual_review_description(set(lanes or ())),
                "media": "image",
            })
        if set(profiles) & {"focus", "preview"}:
            manual.append({"id": "motion", "description": "实看连续操作录屏及转场中间帧，记录时间点", "media": "video"})
        if "player" in profiles:
            manual.append({"id": "playback", "description": "App内实际播放，说明章节/源/网络及本批相关动作", "media": "video"})
        return manual
    if set(profiles) & {"ui", "focus", "preview", "cache", "player"}:
        manual += [{"id": "screens", "description": "实看所有受影响入口的最终截图", "media": "image"},
                   {"id": "remote", "description": "遥控器可达/选择/返回/快速重复/原焦点恢复", "media": "any"},
                   {"id": "states", "description": "适用的加载/成功/空/失败/重试/取消；逐项结果或不适用理由", "media": "any"},
                   {"id": "appearance", "description": "受影响的浅深色/长标题/缺图/减少效果，区分系统与fixture", "media": "image"}]
    if set(profiles) & {"focus", "preview"}:
        manual.append({"id": "motion", "description": "实看连续操作录屏及转场中间帧，记录时间点", "media": "video"})
    if "cache" in profiles:
        manual.append({"id": "live-cache", "description": "正式App实网冷/暖启动与返回；失败演练另用可控fixture", "media": "image"})
    if "player" in profiles:
        manual.append({"id": "playback", "description": "App内实际播放，说明章节/源/网络及本批相关动作", "media": "video"})
    return manual


def record_cua(args):
    """Record a background cua-driver GUI verification run (default macOS, non-intrusive)."""
    directory = task_dir(args.task)
    lane = getattr(args, "lane", None) or "mac"
    diagnostic = bool(getattr(args, "diagnostic", False))
    status = getattr(args, "status", "passed")
    if not args.note.strip():
        raise ValueError("record-cua note cannot be empty")
    if status == "passed" and not args.evidence:
        raise ValueError("passed cua-driver run requires at least one --evidence screenshot or recording")
    files = [file_proof(directory, name) for name in args.evidence]
    current = fingerprint()
    scope_fp = fingerprint(lane)
    record = {
        "kind": "cua",
        "time": now(),
        "fingerprint": current,
        "lane": lane,
        "scope": lane,
        "scope_fingerprint": scope_fp,
        "diagnostic": diagnostic,
        "head": git("rev-parse", "HEAD").decode().strip(),
        "status": status,
        "note": args.note.strip(),
        "files": files,
        "returncode": 0 if status == "passed" else 1,
        "errors": [] if status == "passed" else [args.note.strip()],
    }
    name = "cua-" + uuid.uuid4().hex[:12] + ".json"
    save(directory / "runs" / name, record)
    print(json.dumps({
        "record": str(directory / "runs" / name),
        "status": status,
        "scope": lane,
        "evidence": len(files),
        "diagnostic": diagnostic,
    }, ensure_ascii=False))
    return 0 if status == "passed" else 1


def normalize_scope_paths(values):
    """Relative repository paths used for pre-coding --touch scope inference."""
    found = set()
    root = ROOT.resolve()
    for value in values:
        raw = str(value).strip()
        if not raw:
            continue
        path = Path(raw)
        if path.is_absolute():
            try:
                raw = str(path.resolve().relative_to(root))
            except ValueError as error:
                raise ValueError(f"touch path must stay inside the repository: {value}") from error
        else:
            raw = os.path.normpath(raw)
        found.add(raw)
    return found


def parse_skip_live(entries):
    valid_pairs = {f"{service}:{lane}" for service in LIVE_PATHS for lane in LANE_SCRIPTS}
    parsed = {}
    for entry in entries:
        parts = entry.split(":", 2)
        if len(parts) != 3 or not parts[2].strip():
            raise ValueError(f"--skip-live must use format service:lane:reason: {entry}")
        key = f"{parts[0]}:{parts[1]}"
        if key not in valid_pairs:
            raise ValueError(f"unknown --skip-live target '{key}'")
        parsed[key] = parts[2].strip()
    return parsed


def make_plan(args):
    directory = task_dir(args.task)
    path = directory / "plan.json"
    if path.exists():
        raise ValueError("plan already exists; use plan amend or edit it explicitly and retain the original scope")
    touch = normalize_scope_paths(args.touch)
    paths = sorted(set(changed_paths()) | touch)
    is_refactor = bool(getattr(args, "refactor", False)) or "refactor" in args.profile
    extra_profiles = set(args.profile) | ({"refactor"} if is_refactor else set())
    profiles = sorted(profiles_for(paths) | extra_profiles)
    lanes = set(args.lane) | ui_lanes(paths) | set(group_selectors_by_lane(args.test))
    mode = "full" if getattr(args, "full", False) else getattr(args, "mode", "targeted")
    skipped_live = parse_skip_live(getattr(args, "skip_live", []))
    swift_packages = affected_swift_packages(paths)
    plan = {"schema": 4, "mode": mode, "refactor": is_refactor, "task": args.task, "created": now(),
            "paths": paths, "profiles": profiles,
            "requested_profiles": args.profile,
            "expectation": args.expect, "reproduction": args.repro,
            "lanes": sorted(lanes), "live": args.live, "skipped_live": skipped_live,
            "swift_packages": swift_packages, "tests": sorted(set(args.test)),
            "host_tests": "tooling" in profiles, "manual": []}
    plan["tests"] = sorted(set(plan["tests"]) | default_selectors(plan, set(profiles)))
    save(path, plan)
    print(json.dumps(plan | {"manual": list(review_items(plan, profiles, paths).values())},
                     ensure_ascii=False, indent=2))
    return 0


def amend_plan(args):
    directory = task_dir(args.task)
    path = directory / "plan.json"
    if not path.exists():
        raise ValueError("no plan to amend; create it first with plan")
    plan = load(path)
    touch = normalize_scope_paths(args.touch)
    plan["paths"] = sorted(set(plan.get("paths", [])) | touch)
    plan["profiles"] = sorted(set(plan.get("profiles", [])) | set(args.profile) | profiles_for(touch))
    plan["requested_profiles"] = sorted(set(plan.get("requested_profiles", [])) | set(args.profile))
    plan["lanes"] = sorted(set(plan.get("lanes", [])) | set(args.lane) | ui_lanes(touch) |
                           set(group_selectors_by_lane(args.test)))
    plan["live"] = sorted(set(plan.get("live", [])) | set(args.live))
    if getattr(args, "full", False):
        plan["mode"] = "full"
    if getattr(args, "refactor", False) or "refactor" in args.profile:
        plan["refactor"] = True
        plan["schema"] = max(plan.get("schema", 1), 4)
        plan["profiles"] = sorted(set(plan["profiles"]) | {"refactor"})
    skipped_live = parse_skip_live(getattr(args, "skip_live", []))
    if skipped_live:
        plan.setdefault("skipped_live", {}).update(skipped_live)
    if plan.get("schema", 1) >= 3 or "swift_packages" in plan:
        plan["swift_packages"] = affected_swift_packages(plan["paths"])
    plan["tests"] = sorted(set(plan.get("tests", [])) | set(args.test))
    plan["tests"] = sorted(set(plan["tests"]) | default_selectors(plan, set(plan["profiles"])))
    if "tooling" in plan["profiles"]:
        plan["host_tests"] = True
    plan.setdefault("amendments", []).append({
        "time": now(), "note": args.note.strip(),
        "profiles": sorted(set(args.profile)), "tests": sorted(set(args.test)),
        "lanes": sorted(set(args.lane)), "live": sorted(set(args.live)),
        "touch": sorted(touch),
    })
    save(path, plan)
    print(json.dumps(plan | {"manual": list(review_items(plan, set(plan["profiles"]), changed_paths()).values())},
                     ensure_ascii=False, indent=2))
    return 0


def stop_group(process):
    # Descendants may outlive the original driver; clean the whole session.
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    process.wait()


def interrupt(signum, frame):
    raise KeyboardInterrupt


def run_command(args):
    directory = task_dir(args.task)
    command = args.command[1:] if args.command[:1] == ["--"] else args.command
    if not command:
        raise ValueError("provide a command after --")
    run_id = "host-" + uuid.uuid4().hex[:12]
    log = directory / "runs" / (run_id + ".log")
    log.parent.mkdir(exist_ok=True)
    scope = getattr(args, "scope", None)
    if scope is None and args.kind == "unittest":
        scope = "scripts"
    diagnostic = bool(getattr(args, "diagnostic", False))
    before = fingerprint()
    before_scope = fingerprint(scope) if scope and scope != "all" else None
    record = {"kind": args.kind, "time": now(), "fingerprint": before,
              "diagnostic": diagnostic,
              "command": command, "log": str(log.relative_to(directory)), "timeout": args.timeout,
              "status": "in_progress"}
    if scope and scope != "all":
        record["scope"] = scope
        record["scope_fingerprint"] = before_scope
    if getattr(args, "package_name", None):
        record["package"] = args.package_name
        record["filtered"] = bool(getattr(args, "filtered", False))
    if getattr(args, "wraps_lane", None):
        record["wraps_lane"] = args.wraps_lane
    record_path = directory / "runs" / (run_id + ".json")
    save(record_path, record)
    with log.open("w") as output:
        process = subprocess.Popen(command, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            code = process.wait(timeout=args.timeout)
        except subprocess.TimeoutExpired:
            stop_group(process)
            code = 124
        except KeyboardInterrupt:
            stop_group(process)
            code = 130
    errors = []
    if code == 124:
        errors.append(f"command timed out after {args.timeout}s")
    elif code:
        errors.append(f"command exited {code}")
    if before_scope is not None:
        if before_scope != fingerprint(scope):
            errors.append(f"implementation in scope '{scope}' changed during command")
    elif before != fingerprint():
        errors.append("implementation changed during command")
    if args.kind == "unittest":
        text = log.read_text(errors="replace")
        counts = re.findall(r"^Ran (\d+) tests? in .+$", text, re.MULTILINE)
        count = int(counts[-1]) if counts else 0
        statuses = re.findall(r"^OK(?: \(([^\n]*)\))?[ \t]*$", text, re.MULTILINE)
        skipped = re.findall(r"skipped=(\d+)", statuses[-1]) if statuses else []
        record.update(total=count, skipped=int(skipped[-1]) if skipped else 0)
        if not count or not statuses or statuses[-1]:
            errors.append("unittest must execute at least one test with no failures/skips")
    if args.kind == "swift-test":
        text = log.read_text(errors="replace")
        # Swift Testing / XCTest mixed output: sum executed tests across both runners
        # and detect any reported failure counts.
        xc_matches = re.findall(r"Executed (\d+) tests?, with (\d+) failures?", text)
        xc_executed = sum(int(count) for count, _ in xc_matches)
        if any(int(fails) > 0 for _, fails in xc_matches):
            errors.append("swift test reported XCTest failures")
        st_run_matches = re.findall(r"Test run with (\d+) tests? (?:in|passed)", text)
        st_executed = sum(int(count) for count in st_run_matches)
        if st_executed == 0:
            st_executed = len(re.findall(r"✔\s+Test\s+", text))
        if re.search(r"✘\s+Test\s+|Test run with \d+ tests? .*failed", text, re.IGNORECASE):
            errors.append("swift test reported Swift Testing failures")
        executed = xc_executed + st_executed
        if code:
            errors.append(f"swift test exited {code}")
        elif executed == 0 and "passed" not in text.lower():
            errors.append("swift test produced no recognizable executed tests")
        record.update(total=executed, skipped=0)
    record.update(returncode=code, errors=errors, status="passed" if not errors else "failed")
    save(record_path, record)
    print(json.dumps({"status": record["status"], "record": str(record_path), "log": record["log"],
                      "tests": record.get("total"), "errors": errors}, ensure_ascii=False))
    return bool(errors)


def run_tests(args):
    plan = load(task_dir(args.task) / "plan.json")
    host_only = bool(getattr(args, "host", False))
    diagnostic = bool(getattr(args, "diagnostic", False))
    skip_opt_in = bool(getattr(args, "skip_opt_in", False))
    failed = False

    if (host_only or (not getattr(args, "lane", None) and not args.live)) and plan.get("swift_packages"):
        for pkg in plan["swift_packages"]:
            failed = run_swift_test(argparse.Namespace(
                task=args.task, package=pkg, filter=None,
                timeout=args.timeout or 300, diagnostic=diagnostic
            )) or failed
    if host_only:
        if plan.get("host_tests"):
            failed = run_command(argparse.Namespace(
                task=args.task, kind="unittest", timeout=args.timeout or 180,
                scope="scripts", diagnostic=diagnostic,
                command=[sys.executable, "-m", "unittest", "discover", "-s", "scripts/tests"]
            )) or failed
        return failed

    if args.live:
        items = [item for item in live_items(plan, changed_paths())
                 if not args.lane or item["lane"] == args.lane]
        for item in items:
            if not item["test"]:
                print(f"{item['id']}: complete and record the original action in the live App")
        selectors = sorted({item["test"] for item in items if item["test"]})
    else:
        chosen = set(plan["tests"])
        if not chosen or plan.get("schema", 1) >= 2:
            chosen |= default_selectors(plan, set(plan["profiles"]))
        selectors = sorted(chosen)
    if not selectors:
        if not args.live and plan.get("swift_packages") and not getattr(args, "lane", None):
            return failed
        raise ValueError("no automated live cases for this scope; see the plan for App checks" if args.live else
                         "plan has no XCTest selectors; add the affected entry's --test or run its host checks")
    groups = group_selectors_by_lane(selectors)
    if getattr(args, "lane", None):
        if args.lane not in groups:
            raise ValueError(f"--lane {args.lane} has no selectors in this plan")
        groups = {args.lane: groups[args.lane]}
    for lane, lane_selectors in groups.items():
        script = ROOT / LANE_SCRIPTS[lane]
        if not script.exists():
            raise ValueError(f"missing lane script for {lane}: {script}")
        command = [str(script), "--wait-timeout", "60", "--task", args.task]
        if args.device and lane in {"tv", "ios"}:
            command += ["--device", args.device]
        command += ["verify"]
        if args.skip_build:
            command += ["--skip-build"]
        if skip_opt_in and lane in {"tv", "ios", "mac"}:
            command += ["--skip-opt-in"]
        if diagnostic:
            command += ["--diagnostic"]
        command += ["--"] + ["-only-testing:" + s for s in lane_selectors]
        if args.live:
            command = ["env", "TEST_RUNNER_DOKI_LIVE_UI=1"] + command
        failed = run_command(argparse.Namespace(
            task=args.task, kind="live-app" if args.live else "command",
            timeout=args.timeout or (420 if args.live else 900), command=command,
            scope=lane, diagnostic=diagnostic,
            wraps_lane=None if args.live else lane,
        )) or failed
    return failed


def run_swift_test(args):
    """Host-side `swift test` for Packages/*; records structured pass/fail."""
    directory = task_dir(args.task)
    package = Path(args.package)
    if not package.is_absolute():
        package = ROOT / package
    if not (package / "Package.swift").exists():
        raise ValueError(f"not a Swift package: {package}")
    jobs = os.environ.get("DOKI_BUILD_JOBS", "4").strip() or "4"
    # Cap build parallelism to avoid thermal throttling on fanless Air M2, while
    # keeping test execution deterministic for @MainActor / URLProtocol suites.
    command = ["swift", "test", "--package-path", str(package), "-j", jobs, "--no-parallel"]
    if args.filter:
        command += ["--filter", args.filter]
    pkg_name = package.resolve().name
    scope = f"pkg:{pkg_name}" if pkg_name in PACKAGE_DEPENDENTS else "all"
    return run_command(argparse.Namespace(
        task=args.task, kind="swift-test", timeout=args.timeout, command=command,
        scope=scope, package_name=pkg_name, filtered=bool(args.filter),
        diagnostic=bool(getattr(args, "diagnostic", False)),
    ))


def record_is_fresh(entry, current, scope_fps=None):
    if entry.get("fingerprint") == current:
        return True
    scope = entry.get("scope")
    if scope and scope in SCOPE_PATTERNS:
        if scope_fps is None:
            expected_fp = fingerprint(scope)
        else:
            if scope not in scope_fps:
                scope_fps[scope] = fingerprint(scope)
            expected_fp = scope_fps[scope]
        return entry.get("scope_fingerprint") == expected_fp
    return False


def attempt_resolved(record, fresh):
    later = [r for r in fresh if r["status"] == "passed" and r["time"] > record["time"]]
    if record["kind"] == "xctest":
        if any(r["kind"] == "xctest" and r.get("expected", r.get("command")) == record.get("expected", record.get("command"))
               for r in later):
            return True
        tests = record.get("tests") or []
        if not tests:
            return any(r["kind"] == "xctest" and r.get("scope") == record.get("scope") for r in later)
        failed_ids = {c["id"] for c in tests if c.get("result") != "Passed"}
        if failed_ids:
            passed_later_ids = {c["id"] for r in later if r["kind"] == "xctest"
                                for c in r.get("tests", []) if c.get("result") == "Passed"}
            return failed_ids.issubset(passed_later_ids)
        return False
    if record["kind"] == "swift-test":
        # A transient package-test failure (for example the timing-sensitive
        # artwork-map cache assertion on a busy Mac) is resolved by a later
        # passing run of the same package, not by an unrelated lane.
        package = record.get("package")
        return any(
            r["kind"] == "swift-test" and r.get("package") == package
            for r in later
        )
    if record["kind"] == "command" and record.get("wraps_lane"):
        lane = record["wraps_lane"]
        return any((r["kind"] == "xctest" and r.get("scope") == lane) or
                   (r["kind"] == "command" and r.get("wraps_lane") == lane)
                   for r in later)
    return any(r["kind"] == record["kind"] and
               r.get("expected", r.get("command")) == record.get("expected", record.get("command"))
               for r in later)


def review(args):
    directory = task_dir(args.task)
    plan = load(directory / "plan.json")
    item = review_items(plan, plan["profiles"], changed_paths()).get(args.item)
    if item is None:
        raise ValueError("unknown manual review item")
    is_live = "lane" in item
    current = fingerprint()
    if args.result == "blocked":
        if not is_live:
            raise ValueError("blocked is only available for live App checks")
        if args.run or args.evidence or args.at:
            raise ValueError("use failed with run/evidence when the check was executed")
        save(directory / "reviews" / (args.item + "-" + uuid.uuid4().hex[:12] + ".json"),
             {"item": args.item, "time": now(), "fingerprint": current,
              "result": "blocked", "note": args.note})
        print("live App check blocked; the task remains unverified")
        return 0
    if not args.run or not args.evidence:
        raise ValueError("passed/failed reviews require --run and --evidence")
    run_path = evidence_file(directory, args.run)
    if run_path.parent != (directory / "runs").resolve():
        raise ValueError("--run must reference a recorded run in this task")
    run = load(run_path)
    if run.get("diagnostic"):
        raise ValueError("diagnostic runs cannot close a review")
    if not record_is_fresh(run, current):
        raise ValueError("review must refer to a run of the current implementation")
    if args.result == "passed" and run.get("status") != "passed":
        raise ValueError("a successful review needs a successful execution record")
    if is_live and run.get("kind") != "live-app":
        raise ValueError("live verification requires a recorded live-app run")
    files = [file_proof(directory, name) for name in args.evidence]
    suffixes = {Path(f["path"]).suffix.lower() for f in files}
    if item["media"] == "image" and not suffixes & {".png", ".jpg", ".jpeg"}:
        raise ValueError("this review requires a screenshot")
    if item["media"] == "video" and (not suffixes & {".mp4", ".mov"} or not args.at):
        raise ValueError("this review requires a recording and --at seconds (repeatable)")
    if any(not math.isfinite(t) or t < 0 for t in args.at):
        raise ValueError("review time points must be finite nonnegative seconds")
    entry = {"item": args.item, "time": now(), "fingerprint": current,
             "result": args.result, "note": args.note, "files": files, "at": args.at,
             "run": file_proof(directory, str(run_path))}
    if run.get("scope") and run.get("scope_fingerprint"):
        entry["scope"] = run["scope"]
        entry["scope_fingerprint"] = run["scope_fingerprint"]
    save(directory / "reviews" / (args.item + "-" + uuid.uuid4().hex[:12] + ".json"), entry)
    print("review recorded; this is an explicit attestation, not automatic visual validation")
    return 0


def check_plan(directory, plan, current, paths):
    errors = []
    scope_fps = {}
    profiles = set(plan["profiles"]) | profiles_for(plan.get("paths", []))
    missing_profiles = profiles_for(paths) - profiles - {"docs"}
    if missing_profiles:
        errors.append("new scope requires profiles: " + ", ".join(sorted(missing_profiles)))
    required = set(plan["tests"]) | default_selectors(plan, profiles)
    records = [load(p) for p in sorted((directory / "runs").glob("*.json"))]
    fresh = [r for r in records if not r.get("diagnostic") and record_is_fresh(r, current, scope_fps)]
    is_refactor = bool(plan.get("refactor")) or "refactor" in profiles
    if plan.get("schema", 1) >= 2 and not is_refactor:
        affected_ui = ui_lanes(set(plan["paths"]) | set(paths))
        if "ui" in profiles and not affected_ui:
            affected_ui = set(plan["lanes"]) or {"tv"}
        cua_passed_lanes = {
            r.get("scope") for r in fresh
            if r.get("kind") == "cua" and r.get("status") == "passed" and r.get("scope")
        }
        covered_lanes = set(group_selectors_by_lane(required)) | (
            cua_passed_lanes if plan.get("schema", 1) >= 4 else set()
        )
        for lane in sorted(affected_ui - covered_lanes):
            suffix = " or record-cua" if lane == "mac" and plan.get("schema", 1) >= 4 else ""
            errors.append(f"{lane} UI changes require a targeted --test selector{suffix}")
    swift_packages = plan.get("swift_packages", [])
    if "logic" in profiles and not required and not swift_packages:
        errors.append("logic changes require explicit relevant --test selectors in plan")
    for pkg_path in swift_packages:
        pkg_name = Path(pkg_path).name
        pkg_matches = [r for r in fresh if r.get("kind") == "swift-test"
                       and r.get("package") == pkg_name and not r.get("filtered")]
        latest = max(pkg_matches, key=lambda r: r["time"], default=None)
        if latest is None or latest["status"] != "passed":
            errors.append(f"required swift-test not passed on current implementation: {pkg_path}")
    for selector in sorted(required):
        matching = [r for r in fresh if r.get("kind") == "xctest" and
                    any(selection_matches(selector, c["id"]) for c in r.get("tests", []))]
        latest = max(matching, key=lambda r: r["time"], default=None)
        if latest is None or latest["status"] != "passed" or any(
                c["result"] != "Passed" for c in latest["tests"] if selection_matches(selector, c["id"])):
            errors.append("required test not passed on current implementation: " + selector)
    if plan.get("host_tests") or "tooling" in profiles:
        host = [r for r in fresh if r.get("kind") == "unittest"]
        latest = max(host, key=lambda r: r["time"], default=None)
        if latest is None or latest["status"] != "passed":
            errors.append("host unittest regression missing/failed/skipped on current implementation")
    # Unknown/aborted sessions cannot disappear behind a later unrelated green run.
    unresolved = []
    for record in fresh:
        if record["status"] == "passed":
            continue
        if not attempt_resolved(record, fresh):
            unresolved.append(record.get("bundle", record.get("log")))
    if unresolved:
        errors.append("unresolved failed attempts: " + ", ".join(str(p) for p in unresolved))
    reviews = [load(p) for p in (directory / "reviews").glob("*.json")]
    items = review_items(plan, profiles, paths)
    live_results = {}
    for item in items.values():
        candidates = [r for r in reviews if r["item"] == item["id"] and record_is_fresh(r, current, scope_fps)]
        latest = max(candidates, key=lambda r: r["time"], default=None)
        if "lane" in item:
            live_results[item["id"]] = {"result": latest["result"] if latest else "pending",
                                         "note": latest["note"] if latest else ""}
        if latest is None or latest["result"] != "passed":
            errors.append("manual review missing/failed: " + item["id"])
            continue
        if not latest.get("run"):
            errors.append("review is not linked to an execution: " + item["id"])
            if "lane" in item:
                live_results[item["id"]]["result"] = "invalid"
            continue
        for proof in latest["files"] + ([latest["run"]] if latest.get("run") else []):
            try:
                if file_proof(directory, proof["path"]) != proof:
                    raise ValueError("evidence contents changed")
                if proof == latest["run"]:
                    run = load(directory / proof["path"])
                    if run.get("diagnostic") or not record_is_fresh(run, current, scope_fps):
                        raise ValueError("review run is stale or diagnostic")
                    if "lane" in item and (run.get("kind"), run.get("status")) != ("live-app", "passed"):
                        raise ValueError("live verification requires a successful current live-app run")
            except ValueError as error:
                errors.append(f"review {item['id']}: {error}")
                if "lane" in item:
                    live_results[item["id"]]["result"] = "invalid"
    return {"task": plan["task"], "time": now(), "fingerprint": current,
            "mode": plan.get("mode", "full"),
            "status": "implemented_unverified" if errors else "verified", "errors": errors,
            "attempts": len(records), "current_attempts": len(fresh), "live": live_results,
            "results": [{"kind": r["kind"], "time": r["time"], "status": r["status"],
                         "diagnostic": bool(r.get("diagnostic")),
                         "scope": r.get("scope"),
                         "current": record_is_fresh(r, current, scope_fps), "returncode": r.get("returncode"),
                         "counts": {"total": r.get("summary", {}).get("totalTestCount", r.get("total")),
                                    "passed": r.get("summary", {}).get("passedTests"),
                                    "failed": r.get("summary", {}).get("failedTests"),
                                    "skipped": r.get("summary", {}).get("skippedTests", r.get("skipped"))},
                         "evidence": r.get("bundle", r.get("log")), "errors": r.get("errors", [])}
                        for r in records],
            "scope": profiles_for(paths) | profiles}


def check(args):
    directory = task_dir(args.task)
    report = check_plan(directory, load(directory / "plan.json"), fingerprint(), changed_paths())
    for command in (
        [sys.executable, "scripts/check-docs.py"],
        [sys.executable, "scripts/sync-opt-in-tests.py", "--check"],
        ["git", "diff", "--check"],
    ):
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=60)
        if result.returncode:
            report["errors"].append(" ".join(command) + ": " + result.stdout + result.stderr)
    if report["errors"]:
        report["status"] = "implemented_unverified"
    report["scope"] = sorted(report["scope"])
    save(directory / "acceptance.json", report)
    summary = report if args.details else {key: report[key] for key in
                                          ("task", "status", "errors", "current_attempts", "live")}
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    return bool(report["errors"])


def main():
    signal.signal(signal.SIGTERM, interrupt)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    fp = commands.add_parser("fingerprint")
    fp.add_argument("--scope", choices=["all"] + sorted(SCOPE_PATTERNS), default="all")
    plan = commands.add_parser("plan")
    plan.add_argument("task")
    plan.add_argument("--mode", choices=("targeted", "full"), default="targeted")
    plan.add_argument("--full", action="store_true", help="expand profile UI suites (L2 full regression)")
    plan.add_argument("--refactor", action="store_true", help="pure structural/build refactor (no visual/playback change)")
    plan.add_argument("--profile", action="append", choices=PROFILES, default=[])
    plan.add_argument("--test", action="append", default=[])
    plan.add_argument("--lane", action="append", choices=LANE_SCRIPTS, default=[])
    plan.add_argument("--live", action="append", default=[],
                      choices=[f"{service}:{lane}" for service in LIVE_PATHS for lane in LANE_SCRIPTS])
    plan.add_argument("--skip-live", action="append", default=[],
                      help="skip auto-inferred live check with reason: service:lane:reason")
    plan.add_argument("--touch", action="append", default=[],
                      help="intended repository path(s) for pre-coding scope inference")
    plan.add_argument("--expect", required=True)
    plan.add_argument("--repro", required=True, help="original reproduction or explicit not-applicable reason")
    amend = commands.add_parser("amend")
    amend.add_argument("task")
    amend.add_argument("--full", action="store_true", help="upgrade plan mode to full L2 regression")
    amend.add_argument("--refactor", action="store_true", help="mark as pure structural/build refactor")
    amend.add_argument("--profile", action="append", choices=PROFILES, default=[])
    amend.add_argument("--test", action="append", default=[])
    amend.add_argument("--lane", action="append", choices=LANE_SCRIPTS, default=[])
    amend.add_argument("--live", action="append", default=[],
                       choices=[f"{service}:{lane}" for service in LIVE_PATHS for lane in LANE_SCRIPTS])
    amend.add_argument("--skip-live", action="append", default=[],
                       help="skip auto-inferred live check with reason: service:lane:reason")
    amend.add_argument("--touch", action="append", default=[],
                       help="newly intended repository path(s)")
    amend.add_argument("--note", default="", help="why the scope was extended")
    run = commands.add_parser("run")
    run.add_argument("task")
    run.add_argument("--kind", choices=("command", "unittest", "swift-test", "live-app"), default="command")
    run.add_argument("--timeout", type=int, default=600)
    run.add_argument("--package", help="for --kind swift-test: Packages/DokiCore etc.")
    run.add_argument("--filter", help="optional swift test --filter")
    run.add_argument("--scope", choices=["all"] + sorted(SCOPE_PATTERNS), help="optional fingerprint scope")
    run.add_argument("--diagnostic", action="store_true", help="inner-loop run; never blocks check or closes gate")
    run.add_argument("command", nargs="*")
    tests = commands.add_parser("test")
    tests.add_argument("task")
    tests.add_argument("--timeout", type=int)
    tests.add_argument("--live", action="store_true", help="only run the plan's real-data App smoke tests")
    tests.add_argument("--host", action="store_true", help="only run affected Packages swift test / scripts unittest")
    tests.add_argument("--skip-build", action="store_true", help="reuse a current implementation's lane build")
    tests.add_argument("--skip-opt-in", action="store_true", help="exclude opt-in live tests when supported by lane")
    tests.add_argument("--diagnostic", action="store_true", help="inner-loop run; never blocks check or closes gate")
    tests.add_argument("--device")
    tests.add_argument("--lane", choices=("tv", "ios", "mac"), help="optional single-lane filter")
    record = commands.add_parser("record-xctest")
    record.add_argument("task")
    record.add_argument("--bundle", required=True)
    record.add_argument("--fingerprint", required=True)
    record.add_argument("--scope-fingerprint", help="scoped fingerprint for the lane at verify start")
    record.add_argument("--lane", choices=("tv", "ios", "mac"))
    record.add_argument("--diagnostic", action="store_true")
    record.add_argument("--exit-code", required=True, type=int)
    record.add_argument("--expected", action="append", default=[])
    cua = commands.add_parser("record-cua")
    cua.add_argument("task")
    cua.add_argument("--lane", choices=("mac", "ios", "tv"), default="mac")
    cua.add_argument("--status", choices=("passed", "failed"), default="passed")
    cua.add_argument("--evidence", action="append", default=[])
    cua.add_argument("--note", required=True)
    cua.add_argument("--diagnostic", action="store_true")
    rev = commands.add_parser("review")
    rev.add_argument("task")
    rev.add_argument("item")
    rev.add_argument("--evidence", action="append", default=[])
    rev.add_argument("--run", help="runs/<record>.json for the reviewed implementation")
    rev.add_argument("--note", required=True)
    rev.add_argument("--at", action="append", default=[], type=float)
    rev.add_argument("--result", choices=("passed", "failed", "blocked"), required=True)
    final = commands.add_parser("check")
    final.add_argument("task")
    final.add_argument("--details", action="store_true")
    raw_argv = sys.argv[1:]
    trailing_command = None
    if raw_argv[:1] == ["run"] and "--" in raw_argv[1:]:
        sep = raw_argv.index("--", 1)
        trailing_command = raw_argv[sep + 1:]
        raw_argv = raw_argv[:sep]
    args = parser.parse_args(raw_argv)
    if trailing_command is not None:
        args.command = trailing_command
    try:
        if args.action == "fingerprint":
            print(fingerprint(None if args.scope == "all" else args.scope))
            return 0
        if args.action == "plan":
            return make_plan(args)
        if args.action == "amend":
            return amend_plan(args)
        if args.action == "run":
            if not 1 <= args.timeout <= 3600:
                raise ValueError("timeout must be 1..3600 seconds")
            if args.kind == "swift-test":
                if not args.package:
                    raise ValueError("--kind swift-test requires --package Packages/<Name>")
                return run_swift_test(args)
            if not args.command:
                raise ValueError("provide a command after --")
            return run_command(args)
        if args.action == "test":
            if args.timeout is not None and not 1 <= args.timeout <= 3600:
                raise ValueError("timeout must be 1..3600 seconds")
            return run_tests(args)
        if args.action == "record-xctest":
            return record_xctest(args)
        if args.action == "record-cua":
            return record_cua(args)
        if args.action == "review":
            if not args.note.strip():
                raise ValueError("review note cannot be empty")
            return review(args)
        return check(args)
    except (ValueError, OSError, KeyError, subprocess.SubprocessError) as error:
        print(f"acceptance: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
