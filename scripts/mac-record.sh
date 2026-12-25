#!/bin/bash
# Record the Mac display with a hard duration cap for Doki evidence.
#
# Usage:
#   mac-record.sh <task-id> <name> [max-seconds]
set -uo pipefail

TASK="${1:-}"
NAME="${2:-}"
CAP="${3:-60}"

if [ -z "$TASK" ] || [ -z "$NAME" ]; then
  echo "usage: mac-record.sh <task-id> <name> [max-seconds]" >&2
  exit 2
fi

case "$CAP" in
  ''|*[!0-9]*) echo "max-seconds must be a whole number, got: $CAP" >&2; exit 2 ;;
esac
[ "$CAP" -lt 1 ] && CAP=1
if [ "$CAP" -gt 600 ]; then
  echo "note: clamping max-seconds $CAP to 600"
  CAP=600
fi

case "$TASK$NAME" in
  *private/tmp*|*/tmp/*|*..*) echo "refusing: keep artifacts under .local/artifacts" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT/.local/artifacts/$TASK"
FILE="$OUT_DIR/$NAME.mp4"

mkdir -p "$OUT_DIR"
RESOLVED="$(cd "$OUT_DIR" && pwd -P)"
case "$RESOLVED" in
  "$ROOT"/.local/artifacts/*) ;;
  *) echo "refusing: $RESOLVED is outside .local/artifacts" >&2; exit 2 ;;
esac

echo "recording mac display -> ${FILE#$ROOT/} (cap ${CAP}s)"
[ -e "$FILE" ] && echo "  (replacing existing file)"

# Prefer ffmpeg when present; otherwise fall back to timed PNG sequence.
if command -v ffmpeg >/dev/null 2>&1; then
  ffmpeg -y -f avfoundation -capture_cursor 1 -i "1:none" -t "$CAP" -pix_fmt yuv420p "$FILE" </dev/null
  REC_STATUS=$?
else
  SEQ_DIR="$OUT_DIR/${NAME}-frames"
  mkdir -p "$SEQ_DIR"
  i=0
  end=$((SECONDS + CAP))
  while [ "$SECONDS" -lt "$end" ]; do
    screencapture -x -t png "$SEQ_DIR/frame-$(printf '%04d' "$i").png" || true
    i=$((i + 1))
    sleep 1
  done
  if command -v ffmpeg >/dev/null 2>&1; then
    ffmpeg -y -framerate 1 -i "$SEQ_DIR/frame-%04d.png" -pix_fmt yuv420p "$FILE" </dev/null
    REC_STATUS=$?
  else
    # Keep the last frame as a still so evidence exists.
    last="$(ls "$SEQ_DIR"/frame-*.png 2>/dev/null | tail -n 1 || true)"
    if [ -n "$last" ]; then
      cp "$last" "${FILE%.mp4}.png"
      echo "ffmpeg unavailable; wrote still ${FILE%.mp4}.png instead of mp4"
      exit 0
    fi
    REC_STATUS=1
  fi
fi

if [ ! -s "$FILE" ]; then
  echo "recording produced no data (exit ${REC_STATUS:-1})" >&2
  exit 1
fi

echo "done: $(du -h "$FILE" | cut -f1) at ${FILE#$ROOT/}"
echo "hint: scripts/local-cleanup.sh --check keeps .local/artifacts bounded"
