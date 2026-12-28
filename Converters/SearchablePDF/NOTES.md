# SearchablePDF

Adds invisible, selectable text over scanned pages, read by macOS's own text recognition (Vision). Nothing leaves the Mac.

- Each word is stretched over its picture, so highlights land in the right place. The scan is carried over without re-compressing it.
- Pages with 100 or more real characters are left alone. On others, only words that aren't real text yet are added.
- Sideways and upside-down scans are tried the other ways round when little is found.
- Known limits: handwriting and poor scans give mistakes; text in several columns may be copied in a mixed order.
- The first use after installing or updating takes up to half a minute, while macOS prepares its recognition model. Two programs
  asking at that moment make each other fail, so `PageReader` goes one at a time until something was read.
- PDFKit's own `saveTextFromOCROption` was tried first: it returned at once and added no text.

Open source used (name, version, licence, source URL): none.
