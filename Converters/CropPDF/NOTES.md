# CropPDF

- Draws every page small, finds where it isn't plain paper, and sets the page's crop box. Nothing is redrawn or removed: text, links and
  quality stay the same, and programs that can show the full page still can.
- Pages of the same size share one crop that fits them all, plus 9 points, so the text doesn't jump between pages.
- Pages filled to the edges, such as covers, stay whole and don't count.

Known limits: running titles and page numbers count as contents. Dark scanner edges look like contents too, so such scans hardly change.
The rare reader that ignores crop boxes still shows the margins.

In Settings: the space left around the contents: 9, 17 or 28 points.

Open source used (name, version, licence, source URL): none.
