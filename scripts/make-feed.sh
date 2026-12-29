#!/bin/bash
# Makes build/release/appcast.xml, which tells installed copies about the version that scripts/make-dmg.sh has just made.
# Usage: scripts/make-feed.sh <text file with what's new> --use-keychain. Publishes nothing. See docs/RELEASING.md.
# The private key stays in the login Keychain (account "whirlet"). Ask its owner first: macOS asks them to allow it.
source "$(dirname "$0")/lib.sh"
notes="${1:-}"
[[ -s "$notes" ]] || fail "Give a text file that says what's new."
plist="${FC_FEED_PLIST:-App/Resources/Info.plist}" out="${FC_FEED_FOLDER:-$ROOT/build/release}"  # Changed only to test this.
value() { plutil -extract "$1" raw "$plist"; }
version="$(value CFBundleShortVersionString)" build="$(value CFBundleVersion)"
dmg="$out/Whirlet-$version.dmg" feed="$out/appcast.xml"
[[ -s "$dmg" ]] || fail "$dmg isn't there. Run scripts/make-dmg.sh first."
[[ "$build" =~ ^[0-9]+$ ]] || fail "CFBundleVersion must be a whole number."
# Copies made without the address could never update themselves.
mount="$(mktemp -d)"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"
address="$(plutil -extract SUFeedURL raw "$mount/Whirlet.app/Contents/Info.plist" 2>/dev/null)" || address=""
hdiutil detach -quiet "$mount"
[[ "$address" == https://*/appcast.xml ]] || fail "The app in the DMG can't update itself. Run scripts/make-dmg.sh again with FC_UPDATE_FEED set."
while IFS= read -r tag; do
  earlier="$(git show "$tag:App/Resources/Info.plist" | plutil -extract CFBundleVersion raw -)"
  [[ "$tag" == "v$version" ]] || (( earlier < build )) || fail "CFBundleVersion must be higher than $earlier, which $tag has. Otherwise nobody gets the update."
done < <(git tag --list 'v*')

scripts/fetch-sparkle.sh
tools=Generated/Sparkle/bin/sign_update
if [[ -n "${FC_FEED_KEY_FILE:-}" ]]; then key=(--ed-key-file "$FC_FEED_KEY_FILE")  # A throwaway key, for tests.
elif [[ "${2:-}" == --use-keychain ]]; then key=(--account whirlet)
else fail "Signing uses the private key in the Keychain. Ask its owner, then add --use-keychain."; fi
signature="$("$tools" "${key[@]}" -p "$dmg")"
[[ -n "$signature" ]] || fail "The DMG wasn't signed."
text="$(sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' "$notes")"
cat > "$feed" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Whirlet</title>
    <sparkle:bundleIdentifier>$(value CFBundleIdentifier)</sparkle:bundleIdentifier>
    <item>
      <title>Whirlet $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(value LSMinimumSystemVersion)</sparkle:minimumSystemVersion>
      <description sparkle:format="plain-text">$text</description>
      <enclosure url="${FC_FEED_DOWNLOADS:-https://github.com/theoleana/whirlet/releases/download/v$version}/Whirlet-$version.dmg" type="application/octet-stream" length="$(stat -f %z "$dmg")" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
EOF
"$tools" "${key[@]}" "$feed" > /dev/null
"$tools" "${key[@]}" --verify "$feed" > /dev/null || fail "The feed's signature is wrong."
echo "Made: $feed (version $version, build $build)"
