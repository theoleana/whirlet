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
   It prints one line, or what failed. Everything else is in `.build/logs/`.
5. Try it in a development app: `scripts/build.sh`, open the app from `build/`, and hold **Control** while dragging.
6. Fill in `NOTES.md` and commit on the branch.
7. `scripts/merge-converter.sh VideoToMP4`, then `scripts/remove-worktree.sh VideoToMP4`.
   The merge also pushes `main` to GitHub. If it warns that only the push failed, the merge is done: fix the cause and run `git push origin main`.
8. When the owner should get it: `scripts/release.sh` in the main checkout.

Settings and Undo need nothing from you: a new option shows up in Settings by itself, switched on, under the kinds of files it accepts.

One folder can hold a family (see `PDFToImages`): put several converters in the `converters` list.

## Read only if you need it

| If the converter… | |
|---|---|
| asks something first: password, text, size limit, times, pages, areas, form, signature, one of several, picture size, crop | [SPECIAL_CASES.md](SPECIAL_CASES.md) |
| takes any file or folders, or makes something to pass on | [SPECIAL_CASES.md](SPECIAL_CASES.md), last two sections |
| runs a program, uses a library, or needs a helper for macOS 26 | [OPEN_SOURCE.md](OPEN_SOURCE.md) |

To find code without reading whole files: `scripts/outline.sh Core`, `scripts/outline.sh crop`, or `scripts/outline.sh <file>` for its functions.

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

## Done means

- [ ] Only files in `Converters/<Name>/` changed.
- [ ] Tests cover: a correct result (its contents, not just that it exists), damaged and empty files, a name that is taken, and originals unchanged (`ConverterTestCase` checks this one).
- [ ] Failures give a clear message, and tools have a timeout.
- [ ] It works offline; tools and libraries have their version, URL, checksum and licence recorded.
- [ ] `NOTES.md` lists known limits.
- [ ] `scripts/test.sh <Name>` passes, and `scripts/merge-converter.sh <Name>` went through.

## Files converter branches must not touch

`Package.swift`, `Core/`, `Support/`, `App/`, `TestKit/`, `Tools/`, `scripts/`, `templates/`, `docs/`, `README.md`, `.gitignore`, and other folders in `Converters/`.
