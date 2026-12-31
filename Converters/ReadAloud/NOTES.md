# ReadAloud

- Reads a PDF into an .m4a, with `/usr/bin/say` and a voice that is on this Mac. Nothing goes online.
- The voice fits the language of the text. An "Enhanced" or "Premium" voice added in System Settings, under Accessibility, is used by itself.
- Pieces of a few minutes are spoken at the same time and joined, so a long document takes far less time than it plays.
- Page numbers, repeating headers and footers, and the long part of web addresses are left out. "[[" is split, because `say` takes it as an instruction.

Known limits: tables and formulas are read as they come. One language for the whole document. Siri's voices can't be used by apps. Scans need Searchable first.

In Settings: the speed. 150, 220 or 275 words a minute for `say`; the normal one is the voice's own.

Open source used (name, version, licence, source URL): none.
