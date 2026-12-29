# Releasing a new version

Installed copies look once a day, if their owner agreed, at `appcast.xml` on the newest release on GitHub. They install an update only if
both that list and the DMG are signed with Whirlet's private key. The key is in the login Keychain of the Mac that makes the releases,
under the account `whirlet`. The public half is `SUPublicEDKey` in `App/Resources/Info.plist`.

1. In `App/Resources/Info.plist`, raise `CFBundleShortVersionString` (such as 1.2, what people see) and `CFBundleVersion` (such as 3, a whole number that must
   go up every time: copies compare this one). Merge that.
2. Make the DMG and the source code that must go with it, giving the app the address of its list of versions:
   `FC_UPDATE_FEED=https://github.com/theoleana/whirlet/releases/latest/download/appcast.xml scripts/make-dmg.sh`
   Without `FC_UPDATE_FEED`, as in every other build, the updater is off: it never starts or asks, and nothing about it shows.
3. Write what's new, in plain text, in a file outside the repository.
4. Ask the owner of the key. Then `scripts/make-feed.sh <that file> --use-keychain` signs the DMG and makes `appcast.xml`. macOS asks whether
   `sign_update` may use the key.
5. Publish one release with the tag `v<version>` and all three files from `build/release/`: the DMG, the sources and `appcast.xml`. Make it a
   full release marked as the latest, not a draft or pre-release. The file names must stay as they are.
6. Open the previous version and choose Check for Updates….
7. Update Homebrew's copy of the details, in `Casks/whirlet.rb` in [theoleana/homebrew-tap](https://github.com/theoleana/homebrew-tap): `version`, and
   `sha256` from `shasum -a 256 build/release/Whirlet-<version>.dmg`. Do this after publishing, because Homebrew downloads the DMG from the release.
   `install.sh`, the one-line install on the project page, reads the version and checksum from there too, so it installs the old version until then.
   Then `brew livecheck --cask theoleana/tap/whirlet` must show the same version twice. To test an install without replacing the app on this Mac,
   add `--appdir=<an empty folder>`. Quit Whirlet before `brew uninstall`: that quits every copy, not only the test one.

Leaving `appcast.xml` out of a release means that nobody can check for updates until it is added. Don't edit it by hand: that breaks its signature.

## The key

If the key is lost, installed copies can never be updated again, and everybody has to download the app by hand. If somebody else gets it, they
could sign a false update, though they would also need to publish it here. Its owner should keep one copy, in a password manager.
Never put it in this repository, a message or a log.

## What isn't registered with Apple

Whirlet has no Apple Developer ID. So macOS asks about it once after a download from the web (Privacy & Security, Open Anyway). The signature
above protects updates, not that first download. After an update macOS may ask again for access to folders such as Downloads.
Versions 1.0 and 1.1 can't update themselves: they were made before this. Their owners download the next version by hand, once.
