# PDFStamp

- **Numbers**: the page number on every page, counting from 1. Bottom centre, or another edge of the page if that spot is taken on most pages. White on dark pages.
- **Watermark**: asks for the words and puts them across every page, large and see-through. They are drawn as shapes, so they don't turn up
  in searches or copied text.
- **Sign**: puts the owner's signature where they placed it in the app's window. It becomes part of the page. The app keeps the signature, not this converter.
  It is a picture, not a digital certificate, and a PDF that was signed with a certificate before no longer counts as signed.
- **Fill in**: what the owner typed in the app's window. The PDF's own form fields get their values and stay fields. Words typed anywhere else become
  part of the page, as real text. `TypedText` in Core draws them, in the window and here, so both look the same. Forms made for Adobe Reader (XFA)
  hold a second copy that only Adobe's programs read, and the message says so.
- PDFKit writes the pages through a page class of ours (`StampedPage`), which draws on top. Text, links, notes and the table of contents stay.

Known limits: PDFKit writes fonts and pictures again, so the file size changes, sometimes to a few times the original.
A document that has page numbers already gets a second set.

In Settings: where numbers go, "3" or "3 of 12", and whether the first page gets one (the second is 2 either way). How strong a watermark is, and its colour.

Open source used (name, version, licence, source URL): none.
