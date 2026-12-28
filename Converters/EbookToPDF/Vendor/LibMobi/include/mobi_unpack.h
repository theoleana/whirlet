/* File Converter's own small door to libmobi. */
#ifndef mobi_unpack_h
#define mobi_unpack_h

enum { MOBI_UNPACK_OK = 0, MOBI_UNPACK_LOCKED = 1, MOBI_UNPACK_DAMAGED = 2, MOBI_UNPACK_WRITE = 3 };

/* Writes the parts of a Kindle book into an existing folder: content.opf, pages, styles and pictures. */
int mobi_unpack(const char *book, const char *folder);

#endif
