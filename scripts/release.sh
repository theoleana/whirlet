#!/bin/bash
# Builds the real app from main, puts it in ~/Applications and restarts it. Refuses anywhere else.
source "$(dirname "$0")/lib.sh"
[[ "$ROOT" == "$MAIN" ]] || fail "The real app is built only from the main checkout: $MAIN"
[[ "$(git branch --show-current)" == main ]] || fail "The real app is built only from the main branch."
[[ -z "$(git status --porcelain)" ]] || fail "There are uncommitted changes."
FC_RELEASE=1 scripts/build.sh --release
scripts/install-app.sh "$ROOT/build/File Converter.app" "$HOME/Applications"
echo "Running: $HOME/Applications/File Converter.app ($(git rev-parse --short HEAD))"
