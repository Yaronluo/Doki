#!/bin/bash
# Serialize tvOS simulator work across git worktrees.
#
# One Mac has one shared tvOS simulator (and one installation slot for
# com.doki.tv). Compiling and host-side package tests are safe to run from
# several worktrees at once; installing, launching, UI testing, screenshotting
# and recording are not. Every simulator-touching command goes through this
# wrapper, which holds a machine-wide lockf(1) lock for its duration.
#
# The lock is an OS advisory lock, so a crash or Ctrl-C releases it; there is
# no stale PID file to clean up. Compile-only work should NOT use this script.
#
# Usage:
#   tv-lane.sh [--wait] [--wait-timeout SECONDS] [--task ID] [--device UDID] <command> [arguments]
#
# Commands:
#   status                    show lane owner and simulator state (no lock)
#   verify [--skip-build] [--skip-opt-in] --
#     <test args>             build-for-testing -> install -> test, all under
#                             one lock; checks xcresult counts/required tests and
#                             records current implementation evidence;
#                             --skip-opt-in excludes scripts/tv-opt-in-tests.txt
#   build [xcodebuild args]   single-step build-for-testing (test preparation)
#   install [app path]        single-step install of the built Doki.app
#   launch [app args]         launch com.doki.tv (replacing a running copy)
#   test [xcodebuild args]    single-step test-without-building
#   record <name> [seconds]   record through scripts/tv-record.sh (needs --task)
#   screenshot [path]         save a PNG under .local/artifacts (needs --task
#                             when no explicit path is given)
#   exec -- <command...>      run any multi-step sequence under one lock
#   archive <task-id>         move this worktree's task evidence to the main
#                             worktree before merging (no lock)
#   log [-n N]                show recent lane audit entries (no lock)
#   doctor [--strict]         check for simulator commands outside the lane
#
# Options:
#   --wait                    wait instead of failing when the lane is busy
#   --wait-timeout SECONDS    give up after this long (implies --wait)
#   --task ID                 task/evidence id (default: $DOKI_TASK)
#   --device UDID             lane simulator (default: $DOKI_TV_DEVICE,
#                             then $DOKI_TV_SIMULATOR, then auto-detected newest
#                             available Apple TV simulator)
#
# Exit status: 75 when the lane is busy (lockf EX_TEMPFAIL); a wrapped command
# that itself exits 75 is indistinguishable. 2 means usage/configuration error;
# otherwise the wrapped command's status is returned.
set -uo pipefail

APP_BUNDLE_ID="com.doki.tv"
APP_PATH_REL=".local/DerivedData/Build/Products/Debug-appletvsimulator/Doki.app"
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SELF="$SELF_DIR/$(basename "$0")"
# shellcheck source=lib/lane-common.sh
source "$SELF_DIR/lib/lane-common.sh"

LOCK="${DOKI_TV_LANE_LOCK:-$HOME/Library/Caches/Doki/tv-lane.lock}"
META="$LOCK.meta"
LOG="${DOKI_TV_LANE_LOG:-$HOME/Library/Caches/Doki/tv-lane.log}"
PS_BIN="${DOKI_TV_LANE_PS:-ps}"

ORIG_ARGS=("$@")
WAIT=0
WAIT_TIMEOUT=0
TASK="${DOKI_TASK:-}"
DEVICE="${DOKI_TV_DEVICE:-${DOKI_TV_SIMULATOR:-}}"
EXPLICIT_DEVICE=0
HELD="${DOKI_TV_LANE_HELD:-0}"

die() { echo "tv-lane: $*" >&2; exit 2; }
note() { echo "tv-lane: $*" >&2; }

usage() {
  sed -n '2,/^set -uo pipefail$/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//'
}

# A command started by tv-lane must not call tv-lane again: it already holds
# the lane and would either block forever or corrupt the owner metadata.
if [ -n "${DOKI_TV_LANE_PID:-}" ] && [ "${DOKI_TV_LANE_PID}" != "$$" ]; then
  die "already inside a tv-lane command; call the underlying tool directly"
fi

while [ $# -gt 0 ]; do
  case "$1" in
    --wait) WAIT=1; shift ;;
    --wait-timeout)
      [ $# -ge 2 ] || die "--wait-timeout needs a value"
      WAIT_TIMEOUT="$2"; shift 2 ;;
    --wait-timeout=*) WAIT_TIMEOUT="${1#*=}"; shift ;;
    --task)
      [ $# -ge 2 ] || die "--task needs a value"
      TASK="$2"; shift 2 ;;
    --task=*) TASK="${1#*=}"; shift ;;
    --device)
      [ $# -ge 2 ] || die "--device needs a value"
      DEVICE="$2"; EXPLICIT_DEVICE=1; shift 2 ;;
    --device=*) DEVICE="${1#*=}"; EXPLICIT_DEVICE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) die "unknown option: $1 (try --help)" ;;
    *) break ;;
  esac
done

CMD="${1:-status}"
[ $# -gt 0 ] && shift
if [ "$EXPLICIT_DEVICE" -eq 1 ] && [ -z "$DEVICE" ]; then
  die "--device cannot be empty"
fi
case "$WAIT_TIMEOUT" in
  ''|*[!0-9]*) die "--wait-timeout must be a whole number of seconds" ;;
esac
[ "$WAIT_TIMEOUT" -gt 0 ] && WAIT=1

valid_task_id() {
  case "$1" in
    ''|.*|*..*|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  return 0
}

if [ -n "$TASK" ] && ! valid_task_id "$TASK"; then
  die "invalid task id: $TASK (use letters, digits, . _ -)"
fi

WORKTREE="$(git rev-parse --show-toplevel 2>/dev/null || true)"
BRANCH=""
if [ -n "$WORKTREE" ]; then
  BRANCH="$(git -C "$WORKTREE" branch --show-current 2>/dev/null || true)"
  [ -n "$BRANCH" ] || BRANCH="(detached)"
fi

meta_get() {
  [ -f "$META" ] || return 1
  sed -n "s/^$1=//p" "$META" | head -n 1
}

lane_busy() {
  [ -f "$LOCK" ] || return 1
  /usr/bin/lockf -s -k -t 0 "$LOCK" /usr/bin/true 2>/dev/null
  [ $? -eq 75 ]
}

show_lane() {
  local pid task dir branch started cmd device
  pid="$(meta_get pid || true)"
  task="$(meta_get task || true)"
  dir="$(meta_get dir || true)"
  branch="$(meta_get branch || true)"
  started="$(meta_get started || true)"
  cmd="$(meta_get command || true)"
  device="$(meta_get device || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "lane: busy (pid $pid)"
  else
    echo "lane: busy (owner metadata unavailable)"
  fi
  [ -n "$task" ] && echo "  task: $task"
  [ -n "$cmd" ] && echo "  command: $cmd"
  [ -n "$branch" ] && echo "  branch: $branch"
  [ -n "$dir" ] && echo "  worktree: $dir"
  [ -n "$device" ] && echo "  device: $device"
  [ -n "$started" ] && echo "  started: $started"
  return 0
}

ensure_device_selected() {
  if [ -z "$DEVICE" ]; then
    DEVICE="$(resolve_default_simulator tvos || true)"
  fi
  if [ -n "$DEVICE" ]; then
    export DOKI_TV_DEVICE="$DEVICE"
    export DOKI_TV_SIMULATOR="$DEVICE"
  fi
}

device_line() {
  local line
  ensure_device_selected
  if [ -z "$DEVICE" ]; then
    echo "device: (none available; install a tvOS Simulator runtime or set DOKI_TV_DEVICE)"
    return 0
  fi
  line="$(xcrun simctl list devices 2>/dev/null | grep -F "$DEVICE" | head -n 1 || true)"
  if [ -n "$line" ]; then
    echo "device: $(echo "$line" | sed 's/^[[:space:]]*//')"
  else
    echo "device: $DEVICE (not found; set DOKI_TV_DEVICE)"
  fi
}

resolve_device() {
  ensure_device_selected
  [ -n "$DEVICE" ] \
    || die "no available tvOS simulator found (set DOKI_TV_DEVICE; see: xcrun simctl list devices available)"
  xcrun simctl list devices 2>/dev/null | grep -qF "$DEVICE" \
    || die "simulator $DEVICE not found (set DOKI_TV_DEVICE; see: xcrun simctl list devices available)"
}

require_worktree() {
  [ -n "$WORKTREE" ] || die "not inside a git worktree"
  cd "$WORKTREE" || die "cannot enter $WORKTREE"
  WORKTREE_REAL="$(pwd -P)"
}

write_meta() {
  local tmp="$META.$$"
  {
    printf 'pid=%s\n' "$$"
    printf 'token=%s\n' "$TOKEN"
    printf 'task=%s\n' "$TASK"
    printf 'dir=%s\n' "$WORKTREE"
    printf 'branch=%s\n' "$BRANCH"
    printf 'device=%s\n' "$DEVICE"
    printf 'started=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'command=%s\n' "$CMD"
  } > "$tmp" || die "cannot write lane metadata: $tmp"
  mv "$tmp" "$META" || die "cannot install lane metadata: $META"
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
  local event="$1" code="${2:-}" size exit_json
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
  printf '{"ts":"%s","event":"%s","task":"%s","command":"%s","worktree":"%s","branch":"%s","device":"%s","pid":%s,"exit":%s}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$event" "$(json_escape "$TASK")" "$(json_escape "$CMD")" \
    "$(json_escape "$WORKTREE")" "$(json_escape "$BRANCH")" "$(json_escape "$DEVICE")" "$$" "$exit_json" \
    >> "$LOG" 2>/dev/null || true
}

on_lane_exit() {
  local rc=$?
  if [ "${VERIFY_PENDING:-0}" -eq 1 ]; then
    # Signals and unexpected exits must leave failed evidence as well.
    [ "$rc" -ne 0 ] || rc=130
    "${record[@]}" --exit-code "$rc" || true
  fi
  cleanup_meta
  log_event end "$rc"
}

under_lane() {
  under_lane_script "$1" "tv-lane.sh"
}

build_for_testing() {
  local scheme="${LANE_SCHEME:-DokiTV}"
  doki_xcodebuild -project "$WORKTREE/Doki.xcodeproj" -scheme "$scheme" \
    -destination "platform=tvOS Simulator,id=$DEVICE" \
    -derivedDataPath "$WORKTREE/.local/DerivedData" \
    -jobs "$DOKI_BUILD_JOBS" \
    COMPILER_INDEX_STORE_ENABLE=NO \
    CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
    build-for-testing "$@"
}

test_without_building() {
  local scheme="${LANE_SCHEME:-DokiTV}"
  doki_xcodebuild -project "$WORKTREE/Doki.xcodeproj" -scheme "$scheme" \
    -destination "platform=tvOS Simulator,id=$DEVICE" \
    -derivedDataPath "$WORKTREE/.local/DerivedData" \
    -jobs "$DOKI_BUILD_JOBS" \
    -parallel-testing-enabled NO \
    test-without-building "$@"
}

install_lane_app() {
  local app="${1:-$WORKTREE/$APP_PATH_REL}"
  [ -d "$app" ] || die "no built app at $app (run: tv-lane.sh build or verify)"
  xcrun simctl terminate "$DEVICE" "$APP_BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl install "$DEVICE" "$app"
}

doctor_report() {
  local strict="${1:-0}" warnings=0 pid ppid cmd short
  if lane_busy; then
    show_lane
  else
    echo "lane: free"
  fi
  device_line
  echo "lock: $LOCK"
  echo "log: $LOG"
  while read -r pid ppid cmd; do
    [ -n "$pid" ] || continue
    case "$cmd" in
      *xcodebuild*|*simctl*) ;;
      *) continue ;;
    esac
    case "$cmd" in
      *"tv-lane.sh"*|*grep*|*doctor*|*"ps -"*) continue ;;
    esac
    case "$cmd" in
      *"tvOS Simulator"*|*"-destination"*|*"simctl install"*|*"simctl launch"*|*"simctl io"*|*"simctl boot"*|*"simctl shutdown"*|*"simctl erase"*) ;;
      *) continue ;;
    esac
    short="$(printf '%s' "$cmd" | cut -c1-220)"
    if under_lane "$pid"; then
      echo "  ok: $pid $short"
    else
      echo "  WARN: $pid outside lane: $short"
      warnings=$((warnings + 1))
    fi
  done < <("$PS_BIN" -axo pid=,ppid=,command= 2>/dev/null)
  if [ "$warnings" -eq 0 ]; then
    echo "no simulator command outside the lane detected"
  else
    echo "warnings: $warnings process(es) outside the lane"
  fi
  if [ -f "$LOG" ]; then
    echo "recent lane log:"
    tail -n 5 "$LOG"
  fi
  if [ "$strict" -eq 1 ] && [ "$warnings" -gt 0 ]; then
    return 1
  fi
  return 0
}

# Re-exec under lockf so the OS lock lives exactly as long as this command.
# -k keeps the file, avoiding unlink/recreate races; lockf still detects the
# lock state from the file descriptor, not from the file's existence.
NEEDS_LANE=1
case "$CMD" in
  status|archive|log|doctor|help|-h|--help) NEEDS_LANE=0 ;;
esac

if [ "$NEEDS_LANE" -eq 1 ] && [ "$HELD" != "1" ]; then
  [ -x /usr/bin/lockf ] || die "missing /usr/bin/lockf"
  mkdir -p "$(dirname "$LOCK")" || die "cannot create lock directory: $(dirname "$LOCK")"
  : >> "$LOCK" || die "cannot create lock file: $LOCK"

  if [ "$WAIT" -eq 1 ]; then
    WAIT_MARKER="$META.started.$$"
    rm -f "$WAIT_MARKER"
    if lane_busy; then
      if [ "$WAIT_TIMEOUT" -gt 0 ]; then
        note "lane is busy; waiting up to ${WAIT_TIMEOUT}s (Ctrl-C to give up)"
      else
        note "lane is busy; waiting (Ctrl-C to give up)"
      fi
      show_lane >&2
    fi
    (
      i=0
      while [ "$i" -lt 3600 ]; do
        sleep 1
        [ -f "$WAIT_MARKER" ] && exit 0
        i=$((i + 1))
        if [ $((i % 15)) -eq 0 ]; then
          note "still waiting for lane..."
        fi
      done
    ) &
    HB=$!
    trap 'kill "$HB" 2>/dev/null; rm -f "$WAIT_MARKER"; exit 130' INT TERM
    if [ "$WAIT_TIMEOUT" -gt 0 ]; then
      /usr/bin/lockf -s -k -t "$WAIT_TIMEOUT" "$LOCK" env DOKI_TV_LANE_HELD=1 DOKI_TV_LANE_MARKER="$WAIT_MARKER" "$SELF" "${ORIG_ARGS[@]}"
    else
      /usr/bin/lockf -s -k "$LOCK" env DOKI_TV_LANE_HELD=1 DOKI_TV_LANE_MARKER="$WAIT_MARKER" "$SELF" "${ORIG_ARGS[@]}"
    fi
    rc=$?
    trap - INT TERM
    kill "$HB" 2>/dev/null || true
    wait "$HB" 2>/dev/null || true
    rm -f "$WAIT_MARKER"
    if [ "$rc" -eq 75 ] && [ "$WAIT_TIMEOUT" -gt 0 ]; then
      note "timed out after ${WAIT_TIMEOUT}s waiting for lane"
      show_lane >&2
    fi
    exit "$rc"
  fi

  /usr/bin/lockf -s -k -t 0 "$LOCK" env DOKI_TV_LANE_HELD=1 "$SELF" "${ORIG_ARGS[@]}"
  rc=$?
  if [ "$rc" -eq 75 ]; then
    note "lane is busy; '$CMD' was not started."
    show_lane >&2
    note "rerun with --wait to wait for the owner, or retry later."
  fi
  exit "$rc"
fi

if [ "$HELD" = "1" ]; then
  TOKEN="$$-$(date +%s)-${RANDOM}"
  trap on_lane_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  write_meta
  log_event start
  if [ -n "${DOKI_TV_LANE_MARKER:-}" ]; then
    : > "$DOKI_TV_LANE_MARKER" 2>/dev/null || true
  fi
fi

export DOKI_TV_DEVICE="$DEVICE"
export DOKI_TV_SIMULATOR="$DEVICE"
export DOKI_TV_LANE_LOCK="$LOCK"
[ -n "$TASK" ] && export DOKI_TASK="$TASK"
export DOKI_TV_LANE_PID="$$"

case "$CMD" in
  status)
    if lane_busy; then
      show_lane
    else
      echo "lane: free"
    fi
    device_line
    exit 0
    ;;

  log)
    n=20
    while [ $# -gt 0 ]; do
      case "$1" in
        -n) [ $# -ge 2 ] || die "log -n needs a value"; n="$2"; shift 2 ;;
        -n=*) n="${1#*=}"; shift ;;
        *) die "usage: tv-lane.sh log [-n N]" ;;
      esac
    done
    case "$n" in
      ''|*[!0-9]*) die "log -n must be a whole number" ;;
    esac
    [ -f "$LOG" ] || { echo "no lane log at $LOG"; exit 0; }
    tail -n "$n" "$LOG"
    exit 0
    ;;

  doctor)
    strict=0
    if [ "${1:-}" = "--strict" ]; then strict=1; shift; fi
    [ $# -eq 0 ] || die "usage: tv-lane.sh doctor [--strict]"
    doctor_report "$strict"
    exit $?
    ;;

  build)
    require_worktree
    resolve_device
    [ "${1:-}" = "--" ] && shift
    note "building for $DEVICE in $WORKTREE"
    build_for_testing "$@"
    exit $?
    ;;

  install)
    require_worktree
    resolve_device
    [ "${1:-}" = "--" ] && shift
    note "installing on $DEVICE"
    install_lane_app "${1:-}"
    exit $?
    ;;

  launch)
    require_worktree
    resolve_device
    xcrun simctl launch --terminate-running-process "$DEVICE" "$APP_BUNDLE_ID" "$@"
    exit $?
    ;;

  test)
    require_worktree
    resolve_device
    [ "${1:-}" = "--" ] && shift
    test_without_building "$@"
    exit $?
    ;;

  verify)
    require_worktree
    resolve_device
    [ -n "$TASK" ] || die "verify needs --task <task-id>"
    [ "$EXPLICIT_DEVICE" -eq 0 ] \
      || note "note: $DEVICE shares the same machine lane; it does not run in parallel"
    skip_build=0
    skip_opt_in=0
    diagnostic=0
    unit_only=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --skip-build) skip_build=1; shift ;;
        --skip-opt-in) skip_opt_in=1; shift ;;
        --diagnostic) diagnostic=1; shift ;;
        --unit-only) unit_only=1; shift ;;
        --) shift; break ;;
        *) break ;;
      esac
    done
    # Refuse stale test products and bind every attempt to its implementation.
    acceptance="$SELF_DIR/acceptance.py"
    fingerprint="$(python3 "$acceptance" fingerprint)" || exit $?
    scope_fingerprint="$(python3 "$acceptance" fingerprint --scope tv)" || exit $?
    full_receipt="$WORKTREE/.local/DerivedData/acceptance-build-fingerprint.tv"
    unit_receipt="$WORKTREE/.local/DerivedData/acceptance-build-fingerprint.tv.unit"
    evidence="$WORKTREE/.local/artifacts/$TASK"
    mkdir -p "$evidence" || exit $?
    bundle=""
    expected=()
    test_args=("$@")
    saw_unit=0
    saw_ui=0
    if [ "$skip_opt_in" -eq 1 ]; then
      append_opt_in_skips "$SELF_DIR/tv-opt-in-tests.txt"
    fi
    next_bundle=0
    for arg in "$@"; do
      if [ "$next_bundle" -eq 1 ]; then bundle="$arg"; next_bundle=0; continue; fi
      case "$arg" in
        -resultBundlePath) next_bundle=1 ;;
        -resultBundlePath=*) bundle="${arg#*=}" ;;
        -only-testing:DokiTVTests|-only-testing:DokiTVTests/*)
          saw_unit=1; expected+=(--expected "${arg#*:}") ;;
        -only-testing:DokiTVUITests|-only-testing:DokiTVUITests/*)
          saw_ui=1; expected+=(--expected "${arg#*:}") ;;
        -only-testing:*) expected+=(--expected "${arg#*:}") ;;
        -retry-tests-on-failure|-test-iterations*|-run-tests-until-failure)
          die "acceptance requires separate attempts, not automatic test retries" ;;
      esac
    done
    [ "$next_bundle" -eq 0 ] || die "-resultBundlePath needs a value"
    if [ "$saw_unit" -eq 1 ] && [ "$saw_ui" -eq 0 ]; then
      unit_only=1
    fi
    if [ -z "$bundle" ]; then
      bundle="$evidence/verify-$(date +%Y%m%dT%H%M%S)-$$.xcresult"
      test_args+=(-resultBundlePath "$bundle")
    fi
    # Resolve existing parents/symlinks before Xcode writes anything.
    validate_result_bundle_path "$evidence" "$bundle" "tv-lane" || exit 2
    record=(python3 "$acceptance" record-xctest "$TASK" --bundle "$bundle"
            --fingerprint "$fingerprint" --scope-fingerprint "$scope_fingerprint" --lane tv)
    [ "$diagnostic" -eq 1 ] && record+=(--diagnostic)
    [ "${#expected[@]}" -gt 0 ] && record+=("${expected[@]}")
    if [ "$unit_only" -eq 1 ]; then
      LANE_SCHEME="DokiTVUnit"
      active_receipt="$unit_receipt"
    else
      LANE_SCHEME="DokiTV"
      active_receipt="$full_receipt"
    fi
    VERIFY_PENDING=1
    if [ "$skip_build" -eq 0 ]; then
      note "verify: build-for-testing ($LANE_SCHEME)"
      build_for_testing
      rc=$?
      if [ "$rc" -ne 0 ]; then
        "${record[@]}" --exit-code "$rc"
        VERIFY_PENDING=0
        exit "$rc"
      fi
      after_build="$(python3 "$acceptance" fingerprint --scope tv)" || exit $?
      [ "$scope_fingerprint" = "$after_build" ] || die "tv implementation changed during build; rebuild"
      printf '%s\n' "$scope_fingerprint" > "$active_receipt" || exit $?
    elif [ "$unit_only" -eq 1 ] && [ -f "$unit_receipt" ] && [ "$(cat "$unit_receipt")" = "$scope_fingerprint" ]; then
      LANE_SCHEME="DokiTVUnit"
    elif [ -f "$full_receipt" ] && [ "$(cat "$full_receipt")" = "$scope_fingerprint" ]; then
      LANE_SCHEME="DokiTV"
    else
      die "--skip-build requires a successful verify build of the current tv implementation"
    fi
    note "verify: install"
    install_lane_app
    rc=$?
    if [ "$rc" -ne 0 ]; then
      "${record[@]}" --exit-code "$rc"
      VERIFY_PENDING=0
      exit "$rc"
    fi
    note "verify: test"
    test_without_building "${test_args[@]}"
    rc=$?
    "${record[@]}" --exit-code "$rc"
    gate_rc=$?
    VERIFY_PENDING=0
    [ "$rc" -eq 0 ] || exit "$rc"
    exit "$gate_rc"
    ;;

  record)
    require_worktree
    resolve_device
    [ -n "$TASK" ] || die "record needs --task <task-id>"
    name="${1:-}"
    [ -n "$name" ] || die "usage: tv-lane.sh --task ID record <name> [seconds]"
    [ -x "$WORKTREE/scripts/tv-record.sh" ] || die "missing scripts/tv-record.sh"
    note "recording $TASK/$name on $DEVICE"
    "$WORKTREE/scripts/tv-record.sh" "$TASK" "$name" "${2:-60}"
    exit $?
    ;;

  screenshot)
    require_worktree
    resolve_device
    path="${1:-}"
    if [ -z "$path" ]; then
      [ -n "$TASK" ] || die "screenshot needs a path or --task"
      path="$WORKTREE/.local/artifacts/$TASK/screenshot-$(date +%H%M%S).png"
    else
      case "$path" in
        /*) ;;
        *) path="$WORKTREE/$path" ;;
      esac
    fi
    case "$path" in
      "$WORKTREE"/.local/artifacts/*) ;;
      *) die "screenshots must stay under $WORKTREE/.local/artifacts" ;;
    esac
    mkdir -p "$(dirname "$path")" || die "cannot create $(dirname "$path")"
    resolved="$(cd "$(dirname "$path")" && pwd -P)"
    case "$resolved" in
      "$WORKTREE_REAL"/.local/artifacts/*) ;;
      *) die "refusing screenshot outside .local/artifacts: $resolved" ;;
    esac
    xcrun simctl io "$DEVICE" screenshot "$path" >/dev/null
    rc=$?
    [ "$rc" -eq 0 ] && echo "$path"
    exit "$rc"
    ;;

  exec)
    [ "${1:-}" = "--" ] && shift
    [ $# -gt 0 ] || die "usage: tv-lane.sh exec -- <command...>"
    "$@"
    exit $?
    ;;

  archive)
    lane_archive_task "${1:-$TASK}" "tv-lane.sh"
    exit $?
    ;;

  help|-h|--help)
    usage
    exit 0
    ;;

  *)
    die "unknown command: $CMD (try --help)"
    ;;
esac
