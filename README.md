# File Converter

A small personal Mac menu bar app. Drag files in Finder, hold **Shift**, and drop them on the wheel.
The wheel shows only what works for the files you are dragging.

| You drag | You can make |
|---|---|
| Photos: JPG, PNG, HEIC, TIFF, WebP, GIF (first frame), BMP, AVIF | PDF |
| Documents: Word, PowerPoint, Excel, OpenDocument, RTF, TXT, Markdown, HTML, CSV | PDF |
| PDFs | Smaller PDF, single pages, JPG or PNG of each page, plain text |
| Several photos and/or PDFs | One merged PDF, in name order |

Results are saved next to the originals. Several output files go into a new folder. Originals are never changed and
nothing is ever overwritten: if `photo.pdf` exists, you get `photo 2.pdf`.

- **Open it:** double-click `build/File Converter.app`.
- **Cancel a drag:** press Escape, or drop on the middle of the wheel.
- **Quit:** click its icon in the menu bar, then Quit File Converter.

Word, Excel, PowerPoint, OpenDocument and RTF files need LibreOffice in the Applications folder.

## For whoever works on the code

- `scripts/build.sh` builds the app; `scripts/build.sh --test` runs the tests first. Needs Xcode; the Office tests
  need LibreOffice.
- `Sources/ConverterCore`: conversion and decisions, no visible UI. `Sources/FileConverter`: menu bar, wheel, messages.
- To add an option, add a case to `Operation` (`FileKind.swift`), handle it in `Converter`, and name it in `Segment.swift`.
- To see the wheel without dragging: `SNAPSHOT_DIR=/some/folder swift test --filter WheelSnapshots`.
- The app is signed ad hoc, so macOS may ask for folder access again after each rebuild.
