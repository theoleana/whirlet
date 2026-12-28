#!/bin/bash
# Builds "build/File Converter.app". Pass --test to run the tests first.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--test" ]]; then swift test --parallel --num-workers 6; fi
swift build -c release --arch arm64

app="build/File Converter.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --arch arm64 --show-bin-path)/FileConverter" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built: $PWD/$app"
