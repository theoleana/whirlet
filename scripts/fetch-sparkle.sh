#!/bin/bash
# Gets Sparkle, which updates the app, and puts it in Generated/Sparkle. Pinned by its SHA-256 checksum and kept in the
# main checkout's .tools/. Fetched here and not by SwiftPM, which would look for a password in the Keychain.
# For a new version, change both lines, licences/sparkle-*.txt and docs/THIRD_PARTY.md.
source "$(dirname "$0")/lib.sh"
version=2.11.1
sha256=a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628
url="https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-for-Swift-Package-Manager.zip"
ready="$MAIN/.tools/sparkle-$version-${sha256:0:16}"
if [[ ! -d "$ready" ]]; then
  mkdir -p "$MAIN/.tools"
  work="$(mktemp -d "$MAIN/.tools/.fetching.XXXXXX")"
  trap 'rm -rf "$work"' EXIT
  echo "Getting Sparkle ${version}…"
  curl -fL --silent --show-error --max-time 900 -o "$work/download" "$url" || fail "Could not download $url"
  actual="$(shasum -a 256 "$work/download" | cut -d' ' -f1)"
  [[ "$actual" == "$sha256" ]] || fail "Sparkle: wrong checksum, so it was thrown away. Expected $sha256, got $actual."
  mkdir "$work/files"
  /usr/bin/ditto -xk "$work/download" "$work/files"
  [[ -d "$work/files/Sparkle.xcframework" && -x "$work/files/bin/sign_update" ]] || fail "Sparkle's download looks different from before."
  # If another worktree finished first, use its copy.
  perl -e 'rename($ARGV[0], $ARGV[1]) or -d $ARGV[1] or exit 1' "$work/files" "$ready" || fail "Could not store Sparkle."
fi
if [[ "$(cat Generated/Sparkle/version 2>/dev/null)" != "$sha256" ]]; then
  rm -rf Generated/Sparkle
  mkdir -p Generated/Sparkle
  cp -Rc "$ready/Sparkle.xcframework" "$ready/bin" Generated/Sparkle/ 2>/dev/null || cp -R "$ready/Sparkle.xcframework" "$ready/bin" Generated/Sparkle/
  echo "$sha256" > Generated/Sparkle/version
fi
