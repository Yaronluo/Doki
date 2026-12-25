#!/bin/bash
# Export xcresult attachments into a task evidence directory and rename them to
# readable names from manifest.json.
#
# Usage:
#   export-xcresult-screens.sh <task-id> <xcresult> [subdir]
#
# Example:
#   scripts/export-xcresult-screens.sh UI-001 \
#     .local/artifacts/UI-001/verify-20261124T143333.xcresult screens/tv
set -uo pipefail

TASK="${1:-}"
BUNDLE="${2:-}"
SUBDIR="${3:-screens}"

usage() {
  sed -n '2,/^set -uo pipefail$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
}

die() {
  echo "export-xcresult-screens: $*" >&2
  exit 2
}

[ -n "$TASK" ] && [ -n "$BUNDLE" ] || { usage; exit 2; }
case "$TASK" in
  ''|.*|*..*|*[!A-Za-z0-9._-]*) die "invalid task id: $TASK" ;;
esac
case "$SUBDIR" in
  /*|*..*|'') die "subdir must be a relative path without '..': $SUBDIR" ;;
esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
TASK_DIR="$ROOT/.local/artifacts/$TASK"
[ -d "$TASK_DIR" ] || die "task directory not found: $TASK_DIR"

BUNDLE_PATH="$(cd "$(dirname "$BUNDLE")" 2>/dev/null && pwd -P)/$(basename "$BUNDLE")"
[ -e "$BUNDLE_PATH" ] || die "xcresult not found: $BUNDLE"
case "$BUNDLE_PATH" in
  "$ROOT"/.local/artifacts/*) ;;
  *) die "xcresult must stay inside .local/artifacts: $BUNDLE" ;;
esac

OUT="$TASK_DIR/$SUBDIR"
mkdir -p "$OUT" || die "cannot create $OUT"
echo "exporting attachments -> ${OUT#$ROOT/}"
xcrun xcresulttool export attachments --path "$BUNDLE_PATH" --output-path "$OUT" >/dev/null \
  || die "xcresulttool export failed"
if [ ! -f "$OUT/manifest.json" ]; then
  echo "no attachments exported"
  exit 0
fi
python3 "$SELF_DIR/xcresult_attachments.py" "$OUT" || exit $?
echo "done: ${OUT#$ROOT/}"
