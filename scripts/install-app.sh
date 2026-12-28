#!/bin/bash
# Moves a finished app into place and starts it: scripts/install-app.sh <built app> <folder>
# Used by scripts/release.sh. Replaces only an earlier copy of the same app, and stops at anything else.
source "$(dirname "$0")/lib.sh"
built="${1:?}" folder="${2:?}"
name="$(basename "$built")"
target="$folder/$name"
id() { plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null || true; }
wanted="$(id "$built")"
[[ -n "$wanted" ]] || fail "$built isn't an app."

if [[ -e "$target" || -L "$target" ]]; then
  [[ ! -L "$target" && -d "$target" && "$(id "$target")" == "$wanted" ]] || fail "Something else is already at $target. Nothing was changed."
fi

# Copy it next to its final place first, so the swap itself is instant.
mkdir -p "$folder" "$ROOT/.build"
staging="$folder/.$name.installing"
rm -rf "$staging"
trap 'rm -rf "$staging"' EXIT
cp -Rc "$built" "$staging" 2>/dev/null || { rm -rf "$staging"; cp -R "$built" "$staging"; }
codesign --verify --strict --deep "$staging" || fail "The copy is damaged. Nothing was changed."

# Quit this app only, in its new or old place. It treats this as Quit and finishes a running conversion first.
pids="$(ps -axo pid=,comm= | awk -v a="$target/Contents/MacOS/FileConverter" -v b="$built/Contents/MacOS/FileConverter" \
  '{ pid = $1; sub(/^ *[0-9]+ /, ""); if ($0 == a || $0 == b) print pid }')"
if [[ -n "$pids" ]]; then
  kill $pids
  list="$(echo $pids | tr ' ' ',')"
  for _ in $(seq 1 60); do ps -p "$list" >/dev/null || break; sleep 0.5; done
  ! ps -p "$list" >/dev/null || fail "The old app is still busy. Try again when it has finished. Nothing was changed."
fi

previous="$ROOT/.build/previous.app"
rm -rf "$previous"
if [[ -d "$target" ]]; then mv "$target" "$previous"; fi
if ! mv "$staging" "$target"; then
  if [[ -d "$previous" ]]; then mv "$previous" "$target"; fi
  fail "Could not put the new app at $target. The old one is back."
fi
rm -rf "$previous" "$built"  # A second copy would only confuse macOS.
echo "Installed: $target"
[[ -n "${FC_DONT_OPEN:-}" ]] || open "$target"
