# OfficeAndMarkdown

Markdown to Word and PowerPoint, and `.docx` and `.pptx` to Markdown, with pandoc.
The Word and Markdown options are the same as in `PDFToDocument`; keep them identical.

- Markdown is read as GitHub writes it, with tables, task lists, footnotes and `$formulas$`. Formulas become real ones in Word and PowerPoint.
- Slides (`Filters.slides`): a first `#` title becomes the title slide, and each heading down to `###` or `---` starts a new one. A heading that
  only holds smaller headings introduces a part. What doesn't fit continues on another slide with the same title. Pictures, tables and
  formulas get their own slide.
- To Markdown: a single `.md`, or a folder with the pictures if there are any, as `PDFToDocument` does.
- pandoc runs under `sandbox-exec`: it writes only to the temporary folder and has no network. Online or missing pictures are replaced with their
  description, and the note says how many.

Known limits:
- The look is pandoc's plain one. Colours, fonts and layout of Office files are not kept in Markdown, and comments are left out.
- Word files from apps without real heading or list styles, such as TextEdit, come out as plain bold text and quotes.
- LibreOffice and some other apps don't show formulas in slides; PowerPoint does.
- Tables that Markdown can't express, such as with merged cells, come out as HTML.
- `.doc` and `.ppt` aren't read. Pictures keep their type, so WebP may not show in older versions of Office.

Uses pandoc (https://pandoc.org) if the owner has it, from Homebrew or its own installer, as LibreOffice is for Office files. It isn't in the app: it is 195 MB.
Reading slides needs version 3.8.3 or later. Tested with 3.15. Without pandoc most tests are skipped; to run them with a copy that isn't
installed: `FC_PANDOC=/path/to/pandoc scripts/test.sh OfficeAndMarkdown`.
