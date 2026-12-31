# DarkPDF

- Light words on a dark grey page, for reading at night. Colours stay, only their brightness turns: dark blue becomes light blue.
- PDFKit writes the pages through a page class of ours, as in PDFStamp. The page is drawn as it was and covered with a few blend modes,
  so words can still be searched and copied (and are there only once), and links, notes and the table of contents stay.
- Blend modes alone would turn blue into yellow. A small picture of only the page's colours, drawn with the "color" blend mode, puts them right.
  Pages without colour don't get one. It costs about 15 KB a page.
- `PictureFinder` follows the drawing instructions to see where pictures are shown. Those with many different colours, and dark ones, are
  left out of the darkening. Charts, screenshots and logos on white are darkened, also when they are stored as pictures.
- Pages that are dark already stay the same. If all are, or all are photos, nothing is saved and the message says so.
- Form fields, typed notes, drawings and stamps keep a light background, because their dark ink isn't part of the page and couldn't be read.

Known limits: a scanned page is one picture, so photos on it are darkened too, and the message says that. See-through pictures and photos with
rounded corners keep a light edge. PDFKit writes fonts again, so files with hundreds of pages can grow a few times over.
Very old PDF readers that don't know blend modes would show the page wrongly.

In Settings: black, dark grey or grey pages.

Open source used (name, version, licence, source URL): none.
