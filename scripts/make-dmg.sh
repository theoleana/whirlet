#!/bin/bash
# Makes what goes on the Releases page, in build/release/: Whirlet-<version>.dmg and Whirlet-<version>-sources.tar.
# Installs and publishes nothing. The version comes from App/Resources/Info.plist.
source "$(dirname "$0")/lib.sh"
[[ "$(git branch --show-current)" == main ]] || fail "Releases are made only from main."
[[ -z "$(git status --porcelain)" ]] || fail "There are uncommitted changes."
version="$(plutil -extract CFBundleShortVersionString raw App/Resources/Info.plist)"
out="$ROOT/build/release" sources="$MAIN/.tools/sources"
mkdir -p "$out" "$sources/rav1e-crates"

# The source code of FFmpeg, its libraries and 7-Zip, which their licences ask to offer with the app. tar would write the
# name of whoever runs this next to every file, so it gets a neutral one.
get() {
  IFS=$'\t' read -r file sha url <<< "$1"
  if [[ ! -s "$2/$file" ]]; then curl -fsSL --retry 2 --max-time 600 -o "$2/$file.part" "$url" && mv "$2/$file.part" "$2/$file"; fi
  echo "$sha  $2/$file" | shasum -a 256 -c --status || { echo "Wrong or missing: $file" >&2; exit 1; }
}
export -f get
grep -v '^#' scripts/ffmpeg-sources.tsv | tr '\n' '\0' | xargs -0 -P 6 -I{} bash -c 'get "$1" "$2"' _ {} "$sources" || fail "Some source code could not be collected."
cat > "$sources/README.txt" <<EOF
Source code of the GPL and LGPL programs inside Whirlet $version.

FFmpeg 9.1 was built by Martin Riedl (https://ffmpeg.martin-riedl.de) with the scripts in ffmpeg-build-script-*.tar.gz.
The other archives hold FFmpeg, the libraries built into it, and 7-Zip. rav1e-crates has the Rust libraries that rav1e uses.
Whirlet's own source code, with libmobi, is at https://github.com/theoleana/whirlet, under the tag v$version.
EOF
(cd "$sources" && { echo README.txt; grep -v '^#' "$ROOT/scripts/ffmpeg-sources.tsv" | cut -f1; } | tar -c --uid 0 --gid 0 --uname root --gname wheel -f "$out/Whirlet-$version-sources.tar" -T -)

FC_RELEASE=1 scripts/build.sh --release > /dev/null
work="$(mktemp -d "$ROOT/.build/dmg.XXXXXX")"
trap 'rm -rf "$work"' EXIT
echo "Updates itself from: $(plutil -extract SUFeedURL raw build/Whirlet.app/Contents/Info.plist 2>/dev/null || echo "nowhere (FC_UPDATE_FEED was not set)")"
mv build/Whirlet.app "$work/"
ln -s /Applications "$work/Applications"
cp -R "$work/Whirlet.app/Contents/Resources/Licences" "$work/Licences"
cat > "$work/Read me first.txt" <<EOF
Installing Whirlet $version (Apple silicon, macOS 14 or later)

1. Drag Whirlet onto the Applications folder in this window.
2. Open Whirlet from Applications. macOS says it can't check the app, because it isn't registered with Apple. Click Done.
3. Open System Settings, then Privacy & Security. Scroll down, and click Open Anyway beside the message about Whirlet.
   You need this only for versions you download by hand, not for updates that Whirlet installs.

Whirlet has no window: look for its icon in the menu bar. To use it, drag files in Finder, hold Shift, and drop them on the wheel.
It opens when you log in. You can switch that off in its Settings.
Whirlet asks whether it may look for new versions by itself, and asks before it downloads a free extra program that some choices need.
It uses the internet only for that, and never uploads your files.

Help and source code: https://github.com/theoleana/whirlet
EOF
rm -f "$out/Whirlet-$version.dmg"
hdiutil create -quiet -volname "Whirlet $version" -srcfolder "$work" -fs HFS+ -format UDZO "$out/Whirlet-$version.dmg"
hdiutil verify -quiet "$out/Whirlet-$version.dmg"
(cd "$out" && shasum -a 256 "Whirlet-$version.dmg" "Whirlet-$version-sources.tar")
