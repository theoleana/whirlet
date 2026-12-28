# ComparePDF

- Two PDFs in, one PDF out with only the pages that changed: the older on the left with removed words in red, the newer on the right with added words in green.
- Which is older: the dates inside the PDFs, then the dates of the files, then the names. The result says which is which.
- Words are compared over the whole document, so text that only moves to another page isn't a change. Page numbers and repeating headers and footers are ignored.
- Pages with the same words are also compared by how they look; what differs gets an orange frame. This is how scans and drawings are compared.

Known limits: changes to fonts or spacing alone aren't marked. Two separate scans of the same paper differ nearly everywhere.

Open source used (name, version, licence, source URL): none.
