# BlackOut

- The owner marks places in the app's window. Pages with a box become pictures with the box painted into the pixels, so nothing is left underneath.
- The result is a new file into which only what is visible is drawn. So bookmarks, attachments, form values, notes, hidden text, layers and
  document details never come along, on any page. Web links come back, except on covered pages and where the address has covered words.
- macOS copies the hidden outline for screen readers into a new PDF. `Untagged` removes it first, so the result is harder to use with a screen reader.
- The finished file is opened again and checked before it is saved. If the check fails, nothing is saved.
- The message says which pages are pictures now, and whether the covered words are still on other pages or in the file's name. It never shows the words.

Known limits: covered pages can't be searched afterwards, unless Searchable is used. Bookmarks and links between pages are lost.

Open source used (name, version, licence, source URL): none.
