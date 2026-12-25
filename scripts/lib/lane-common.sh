#!/bin/bash
# Shared helpers for tv-lane.sh, ios-lane.sh, and mac-lane.sh.
# Sourced by each platform lane script; not intended to be run directly.

DOKI_BUILD_JOBS="${DOKI_BUILD_JOBS:-4}"
DOKI_BUILD_NICE="${DOKI_BUILD_NICE:-10}"

valid_task_id() {
  case "$1" in
    ''|.*|*..*|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  return 0
}

meta_get() {
  [ -f "$META" ] || return 1
  sed -n "s/^$1=//p" "$META" | head -n 1
}

lane_busy() {
  [ -f "$LOCK" ] || return 1
  /usr/bin/lockf -s -k -t 0 "$LOCK" /usr/bin/true 2>/dev/null
  [ $? -eq 75 ]
}

require_worktree() {
  [ -n "$WORKTREE" ] || die "not inside a git worktree"
  cd "$WORKTREE" || die "cannot enter $WORKTREE"
  WORKTREE_REAL="$(pwd -P)"
}

cleanup_meta() {
  if [ -f "$META" ] && [ "$(meta_get token || true)" = "$TOKEN" ]; then
    rm -f "$META"
  fi
}

json_escape() {
  printf '%s' "$1" | tr '\n\t' '  ' | sed 's/\\/\\\\/g; s/"/\\"/g'
}

log_event() {
  local event="$1" code="${2:-}" size exit_json device_field=""
  [ -n "$LOG" ] || return 0
  mkdir -p "$(dirname "$LOG")" 2>/dev/null || return 0
  if [ -f "$LOG" ]; then
    size="$(stat -f %z "$LOG" 2>/dev/null || echo 0)"
    case "$size" in ''|*[!0-9]*) size=0 ;; esac
    if [ "$size" -gt 1048576 ]; then
      mv -f "$LOG" "$LOG.1" 2>/dev/null || true
    fi
  fi
  if [ -n "$code" ]; then exit_json="$code"; else exit_json="null"; fi
  if [ -n "${DEVICE:-}" ]; then
    device_field="\"device\":\"$(json_escape "$DEVICE")\","
  fi
  printf '{"ts":"%s","event":"%s","task":"%s","command":"%s","worktree":"%s","branch":"%s",%s"pid":%s,"exit":%s}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$event" "$(json_escape "$TASK")" "$(json_escape "$CMD")" \
    "$(json_escape "$WORKTREE")" "$(json_escape "$BRANCH")" "$device_field" "$$" "$exit_json" \
    >> "$LOG" 2>/dev/null || true
}

doki_xcodebuild() {
  case "$DOKI_BUILD_NICE" in
    ''|*[!0-9]*) DOKI_BUILD_NICE=10 ;;
  esac
  if [ "$DOKI_BUILD_NICE" -gt 0 ] && command -v nice >/dev/null 2>&1; then
    nice -n "$DOKI_BUILD_NICE" xcodebuild "$@"
  else
    xcodebuild "$@"
  fi
}

validate_result_bundle_path() {
  local evidence="$1" bundle="$2" label="$3"
  python3 - "$evidence" "$bundle" "$label" <<'PY' || return 2
import pathlib, sys
root, bundle = (pathlib.Path(p).resolve() for p in sys.argv[1:3])
label = sys.argv[3]
allowed = pathlib.Path.cwd().resolve() / '.local/artifacts'
if not root.is_relative_to(allowed) or not bundle.is_relative_to(root) or bundle.exists():
    sys.exit(f"{label}: result bundle must be new and inside the task evidence directory")
PY
}

append_opt_in_skips() {
  local opt_in_file="$1"
  [ -f "$opt_in_file" ] || die "missing $opt_in_file"
  while IFS= read -r opt_in_test; do
    case "$opt_in_test" in ''|\#*) continue ;; esac
    test_args+=("-skip-testing:$opt_in_test")
  done < "$opt_in_file"
}

under_lane_script() {
  local p="$1" script_name="$2" i=0 line first rest second
  while [ "$p" -gt 1 ] && [ "$i" -lt 12 ]; do
    line="$("$PS_BIN" -o command= -p "$p" 2>/dev/null || true)"
    line="$(printf '%s' "$line" | sed 's/^ *//')"
    first="${line%% *}"
    rest="${line#* }"
    [ "$rest" = "$line" ] && rest=""
    second="${rest%% *}"
    case "$first" in
      bash|/bin/bash|sh|/bin/sh|zsh|/bin/zsh|dash|/bin/dash)
        case "$second" in
          *scripts/"$script_name"|*"$script_name") return 0 ;;
        esac
        ;;
    esac
    p="$("$PS_BIN" -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    [ -n "$p" ] || return 1
    i=$((i + 1))
  done
  return 1
}

lane_archive_task() {
  local task="${1:-$TASK}" lane_label="${2:-lane}"
  [ -n "$task" ] || die "usage: $lane_label archive <task-id>"
  valid_task_id "$task" || die "invalid task id: $task (use letters, digits, . _ -)"
  require_worktree
  local src="$WORKTREE/.local/artifacts/$task"
  [ -d "$src" ] || die "no artifacts for $task: $src"
  if lane_busy && [ "$(meta_get dir || true)" = "$WORKTREE" ]; then
    die "lane is active in this worktree; finish or stop it before archiving"
  fi
  local main dst
  main="$(git -C "$WORKTREE" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
  [ -n "$main" ] || die "cannot determine the main worktree"
  if [ "$WORKTREE" = "$main" ]; then
    echo "already in the main worktree: ${src#$WORKTREE/}"
    return 0
  fi
  dst="$main/.local/artifacts/$task"
  [ -e "$dst" ] && die "target already exists: $dst (refusing to overwrite)"
  mkdir -p "$main/.local/artifacts" || die "cannot create $main/.local/artifacts"
  mv "$src" "$dst" || die "cannot move $src to $dst"
  echo "archived $task -> $dst"
}

resolve_default_simulator() {
  local platform="$1"
  python3 - "$platform" <<'PY'
import json
import re
import subprocess
import sys

platform = sys.argv[1].lower()
if platform not in ("ios", "tvos"):
    sys.exit(2)

def runtime_version(rt: str) -> tuple[int, ...]:
    m = re.search(r"(?:iOS|tvOS)-(\d+(?:-\d+)*)$", rt)
    if not m:
        return (0,)
    return tuple(int(part) for part in m.group(1).split("-"))

def generation_rank(name: str) -> int:
    m = re.search(r"\((\d+)(?:st|nd|rd|th) generation\)", name)
    return -int(m.group(1)) if m else 0

def name_priority(name: str) -> int:
    if platform == "ios":
        if name == "iPhone 17":
            return 0
        if name.startswith("iPhone 17"):
            return 1
        if name.startswith("iPhone"):
            return 2
        return 99
    if "Apple TV 4K" in name and "1080p" in name:
        return 0
    if "Apple TV 4K" in name:
        return 1
    if "Apple TV" in name:
        return 2
    return 99

try:
    proc = subprocess.run(
        ["xcrun", "simctl", "list", "devices", "available", "-j"],
        capture_output=True, text=True, timeout=10,
    )
    if proc.returncode == 0 and proc.stdout.strip().startswith("{"):
        data = json.loads(proc.stdout)
        candidates = []
        rt_token = ".iOS-" if platform == "ios" else ".tvOS-"
        for rt, devices in data.get("devices", {}).items():
            if rt_token not in rt:
                continue
            ver = runtime_version(rt)
            for dev in devices:
                if not dev.get("isAvailable", True):
                    continue
                name = dev.get("name", "")
                prio = name_priority(name)
                if prio >= 99:
                    continue
                booted_rank = 0 if dev.get("state") == "Booted" else 1
                candidates.append((
                    tuple(-v for v in ver),
                    prio,
                    generation_rank(name),
                    booted_rank,
                    name,
                    dev.get("udid", ""),
                ))
        if candidates:
            candidates.sort()
            print(candidates[0][5])
            sys.exit(0)
except Exception:
    pass

# Fallback for plain-text xcrun mocks in unit tests.
try:
    proc = subprocess.run(
        ["xcrun", "simctl", "list", "devices"],
        capture_output=True, text=True, timeout=10,
    )
    pattern = r"iPhone" if platform == "ios" else r"Apple TV"
    for line in proc.stdout.splitlines():
        if re.search(pattern, line):
            m = re.search(r"\(([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})\)", line)
            if m:
                print(m.group(1))
                sys.exit(0)
except Exception:
    pass
sys.exit(1)
PY
}
