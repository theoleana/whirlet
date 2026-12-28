#!/bin/bash
# Builds the real app from main and restarts it. Refuses anywhere else.
source "$(dirname "$0")/lib.sh"
[[ "$ROOT" == "$MAIN" ]] || fail "The real app is built only from the main checkout: $MAIN"
[[ "$(git branch --show-current)" == main ]] || fail "The real app is built only from the main branch."
[[ -z "$(git status --porcelain)" ]] || fail "There are uncommitted changes."
FC_RELEASE=1 scripts/build.sh --release

program="$ROOT/build/File Converter.app/Contents/MacOS/FileConverter"
pids="$(ps -axo pid=,comm= | awk -v p="$program" '{ pid = $1; sub(/^ *[0-9]+ /, ""); if ($0 == p) print pid }')"
if [[ -n "$pids" ]]; then
  kill $pids  # The app treats this as Quit and finishes a running conversion first.
  for _ in $(seq 1 60); do ps -p "$(echo $pids | tr ' ' ',')" >/dev/null || break; sleep 0.5; done
  ps -p "$(echo $pids | tr ' ' ',')" >/dev/null && fail "The old app is still busy. Quit it, then open: $ROOT/build/File Converter.app"
fi
open "$ROOT/build/File Converter.app"
echo "Running: $ROOT/build/File Converter.app ($(git rev-parse --short HEAD))"
