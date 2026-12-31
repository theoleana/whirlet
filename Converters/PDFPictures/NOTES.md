# PDFPictures

- Takes out the pictures stored in a PDF at their own full size, in a folder ("page 03 picture 1"). A single one is saved beside the PDF.
- JPEGs come out byte for byte. Anything else becomes a PNG, with its see-through parts. JPEG 2000 and JPEGs in printing colours (CMYK) become normal JPEGs.
- The same picture is saved once, however many pages show it. Pictures under 16 pixels a side, or under 2,500 pixels in all, are left out.

Known limits: a picture that the PDF stores in strips comes out in strips. Crops, turns and labels that the PDF adds on top aren't applied.
Pictures in special inks (Separation, DeviceN, Lab) and tiny ones written into the page itself are skipped; the first are counted in the message.

In Settings: leave out pictures under 200 pixels on the shorter side.

Open source used (name, version, licence, source URL): none.
