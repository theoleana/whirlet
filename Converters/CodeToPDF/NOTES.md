# CodeToPDF

Source code and Jupyter notebooks as PDFs. They share a folder because both need the code colours.

- `CodeToPDF`: file name, line numbers and colours. The language comes from the extension; `.m` is MATLAB unless it looks like Objective-C.
  Files over 1 MB get no colours. Text, Markdown, HTML and CSV belong to `TextToPDF`.
- `NotebookToPDF`: notes, formulas (as MathML, which the web engine draws itself), code and the results saved in the notebook. No code is run.
- The libraries run in macOS's JavaScriptCore on plain strings, without a page, files or network. The page itself is printed with scripts off
  and the internet blocked, and scripts and styles in results are removed. `testNothingIsLoadedOrRun` checks this with a server on this Mac.

Known limits: interactive charts (Plotly, widgets) show their text, unless a picture is saved with them. Wide tables shrink the page. Notebooks from before 2015
(format 3) are refused. Files without an extension, such as `Makefile`, aren't offered.

In Settings: the text size and line numbers, for code. Notebooks have no choices.

Open source used, unchanged, inside `Vendor/WebLibraries` as Swift text (licences in `LICENCES.txt`):

| | version | licence | source | sha256 |
|---|---|---|---|---|
| highlight.js | 11.13.0 | BSD-3-Clause | https://registry.npmjs.org/@highlightjs/cdn-assets/-/cdn-assets-11.13.0.tgz | 8e4c711599f5dc4fb4000ab3c3d4fe5ae6d5057405c7e8f99eea7850fa8c3f8c |
| KaTeX | 0.19.4 | MIT | https://registry.npmjs.org/katex/-/katex-0.19.4.tgz | 7f8e10ce07b7eaf55bbe41e2e10e936fccbd153b936215c6cbf8b58f3ac4e9e7 |
| marked | 18.4.4 | MIT | https://registry.npmjs.org/marked/-/marked-18.4.4.tgz | b898c1a4e6ffe46070b9ce2463947c11fa1a0d6c7b4fd532be280fa909cef3d1 |
