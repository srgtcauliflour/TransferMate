#include "TMCodec.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#include <inttypes.h>

enum { MB = 1048576 };
static unsigned char buf[MB];
static bool stop(void *ignored, uint64_t done, uint64_t size) {
    (void)ignored; (void)done; (void)size;
    return false;
}
static void check(const char *name, unsigned blocks, unsigned tail, int mode) {
    FILE *src = tmpfile(), *code = tmpfile(), *dst = tmpfile();
    assert(src && code && dst);
    uint32_t seed = 11;
    for (unsigned b = 0; b <= blocks; ++b) {
        if (!b || mode != 3) {
            for (size_t i = 0; i < MB; ++i) {
                seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
                buf[i] = mode == 0 ? 0 : mode == 1 ? (unsigned char)"TransferMate"[i % 12] : seed & 255;
            }
        }
        size_t n = b == blocks ? tail : MB;
        assert(fwrite(buf, 1, n, src) == n);
    }
    assert(tm_encode(src, code, name, NULL, NULL) == TM_OK);
    long count = ftell(code);
    TMInfo info;
    rewind(code);
    assert(tm_inspect(code, &info) == TM_OK);
    assert(info.size == (uint64_t)blocks * MB + tail && strcmp(name, info.name) == 0);
    printf("%s: %" PRIu64 " bytes -> %ld characters\n", name, info.size, count);
    rewind(code);
    assert(tm_decode(code, dst, &info, info.size, NULL, NULL) == TM_OK);
    assert(ftell(src) == ftell(dst));
    rewind(src); rewind(dst);
    unsigned char compare[8192];
    size_t n;
    while ((n = fread(buf, 1, sizeof compare, src))) {
        assert(fread(compare, 1, n, dst) == n && memcmp(buf, compare, n) == 0);
    }
    if (info.size > 0) {
        rewind(code);
        assert(tm_decode(code, dst, &info, info.size - 1, NULL, NULL) == TM_LIMIT);
        rewind(code);
        assert(tm_decode(code, dst, &info, info.size, stop, NULL) == TM_CANCELLED);
        rewind(code);
        assert(tm_encode(src, dst, name, stop, NULL) == TM_CANCELLED);
    }
    if (count < 10000) {
        rewind(code);
        FILE *wrapped = tmpfile();
        fputs("\xef\xbb\xbf", wrapped);
        int c;
        while ((c = fgetc(code)) != EOF) { fputc(c, wrapped); fputs(" \r\n\t", wrapped); }
        rewind(wrapped);
        assert(tm_decode(wrapped, dst, &info, info.size, NULL, NULL) == TM_OK);
        fclose(wrapped);
        FILE *extra = tmpfile();
        rewind(code);
        while ((c = fgetc(code)) != EOF) fputc(c, extra);
        fputc('A', extra);
        rewind(extra);
        assert(tm_decode(extra, dst, &info, info.size, NULL, NULL) == TM_INVALID);
        fclose(extra);
    }
    fseek(code, count - 7, SEEK_SET);
    int old = fgetc(code);
    fseek(code, count - 7, SEEK_SET);
    fputc(old == 'b' ? 'c' : 'b', code);
    rewind(code);
    assert(tm_decode(code, dst, &info, UINT64_MAX, NULL, NULL) == TM_INVALID);
    fclose(src); fclose(code); fclose(dst);
}
static void example(void) {
    FILE *s = tmpfile(), *d = tmpfile();
    assert(s && d);
    TMInfo info;
    const char *text = "TM1.FAloZWxsby50eHQAQmVhbSBtZSB1cCwgU2NvdHR5IQqhzfUUDJqiSbm5xuoBo0Zw";
    fputs(text, s);
    rewind(s);
    assert(tm_decode(s, d, &info, 20, NULL, NULL) == TM_OK);
    assert(!strcmp(info.name, "hello.txt") && info.size == 20);
    rewind(d);
    assert(fread(buf, 1, 20, d) == 20 && !memcmp(buf, "Beam me up, Scotty!\n", 20));
    fseek(s, 25, SEEK_SET);
    fputc('A', s);
    rewind(s);
    assert(tm_decode(s, d, &info, 20, NULL, NULL) == TM_INVALID);
    fclose(s); fclose(d);
}
static void short_inputs(void) {
    for (size_t n = 0; n <= 260; ++n) {
        FILE *s = tmpfile(), *d = tmpfile(), *o = tmpfile();
        assert(s && d && o);
        for (size_t i = 0; i < n; ++i) fputc((int)((i + n) & 255), s);
        assert(tm_encode(s, d, "f", NULL, NULL) == TM_OK);
        rewind(d);
        TMInfo info;
        assert(tm_decode(d, o, &info, n, NULL, NULL) == TM_OK);
        assert(info.size == n && (size_t)ftell(o) == n);
        rewind(o);
        for (size_t i = 0; i < n; ++i) assert(fgetc(o) == (int)((i+n)&255));
        fclose(s); fclose(d); fclose(o);
    }
}
int main(void) {
    short_inputs();
    example();
    check("empty", 0, 0, 0);
    check("x", 0, 1, 0);
    check("note.txt", 0, 63, 2);
    check("café 🦘.dat", 0, MB-1, 1);
    check("zero.bin", 100, 0, 0);
    check("cycle.bin", 3, 15, 3);
    check("random.bin", 10, 0, 2);
    check("mixed", 2, 301, 2);
    FILE *s = tmpfile(), *d = tmpfile();
    TMInfo meta;
    const char *bad[] = {"", "TM1.", "TM1.AAMuLi8", "TM1._____________", "TM1.AAFh", "TM1.AQFhAQE", "TM1.AAFh!", "TM1.AAFh_","TM1.gAAAAAAAAAAAAA"};
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) {
        FILE *f = tmpfile();
        fputs(bad[i], f); rewind(f);
        assert(tm_decode(f, d, &meta, MB, NULL, NULL) != TM_OK);
        fclose(f);
    }
    assert(tm_encode(s, d, "../escape", NULL, NULL) == TM_INVALID);
    assert(tm_encode(s, d, "a\\b", NULL, NULL) == TM_INVALID);
    fclose(s); fclose(d);
    puts("All codec tests passed.");
}
