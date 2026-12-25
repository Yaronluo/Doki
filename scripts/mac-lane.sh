#!/bin/bash
# Serialize macOS (Air M2) client build/test/run work across git worktrees.
#
# Compiling host packages can run in parallel; installing/running/testing the
# DokiMac app should go through this wrapper, which holds a machine-wide
# lockf(1) lock for its duration.
#
# Usage:
#   mac-lane.sh [--wait] [--wait-timeout SECONDS] [--task ID] <command> [arguments]
#
# Commands:
#   status                    show lane owner (no lock)
#   verify [--skip-build] [--skip-opt-in] --
#     <test args>             build-for-testing -> test, under one lock;
#                             --skip-opt-in excludes scripts/mac-opt-in-tests.txt
#   build [xcodebuild args]   build-for-testing (DokiMac + test targets)
#   build-app [xcodebuild args] fast app-only build (DokiMacApp scheme, no tests)
#   install-personal [--launch] incremental Personal -O build -> codesign verify ->
#                               atomic install into ~/Applications/Doki.app
#   launch [app args]         open the built Doki.app
#   test [xcodebuild args]    test-without-building
#   screenshot [path]         capture the frontmost Doki window (needs --task
#                             when no explicit path is given)
#   record <name> [seconds]   record through scripts/mac-record.sh (needs --task)
#   exec -- <command...>      run any multi-step sequence under one lock
#   archive <task-id>         move this worktree's task evidence to the main
#                             worktree before merging (no lock)
#   log [-n N]                show recent lane audit entries (no lock)
#   doctor [--strict]         check for macOS xcodebuild outside the lane
set -uo pipefail

APP_BUNDLE_ID="com.doki.mac"
MAC_CONFIG="${DOKI_MAC_CONFIG:-Debug}"
APP_PATH_REL=".local/DerivedData-mac/Build/Products/${MAC_CONFIG}/Doki.app"
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
SELF="$SELF_DIR/$(basename "$0")"
# shellcheck source=lib/lane-common.sh
source "$SELF_DIR/lib/lane-common.sh"

LOCK="${DOKI_MAC_LANE_LOCK:-$HOME/Library/Caches/Doki/mac-lane.lock}"
META="$LOCK.meta"
LOG="${DOKI_MAC_LANE_LOG:-$HOME/Library/Caches/Doki/mac-lane.log}"
PS_BIN="${DOKI_MAC_LANE_PS:-ps}"

ORIG_ARGS=("$@")
WAIT=0
WAIT_TIMEOUT=0
TASK="${DOKI_TASK:-}"
HELD="${DOKI_MAC_LANE_HELD:-0}"

die() { echo "mac-lane: $*" >&2; exit 2; }
note() { echo "mac-lane: $*" >&2; }

usage() {
  sed -n '2,/^set -uo pipefail$/p' "$SELF" | sed '$d' | sed 's/^# \{0,1\}//'
}

if [ -n "${DOKI_MAC_LANE_PID:-}" ] && [ "${DOKI_MAC_LANE_PID}" != "$$" ]; then
  die "already inside a mac-lane command; call the underlying tool directly"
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
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    -*) die "unknown option: $1 (try --help)" ;;
    *) break ;;
  esac
done

CMD="${1:-status}"
[ $# -gt 0 ] && shift
case "$WAIT_TIMEOUT" in
  ''|*[!0-9]*) die "--wait-timeout must be a whole number of seconds" ;;
esac
[ "$WAIT_TIMEOUT" -gt 0 ] && WAIT=1

if [ -n "$TASK" ] && ! valid_task_id "$TASK"; then
  die "invalid task id: $TASK (use letters, digits, . _ -)"
fi

WORKTREE="$(git rev-parse --show-toplevel 2>/dev/null || true)"
BRANCH=""
if [ -n "$WORKTREE" ]; then
  BRANCH="$(git -C "$WORKTREE" branch --show-current 2>/dev/null || true)"
  [ -n "$BRANCH" ] || BRANCH="(detached)"
fi

show_lane() {
  local pid task dir branch started cmd
  pid="$(meta_get pid || true)"
  task="$(meta_get task || true)"
  dir="$(meta_get dir || true)"
  branch="$(meta_get branch || true)"
  started="$(meta_get started || true)"
  cmd="$(meta_get command || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "lane: busy (pid $pid)"
  else
    echo "lane: busy (owner metadata unavailable)"
  fi
  [ -n "$task" ] && echo "  task: $task"
  [ -n "$cmd" ] && echo "  command: $cmd"
  [ -n "$branch" ] && echo "  branch: $branch"
  [ -n "$dir" ] && echo "  worktree: $dir"
  [ -n "$started" ] && echo "  started: $started"
  return 0
}

write_meta() {
  local tmp="$META.$$"
  {
    printf 'pid=%s\n' "$$"
    printf 'token=%s\n' "$TOKEN"
    printf 'task=%s\n' "$TASK"
    printf 'dir=%s\n' "$WORKTREE"
    printf 'branch=%s\n' "$BRANCH"
    printf 'started=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'command=%s\n' "$CMD"
  } > "$tmp" || die "cannot write lane metadata: $tmp"
  mv "$tmp" "$META" || die "cannot install lane metadata: $META"
}

on_lane_exit() {
  local rc=$?
  if [ "${VERIFY_PENDING:-0}" -eq 1 ]; then
    [ "$rc" -ne 0 ] || rc=130
    "${record[@]}" --exit-code "$rc" || true
  fi
  cleanup_meta
  log_event end "$rc"
}

doctor_report() {
  local strict="${1:-0}" warnings=0 pid ppid cmd short
  if lane_busy; then show_lane; else echo "lane: free"; fi
  echo "lock: $LOCK"
  echo "log: $LOG"
  while read -r pid ppid cmd; do
    [ -n "$pid" ] || continue
    case "$cmd" in
      *xcodebuild*) ;;
      *) continue ;;
    esac
    case "$cmd" in
      *"mac-lane.sh"*|*grep*|*doctor*|*"ps -"*) continue ;;
    esac
    case "$cmd" in
      *"DokiMac"*|*"platform=macOS"*) ;;
      *) continue ;;
    esac
    short="$(printf '%s' "$cmd" | cut -c1-220)"
    if under_lane_script "$pid" "mac-lane.sh"; then
      echo "  ok: $pid $short"
    else
      echo "  WARN: $pid outside lane: $short"
      warnings=$((warnings + 1))
    fi
  done < <("$PS_BIN" -axo pid=,ppid=,command= 2>/dev/null)
  if [ "$warnings" -eq 0 ]; then
    echo "no macOS xcodebuild outside the lane detected"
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

# Local Swift packages do not inherit the project's ARCHS setting from
# project.yml; without an explicit override xcodebuild compiles their targets
# for x86_64 too, which fails on arm64-only code such as Float16. DokiMac
# supports Apple Silicon only, so every lane build pins ARCHS=arm64.
build_app_only() {
  local sign_args=()
  case "$MAC_CONFIG" in
    Debug|Personal) sign_args=(CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual) ;;
  esac
  doki_xcodebuild -project "$WORKTREE/Doki.xcodeproj" -scheme DokiMacApp \
    -destination "platform=macOS,arch=arm64" \
    -derivedDataPath "$WORKTREE/.local/DerivedData-mac" \
    -configuration "$MAC_CONFIG" \
    -jobs "$DOKI_BUILD_JOBS" \
    COMPILER_INDEX_STORE_ENABLE=NO \
    ARCHS=arm64 \
    "${sign_args[@]}" \
    build "$@"
}

build_for_testing() {
  local scheme="${LANE_SCHEME:-DokiMac}"
  doki_xcodebuild -project "$WORKTREE/Doki.xcodeproj" -scheme "$scheme" \
    -destination "platform=macOS,arch=arm64" \
    -derivedDataPath "$WORKTREE/.local/DerivedData-mac" \
    -configuration Debug \
    -jobs "$DOKI_BUILD_JOBS" \
    COMPILER_INDEX_STORE_ENABLE=NO \
    ARCHS=arm64 \
    CODE_SIGN_IDENTITY=- \
    CODE_SIGN_STYLE=Manual \
    build-for-testing "$@"
}

test_without_building() {
  local scheme="${LANE_SCHEME:-DokiMac}"
  doki_xcodebuild -project "$WORKTREE/Doki.xcodeproj" -scheme "$scheme" \
    -destination "platform=macOS,arch=arm64" \
    -derivedDataPath "$WORKTREE/.local/DerivedData-mac" \
    -configuration Debug \
    -jobs "$DOKI_BUILD_JOBS" \
    ARCHS=arm64 \
    CODE_SIGN_IDENTITY=- \
    -parallel-testing-enabled NO \
    test-without-building "$@"
}

launch_app() {
  local app="${1:-$WORKTREE/$APP_PATH_REL}"
  [ -d "$app" ] || die "no built app at $app (run: mac-lane.sh build or verify)"
  open -n "$app" --args "$@"
}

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
      /usr/bin/lockf -s -k -t "$WAIT_TIMEOUT" "$LOCK" env DOKI_MAC_LANE_HELD=1 DOKI_MAC_LANE_MARKER="$WAIT_MARKER" "$SELF" "${ORIG_ARGS[@]}"
    else
      /usr/bin/lockf -s -k "$LOCK" env DOKI_MAC_LANE_HELD=1 DOKI_MAC_LANE_MARKER="$WAIT_MARKER" "$SELF" "${ORIG_ARGS[@]}"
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

  /usr/bin/lockf -s -k -t 0 "$LOCK" env DOKI_MAC_LANE_HELD=1 "$SELF" "${ORIG_ARGS[@]}"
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
  if [ -n "${DOKI_MAC_LANE_MARKER:-}" ]; then
    : > "$DOKI_MAC_LANE_MARKER" 2>/dev/null || true
  fi
fi

[ -n "$TASK" ] && export DOKI_TASK="$TASK"
export DOKI_MAC_LANE_LOCK="$LOCK"
export DOKI_MAC_LANE_PID="$$"

case "$CMD" in
  status)
    if lane_busy; then show_lane; else echo "lane: free"; fi
    exit 0
    ;;

  log)
    n=20
    while [ $# -gt 0 ]; do
      case "$1" in
        -n) [ $# -ge 2 ] || die "log -n needs a value"; n="$2"; shift 2 ;;
        -n=*) n="${1#*=}"; shift ;;
        *) die "usage: mac-lane.sh log [-n N]" ;;
      esac
    done
    case "$n" in ''|*[!0-9]*) die "log -n must be a whole number" ;; esac
    [ -f "$LOG" ] || { echo "no lane log at $LOG"; exit 0; }
    tail -n "$n" "$LOG"
    exit 0
    ;;

  doctor)
    strict=0
    if [ "${1:-}" = "--strict" ]; then strict=1; shift; fi
    [ $# -eq 0 ] || die "usage: mac-lane.sh doctor [--strict]"
    doctor_report "$strict"
    exit $?
    ;;

  build)
    require_worktree
    [ "${1:-}" = "--" ] && shift
    note "building DokiMac in $WORKTREE (-jobs $DOKI_BUILD_JOBS)"
    build_for_testing "$@"
    exit $?
    ;;

  build-app)
    require_worktree
    [ "${1:-}" = "--" ] && shift
    note "building DokiMacApp (app only) in $WORKTREE (-jobs $DOKI_BUILD_JOBS)"
    build_app_only "$@"
    exit $?
    ;;

  install-personal)
    require_worktree
    do_launch=0
    dest="$HOME/Applications/Doki.app"
    while [ $# -gt 0 ]; do
      case "$1" in
        --launch) do_launch=1; shift ;;
        --dest) [ $# -ge 2 ] || die "--dest needs a path"; dest="$2"; shift 2 ;;
        --dest=*) dest="${1#*=}"; shift ;;
        --) shift; break ;;
        *) break ;;
      esac
    done
    MAC_CONFIG="Personal"
    note "building DokiMacApp (Personal incremental -O, -jobs $DOKI_BUILD_JOBS)"
    build_app_only DOKI_BUILD_PROFILE=personal "$@" || exit $?
    built="$WORKTREE/.local/DerivedData-mac/Build/Products/Personal/Doki.app"
    [ -d "$built" ] || die "built app missing: $built"
    codesign --verify --deep --strict "$built" || die "codesign verification failed: $built"
    mkdir -p "$(dirname "$dest")" || die "cannot create $(dirname "$dest")"
    # Stop existing process running from this exact install destination only.
    pkill -f "^${dest}/Contents/MacOS/Doki" 2>/dev/null || true
    dest_dir="$(dirname "$dest")"
    stage="$dest_dir/.doki-staging.$$"
    backup="$dest_dir/.doki-backup.$$"
    rm -rf "$stage" "$backup"
    ditto "$built" "$stage" || { rm -rf "$stage"; die "failed to stage $dest"; }
    if [ -e "$dest" ]; then
      mv "$dest" "$backup" || { rm -rf "$stage"; die "failed to rotate existing $dest"; }
    fi
    if ! mv "$stage" "$dest"; then
      [ -e "$backup" ] && mv "$backup" "$dest" || true
      rm -rf "$stage"
      die "failed to install $dest"
    fi
    rm -rf "$backup"
    # Refresh Spotlight/LaunchServices so the renamed bundle indexes as Doki.app.
    /usr/bin/mdimport "$dest" >/dev/null 2>&1 || true
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest" >/dev/null 2>&1 || true
    note "installed Personal build -> $dest ($(du -sh "$dest" | awk '{print $1}'))"
    if [ "$do_launch" -eq 1 ]; then
      open -n "$dest"
    fi
    exit 0
    ;;

  launch)
    require_worktree
    [ "${1:-}" = "--" ] && shift
    launch_app "$WORKTREE/$APP_PATH_REL" "$@"
    exit $?
    ;;

  test)
    require_worktree
    [ "${1:-}" = "--" ] && shift
    test_without_building "$@"
    exit $?
    ;;

  verify)
    require_worktree
    [ -n "$TASK" ] || die "verify needs --task <task-id>"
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
    acceptance="$SELF_DIR/acceptance.py"
    fingerprint="$(python3 "$acceptance" fingerprint)" || exit $?
    scope_fingerprint="$(python3 "$acceptance" fingerprint --scope mac)" || exit $?
    full_receipt="$WORKTREE/.local/DerivedData-mac/acceptance-build-fingerprint.mac"
    unit_receipt="$WORKTREE/.local/DerivedData-mac/acceptance-build-fingerprint.mac.unit"
    evidence="$WORKTREE/.local/artifacts/$TASK"
    mkdir -p "$evidence" || exit $?
    bundle=""
    expected=()
    test_args=("$@")
    saw_unit=0
    saw_ui=0
    if [ "$skip_opt_in" -eq 1 ]; then
      append_opt_in_skips "$SELF_DIR/mac-opt-in-tests.txt"
    fi
    next_bundle=0
    for arg in "$@"; do
      if [ "$next_bundle" -eq 1 ]; then bundle="$arg"; next_bundle=0; continue; fi
      case "$arg" in
        -resultBundlePath) next_bundle=1 ;;
        -resultBundlePath=*) bundle="${arg#*=}" ;;
        -only-testing:DokiMacTests|-only-testing:DokiMacTests/*)
          saw_unit=1; expected+=(--expected "${arg#*:}") ;;
        -only-testing:DokiMacUITests|-only-testing:DokiMacUITests/*)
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
      bundle="$evidence/verify-mac-$(date +%Y%m%dT%H%M%S)-$$.xcresult"
      test_args+=(-resultBundlePath "$bundle")
    fi
    validate_result_bundle_path "$evidence" "$bundle" "mac-lane" || exit 2
    record=(python3 "$acceptance" record-xctest "$TASK" --bundle "$bundle"
            --fingerprint "$fingerprint" --scope-fingerprint "$scope_fingerprint" --lane mac)
    [ "$diagnostic" -eq 1 ] && record+=(--diagnostic)
    [ "${#expected[@]}" -gt 0 ] && record+=("${expected[@]}")
    if [ "$unit_only" -eq 1 ]; then
      LANE_SCHEME="DokiMacUnit"
      active_receipt="$unit_receipt"
    else
      LANE_SCHEME="DokiMac"
      active_receipt="$full_receipt"
    fi
    VERIFY_PENDING=1
    if [ "$skip_build" -eq 0 ]; then
      note "verify: build-for-testing ($LANE_SCHEME)"
      build_for_testing || { rc=$?; "${record[@]}" --exit-code "$rc"; VERIFY_PENDING=0; exit "$rc"; }
      after_build="$(python3 "$acceptance" fingerprint --scope mac)" || exit $?
      [ "$scope_fingerprint" = "$after_build" ] || die "mac implementation changed during build; rebuild"
      printf '%s\n' "$scope_fingerprint" > "$active_receipt"
    elif [ "$unit_only" -eq 1 ] && [ -f "$unit_receipt" ] && [ "$(cat "$unit_receipt")" = "$scope_fingerprint" ]; then
      LANE_SCHEME="DokiMacUnit"
    elif [ -f "$full_receipt" ] && [ "$(cat "$full_receipt")" = "$scope_fingerprint" ]; then
      LANE_SCHEME="DokiMac"
    else
      die "--skip-build requires a successful verify build of the current mac implementation"
    fi
    note "verify: test-without-building"
    test_without_building "${test_args[@]}"
    rc=$?
    "${record[@]}" --exit-code "$rc" || true
    VERIFY_PENDING=0
    exit "$rc"
    ;;

  screenshot)
    require_worktree
    [ -n "$TASK" ] || die "screenshot needs --task <task-id> (or an explicit path)"
    out="${1:-$WORKTREE/.local/artifacts/$TASK/screens/mac-$(date +%Y%m%dT%H%M%S).png}"
    mkdir -p "$(dirname "$out")"
    # Capture the main display; UITests also attach window screenshots.
    screencapture -x -t png "$out" || die "screencapture failed"
    note "wrote $out"
    exit 0
    ;;

  record)
    require_worktree
    [ -n "$TASK" ] || die "record needs --task <task-id>"
    [ $# -ge 1 ] || die "usage: mac-lane.sh --task ID record <name> [seconds]"
    bash "$SELF_DIR/mac-record.sh" "$TASK" "$@"
    exit $?
    ;;

  exec)
    require_worktree
    [ "${1:-}" = "--" ] && shift
    [ $# -gt 0 ] || die "exec needs a command after --"
    note "exec: $*"
    "$@"
    exit $?
    ;;

  archive)
    lane_archive_task "${1:-$TASK}" "mac-lane.sh"
    exit $?
    ;;

  help|-h|--help) usage; exit 0 ;;
  *) die "unknown command: $CMD (try --help)" ;;
esac
