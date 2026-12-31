# EbookToPDF

EPUB books, and Kindle books (`.mobi`, `.azw`, `.azw3`, `.prc`) that aren't locked. Kindle books are first unpacked to the parts of an EPUB by libmobi.

- Every chapter is printed on its own with the shared web engine and starts on a new page. The table of contents becomes the PDF's sidebar, and links between chapters work.
- **Locked books are refused**, with a message. The part of libmobi that deals with locks is left out on purpose.
- **Safe:** no scripts, nothing from the internet, no files from outside the book, and no more than 2 GB unpacked. `testStaysInsideAndOffline` checks this.
- Tried by hand on the sample books that come with libmobi, which aren't in the repository.

Known limits: Kindle's newest format (`.kfx`) and picture-only "print replica" books don't work. Books with scrambled fonts use Georgia. Sound and video are left out.
Links into the middle of a chapter go to its start.

In Settings: the text size.

Open source used: libmobi 0.12, LGPL-3.0-or-later (`Vendor/LibMobi/COPYING.txt`), with miniz inside it (MIT).
Source: https://github.com/bfabiszewski/libmobi/releases/download/v0.12/libmobi-0.12.tar.gz,
sha256 `9a6fb2c56b916f8fa8b15e0c71008d908109508c944ea1d297881d4e277bf7e7`.
Changed: `config.h` has the settings; `encryption.c`, `sha1.*` and `randombytes.*` are left out; `mobi_unpack.*` is ours.
