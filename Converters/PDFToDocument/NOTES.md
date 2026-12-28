# PDFToDocument

Three converters that share one page reader: PDF to Word (.docx), to Markdown (.md), and its tables to Excel (.xlsx).

A PDF only says where each letter goes, so `DocumentReader` and `Builder` work out headings, paragraphs, lists, tables, code and
pictures from positions, sizes and fonts. The result flows like a normal document; it doesn't copy the page layout.

- Text and reading order come from PDFKit. Lines, pictures and real font names come from `PageDrawing`, because PDFKit replaces fonts
  that aren't on this Mac and forgets which were bold, italic or code.
- Bullets may be letters or, in PDFs saved from web pages, small drawn shapes just left of a line. Both become list items.
- Running titles, page numbers and logos that repeat are left out. Slides stay separate.
- Markdown with pictures is saved as a folder with the .md file and the pictures; without any, as a single .md file.
- Scans have no text: the message sends the owner to Searchable first. Its result works here.
- Excel gets one sheet for each table. A table that runs on over the next page comes back in one piece, without the repeated headings.
  Only what is surely a number becomes one: "007", dates and phone numbers stay text. Tables with decimal commas are recognised as such.

Known limits:
- Formulas come out as loose symbols. Charts and drawings made of lines are left out (photos and other pictures are kept).
- Tables need drawn lines, or at least three neat rows. Merged cells land in one of their cells.
- Footnotes appear where the page ended. Colours, text boxes and exact spacing are not kept.
- Fonts without a name in the PDF (old LaTeX "Type 3") can't be recognised as bold or italic.
- A word takes the style of its first letter. Superscripts become ordinary letters.

Open source used (name, version, licence, source URL): none. pdf2docx was considered; it needs Python and several libraries.
