# PDFToSlides

A PowerPoint file with one slide for each page of a PDF.

- Each slide is a picture of its page (2880 pixels on the long side), so it looks exactly the same but its words can't be edited on the slide. They are in the speaker notes instead, unless the PDF is a scan.
- PNG for pages with text and drawings, JPEG for pages with photos, whichever suits the page.
- All slides get the shape of the first page, because PowerPoint allows only one. Other pages are put in the middle, as large as fits.
- Links, videos and animations aren't kept.
- `Presentation.swift` writes the format (ECMA-376) directly. `ZipFile.swift` is the one from PDFToDocument, which can't be imported from here.

Open source used (name, version, licence, source URL): none.
