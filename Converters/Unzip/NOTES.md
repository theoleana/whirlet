# Unzip

Unpacks `.zip`, `.7z`, `.rar`, `.tar`, `.gz`, `.bz2` and `.xz` (and `.tar.gz`, `.tgz` and so on) with 7-Zip into a new folder beside the archive.
If everything inside is in one folder already, that folder is the result. The Mac's own `__MACOSX` and `.DS_Store` are left out.
Asks for a password only if something is locked, and tries it on the smallest locked file before any work.
The name of that file goes to 7-Zip in a list file: as an argument, macOS would rewrite its accents and it would match nothing.

**Safety**, each with a test:
- An archive with a path that leads outside its folder is refused as a whole.
- 7-Zip runs under macOS's `sandbox-exec`, so it can only write to the temporary folder and has no network. Links inside an archive are left out (`-snl-`).
- More than 1000 times its packed size (and over 1 GB), over 500,000 items, or more than the disk has room for: refused.
  Archives can lie about sizes, so the system also stops any file that grows past the limit (`ulimit`).
- The password goes in through standard input. Without `-p`, 7-Zip asks for it there; `-p` alone would mean an empty password.

Known limits: archives in several parts don't work. A new file type on the wheel needs an ending in `accepts`.

Open source used: 7-Zip 26.06 (`Tools/7zz.tool`), LGPL-2.1-or-later with BSD parts. Its RAR code may not be used to make a RAR packer.
