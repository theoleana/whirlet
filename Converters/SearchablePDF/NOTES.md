# SearchablePDF

Adds invisible, selectable text over scanned pages, read by macOS's own text recognition (Vision). Nothing leaves the Mac.

- Each word is stretched over its picture, so highlights land in the right place. The scan is carried over without re-compressing it.
- Pages with 100 or more real characters are left alone. On others, only words that aren't real text yet are added.
- Sideways and upside-down scans are tried the other ways round when little is found.
- Known limits: handwriting and poor scans give mistakes; text in several columns may be copied in a mixed order.
- The first use after installing or updating can take a minute, while macOS prepares its recognition models. `Support/TextReading`
  deals with that, for this converter, for photos and for the suggestions of Black out. In the app the reading happens in a second copy of
  Whirlet, which quits a few seconds afterwards, because macOS keeps the reader and the last words in memory for as long as a program runs.
- PDFKit's own `saveTextFromOCROption` was tried first: it returned at once and added no text.

Open source used (name, version, licence, source URL): none.
