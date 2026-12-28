# PDFStamp

- **Numbers**: the page number on every page, counting from 1. Bottom centre, or another edge of the page if that spot is taken on most pages. White on dark pages.
- **Watermark**: asks for the words and puts them across every page, large and see-through. They are drawn as shapes, so they don't turn up
  in searches or copied text.
- PDFKit writes the pages through a page class of ours (`StampedPage`), which draws on top. Text, links, notes and the table of contents stay.

Known limits: PDFKit writes fonts and pictures again, so the file size changes, sometimes to a few times the original.
A document that has page numbers already gets a second set.

Open source used (name, version, licence, source URL): none.
