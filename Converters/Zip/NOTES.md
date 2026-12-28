# Zip

Packs any files and folders into one ZIP file with 7-Zip. One item gives "name.zip", several give "Archive.zip".

- The password is optional. With one, contents are encrypted with AES-256. File and folder names stay visible, as in every ZIP file.
  It goes in through standard input, never as an argument. Only plain English letters, digits and signs are allowed, because ZIP programs disagree about others
  (7-Zip refuses them too). Afterwards the file is checked for the mark that says it is locked.
- If anything can't be read, no ZIP file is made, because one with files missing would look complete.
- `.DS_Store` and `__MACOSX` are left out. Links inside folders stay links, so apps survive.
- 7-Zip runs under `sandbox-exec` and can write only to the temporary folder.

Known limits: the `unzip` command of macOS, and older programs, can't open AES-256. `Unzip` in this app, 7-Zip and Keka can.
Finder's own colours, comments and custom icons are lost.

Open source used: 7-Zip 26.06 (`Tools/7zz.tool`, the same file as in `Unzip`), LGPL-2.1-or-later with BSD parts.
