# Adding a converter

## Steps

1. From any checkout: `scripts/new-converter.sh VideoToMP4`, then work in `.worktrees/VideoToMP4`.
2. Fill in `Converters/VideoToMP4/Sources/VideoToMP4.swift`:
   - `id`: unique, lower-case with dashes. The build stops on duplicates.
   - `option`: the wheel slice. Use a shared one (`.pdf`, `.jpg`, `.png`, `.text`, `.excel`, `.csv`) when the result is the same kind of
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

Settings and Undo need nothing from you: a new option shows up in Settings by itself, switched on, under the kinds of files it accepts.

One folder can hold a family (see `PDFToImages`): put several converters in the `converters` list.

## What `job` gives you

- `job.save(data, beside: file, type: "mp4")`, `job.save(data, in:name:type:)`, `job.save(fileAt:in:name:type:)` for big files
  already on disk, `job.saveFolder(in:name:)` for several files. These hold the naming and never-overwrite rules.
  The owner can choose one folder for all results in Settings; `job` then saves there, whatever folder you name. So always use the
  address it returns, and don't change a file after saving it: Undo leaves changed files alone.
- `job.saveFolder(copying: finished, in: folder, name: "Photos")`: a whole folder that you prepared in the temporary folder, with its
  subfolders, for example an unpacked archive. Links are left out, and the note says so. If the dropped file was downloaded, what comes out
  counts as downloaded too, so use this for anything unpacked, even a single file.
- `job.withTemporaryFolder { folder in … }`: private, removed afterwards.
- `job.run(program, arguments, timeout:)`: runs a tool; throws `.timedOut` or `.cancelled` after stopping it. Pass arguments as a list, never through a shell.
- `job.isCancelled`: check it in long loops.

Throw a `ConversionError` in words the owner understands; it is shown as "movie.mov: *your words*". Add your own in your folder.
If the file simply needs no work, such as a PDF that can't get smaller, throw `ConversionError.nothingToDo("…")`: options that combine several steps then go on with the file as it is.

## Something to change in Settings

If people may want it another way, such as smaller or better, offer 2 to 4 named choices, from small to large. Settings then shows a "…" on
the converter's choice by itself. The usual choice must do what the converter did before.

```swift
ConverterInfo(id: "audio-to-mp3", …, settings: [
    ConverterSetting(id: "quality", title: "MP3 quality", choices: [.init("smaller", "Smaller", "128 kbps"), .init("standard", "Standard", "about 190 kbps")], usual: "standard"),
])
```

`job.setting("quality")` gives the ID of the choice. IDs are stored, so never change them. In tests:
`output(file, option: "mp3", settings: ["audio-to-mp3/quality": "smaller"])`. Test every choice.
If a choice makes the option's title wrong, give it a `wheelTitle`, as the video speeds do. For text size and paper size, use `TextSize` (WebPDF) and
`ImagePDF.paperSetting`.
Ask with `input` instead if the answer differs from file to file.

## Wheel groups

The wheel shows only what fits the dragged files. Up to 8 options share one ring. With more, it shows groups first, and pointing at one opens
its options in an outer ring. Say where yours belongs with `group:`; leaving it out means `.convert`. A group with one option shows that option
directly, and one with more than 8 continues under "More". Keep titles short: about 10 letters fit.

- `.convert`: makes another type of file (PDF, JPG, Word, text)
- `.pages`: rearranges pages (split, merge, handouts)
- `.privacy`: keeps private things private (passwords, black out)
- `.tools`: same type of file, improved (compress, sign)

Set `oneFileOnly: true` in `ConverterInfo` if you ask about one file, such as where to sign. Then the option isn't offered for several files.

```swift
option: WheelOption(id: "handout-2", title: "2 per page", symbol: "rectangle.split.1x2", order: 310, group: .pages)
```

## Shared options

Use these from Core, exactly as they are, whenever your converter does the same thing: `.pdf`, `.jpg`, `.png`, `.text`, `.excel`, `.csv`,
`.compress` ("Compress": same type, smaller) and `.sizeLimit` ("Size limit"). Different converters may serve the same option for
different file types, and a mixed drop then sends each file to its own converter. Two converters for the same option *and* type stop the build.

A file that already is what the option makes is left alone if others in the drop can be converted.

## Any file, and folders

For something like Zip, that doesn't care what is inside:

```swift
ConverterInfo(id: "zip", option: zip, accepts: [], produces: ["zip"], acceptsAnyFile: true, acceptsFolders: true)
```

The option is then offered beside the usual ones if it works for everything in the drop, also for files that nothing else reads.
In Settings it appears for every kind of file, and under "Folders and other files".

- A folder's address has `hasDirectoryPath == true`, and `baseName` is its whole name. Apps and some documents are folders too.
- A `CombiningConverter` calls `Inputs.check(file, allowingFolders: true)` for each item. `minimumFiles` may be 1. Set `maximumFiles` too if the option makes sense only up to some number. Give the option
  `combinedVerb: "Zipped"` for the message "Zipped 3 items into Photos.zip".
- Never write into a dropped folder: work in the temporary folder. Tests check that dropped folders stay as they were.

## Results made to be shared

If people make the result to pass it on, such as a copy without hidden details, say so:

```swift
ConverterInfo(id: "clean", option: clean, accepts: ["pdf"], produces: ["pdf"], suggestsSharing: true)
```

The finished message then offers Share more clearly and stays longer. That's all: the converter does nothing else, macOS asks where to send it, and
nothing is sent by itself. If several converters share an option, one is enough. It never shows for the watched folder or when nothing was saved.

If the result may still give something away, name it: `Output(url: url, note: "Removed: names", stillInside: ["3 comments"])`. The message shows
that first, in full, and stays until it is closed.

## Asking for a size limit

```swift
option: .sizeLimit
func input(for files: [URL]) throws -> InputRequest? {
    .sizeLimit { limit in limit < smallestPossible(files) ? "Even the smallest version is about 14 MB." : nil }
}
func convert(_ file: URL, job: Job) throws -> Output {
    let limit = try job.sizeLimit()     // bytes; 1 MB is 1,000,000, as in Finder and for uploads
```

`.sizeLimit()` alone is the standard question: 5, 10 or 25 MB, or any number. It says that the limit is for each file. You can change
`title`, `hint`, `presets`, `suggested` (in MB), `perFile` and `button`, but leave them out unless you must. The `check` is optional.
When photos, videos and PDFs are dropped together, the question is asked once and every converter's `check` is used.

Save nothing over the limit: measure the finished file first, and throw a `ConversionError` in words if it can't be reached.
In tests: `try convert(file, sizeLimit: 2_000_000)`, also on `run`, `output` and `expectFailure`; they fail if a file is over the limit.
`try question([file])?.size?.check(2_000_000)` tries your check.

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
- `optional: true` accepts an empty field, without `check`. Say what that means, such as `hint: "Leave empty for no password."`, and read it
  with `job.optionalPassword()`, which is nil for none. With `confirm`, the second field counts only if something is typed.
- The closure is `check:`. A message lets the owner try again; nil accepts. Without it, anything typed is accepted.
- Don't throw for a single damaged file: return nil or ignore it, and let `convert` report it, so the others still work.

Never put a password in a log, file, file name, error message, or a tool's arguments or environment, because other programs can read those.
Tools get it through `job.run(tool, arguments, timeout: 60, stdin: Data(password.reveal().utf8))`. Don't show a tool's own output in an error.

In tests, `question([file])` returns what would be asked: check its `title`, `confirm` and `check(Secret("tiger-42"))`. Then pass the answer
yourself: `try convert(file, password: "tiger-42")`, also on `run`, `output` and `expectFailure`. Those go straight to `convert`, without
`check`, and fail if the password shows up in a result's name, note or message, so use something distinctive.
By hand: `CheckConverters --run <option> file.pdf` reads it from standard input.

## Asking for text

For something that isn't secret, such as a watermark. `input(for:)` works as for a password.

```swift
func input(for files: [URL]) throws -> InputRequest? {
    .text(title: "Add a watermark", hint: "It goes across every page.", placeholder: "Such as Draft", suggested: "Confidential", button: "Add Watermark") { text in
        canDraw(text) ? nil : "This font can't show that text."
    }
}
func convert(_ file: URL, job: Job) throws -> Output {
    let text = try job.text()           // one line, trimmed, never empty, at most 200 characters
```

Only `title` is required. The text may appear in names and messages: saving makes any name safe ("/" becomes "-", and long names are cut).
Put it after the file's own name, because a name that starts with a dot is hidden in Finder.
In tests: `try convert(file, text: "Draft")`, also on `run`, `output`, `expectFailure` and `checkStoppingLeavesNothing`.
`try question([file])?.text?.check("Draft")` tries your check.

## Asking for a start and an end

```swift
func input(for files: [URL]) throws -> InputRequest? {
    .timeRange(title: "Trim", hint: files.count > 1 ? "The same part is kept of each video." : nil, length: shortestLength(files))
}
func convert(_ file: URL, job: Job) throws -> Output {
    let part = try job.timeRange()      // part.start and part.end in seconds; end is nil for "to the end"
```

`length` is in seconds, or nil if you can't tell. For several files pass the shortest. The window refuses times past it, an end before the
start, and keeping everything. Without a length, check in `convert` that the start is inside the file. `check:` works as for the others.
In tests: `try convert(file, timeRange: TimeRange(start: 1, end: 3))`, also on `run`, `output`, `expectFailure` and `checkStoppingLeavesNothing`.

## Asking which pages, and in what order

```swift
func input(for files: [URL]) throws -> InputRequest? {
    guard files.count == 1 else { throw ConversionError("one PDF at a time") }
    _ = try PDFSupport.open(files[0])       // refuses locked and damaged ones before the window opens
    return .pages(of: files[0], title: "Edit pages", hint: "Your original stays as it is.")
}
func convert(_ file: URL, job: Job) throws -> Output {
    for page in try job.pages() { … }       // page.index in the original, from 0; page.turn 0, 90, 180 or 270 clockwise
```

The list is the finished document: its order is the new order, and pages that aren't in it were deleted. It is never empty, never the
same as the original, and has no page twice. `turn` comes on top of the page's own rotation.
In tests: `try convert(file, pages: [PageChoice(index: 2), PageChoice(index: 0, turn: 90)])`, also on `run`, `output`, `expectFailure` and
`checkStoppingLeavesNothing`; pages that don't exist and other turns fail the test.

## Asking for areas on the pages

```swift
return .areas(of: files[0], title: "Black out", hint: "Your original stays as it is.")   // one PDF, checked as for pages
for area in try job.areas() {                       // area.index: the page, from 0
    let page = document.page(at: area.index)!       // area.rect: 0 to 1, from the top left of the page as people see it
    let rect = area.pageRect(box: page.bounds(for: .cropBox), rotation: page.rotation)   // in the page's own coordinates
```

The window lets people draw boxes and cover every match of a word. The list is never empty, and boxes may overlap.
In tests: `areas: [PageArea(index: 0, rect: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.05))]`; areas outside a page fail the test.
`PageArea(index:pageRect:box:rotation:)` goes the other way, for example from a PDFKit selection.

## Asking to fill in a PDF

```swift
return .filling(of: files[0], hint: "Your original stays as it is.")      // one PDF, checked as for pages
let filling = try job.filling()         // filling.fields: changed form fields; filling.texts: words typed elsewhere, for TypedText.draw
```

It may be private: keep it out of names, notes and errors. In tests: `filling: Filling(texts: [TypedText(area: …, text: "Yes")])`.

## Asking for a signature

```swift
return .signature(on: files[0], hint: "Your original stays as it is.")     // one PDF, checked as for pages
let signature = try job.signature()     // signature.picture: a transparent PNG; signature.places: where, as for areas
for place in signature.places { … }     // each has the picture's shape, so fill it
```

A signature is private: never log it, save it anywhere but on the pages, or mention it in an error. The app remembers it only if asked to.
In tests: `signature: try makeSignature(on: file, pages: [0, 2])`, a generated scribble. The remembered one can't be reached from tests.

## Asking to pick one

```swift
return .choice(title: "Join photos", choices: [Choice(id: "tall", title: "One long picture", symbol: "rectangle.split.1x2"),
                                               Choice(id: "grid", title: "A grid", symbol: "square.grid.2x2")], suggested: "grid")
let layout = try job.choice()           // the id
```

In tests: `choice: "grid"` on `convert`, `run` and the others; an id that isn't offered fails the test.

## Asking for a picture size

```swift
return .pictureSize(presets: [SizePreset(title: "Instagram portrait", width: 1080, height: 1350)], original: (4032, 3024)) { size in
    size.width == 13 ? "Not that one." : nil      // optional
}
let size = try job.pictureSize()        // width and height in pixels, 1 to 20000; one may be nil: keep the shape
```

If both sides are set, `size.fit` says what to do with another shape: `.crop` to fill, or `.border`. `original` is only shown; leave it out for
several pictures. In tests: `pictureSize: PictureSize(width: 1080, height: 1350, fit: .border)`; `question([file])?.picture?.check(…)` tries your check.

## Asking which part of a picture to keep

```swift
return .crop(of: files[0], size: size, length: seconds) { seconds, side in try picture(at: seconds, longestSide: side) }   // one photo or video
let crop = try job.crop()               // crop.turn 0, 90, 180 or 270 and crop.angle -45 to 45, both clockwise; crop.rect
guard crop.problem(in: size) == nil else { … }      // the file may have changed since
```

`size` is the picture as people see it, in pixels. Leave out `length` for a photo. The closure runs in the background. First turn by `turn`, then by `angle`
around the middle, and then cut out `crop.frame(in: size)`, which is counted from the top left of the picture after `turn` and never leaves the picture.
In tests: `crop: PictureCrop(turn: 90, angle: -2, rect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))` on `convert`, `run` and the others.

## Long jobs: progress and Cancel

Everything has a Cancel button already. To show how far you are, report it. Call it as often as you like, from any thread:

```swift
job.report(0.42, "Making the video smaller")    // 0 to 1 for this file, or nil if unknown; the words are optional
```

Several files are added up for you. For a tool, read its output line by line:

```swift
let result = try job.run(program, arguments, timeout: 4 * 3600) { line in
    if let done = seconds(in: line) { job.report(done / total, "Making the video smaller") }
}
```

Cancel stops the program that `job.run` started and makes it throw `.cancelled`; let that through. Give tools a file in
`job.withTemporaryFolder` to write to, and save it at the end with `job.save(fileAt:…)`. Then nothing is left behind.
Your own loops should check `job.isCancelled` and throw `ConversionError.cancelled`.

In tests: `progress` holds what the last run reported, and `try checkStoppingLeavesNothing([bigFile])` cancels halfway and checks the folder.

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

## Done means

- [ ] Only files in `Converters/<Name>/` changed.
- [ ] Tests cover: a correct result (its contents, not just that it exists), damaged and empty files, a name that is taken, and originals unchanged (`ConverterTestCase` checks this one).
- [ ] Failures give a clear message, and tools have a timeout.
- [ ] It works offline; tools and libraries have their version, URL, checksum and licence recorded.
- [ ] `NOTES.md` lists known limits.
- [ ] `scripts/test.sh <Name>` passes, and `scripts/merge-converter.sh <Name>` went through.

## Files converter branches must not touch

`Package.swift`, `Core/`, `Support/`, `App/`, `TestKit/`, `Tools/`, `scripts/`, `templates/`, `docs/`, `README.md`, `.gitignore`, and other folders in `Converters/`.
