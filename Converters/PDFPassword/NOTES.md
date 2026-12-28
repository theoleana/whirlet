# PDFPassword

One slice. An unlocked PDF gets a password ("name protected"); a locked one is saved without it ("name unlocked") after the
owner types the right password. It never guesses or bypasses one. The original is left as it is.

- The password is only held in memory. It is never logged, saved or passed to another program.
- macOS saves the PDF *unprotected*, reporting success, if the password has accents or emoji. Those, and more than 32 characters,
  are refused, and every result is reopened to prove that it is locked before it is saved.
- The protection is the 128-bit RC4 kind that PDFKit writes. It opens in every PDF reader and suits everyday sharing, but it is an
  older standard, so a long password matters. PDFKit offers nothing stronger that keeps links and the table of contents.
- PDFs that open freely but restrict changes are refused.
- Removing moves the pages to a new document. Links, notes and the table of contents are kept; digital signatures are not.

Open source used (name, version, licence, source URL): none.
