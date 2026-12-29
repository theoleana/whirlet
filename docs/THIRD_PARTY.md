# Open source used

Whirlet's own code is under the [MIT licence](../LICENSE). It relies on the work below, which keeps its own licences.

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
| [resvg](https://github.com/linebender/resvg) 0.51.0 | SVG drawings | [Apache-2.0 or MIT](https://github.com/linebender/resvg/blob/v0.51.0/LICENSE-MIT), [its libraries](../licences/resvg-rust-libraries.txt) | [resvg](https://github.com/linebender/resvg/tree/v0.51.0) |
| [Real-ESRGAN ncnn Vulkan](https://github.com/xinntao/Real-ESRGAN-ncnn-vulkan) 0.2.0, with ncnn, MoltenVK and others | Enlarging photos | [MIT, BSD-3-Clause and Apache-2.0](../licences/realesrgan-0.2.0.txt) | [Program](https://github.com/xinntao/Real-ESRGAN-ncnn-vulkan/tree/v0.2.0) |
| The model realesrgan-x4plus from [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN) 0.2.5.0 | Enlarging photos | [BSD-3-Clause](https://github.com/xinntao/Real-ESRGAN/blob/v0.2.5.0/LICENSE) | [Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN/tree/v0.2.5.0) |
| [Sparkle](https://sparkle-project.org) 2.11.1 | Updating the app | [MIT and others](../licences/sparkle-2.11.1.txt) | [Sparkle](https://github.com/sparkle-project/Sparkle/tree/2.11.1) |

7-Zip's RAR code may not be used to make a program that creates RAR files. This app only opens them.

## Downloaded by the app, if you agree

These aren't in the app or in this repository. The app uses your own copy if you have one. If not, it asks the first time you choose something that needs
one, and gets it straight from its maker, unchanged. It checks the size, checksum, signature and Apple's notarization before using it.

| | Used for | Licence | From | Source code |
|---|---|---|---|---|
| [pandoc](https://pandoc.org) 3.15 | Markdown to and from Word and PowerPoint | [GPL-2.0-or-later](https://github.com/jgm/pandoc/blob/3.15/COPYRIGHT) | github.com/jgm/pandoc | [pandoc](https://github.com/jgm/pandoc/tree/3.15) |
| [TinyTeX](https://yihui.org/tinytex/) 2026.12.04, a small TeX Live | LaTeX | [Many free licences](https://tug.org/texlive/copying.html), listed inside | github.com/rstudio/tinytex-releases | [TeX Live](https://tug.org/texlive/) |
| [LibreOffice](https://www.libreoffice.org) 26.8.4 | Office files | [MPL-2.0 and others](https://www.libreoffice.org/about-us/licenses/) | downloadarchive.documentfoundation.org | [LibreOffice](https://www.libreoffice.org/download/download-libreoffice/?type=src) |

## If you pass on a built app

The licences of these programs apply to anyone who gives a built app to others. `scripts/make-dmg.sh` takes care of it: every licence text
([licences](../licences)) is inside the app, and `Whirlet-<version>-sources.tar`, with the exact source code of FFmpeg, its libraries and 7-Zip, goes
next to the DMG on the [Releases page](https://github.com/theoleana/whirlet/releases). Always publish the two together.

When FFmpeg or 7-Zip gets a new version, update `scripts/ffmpeg-sources.tsv` and `licences` with it.
