#!/bin/bash
# Headless panel renderer: renders the WhoRuns panel UI to a PNG without
# showing it — the stable render environment for the visual design-review
# loop. Works regardless of menu bar state, fullscreen spaces or focus.
#
# Usage: capture-panel.sh <output.png> [--query TEXT] [--expand-first] [--confirm]
#   --query TEXT    render the no-results state for that search
#   --expand-first  expand the first non-Apple owner group
#   --confirm       show the group kill-confirmation bar
set -euo pipefail
OUT="${1:?output path required}"
shift || true

BIN="/Applications/WhoRuns.app/Contents/MacOS/WhoRuns"
if [ ! -x "$BIN" ]; then
  BIN="$(dirname "$0")/.build/release/WhoRuns"
fi

"$BIN" --render-panel --out "$OUT" "$@"
echo "rendered -> $OUT"
