# Questions, folders and sharing

Only for converters that need them. Read the one section you need: `grep -n '^## ' docs/SPECIAL_CASES.md`.
Every question works the same way: `input(for:)` describes it, the app asks once per drop, and `job.…` gives the answer in `convert`.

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
