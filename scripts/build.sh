#!/bin/bash
# Builds a development app in this checkout: build/Whirlet Dev (<branch>).app
# It opens the wheel with Control instead of Shift and has its own identity, so it can run
# beside the real app. The real app is built only by scripts/release.sh.
source "$(dirname "$0")/lib.sh"
if [[ "${1:-}" == "--release" ]]; then
  [[ -n "${FC_RELEASE:-}" ]] || fail "Use scripts/release.sh to build the real app."
  name="Whirlet" id="local.personal.file-converter" development=false
else
  branch="$(git branch --show-current | tr -c 'A-Za-z0-9\n' '-')"
  name="Whirlet Dev (${branch:-detached})" id="local.personal.file-converter.dev.${branch:-detached}" development=true
fi
prepare
check_converters
quiet compile-app swiftpm build -c release --product FileConverter

# Put it together out of sight, then swap it in, so a failed build never leaves half an app.
new="$ROOT/.build/new.app"
rm -rf "$new"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources" "$new/Contents/Frameworks" build
cp "$(swiftpm build -c release --show-bin-path)/FileConverter" "$new/Contents/MacOS/"
# The compiler notes the full path of every source file, and with it the name of whoever builds the app. Leave that out.
strip -S "$new/Contents/MacOS/FileConverter" 2>/dev/null
cp -R "$(swiftpm build -c release --show-bin-path)/Sparkle.framework" "$new/Contents/Frameworks/"
cp App/Resources/Info.plist "$new/Contents/"
scripts/make-icon.sh "$new/Contents/Resources/AppIcon.icns"
if [[ -n "$(ls "$FC_TOOLS_DIR")" ]]; then cp -Rc "$FC_TOOLS_DIR" "$new/Contents/Resources/Tools" 2>/dev/null || cp -R "$FC_TOOLS_DIR" "$new/Contents/Resources/Tools"; fi
# Every licence travels with the app.
cp -R licences "$new/Contents/Resources/Licences"
cp LICENSE "$new/Contents/Resources/Licences/Whirlet.txt"
cp Converters/EbookToPDF/Vendor/LibMobi/COPYING.txt "$new/Contents/Resources/Licences/libmobi-LGPL.txt"
cp Converters/EbookToPDF/Vendor/LibMobi/COPYING.GPL.txt "$new/Contents/Resources/Licences/libmobi-GPL.txt"
cp Converters/CodeToPDF/Vendor/WebLibraries/LICENCES.txt "$new/Contents/Resources/Licences/web-libraries.txt"
plutil -replace CFBundleName -string "$name" "$new/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "$name" "$new/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$id" "$new/Contents/Info.plist"
plutil -insert FCDevelopmentBuild -bool "$development" "$new/Contents/Info.plist"
# Only a release that is given the address of its list of versions can update itself. See docs/RELEASING.md.
if [[ "$development" == false && -n "${FC_UPDATE_FEED:-}" ]]; then
  [[ "$FC_UPDATE_FEED" == https://* ]] || fail "FC_UPDATE_FEED must start with https://."
  plutil -insert SUFeedURL -string "$FC_UPDATE_FEED" "$new/Contents/Info.plist"
fi
# Finder should offer only the real app.
if [[ "$development" == true ]]; then plutil -remove NSServices "$new/Contents/Info.plist"; fi
plutil -insert FCCommit -string "$(git rev-parse --short HEAD)$([[ -z "$(git status --porcelain)" ]] || echo "+")" "$new/Contents/Info.plist"
xattr -cr "$new"
if grep -rqaF "$HOME/" "$new"; then fail "The app contains the path of your home folder."; fi
quiet codesign codesign --force --sign - "$new"
codesign --verify --strict "$new"
# The app must have every tool inside, whatever is in the build folder.
if [[ -d "$new/Contents/Resources/Tools" ]]; then
  FC_TOOLS_DIR="$new/Contents/Resources/Tools" "$(swiftpm build --show-bin-path)/CheckConverters" > /dev/null || fail "A tool is missing from the app."
fi
app="$ROOT/build/$name.app"
rm -rf "$app"
mv "$new" "$app"
echo "Built: $app"
