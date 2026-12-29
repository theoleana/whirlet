# CleanForSharing

"Clean copy" makes a copy without the details a file carries along unseen: JPG, HEIC, PNG, TIFF, WebP, GIF, PDF, Word, Excel and PowerPoint.

- **Nothing people can see is changed silently.** Comments, tracked changes, hidden sheets, speaker notes, attachments and so on stay, and the
  message names them under "Still inside". Only the names and dates on comments and changes go: people become "Author 1", "Author 2".
- The result is cleaned once more before saving. If that still finds something, nothing is saved. A file without hidden details gives no copy.
- If a removed name is still in the text or in the file's name, the message says so, without repeating the name.
- "No location" in Photos stays beside it, for people who want to keep the date and camera.

How it works:

- **Pictures**: the stored picture is copied byte for byte, only the way up is kept (`PictureCleaner`). In HEIC the details are overwritten in place (`HEIF`),
  because macOS leaves names and places in when asked to remove them. TIFFs are written again without loss.
- **Office**: `Markup` edits XML in place, so everything else keeps its exact bytes. Properties, custom company data, printer names, edit histories
  and links to templates go. Pictures and workbooks inside are cleaned too. Fields that show the author or title are locked, and boxes tied to the
  removed data are untied, or Word would empty them on the page.
- **PDF**: macOS writes the file once, which drops older versions and gives plain objects. `PDFFile` edits those and writes only what is still in use.
  Pages, fonts, links, bookmarks and form fields stay as they are.

Known limits:

- Refused: signed files, files with a password, PDFs that restrict changes, old .doc, .xls and .ppt files, and Office files with macros.
- JPGs with extra HDR brightness lose it, and the message says so. Depth information in iPhone portraits (HEIC) stays.
- Not looked into, only mentioned: attachments, embedded sound and video. Not mentioned: words under a black box in a PDF (that is what Black out is
  for), text of the same colour as the page, details inside JPEG 2000 pictures and fonts in PDFs, and data that add-ins keep in PowerPoint files.
- Mail merge documents lose the link to their list of recipients, and bibliographies their sources. The text on the page stays.

Open source used (name, version, licence, source URL): none.
