# LaTeXToPDF

Typesets `.tex` with the TeX Live or MacTeX on this Mac, or else with TinyTeX, which the app downloads after asking (`Download.tinyTeX`). Reruns until references settle, and runs BibTeX and MakeIndex when needed.

- Engine: LuaLaTeX or XeLaTeX when the document needs it (`% !TEX program`, `fontspec`, `\directlua` and similar), else pdfLaTeX.
- **Safety:** shell escape is off, and everything runs under macOS's `sandbox-exec`: no network, reads of personal files only in the document's own folder,
  writes only in the temporary folder. `testStaysInItsFolder` tries to break out.
- The document isn't changed. A temporary copy of the main file says `backend=bibtex` instead of `backend=biber`, because Homebrew's TeX Live has no Biber.
- A package that isn't there is named in the message and never fetched: TinyTeX has some 300 of the thousands in a full TeX Live.
- With mistakes LaTeX can skip, the PDF is still saved, with the first mistake in the note.

Known limits: pictures or chapters outside the document's folder (`../figures`) are not found. `minted` and other packages that run programs don't work.
No glossaries. Accents in names sort less well with BibTeX than with Biber. XeLaTeX and LuaLaTeX build their font list anew each time, so they are slower.

Open source used: TeX Live 2026, the owner's or TinyTeX; not shipped with the app.
