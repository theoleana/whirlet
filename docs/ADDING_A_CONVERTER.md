# Adding a converter

## Steps

1. From any checkout: `scripts/new-converter.sh VideoToMP4`, then work in `.worktrees/VideoToMP4`.
2. Fill in `Converters/VideoToMP4/Sources/VideoToMP4.swift`:
   - `id`: unique, lower-case with dashes. The build stops on duplicates.
   - `option`: the wheel slice. Use a shared one (`.pdf`, `.jpg`, `.png`, `.text`) when the result is the same kind of
     thing, or make a new `WheelOption` (title, SF Symbols icon, order). Converters that share an option must declare it
     identically and accept different file types.
   - `accepts` / `produces`: file extensions, lower-case. `tools`: programs it runs.
3. Do the work in `convert(_:job:)`, or implement `CombiningConverter` to turn several files into one.
4. Replace the sample tests. Run `scripts/test.sh VideoToMP4` until it passes, and look at real results, not just that a file exists.
5. Try it in a development app: `scripts/build.sh`, open the app from `build/`, and hold **Control** while dragging.
6. Fill in `NOTES.md` and commit on the branch.
7. `scripts/merge-converter.sh VideoToMP4`, then `scripts/remove-worktree.sh VideoToMP4`.
   The merge also pushes `main` to GitHub. If it warns that only the push failed, the merge is done: fix the cause and run `git push origin main`.
8. When the owner should get it: `scripts/release.sh` in the main checkout.

One folder can hold a family (see `PDFToImages`): put several converters in the `converters` list.

## What `job` gives you

- `job.save(data, beside: file, type: "mp4")`, `job.save(data, in:name:type:)`, `job.save(fileAt:in:name:type:)` for big files
  already on disk, `job.saveFolder(in:name:)` for several files. These hold the naming and never-overwrite rules.
- `job.withTemporaryFolder { folder in … }`: private, removed afterwards.
- `job.run(program, arguments, timeout:)`: runs a tool; throws `.timedOut` or `.cancelled` after stopping it. Pass arguments as a list, never through a shell.
- `job.isCancelled`: check it in long loops.

Throw a `ConversionError` in words the owner understands; it is shown as "movie.mov: *your words*". Add your own in your folder.

## Wheel groups

When there are more than 8 options, the wheel shows groups first. Say where yours belongs with `group:`; leaving it out means `.convert`.

- `.convert`: makes another type of file (PDF, JPG, Word, text)
- `.pages`: rearranges pages (split, merge, handouts)
- `.tools`: same type of file, improved or protected (compress, passwords)

```swift
option: WheelOption(id: "handout-2", title: "2 per page", symbol: "rectangle.split.1x2", order: 310, group: .pages)
```

## Asking for a password

Implement `input(for:)`. The app calls it once per drop, in the background and before any work, with all the dropped files your
converter would get. You may read them to decide. Return what to ask, nil to ask nothing, or throw to refuse the whole drop.
Cancel means `convert` is never called. The answer applies to every file of the drop.

```swift
func input(for files: [URL]) throws -> InputRequest? {
    let locked = files.filter(isLocked)
    if locked.isEmpty {
        return .password(title: "Add a password", hint: "Anyone opening the PDF will need it.", confirm: true, button: "Add Password")
    }
    guard locked.count == files.count else {
        throw ConversionError("some of these PDFs are locked and some aren't, so drop them separately")
    }
    return .password(title: "Remove the password", hint: "Type the current password.", button: "Remove Password") { password in
        opens(files, with: password.reveal()) ? nil : "That password isn't right."
    }
}

func convert(_ file: URL, job: Job) throws -> Output {
    let password = try job.password()          // a Secret: prints as ••••
    document.unlock(withPassword: password.reveal())
```

- `confirm: true` asks twice. Use it when a typing mistake would lock the owner out.
- The closure is `check:`. A message lets the owner try again; nil accepts. Without it, anything typed is accepted.
- Don't throw for a single damaged file: return nil or ignore it, and let `convert` report it, so the others still work.

Never put a password in a log, file, file name, error message, or a tool's arguments or environment, because other programs can read those.
Tools get it through `job.run(tool, arguments, timeout: 60, stdin: Data(password.reveal().utf8))`. Don't show a tool's own output in an error.

In tests, `question([file])` returns what would be asked: check its `title`, `confirm` and `check(Secret("tiger-42"))`. Then pass the answer
yourself: `try convert(file, password: "tiger-42")`, also on `run`, `output` and `expectFailure`. Those go straight to `convert`, without
`check`, and fail if the password shows up in a result's name, note or message, so use something distinctive.
By hand: `CheckConverters --run <option> file.pdf` reads it from standard input.

## Using open source

Check that the licence allows this use, and that it works without a network connection.

**A command line program.** Add `Converters/<Name>/Tools/<tool>.tool`, one `key=value` per line:

```
name=ffmpeg
version=7.1
url=https://…
sha256=<64 hex digits of the download>
licence=LGPL-2.1-or-later
licence_url=https://…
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

**A library.** Put its source in `Converters/<Name>/Vendor/<Library>/` (Swift, or C with an `include/` folder) with its licence file, and
`import <Name>_<Library>`. Record version, source URL, checksum and licence in `NOTES.md`.

**An app the owner has**, like LibreOffice: `Tool.app(name:path:)`. **Part of macOS**: `Tool.system(path)`.

## Done means

- [ ] Only files in `Converters/<Name>/` changed.
- [ ] Tests cover: a correct result (its contents, not just that it exists), damaged and empty files, a name that is taken, and originals unchanged (`ConverterTestCase` checks this one).
- [ ] Failures give a clear message, and tools have a timeout.
- [ ] It works offline; tools and libraries have their version, URL, checksum and licence recorded.
- [ ] `NOTES.md` lists known limits.
- [ ] `scripts/test.sh <Name>` passes, and `scripts/merge-converter.sh <Name>` went through.

## Files converter branches must not touch

`Package.swift`, `Core/`, `Support/`, `App/`, `TestKit/`, `Tools/`, `scripts/`, `templates/`, `docs/`, `README.md`, `CLAUDE.md`, `.gitignore`, and other folders in `Converters/`.

## When the wheel gets full

It shows only what fits the dragged files, and is meant for up to 8 slices; the build prints a note when a file type goes over. (Today's most is 6.)
The plan for then: options get a group (such as "Pictures" or "Video"). With more than 8, the wheel first shows groups, and resting on one opens its
options as a second wheel. That belongs in `App/` and `WheelOption`, on its own branch, before the converter that needs it.
