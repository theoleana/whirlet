#!/bin/bash
# Makes the app's icon from docs/images/logo.svg, on a rounded tile like other Mac apps: scripts/make-icon.sh <target.icns>
# Uses only tools that come with macOS.
set -euo pipefail
target="${1:?}" logo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)/docs/images/logo.svg"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/icon.iconset"
tile='<rect x="-70" y="-70" width="140" height="140" rx="31" fill="url(#bg)" stroke="#C5CDF0" stroke-width=".7"/>'
sed -e 's|viewBox="[^"]*"|width="1024" height="1024" viewBox="-87 -87 174 174"|' -e "s|</defs>|</defs>$tile|" "$logo" > "$work/icon.svg"
grep -q 'viewBox="-87' "$work/icon.svg" && grep -q '<rect x="-70"' "$work/icon.svg" || { echo "ERROR: $logo doesn't look as expected." >&2; exit 1; }
sips -s format png "$work/icon.svg" --out "$work/icon.png" >/dev/null
for size in 16 32 128 256 512; do
  sips -z $size $size "$work/icon.png" --out "$work/icon.iconset/icon_${size}x$size.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$work/icon.png" --out "$work/icon.iconset/icon_${size}x$size@2x.png" >/dev/null
done
iconutil -c icns "$work/icon.iconset" -o "$target"
