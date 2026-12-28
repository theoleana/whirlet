# File Converter

A small personal Mac menu bar app. Drag a photo in Finder, hold **Shift**, and drop it on the wheel.

**Step 1 (now):** JPG, PNG and HEIC to PDF. Each PDF is saved next to the original. Originals are never changed and
nothing is ever overwritten: if `photo.pdf` exists, you get `photo 2.pdf`.

- **Open it:** double-click `build/File Converter.app`.
- **Cancel a drag:** press Escape, or drop on the middle of the wheel.
- **Quit:** click its icon in the menu bar, then Quit File Converter.

## For whoever works on the code

- `scripts/build.sh` builds the app; `scripts/build.sh --test` runs the tests first. Needs Xcode, nothing else.
- `Sources/ConverterCore`: conversion and decisions, no UI. `Sources/FileConverter`: menu bar, wheel, messages.
- To add a format, add a `Segment` in `Sources/FileConverter/Segment.swift`.
- The app is signed ad hoc, so macOS may ask for folder access again after each rebuild.
