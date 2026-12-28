#!/bin/bash
# Builds the real app from main, puts it in place and restarts it. Publishes nothing.
# The place is /Applications if Whirlet is there already, else ~/Applications. Refuses anywhere else.
source "$(dirname "$0")/lib.sh"
[[ "$ROOT" == "$MAIN" ]] || fail "The real app is built only from the main checkout: $MAIN"
[[ "$(git branch --show-current)" == main ]] || fail "The real app is built only from the main branch."
[[ -z "$(git status --porcelain)" ]] || fail "There are uncommitted changes."
FC_RELEASE=1 scripts/build.sh --release
folder="$HOME/Applications"
if [[ -d /Applications/Whirlet.app ]]; then folder=/Applications; fi
scripts/install-app.sh "$ROOT/build/Whirlet.app" "$folder"
echo "Running: $folder/Whirlet.app ($(git rev-parse --short HEAD))"
