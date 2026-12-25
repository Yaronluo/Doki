#!/bin/bash
# A bounded screenshot tour with completed XCTest evidence. Invoke inside one
# tv-lane exec; usage: run-ui-tour.sh <test-id> <output-dir> [delay] [frames] [interval]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$SCRIPT_DIR/ui-tour.py" "$@"
