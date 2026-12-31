<p align="center">
  <img src="docs/images/banner.png" alt="Whirlet: folders and file tools, right at your cursor. Free and private, for the Mac.">
</p>

<p align="center">
  <b>A wheel that opens at your cursor, for your folders and your files.</b><br>
  Hold a shortcut, point at a folder or one of its newest files, and let go. It opens.<br>
  Drop a file on the wheel to move it, throw it away, or convert, sign or black it out.<br>
  Free, and your files are never uploaded.
</p>

<p align="center">
  <a href="https://github.com/theoleana/whirlet/releases/latest"><img src="https://img.shields.io/badge/Download_for_Mac-3D5BFF?style=for-the-badge" alt="Download for Mac"></a>
  <a href="https://theoleana.github.io/whirlet/"><img src="https://img.shields.io/badge/Try_the_wheel_in_your_browser-1B1F4B?style=for-the-badge" alt="Try the wheel in your browser"></a>
</p>

<p align="center">
  <a href="https://github.com/theoleana/whirlet/releases/latest"><img src="https://img.shields.io/github/v/release/theoleana/whirlet?label=version&color=3D5BFF" alt="Latest version"></a>
  <img src="https://img.shields.io/badge/macOS-14_or_later-1B1F4B" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple_silicon-M1_or_later-1B1F4B" alt="Apple silicon, M1 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-19C2B0" alt="MIT licence"></a>
</p>

<p align="center">
  <img src="docs/images/demo.gif" width="800" alt="The wheel opens at the pointer. Resting on the Invoices folder shows its newest files around the wheel, and letting go on one opens it. Letting go on Downloads opens that folder. A PDF is dropped on the Taxes folder and moves there, another goes into the Bin below the wheel, and a photo is dropped on JPG, which saves a copy.">
</p>

Or install it with one line in Terminal ([what it does](#install)):

```bash
curl -fsSL https://raw.githubusercontent.com/theoleana/whirlet/main/install.sh | bash
```

## How it works

| | |
|---|---|
| **Open a folder** | Hold **Control + Option + W** in any app, point at one of your folders, and let go. |
| **Open a recent file** | Rest on a folder for a moment. Its five newest files appear: let go on one to open it. |
| **Go to an open app** | Point at it in the row below the wheel, and let go. |
| **Use what you copied** | Choose **Copied** on the wheel, then what it should become. |
| **Move a file** | Drag it, hold **Shift**, and drop it on a folder, or on the Bin below the wheel. |
| **Convert or edit a file** | Drag it, hold **Shift**, and drop it on what you want. You get a new copy, and the original stays as it was. |

Add your folders first, in Settings under **Folders**, or turn on **Open apps** there. You can change the shortcut there too. If you'd rather click, tap the shortcut instead of holding it, and the wheel stays open.

## Your folders, at your cursor

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/recent-dark.png">
  <img src="docs/images/recent-light.png" width="860" alt="The folder wheel with the five newest files of Invoices around it. One of them, Invoice 1042, is being dragged into an email. The Bin is below the wheel.">
</picture>

Pick up to eight favourite folders in Settings. The wheel opens where your pointer is, over whatever you're doing, so you don't have to look for a Finder
window first.

### The file you just saved

Rest on a folder, and its five newest files appear around the wheel with small previews. Open one, or drag it straight into an email, a chat or
another folder. If you'd rather read full names and dates, choose a list beside the wheel in Settings.

A file you drag to another folder is moved, as in Finder, and apps such as Mail get a copy. If the original should always stay, choose **Copy** for
**Drag a recent file out** in Settings.

### Your open apps

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/around-dark.webp">
  <img src="docs/images/around-light.webp" width="860" alt="The folder wheel with five folders and Copied. Below it is a row with six open apps, where the pointer is on Notes, and Screenshot at the end.">
</picture>

The apps you have open appear below the wheel. Click one to go to it, or hold the shortcut, point at it and let go, just as with a folder. In Settings
you can put them beside the wheel instead, or turn them off.

### Screenshot

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/screenshot-dark.webp">
  <img src="docs/images/screenshot-light.webp" width="560" alt="Part of a notice about boat hire is selected on the screen. A small window shows that part, with the buttons Copy Text and Save.">
</picture>

Choose **Screenshot** after your open apps, or in Whirlet's menu, and select part of the screen. Then copy its text, save it or drag it out. The first
time, macOS asks whether Whirlet may record the screen. Whirlet only takes the part you select. If you say no, everything else still works.

### Use what you copied

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/copied-dark.webp">
  <img src="docs/images/copied-light.webp" width="560" alt="A label says Copied picture. The wheel below it shows what the picture can become, with PDF chosen.">
</picture>

Copy a picture or some text in any app, open the folder wheel and choose **Copied**. The usual wheel opens for it, so you can turn a copied picture into
a PDF or read its text without saving it first. The result is saved in Downloads, or in the folder you chose for results, and **Copy It** makes it ready to
paste. If you'd rather have it ready to paste straight away, with no file saved, choose that in Settings.

Files that you copied in Finder work too, like files that you drop: the results are saved as usual. A favourite folder gets a copy, so the originals stay.

Whirlet reads what you copied only when you choose **Copied**, and macOS may ask you first. Until then it only checks whether there is a picture, text or files.
Passwords copied from apps that mark them as private are left out.

### Drop a file on a folder, or in the Bin

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/drop-dark.png">
  <img src="docs/images/drop-light.png" width="860" alt="Left: a PDF is dropped on the Taxes folder, in the Folders group of the wheel. Right: the PDF is dragged off the wheel and dropped on the Bin below it.">
</picture>

A drop on a folder moves the file there. Whirlet tells you so the first time. For folders where the original should stay where it was, choose **Copy**
in Settings.

Drag a file off the wheel, and a Bin appears below it. It's the Mac's own Bin, so nothing is deleted until you empty it.

Changed your mind? **Undo** in Whirlet's menu takes back the last drop. Nothing is overwritten either: if the folder already has a file with that name,
both are kept. If the folder is on another disk, Whirlet copies the file, checks the copy, and puts the original in the Bin.

### Set it up your way

<img src="docs/images/window-folders.jpg" width="600" alt="Whirlet's Settings with four favourite folders, each with Move or Copy, and choices for open apps, the shortcut, letting go, what you copied and Screenshot">

The first time you open a folder from the wheel, macOS asks if Whirlet may control Finder. That lets the window open where your pointer is, or move
there if it's already open. If you say no, the folder still opens, in its usual place. macOS may also ask for access
to Desktop, Documents or Downloads the first time you rest on one of them, and may ask again after an update.

## PDF tools

Drop a PDF on a tool, and you get a new copy next to the original, which is never changed.

### Black out

Draw boxes over what should go, or search for a word and cover every match. The words under a box are really gone from the copy: covered
pages are saved as pictures, and Whirlet checks the finished file before it saves it. You can't search or copy text on those pages afterwards.

It can also suggest what to cover: names, email addresses, phone numbers, addresses, National Insurance numbers and bank details, in scans too. You
go through the list and choose. Suggestions can miss things, so check the pages yourself as well. It all happens on your Mac.

<img src="docs/images/window-suggestions.jpg" width="640" alt="The Black out window with a letter. A name, an email address, a phone number and bank details are marked, and listed below with ticks.">

### Sign

Draw your signature, put it where it goes, and resize it. It becomes part of the page. It's a picture of your signature, not a digital
certificate. If you tick a box, Whirlet remembers it on your Mac for the next time, and you can delete it again.

<img src="docs/images/window-sign.jpg" width="640" alt="The Sign window with a signature placed above a line in a PDF">

### Fill in

Fill in a PDF form, or type, tick and cross anywhere on a PDF that has no form fields. To sign it as well, drop the result on Sign.

<img src="docs/images/window-fill.jpg" width="640" alt="The Fill in window with a form: a name and a phone number typed in, a box ticked, and words typed beside a question">

### Compare

Drop two versions of a PDF, and get one with only the pages that changed. What went is red, and what's new is green. Scans and drawings are
compared by how they look.

<img src="docs/images/compare.png" width="860" alt="Two versions of a lease side by side. The old rent and notice period are marked red, and the new ones green.">

### Clean copy

Files carry details you don't see: who made them, when, and where a photo was taken. **Clean copy** saves a copy without them, from a photo, a PDF, or a
Word, Excel or PowerPoint file. It leaves things like comments, tracked changes and hidden sheets in, and tells you that they are still inside.

### Edit pages

See all the pages at once, then drag them into order, turn them or delete them.

<img src="docs/images/window-pages.jpg" width="640" alt="The Edit pages window with the pages of a PDF, two of them selected">

### The rest

- **Convert** to Word, PowerPoint, Excel (tables), Markdown, text, JPG or PNG, or have it read aloud into a sound file. The PowerPoint slides are
  pictures of the pages, so their words can't be edited there.
- **Take out** the highlights and comments as notes with page numbers, or the pictures inside.
- **Compress**, or give a size in MB to stay under.
- **Make scans searchable**, so you can select and copy the text.
- **Turn a PDF dark** for reading at night. Photos keep their colours, except on scanned pages.
- **Add a password**, or remove one you know.
- **Merge, split, number, watermark or crop** pages, or put 2 or 4 on a sheet.

## Other files

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/wheels-dark.png">
  <img src="docs/images/wheels-light.png" alt="Three wheels: converting a PDF, the private tools for a PDF, and converting a video">
</picture>

| You drag | You can make | Tools |
|---|---|---|
| **Photos**: JPG, PNG, HEIC, TIFF, WebP, AVIF, BMP, GIF | PDF, JPG, PNG, text in the picture, smaller JPG, HEIC or WebP, app icon | Crop, turn and straighten, resize to any size or for social media, enlarge 2x or 4x with added detail, join into a long picture or a grid, fit a size limit, cut out the subject, remove the location, clean copy |
| **SVG drawings** | PDF that stays sharp at any size, PNG, app icon | |
| **Videos**: MP4, MOV, MKV, WebM, AVI and more | MP4, GIF, MP3, M4A, WAV, transcript\*, subtitles\* | Crop, turn and straighten, compress, fit a size limit, trim, mute, speed up from 1.25x to 8x |
| **Sound**: MP3, M4A, WAV, FLAC, OGG and more | MP3, M4A, WAV, transcript\* | Join |
| **Word, PowerPoint, Excel, OpenDocument, RTF** | PDF†, Markdown from `.docx` and `.pptx`§, CSV from spreadsheets († only for `.xls`, `.xlsb` and `.ods`) | Compress `.docx` and `.pptx`, clean copy of `.docx`, `.xlsx` and `.pptx` |
| **CSV** | Excel, PDF | |
| **Text, Markdown, HTML, code, Jupyter notebooks, LaTeX‡** | PDF, Word and PowerPoint from Markdown§ | |
| **Ebooks** (EPUB, unlocked Kindle) and **saved emails** | PDF | |
| **Subtitles**: SRT | Text, without the times | |
| **Archives**: ZIP, 7Z, RAR, TAR and more | A folder | |
| **Any files and folders** | ZIP, with a password if you like | |

Several photos and PDFs can also be merged into one PDF.

\* Needs macOS 26 or later. † Uses [LibreOffice](https://www.libreoffice.org) (302 MB). ‡ Uses LaTeX ([TinyTeX](https://yihui.org/tinytex/),
210 MB). § Uses [pandoc](https://pandoc.org) (47 MB). If you don't have it, Whirlet offers to download it the first time.

The downloads come from [pandoc](https://github.com/jgm/pandoc) and [TinyTeX](https://github.com/rstudio/tinytex-releases) on GitHub, and from
[LibreOffice's own archive](https://downloadarchive.documentfoundation.org).

### Crop, turn and straighten

Drop a photo or a video on **Crop**. Drag the frame over the part you want, in any shape or a set one such as square or 16:9, turn it by quarters,
or straighten it with the ruler. A video is cropped the same way from start to end, and saved as an MP4.

<img src="docs/images/window-crop.jpg" width="640" alt="The Crop window with a picture of a sailing boat on a lake. The picture is straightened by 2 degrees, and a frame shows the part that stays.">

### Rename a whole batch

**Rename** gives one file or many new names, such as "Lake trip 1", "Lake trip 2" and so on. You see every new name first, a name that is taken is
never used, and **Undo** gives the old names back. This changes the files themselves, not copies.

<img src="docs/images/window-rename.jpg" width="560" alt="The Rename window with five photos. Their new names are Lake trip 1 to Lake trip 5.">

### Several things in one drop

Under **My steps** in Settings, make your own option for the wheel, such as clean, compress and move to a folder. Your original stays as it is.

<img src="docs/images/window-steps.jpg" width="600" alt="My steps in Whirlet's Settings. An option called Ready to email makes a clean copy, compresses it and moves it to a folder.">

## Good to know

- **Private.** Files are converted on your Mac and never uploaded. There is no account. Whirlet uses the internet only to look for and download
  new versions, and to download a free extra program if you agree. It asks first.
- **Safe for originals.** Converting never changes them, and nothing is overwritten: if `photo.pdf` exists, you get `photo 2.pdf`. A file only leaves
  its place if you drop it on one of your [folders](#your-folders-at-your-cursor) or the Bin, or drag it out of a folder on the wheel.
  **Rename** changes a file's name where it is.
- **To cancel**, press Escape or drop on the middle of the wheel.
- **Without dragging:** to convert, select files in Finder and press **Control + Command + W**, or right-click them and choose **Convert with Whirlet…**. The wheel
  opens for them.
- **By itself:** choose a **watched folder** in Settings, and new files in it are converted as they arrive. Files that need an answer from you, such as
  a password, are left for the wheel.
- **Share** on the wheel, or on a finished result, opens macOS's own list, such as AirDrop, Mail and Messages. Whirlet sends nothing by itself.
- **Your favourites first:** in Settings, choose what the wheel shows and star what you use most.
- **Smaller, faster or better:** many choices in Settings, such as MP3, GIF and Compress, have a **…** for the quality or size, or for how much a video
  is sped up.
- **Your own shortcuts:** use different keys for your folders and for files selected in Finder, or the same keys for both.
- **Your colours:** five themes, or any colour you pick, under General in Settings.
- **Limits:** a PDF turned into Word, for example, keeps the text, headings and tables but not the exact layout. Each converter's `NOTES.md` in
  [Converters](Converters) lists what it can't do.

<img src="docs/images/window-colours.jpg" width="560" alt="Whirlet's Settings with the colours Indigo, Ink, Moss, Ochre, Plum and one of your own">

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 14 or later. Whirlet has no window: look for its icon in the menu bar. It opens when you
log in, which you can switch off in its Settings.

### With one line in Terminal

```bash
curl -fsSL https://raw.githubusercontent.com/theoleana/whirlet/main/install.sh | bash
```

This downloads the latest version, checks that it's the published one, puts it in the Applications folder and opens it. It needs no password.
You can [read the script](install.sh) first.

**Why macOS shows no warning this way:** Whirlet isn't registered with Apple, so Apple hasn't checked it. macOS warns about that for apps
downloaded with a browser, but not for files fetched with `curl`. The app is the same either way, so install it only if you trust it.

### With the download

1. Download **Whirlet.dmg** from the [latest release](https://github.com/theoleana/whirlet/releases/latest), open it, and drag Whirlet onto the
   Applications folder.
2. Open Whirlet from Applications. macOS says it can't check the app. Click **Done**.
3. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** beside the message about Whirlet. You need this only once.

### With Homebrew

```bash
brew install --cask theoleana/tap/whirlet
```

This adds [Whirlet's own list](https://github.com/theoleana/homebrew-tap) to [Homebrew](https://brew.sh). macOS may still block Whirlet the first
time, so you may need **Open Anyway** as in step 3.

### Updates

Whirlet can look for a new version once a day, and asks before it installs one. You can also choose **Check for Updates…** in its menu. Versions 1.0
and 1.1 can't do this, so install the latest version once by hand.

### Build it yourself

You need Xcode, opened once so it can finish setting up, and the macOS 26 SDK or later, which current versions of Xcode and its Command Line
Tools include. Then paste this into Terminal:

```bash
git clone https://github.com/theoleana/whirlet.git
cd whirlet
scripts/release.sh
```

This downloads the [open source programs](docs/THIRD_PARTY.md) the app uses, builds it, puts it in the Applications folder of your home folder
and opens it. A copy you build yourself doesn't look for updates. To update it, run `git pull` and `scripts/release.sh` again. macOS may then ask again for access to your folders.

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
