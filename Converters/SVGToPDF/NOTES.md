# SVGToPDF

An SVG drawing on a PDF page of its own shape. Drawn by macOS's web engine, so shapes and letters stay sharp at any size.

- The web engine only prints on A4 (`WebPDF`), so the drawing is printed there as large as fits, cut out and scaled to its page.
- Sizes in mm, cm, in or pt are kept. Pixels aren't a paper size, so such a page is at least 842 points long, like A4.
- The drawing is shown as a picture: scripts don't run and nothing is loaded. Linked pictures from the drawing's own folder are put inside first; others are left out, and the note says so.
- `Drawing.swift` does the same clean-up as `SVG.swift` in Photos, which can't be imported from here.
- Effects such as blur may become pictures inside the PDF. A font that isn't on this Mac is replaced.

Open source used (name, version, licence, source URL): none.
