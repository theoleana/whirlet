# Whirlet

**A free file converter for the Mac: convert files by dropping them on a wheel.** Drag files in Finder, hold **Shift**, and drop them on what you want.
The converted copy appears next to the original.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/wheels-dark.png">
  <img src="docs/images/wheels-light.png" alt="Three wheels: converting a PDF, tools for a PDF, and converting a video">
</picture>

- **Private.** Files are converted on your Mac and never uploaded.
- **Safe for originals.** They are never changed, and nothing is overwritten: if `photo.pdf` exists, you get `photo 2.pdf`.
- **Only what fits.** The wheel shows what works for the files you are dragging.
- **Free and open source.**

## What it can do

| You drag | You can make | Tools |
|---|---|---|
| **PDFs** | Word, Markdown, Excel (tables), text, JPG, PNG, the pictures inside | Compress, fit a size limit, crop margins, make scans searchable, watermark, add or remove a password, page numbers, split, 2 or 4 pages per sheet |
| **Photos**: JPG, PNG, HEIC, TIFF, WebP, AVIF, BMP, GIF | PDF, JPG, PNG, text in the picture | Smaller JPG, HEIC or WebP, fit a size limit, cut out the subject, remove the location |
| **Videos**: MP4, MOV, MKV, WebM, AVI and more | MP4, GIF, MP3, M4A, WAV, transcript\*, subtitles\* | Compress, fit a size limit, trim, mute, 1.5x and 2x speed |
| **Sound**: MP3, M4A, WAV, FLAC, OGG and more | MP3, M4A, WAV, transcript\* | Join |
| **Word, PowerPoint, Excel, OpenDocument, RTF** | PDF†, CSV from spreadsheets† | Compress `.docx` and `.pptx` |
| **CSV** | Excel, PDF | |
| **Text, Markdown, HTML, code, Jupyter notebooks, LaTeX‡** | PDF | |
| **Ebooks** (EPUB, unlocked Kindle) and **saved emails** | PDF | |
| **Archives**: ZIP, 7Z, RAR, TAR and more | A folder | |
| **Any files and folders** | ZIP, with a password if you like | |

Several photos and PDFs can also be merged into one PDF.

\* Needs macOS 26 or later. † Needs [LibreOffice](https://www.libreoffice.org) in the Applications folder. ‡ Needs TeX Live from Homebrew.

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14 or later.

1. Download **Whirlet.dmg** from the [latest release](https://github.com/theoleana/whirlet/releases/latest), open it, and drag Whirlet onto the
   Applications folder.
2. Open Whirlet from Applications. macOS says it can't check the app, because Whirlet isn't registered with Apple. Click **Done**.
3. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** beside the message about Whirlet. You need this once
   for each version.

Whirlet has no window: look for its icon in the menu bar. It opens when you log in, which you can switch off in its Settings.

### Or build it yourself

You need Xcode, opened once so it can finish setting up, and the macOS 26 SDK or later, which current versions of Xcode and its Command Line
Tools include. Then paste this into Terminal:

```bash
git clone https://github.com/theoleana/whirlet.git
cd whirlet
scripts/release.sh
```

This downloads the [open source programs](docs/THIRD_PARTY.md) the app uses, builds it, puts it in the Applications folder of your home folder
and opens it. To update, run `git pull` and `scripts/release.sh` again. macOS may then ask again for access to your folders.

## Use

1. Start dragging one or more files in Finder.
2. Hold **Shift**. The wheel opens.
3. Drop the files on a slice. With many choices, point at a group first and its choices open around it.

To cancel, press Escape or drop on the middle. The menu bar icon has **Undo** for the last drop, and **Settings** for where results go, what
the wheel shows and whether the app opens when you log in.

Conversions have limits. A PDF turned into Word, for example, keeps the text, headings and tables but not the exact layout. Each converter's
`NOTES.md` in [Converters](Converters) lists what it can't do.

## Contributing

[docs/ADDING_A_CONVERTER.md](docs/ADDING_A_CONVERTER.md) explains how to add a converter: each one is a folder of its own, and the build finds
it. `scripts/test.sh` runs all tests. Most of the code was written with Claude, and [CLAUDE.md](CLAUDE.md) holds the rules it works by.

## Licence

[MIT](LICENSE): use, change and share it freely, without warranty. The open source it builds on has
[its own licences](docs/THIRD_PARTY.md).
