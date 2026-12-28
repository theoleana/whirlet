# File Converter

A small personal Mac menu bar app. Drag files in Finder, hold **Shift**, and drop them on the wheel.
The wheel shows only what works for the files you are dragging.

| You drag | You can make |
|---|---|
| Photos: JPG, PNG, HEIC, TIFF, WebP, GIF (first frame), BMP, AVIF | PDF |
| Documents: Word, PowerPoint, Excel, OpenDocument, RTF, TXT, Markdown, HTML, CSV | PDF |
| PDFs | Word, Markdown, plain text, JPG or PNG of each page; single pages, handouts with 2 or 4 pages per sheet; smaller PDF, searchable scan, password added or removed |
| Several photos and/or PDFs | One merged PDF, in name order |

Results are saved next to the originals, unless you pick a folder in Settings. Several output files go into a new folder. Originals are never changed and
nothing is ever overwritten: if `photo.pdf` exists, you get `photo 2.pdf`.

- **Open it:** it opens by itself when you log in. Otherwise double-click File Converter in the Applications folder of your home folder.
- **Undo:** the menu bar icon has Undo for the last drop. It moves what was made to the Trash, except files changed since. It is forgotten when the app quits.
- **Settings**, also in that menu: save everything in one folder, choose what the wheel shows, open at login or not.
- **Many choices:** the wheel shows groups first; point at one, still dragging, to open it.
- **Cancel a drag:** press Escape, or drop on the middle of the wheel.
- **Quit:** click its icon in the menu bar, then Quit File Converter.

Word, Excel, PowerPoint, OpenDocument and RTF files need LibreOffice in the Applications folder.

## For whoever works on the code

Start with [CLAUDE.md](CLAUDE.md). To add a converter, see [docs/ADDING_A_CONVERTER.md](docs/ADDING_A_CONVERTER.md).

- Needs Xcode; the Office tests need LibreOffice.
- `scripts/test.sh` runs all tests. `scripts/release.sh` builds the app from `main`, puts it in `~/Applications` and restarts it.
- To see the wheel without dragging: `SNAPSHOT_DIR=/some/folder scripts/test.sh`, then look for the pictures there.
- The app is signed ad hoc, so macOS may ask for folder access again after each rebuild.
