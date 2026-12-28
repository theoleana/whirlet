# Open source used

File Converter's own code is under the [MIT licence](../LICENSE). It relies on the work below, which keeps its own licences.

## Included in this repository

| | Used for | Licence |
|---|---|---|
| [libmobi](https://github.com/bfabiszewski/libmobi) 0.12 | Kindle books | LGPL-3.0-or-later: [LGPL](../Converters/EbookToPDF/Vendor/LibMobi/COPYING.txt), [GPL](../Converters/EbookToPDF/Vendor/LibMobi/COPYING.GPL.txt) |
| miniz, inside libmobi | Kindle books | Public domain (Unlicense), at the end of `miniz.c` |
| [highlight.js](https://github.com/highlightjs/highlight.js) 11.13.0 | Colours in code | [BSD-3-Clause](../Converters/CodeToPDF/Vendor/WebLibraries/LICENCES.txt) |
| [KaTeX](https://github.com/KaTeX/KaTeX) 0.19.4 | Formulas in notebooks | [MIT](../Converters/CodeToPDF/Vendor/WebLibraries/LICENCES.txt) |
| [marked](https://github.com/markedjs/marked) 18.4.4 | Notes in notebooks | [MIT](../Converters/CodeToPDF/Vendor/WebLibraries/LICENCES.txt) |

libmobi was changed: its settings are in `config.h`, the parts for locked books are left out, and `mobi_unpack.*` was added.
You may replace it with your own version: change the files in `Converters/EbookToPDF/Vendor/LibMobi` and build again.

## Downloaded when you build

These are separate programs that the app starts. They aren't in this repository. The build script gets them from the addresses in
`Converters/*/Tools/*.tool`, checks them against a fixed checksum, and puts them inside the app you build.

| | Used for | Licence | Source code |
|---|---|---|---|
| [FFmpeg](https://ffmpeg.org) 9.1, built by [Martin Riedl](https://ffmpeg.martin-riedl.de), with x264, x265 and others | Video and sound | GPL-3.0-or-later | [FFmpeg](https://ffmpeg.org/download.html), [build script](https://git.martin-riedl.de/ffmpeg/build-script) |
| [7-Zip](https://www.7-zip.org) 26.06 | Zip and Unzip | [LGPL-2.1-or-later, parts BSD, and the unRAR restriction](https://www.7-zip.org/license.txt) | [7-Zip](https://github.com/ip7z/7zip) |
| [cwebp](https://developers.google.com/speed/webp) from libwebp 1.6.0 | WebP pictures | [BSD-3-Clause](https://chromium.googlesource.com/webm/libwebp/+/refs/heads/main/COPYING) | [libwebp](https://chromium.googlesource.com/webm/libwebp) |

7-Zip's RAR code may not be used to make a program that creates RAR files. This app only opens them.

## Used if you have them

LibreOffice (Office files) and TeX Live (LaTeX) are neither included nor downloaded.

## If you pass on a built app

Building the app for yourself asks nothing of you. A built app contains the programs above, so giving it to others means following
their licences too. In particular, include all the licence texts, and offer the exact source code of FFmpeg and the libraries built into it.
