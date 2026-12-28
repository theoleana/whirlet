/* File Converter's own small door to libmobi, after create_epub() in its mobitool. */
#include <stdio.h>
#include "include/mobi_unpack.h"
#include "mobi.h"

static int save(const char *folder, const char *kind, const MOBIPart *part) {
    if (part->size == 0) return 1;
    MOBIFileMeta meta = mobi_get_filemeta_by_type(part->type);
    char path[4096];
    int length = meta.type == T_OPF ? snprintf(path, sizeof(path), "%s/content.opf", folder)
                                    : snprintf(path, sizeof(path), "%s/%s%05zu.%s", folder, kind, part->uid, meta.extension);
    if (length < 0 || (size_t)length >= sizeof(path)) return 0;
    FILE *file = fopen(path, "wb");
    if (!file) return 0;
    int saved = fwrite(part->data, 1, part->size, file) == part->size;
    return fclose(file) == 0 && saved;
}

int mobi_unpack(const char *book, const char *folder) {
    int result = MOBI_UNPACK_DAMAGED;
    MOBIRawml *text = NULL;
    MOBIData *data = mobi_init();
    if (!data) return result;
    if (mobi_load_filename(data, book) != MOBI_SUCCESS) goto end;
    if (mobi_is_encrypted(data)) { result = MOBI_UNPACK_LOCKED; goto end; }
    text = mobi_init_rawml(data);
    if (!text || mobi_parse_rawml(text, data) != MOBI_SUCCESS) goto end;
    result = MOBI_UNPACK_OK;
    for (const MOBIPart *part = text->markup; part; part = part->next) if (!save(folder, "part", part)) result = MOBI_UNPACK_WRITE;
    /* The first one is the whole text again. */
    for (const MOBIPart *part = text->flow ? text->flow->next : NULL; part; part = part->next) if (!save(folder, "flow", part)) result = MOBI_UNPACK_WRITE;
    for (const MOBIPart *part = text->resources; part; part = part->next) if (!save(folder, "resource", part)) result = MOBI_UNPACK_WRITE;
end:
    mobi_free_rawml(text);
    mobi_free(data);
    return result;
}
