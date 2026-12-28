# CompressPDF

- **Compress**: pictures become JPEGs of at most 150 dots per inch. Text, links and drawings stay as they are.
- **Size limit** (`SizeLimit.convert`, limit in bytes, 1 MB = 1,000,000): picks the best of eight picture qualities that fits. If none does,
  it says how small it can get and saves nothing. It never turns text into pictures.

Known limits: only pictures shrink, so a PDF that is mostly text or fonts hardly changes. At the lowest steps, scans get hard to read.

Open source used (name, version, licence, source URL): none.
