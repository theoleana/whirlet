# CompressOffice

Makes Word (.docx) and PowerPoint (.pptx) files smaller by shrinking the pictures inside. Shares the "Compress" slice with PDFs, so its
`WheelOption` must stay identical to the one in `CompressPDF`.

- Pictures get at most 2000 pixels on the longest side and JPEG quality 0.75. A picture is only replaced if that saves at least 10%, and never if it is under 50 KB.
- Photos stored as PNG, TIFF or BMP become JPEGs, and the links to them are updated. See-through pictures and sharp diagrams stay PNG.
- Text, layout, animations, videos and sound are copied byte for byte (`Archive` keeps the packed bytes of everything it doesn't replace).
- Cropped pictures keep their hidden parts, only smaller.
- Refused: files with a password or a digital signature, and files over 4 GB.
- Not shrunk: GIF, SVG, EMF and WMF pictures, CMYK pictures, embedded videos. Old .doc and .ppt files aren't supported.

In Settings: pictures of at most 1200, 2000 or 3000 pixels.

Open source used (name, version, licence, source URL): none.
