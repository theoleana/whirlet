# Releasing a new version

Installed copies look once a day, if their owner agreed, at `appcast.xml` on the newest release on GitHub. They install an update only if
both that list and the DMG are signed with Whirlet's private key. The key is in the login Keychain of the Mac that makes the releases,
under the account `whirlet`. The public half is `SUPublicEDKey` in `App/Resources/Info.plist`.

1. In `App/Resources/Info.plist`, raise `CFBundleShortVersionString` (such as 1.2, what people see) and `CFBundleVersion` (such as 3, a whole number that must
   go up every time: copies compare this one). Merge that, and anything else that belongs to the release, such as the project page.
2. Write what's new, in plain text, in a file outside the repository. It becomes the release's text and what the updater shows.
3. In the main checkout: `scripts/publish.sh prepare <that file>`. It makes the DMG and the source code that must go with it, and searches both, the text and
   the new commits for anything private. It signs and publishes nothing.
4. The owner runs `scripts/publish.sh go` in Terminal and types yes. It signs with the key (macOS may ask), pushes `main`, uploads a draft, checks that every
   file arrived whole, makes it the latest release, and updates [Homebrew's list](https://github.com/theoleana/homebrew-tap), which `install.sh` reads too.
   If it stops halfway, running it again goes on from there.
5. Open the previous version and choose Check for Updates….

`brew livecheck --cask theoleana/tap/whirlet` should show the same version twice. To test an install without replacing the app on this Mac, add
`--appdir=<an empty folder>`. Quit Whirlet before `brew uninstall`: that quits every copy, not only the test one.

What to search for is private itself, so it is in `.git/info/` of the Mac that makes the releases. Without it, releases and merges into `main` stop.
Only a build that is given `FC_UPDATE_FEED`, as `publish.sh` does, can update itself. In every other build the updater is off and nothing about it shows.

Leaving `appcast.xml` out of a release means that nobody can check for updates until it is added. Don't edit it by hand: that breaks its signature.

## The key

If the key is lost, installed copies can never be updated again, and everybody has to download the app by hand. If somebody else gets it, they
could sign a false update, though they would also need to publish it here. Its owner should keep one copy, in a password manager.
Never put it in this repository, a message or a log.

## What isn't registered with Apple

Whirlet has no Apple Developer ID. So macOS asks about it once after a download from the web (Privacy & Security, Open Anyway). The signature
above protects updates, not that first download. After an update macOS may ask again for access to folders such as Downloads.
Versions 1.0 and 1.1 can't update themselves: they were made before this. Their owners download the next version by hand, once.
