#!/bin/bash
# A whole release, in two steps. Only from the main checkout, on main, with the new version merged. See docs/RELEASING.md.
#   scripts/publish.sh prepare <what's new.txt>   makes the DMG and the sources, and checks them. Signs and publishes nothing.
#   scripts/publish.sh go                         for the owner, in Terminal: asks for a typed yes, then signs, publishes, and
#                                                 updates Homebrew's list. If it stops halfway, run it again: it goes on from there.
source "$(dirname "$0")/lib.sh"
repo=theoleana/whirlet tap=theoleana/homebrew-tap
out="$ROOT/build/release" ready="$ROOT/build/release/ready.txt"
version="$(plutil -extract CFBundleShortVersionString raw App/Resources/Info.plist)"
build="$(plutil -extract CFBundleVersion raw App/Resources/Info.plist)"
dmg="$out/Whirlet-$version.dmg" sources="$out/Whirlet-$version-sources.tar" notes="$out/whats-new-$version.txt"
sum() { shasum -a 256 "$1" | cut -d' ' -f1; }
state() { printf '%s\n' "$version" "$(git rev-parse HEAD)" "$(sum "$dmg")" "$(sum "$sources")" "$(sum "$notes")"; }

[[ "$ROOT" == "$MAIN" && "$(git branch --show-current)" == main ]] || fail "Releases are made only from main, in $MAIN"
[[ -z "$(git status --porcelain)" ]] || fail "There are uncommitted changes."
[[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ ]] || fail "$version isn't a version."

case "${1:-}" in
prepare)
  text="${2:-}"
  [[ -s "$text" ]] || fail "Give a text file that says what's new."
  git fetch -q --tags origin
  git merge-base --is-ancestor origin/main HEAD || fail "GitHub has changes that aren't here."
  last="$(git tag --list 'v*' --sort=-version:refname | head -1)"
  [[ "$last" != "v$version" ]] || fail "$version is out already. Raise both versions in App/Resources/Info.plist and merge that."
  (( build > $(git show "$last:App/Resources/Info.plist" | plutil -extract CFBundleVersion raw -) )) || fail "CFBundleVersion must be higher than in $last."
  mkdir -p "$out"; rm -f "$ready"
  [[ "$text" -ef "$notes" ]] || cp "$text" "$notes"
  ! grep -niE -f "$COMMON/info/private-words" "$notes" || fail "These words must not become public."
  scripts/check-private.sh --commits "$last..HEAD"
  FC_UPDATE_FEED="https://github.com/$repo/releases/latest/download/appcast.xml" quiet make-dmg scripts/make-dmg.sh

  # Look inside what people will download, and at the names in the archive's headers.
  work="$(mktemp -d)"; mkdir "$work/disk"
  trap 'hdiutil detach -quiet "$work/disk" 2>/dev/null || true; rm -rf "$work"' EXIT
  hdiutil convert -quiet "$dmg" -format UDTO -o "$work/whole"
  tar -tvf "$sources" > "$work/sources.txt"
  hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/disk" "$dmg"
  scripts/check-private.sh "$work/disk" "$work/whole.cdr" "$work/sources.txt" "$notes"
  state > "$ready"
  echo "READY: Whirlet $version (build $build, $(git rev-parse --short HEAD)), $(( $(stat -f %z "$dmg") / 1000000 )) MB. Nothing is signed or published."
  echo "The owner publishes it in Terminal with: scripts/publish.sh go"
  ;;
go)
  [[ -s "$ready" ]] || fail "Run scripts/publish.sh prepare first."
  [[ "$(state)" == "$(cat "$ready")" ]] || fail "Something changed since it was prepared. Run scripts/publish.sh prepare again."
  [[ -t 0 && -t 1 ]] || fail "The owner has to run this in Terminal, to type yes."
  gh auth status >/dev/null 2>&1 || fail "gh isn't signed in to GitHub."
  echo "This publishes Whirlet $version for everybody, as the newest version, with this text:"
  echo; sed 's/^/    /' "$notes"; echo
  echo "It signs the update with the key in your Keychain (macOS may ask whether sign_update may use it), puts main and the"
  echo "release on GitHub, and updates Homebrew's list. People can install it at once."
  read -r -p "Type  yes $version  to go on: " answer
  [[ "$answer" == "yes $version" ]] || fail "Nothing was signed or published."

  latest() { gh api "repos/$repo/releases/latest" -q .tag_name; }
  if [[ "$(latest)" != "v$version" ]]; then
    scripts/make-feed.sh "$notes" --use-keychain
    git push -q origin main
    head="$(git rev-parse HEAD)"
    [[ "$(git ls-remote origin refs/heads/main | cut -f1)" == "$head" ]] || fail "GitHub has another main. Nothing was released."
    # First as a draft that nobody sees, and public only once every file has arrived whole.
    if ! gh release view "v$version" -R "$repo" >/dev/null 2>&1; then
      gh release create "v$version" -R "$repo" --draft --target "$head" --title "Whirlet $version" --notes-file "$notes" > /dev/null
    fi
    gh release upload "v$version" -R "$repo" --clobber "$dmg" "$sources" "$out/appcast.xml"
    arrived="$(gh release view "v$version" -R "$repo" --json assets -q '.assets[].digest')"
    for file in "$dmg" "$sources" "$out/appcast.xml"; do
      grep -q "$(sum "$file")" <<< "$arrived" || fail "$(basename "$file") didn't arrive whole. The release is still a draft. Run this again."
    done
    gh release edit "v$version" -R "$repo" --draft=false --latest > /dev/null
    [[ "$(latest)" == "v$version" ]] || fail "The release isn't marked as the latest. Look at https://github.com/$repo/releases"
    cp "$out/appcast.xml" "$out/appcast-$version.xml"
  fi
  echo "Released: https://github.com/$repo/releases/tag/v$version"

  work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
  git clone -q "https://github.com/$tap.git" "$work/tap"
  # A fresh clone would sign with this Mac's usual name and address. Use the ones of this project.
  for key in user.name user.email; do git -C "$work/tap" config "$key" "$(git config "$key")"; done
  [[ "$(git config user.email)" == *@users.noreply.github.com ]] || fail "The release is out, but this folder's git address isn't the private one, so Homebrew's list wasn't changed."
  cask="$work/tap/Casks/whirlet.rb"
  sed -i '' -E "s/^( *version )\"[^\"]*\"/\1\"$version\"/; s/^( *sha256 )\"[^\"]*\"/\1\"$(sum "$dmg")\"/" "$cask"
  grep -q "version \"$version\"" "$cask" && grep -q "$(sum "$dmg")" "$cask" && ruby -c "$cask" > /dev/null || fail "The release is out, but Homebrew's list couldn't be changed."
  if ! git -C "$work/tap" diff --quiet; then
    git -C "$work/tap" commit -qam "Whirlet $version"
    git -C "$work/tap" push -q origin HEAD:main
  fi
  echo "DONE: Whirlet $version is out, and Homebrew's list has it. In an older copy, choose Check for Updates… to see it arrive."
  ;;
*) sed -n '2,5p' "$0" | cut -c3-; exit 1 ;;
esac
