#!/bin/bash
# Compiles the small programs in Converters/<Name>/Helpers/<helper>/*.swift into .build/tools/<Name>/<helper>/<helper>.
# They are for features that need a newer macOS SDK (26 or later) than the one the app is built with.
# Recompiles only when the sources or the compiler changed. Usage: scripts/build-helpers.sh [Name]
source "$(dirname "$0")/lib.sh"
only="${1:-}"
staged="$ROOT/.build/tools"
cache="$ROOT/.build/helpers"
developer="" sdk=""

find_sdk() {  # The newest macOS SDK, 26 or later, of any installed Xcode or Command Line Tools.
  local dir path version best=0
  while IFS= read -r dir; do
    for path in "$dir"/SDKs/MacOSX*.sdk "$dir"/Platforms/MacOSX.platform/Developer/SDKs/MacOSX*.sdk; do
      [[ -d "$path" && "$(basename "$path")" =~ ^MacOSX([0-9]+)\.([0-9]+)\.sdk$ ]] || continue
      version=$(( BASH_REMATCH[1] * 1000 + BASH_REMATCH[2] ))
      if (( version >= 26000 && version > best )); then best=$version developer="$dir" sdk="$path"; fi
    done
  done < <({ xcode-select -p; echo /Library/Developer/CommandLineTools; ls -d /Applications/Xcode*.app/Contents/Developer 2>/dev/null; } | sort -u)
  [[ -n "$sdk" ]] || fail "$1 needs a macOS SDK of version 26 or later. Install the current Command Line Tools or Xcode."
}

build() {  # $1: folder with the helper's sources
  local folder="$1" helper converter key sources=()
  helper="$(basename "$folder")"
  converter="$(basename "$(dirname "$(dirname "$folder")")")"
  [[ "$helper" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || fail "$folder: the name may use letters, digits, dots and dashes."
  [[ ! -e "$staged/$converter/$helper" ]] || fail "$converter has both a tool and a helper called $helper."
  while IFS= read -r file; do sources+=("$file"); done < <(find "$folder" -name '*.swift' | LC_ALL=C sort)
  [[ ${#sources[@]} -gt 0 ]] || fail "$folder has no Swift files."
  [[ -n "$sdk" ]] || find_sdk "Helper $converter/$helper"
  key="$({ shasum -a 256 "${sources[@]}" "$ROOT/scripts/build-helpers.sh"; echo "$sdk"; DEVELOPER_DIR="$developer" xcrun swiftc --version 2>&1; } | shasum -a 256 | cut -c1-16)"
  local ready="$cache/$converter/$helper/$key/$helper"
  if [[ ! -x "$ready" ]]; then
    echo "Compiling helper $converter/${helper}…"
    mkdir -p "$(dirname "$ready")"
    DEVELOPER_DIR="$developer" xcrun swiftc -O -parse-as-library -sdk "$sdk" -target "$(uname -m)-apple-macos26.0" "${sources[@]}" -o "$ready.new" ||
      fail "Helper $converter/$helper doesn't compile (see above)."
    codesign --force --sign - --identifier "local.personal.file-converter.helper.$helper" "$ready.new"
    mv "$ready.new" "$ready"
  fi
  mkdir -p "$staged/$converter/$helper"
  cp "$ready" "$staged/$converter/$helper/$helper"
}

while IFS= read -r folder; do build "$folder"; done < <(find Converters -mindepth 3 -maxdepth 3 -type d -path "Converters/${only:-*}/Helpers/*" | LC_ALL=C sort)
