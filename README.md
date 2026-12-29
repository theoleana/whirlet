<p align="center">
  <img src="docs/images/banner.png" alt="Whirlet: convert files by dropping them on a wheel. Free and private, for the Mac.">
</p>

<p align="center">
  <a href="https://github.com/theoleana/whirlet/releases/latest"><img src="https://img.shields.io/badge/Download_for_Mac-3D5BFF?style=for-the-badge" alt="Download for Mac"></a>
</p>

<p align="center">
  <a href="https://github.com/theoleana/whirlet/releases/latest"><img src="https://img.shields.io/github/v/release/theoleana/whirlet?label=version&color=3D5BFF" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-14_or_later-1B1F4B" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple_silicon-M1_or_later-1B1F4B" alt="Apple silicon, M1 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-19C2B0" alt="MIT licence"></a>
</p>

**Whirlet is a free, open source file converter for the Mac.** Drag files in Finder, hold **Shift**, and drop them on what you want: HEIC to JPG,
PDF to Word, video to MP3 and much more. The converted copy appears next to the original.

<p align="center">
  <img src="docs/images/demo.gif" width="760" alt="Three HEIC photos are dragged onto the wheel and dropped on JPG. Three JPG copies appear next to them.">
</p>

- **Private.** Files are converted on your Mac and never uploaded. There is no account. Whirlet uses the internet only to look for and download
  new versions, and to download a free extra program if you agree. It asks first.
- **Safe for originals.** They are never changed, and nothing is overwritten: if `photo.pdf` exists, you get `photo 2.pdf`.
- **Only what fits.** The wheel shows what works for the files you are dragging.
- **Many files at once.** Drop a whole selection, and undo the last drop from the menu bar.
- **By itself, if you like.** Choose a folder to watch, and new files in it are converted as they arrive.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/wheels-dark.png">
  <img src="docs/images/wheels-light.png" alt="Three wheels: converting a PDF, tools for a PDF, and converting a video">
</picture>

The wheel is clear glass on macOS 26 and later, and frosted on older versions.

## A closer look

| | |
|---|---|
| <img src="docs/images/window-pages.jpg" alt="The Edit pages window with the pages of a PDF, two of them selected"><br>**Edit pages:** drag to reorder, turn or delete. | <img src="docs/images/window-sign.jpg" alt="The Sign window with a signature placed above a line in a PDF"><br>**Sign:** draw your signature and put it where it goes. |
| <img src="docs/images/window-blackout.jpg" alt="The Black out window with every match of a word covered in black"><br>**Black out:** cover private text, or search for a word and cover every match. | <img src="docs/images/window-settings.jpg" alt="The Wheel tab in Settings, with a star on some choices"><br>**Settings:** choose what the wheel shows, and star what comes first. |

## What it can do

| You drag | You can make | Tools |
|---|---|---|
| **PDFs** | Word, Markdown, Excel (tables), text, JPG, PNG, the pictures inside, sound (read aloud) | Delete, turn and reorder pages, compress, fit a size limit, crop margins, make scans searchable, watermark, sign, black out private text, add or remove a password, page numbers, split, compare two versions, 2 or 4 pages per sheet |
| **Photos**: JPG, PNG, HEIC, TIFF, WebP, AVIF, BMP, GIF | PDF, JPG, PNG, text in the picture, smaller JPG, HEIC or WebP, app icon | Resize to any size or for social media, enlarge 2x or 4x with added detail, join into a long picture or a grid, fit a size limit, cut out the subject, remove the location |
| **SVG drawings** | PNG, app icon | |
| **Videos**: MP4, MOV, MKV, WebM, AVI and more | MP4, GIF, MP3, M4A, WAV, transcript\*, subtitles\* | Compress, fit a size limit, trim, mute, 1.5x and 2x speed |
| **Sound**: MP3, M4A, WAV, FLAC, OGG and more | MP3, M4A, WAV, transcript\* | Join |
| **Word, PowerPoint, Excel, OpenDocument, RTF** | PDF†, Markdown from `.docx` and `.pptx`§, CSV from spreadsheets († only for `.xls`, `.xlsb` and `.ods`) | Compress `.docx` and `.pptx` |
| **CSV** | Excel, PDF | |
| **Text, Markdown, HTML, code, Jupyter notebooks, LaTeX‡** | PDF, Word and PowerPoint from Markdown§ | |
| **Ebooks** (EPUB, unlocked Kindle) and **saved emails** | PDF | |
| **Archives**: ZIP, 7Z, RAR, TAR and more | A folder | |
| **Any files and folders** | ZIP, with a password if you like | |

Several photos and PDFs can also be merged into one PDF.

\* Needs macOS 26 or later. † Uses [LibreOffice](https://www.libreoffice.org) (302 MB). ‡ Uses LaTeX ([TinyTeX](https://yihui.org/tinytex/),
210 MB). § Uses [pandoc](https://pandoc.org) (47 MB). If you don't have it, Whirlet offers to download it the first time.

The downloads come from [pandoc](https://github.com/jgm/pandoc) and [TinyTeX](https://github.com/rstudio/tinytex-releases) on GitHub, and from
[LibreOffice's own archive](https://downloadarchive.documentfoundation.org).

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14 or later.

1. Download **Whirlet.dmg** from the [latest release](https://github.com/theoleana/whirlet/releases/latest), open it, and drag Whirlet onto the
   Applications folder.
2. Open Whirlet from Applications. macOS says it can't check the app, because Whirlet isn't registered with Apple. Click **Done**.
3. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** beside the message about Whirlet. You need this
   only for versions you download by hand, not for updates that Whirlet installs.

Whirlet has no window: look for its icon in the menu bar. It opens when you log in, which you can switch off in its Settings.

**Updates:** Whirlet can look for a new version once a day, and asks before it installs one. You can also choose **Check for Updates…** in its
menu. Versions 1.0 and 1.1 can't do this, so download the latest version by hand once.

### Or use Homebrew

If you have [Homebrew](https://brew.sh), paste this into Terminal instead of step 1:

```bash
brew install --cask theoleana/tap/whirlet
```

This adds [Whirlet's own list](https://github.com/theoleana/homebrew-tap) to Homebrew and trusts only Whirlet from it. Then open Whirlet from
Applications. macOS may still block it the first time, so you may need **Open Anyway** as in step 3. After that, Whirlet updates itself.

### Or build it yourself

You need Xcode, opened once so it can finish setting up, and the macOS 26 SDK or later, which current versions of Xcode and its Command Line
Tools include. Then paste this into Terminal:

```bash
git clone https://github.com/theoleana/whirlet.git
cd whirlet
scripts/release.sh
```

This downloads the [open source programs](docs/THIRD_PARTY.md) the app uses, builds it, puts it in the Applications folder of your home folder
and opens it. A copy you build yourself doesn't look for updates. To update it, run `git pull` and `scripts/release.sh` again. macOS may then ask again for access to your folders.

## Use

1. Start dragging one or more files in Finder.
2. Hold **Shift**. The wheel opens.
3. Drop the files on a slice. With many choices, point at a group first and its choices open around it.

You can also right-click files in Finder and choose **Convert with Whirlet…**. In Settings, star the options you use most to see them first.

To convert files without dragging them, choose a **watched folder** in Settings and what each kind of file should become. Files you add from then
on are converted by themselves, and the originals stay as they are. Files that need an answer from you, such as a password, are left for the wheel.

To cancel, press Escape or drop on the middle. The menu bar icon has **Undo** for the last drop, and **Settings** for where results go, what
the wheel shows and whether the app opens when you log in.

Conversions have limits. A PDF turned into Word, for example, keeps the text, headings and tables but not the exact layout. Each converter's
`NOTES.md` in [Converters](Converters) lists what it can't do.

## Help and ideas

Something doesn't work, or a conversion is missing? [Open an issue](https://github.com/theoleana/whirlet/issues/new/choose). If Whirlet is useful
to you, a star helps other people find it.

## Contributing

[docs/ADDING_A_CONVERTER.md](docs/ADDING_A_CONVERTER.md) explains how to add a converter: each one is a folder of its own, and the build finds
it. `scripts/test.sh` runs all tests.

## Licence

[MIT](LICENSE): use, change and share it freely, without warranty. The open source it builds on has
[its own licences](docs/THIRD_PARTY.md).

---

<sub>AI was used to help write the code for Whirlet.</sub>
