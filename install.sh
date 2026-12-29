#!/bin/bash
# Installs Whirlet, or replaces an older copy of it: https://github.com/theoleana/whirlet
#
#   curl -fsSL https://raw.githubusercontent.com/theoleana/whirlet/main/install.sh | bash
#
# It downloads the latest version, checks it, puts Whirlet in the Applications folder and opens it.
# It needs no password and changes no security settings.
#
# To install into another folder without opening Whirlet, add its path:  ... | bash -s -- ~/Desktop
set -euo pipefail

fail() { echo "Whirlet was not installed: $1" >&2; exit 1; }

is_whirlet() { [[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist" 2>/dev/null)" == local.personal.file-converter ]]; }

clean_up() {
  # If anything stopped halfway through the swap, the old version goes back.
  if [[ -n "$new" && -e "$new/old.app" && ! -e "$app" ]]; then mv "$new/old.app" "$app" || new=""; fi
  [[ -d "$work/disk/Whirlet.app" ]] && hdiutil detach -quiet "$work/disk" || true
  rm -rf "$work" ${new:+"$new"}
}

# Everything is in a function that is called on the last line, so half a script never runs.
main() {
  [[ "$(uname -s)" == Darwin ]] || fail "it only works on a Mac."
  [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] || fail "it needs a Mac with Apple silicon (M1 or later)."
  (( $(sw_vers -productVersion | cut -d. -f1) >= 14 )) || fail "it needs macOS 14 or later."

  # Without the right to change /Applications, use the Applications folder in your home folder.
  local folder="${1:-/Applications}"
  if [[ $# -eq 0 && ! -w "$folder" ]]; then folder="$HOME/Applications"; mkdir -p "$folder"; fi
  [[ -d "$folder" && -w "$folder" ]] || fail "$folder can't be changed."
  app="$folder/Whirlet.app"
  if [[ -e "$app" ]]; then
    is_whirlet "$app" || fail "$app is something else."
    if pgrep -qf "^$app/Contents/MacOS/"; then fail "it is open. Choose Quit in its menu, then try again."; fi
  fi

  # The version and its checksum come from the Homebrew list, which is a separate project from the download.
  local list version sum
  list="$(curl -fsSL --proto '=https' https://raw.githubusercontent.com/theoleana/homebrew-tap/main/Casks/whirlet.rb)" || fail "GitHub can't be reached."
  version="$(sed -nE 's/^ *version "([0-9.]+)"$/\1/p' <<< "$list")"
  sum="$(sed -nE 's/^ *sha256 "([0-9a-f]{64})"$/\1/p' <<< "$list")"
  [[ -n "$version" && -n "$sum" ]] || fail "the latest version can't be found."

  new="" work="$(mktemp -d)"
  trap clean_up EXIT
  echo "Downloading Whirlet $version (about 86 MB)"
  curl -fL --progress-bar --proto '=https' -o "$work/Whirlet.dmg" \
    "https://github.com/theoleana/whirlet/releases/download/v$version/Whirlet-$version.dmg" || fail "the download stopped."
  echo "$sum  $work/Whirlet.dmg" | shasum -a 256 -c --status || fail "the download is damaged or isn't the published one."

  # Copy the whole app next to the old one first. The old one goes only when the new one is complete.
  mkdir "$work/disk"
  hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/disk" "$work/Whirlet.dmg" || fail "the download can't be opened."
  new="$(mktemp -d "$folder/.whirlet.XXXXXX")"
  ditto "$work/disk/Whirlet.app" "$new/Whirlet.app" || fail "there may not be enough space."
  is_whirlet "$new/Whirlet.app" && codesign --verify --deep --strict "$new/Whirlet.app" 2>/dev/null || fail "the copy is damaged."
  if [[ -e "$app" ]]; then mv "$app" "$new/old.app" || fail "the old version can't be replaced."; fi
  mv "$new/Whirlet.app" "$app" || fail "it can't be put in $folder."

  echo "Whirlet $version is in $folder. Look for its icon in the menu bar."
  if [[ $# -eq 0 ]]; then open "$app"; fi
}

main "$@"
