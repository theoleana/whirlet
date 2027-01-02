# Using open source in a converter

Check that the licence allows this use, and that it works without a network connection.

**A command line program.** Add `Converters/<Name>/Tools/<tool>.tool`, one `key=value` per line:

```
name=ffmpeg
version=7.1
url=https://…
sha256=<64 hex digits of the download>
licence=LGPL-2.1-or-later
licence_url=https://…
source_url=https://…      (optional; where its source code is)
archive=zip
program=ffmpeg
```

`archive` is `zip`, `tar` (also .tar.gz, .tar.xz) or `none` for a bare program. `program` is its path inside the download.
It must run on Apple silicon without other installed libraries. Declare and find it with:

```swift
static let ffmpeg = Tool.bundled(folder: "VideoToMP4", name: "ffmpeg", path: "ffmpeg")
// info: tools: [Self.ffmpeg]        in convert: try job.run(Self.ffmpeg.locate(), [...], timeout: 600)
```

The scripts download it once into `.tools/`, refuse a wrong checksum, and put it inside the app. Binaries never go into git.

*Another converter uses it already?* Copy its `.tool` file unchanged into your own `Tools/` and use your own folder name in `Tool.bundled`.
It is downloaded once and is in the app once. If the two files pin different copies, the build stops. No one edits anyone else's folder.

**A helper program of your own**, for features of macOS 26 or later, which the app's own SDK doesn't know. Put its Swift files in
`Converters/<Name>/Helpers/<helper>/`, with an `@main` type. The scripts compile it with the newest SDK they find, for macOS 26 and later:

```swift
static let listen = Tool.bundled(folder: "Transcript", name: "listen", path: "listen")   // the helper's name twice
```

It can't start on an older macOS, so offer the option only where it works:

```swift
public let converters: [any Converter] = { if #available(macOS 26, *) { return [Transcript()] } else { return [] } }()
```

**A library.** Put its source in `Converters/<Name>/Vendor/<Library>/` (Swift, or C with an `include/` folder) with its licence file, and
`import <Name>_<Library>`. Record version, source URL, checksum and licence in `NOTES.md`.

**A large free program that few people need**, like LibreOffice: `Tool.download(.libreOffice, program: "soffice")`. The owner's own copy is used if there is
one. Otherwise the app asks when the option is chosen, downloads it once, and then converts. Put the tool in `info.tools`, or nobody is asked. The programs are
described in `Core/Sources/Programs.swift`, with fixed version, size and checksum, from the maker's own address, signed and notarized. The app removes
nothing from macOS's checks: a program that can't run without that isn't offered. Converters themselves never download anything.
To try the real thing: `FC_HIDE_OWN_PROGRAMS=1 FC_DOWNLOADS_DIR=<empty folder>`, then `CheckConverters --install <id>`.

**An app the owner must have**: `Tool.app(name:path:)`. **Part of macOS**: `Tool.system(path)`.
