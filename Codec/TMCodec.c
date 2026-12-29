#include "TMCodec.h"
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#include <compression.h>
typedef CC_SHA256_CTX Hash;
#define initHash CC_SHA256_Init
#define updateHash CC_SHA256_Update
#define endHash CC_SHA256_Final
#else
#define OPENSSL_API_COMPAT 0x10100000L
#include <openssl/sha.h>
typedef SHA256_CTX Hash;
#define initHash SHA256_Init
#define updateHash SHA256_Update
#define endHash SHA256_Final
#endif

enum { BLOCK = 1024 * 1024, CHECK = 16 };
typedef unsigned char ByteValue;
typedef struct {
    FILE *file;
    unsigned bits, count;
    bool compact;
    ByteValue buf[32768];
    size_t pos, length;
} TextStream;

// 85 single-septet GSM characters. Disable smart punctuation in the UI.
static const char digits[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!\"#$%&'()*+,-./:;<=>?@_";
_Static_assert(sizeof digits == 86, "Check TM2 digit table");

static bool flushText(TextStream *s) {
    size_t n = s->pos;
    s->pos = 0;
    return fwrite(s->buf, 1, n, s->file) == n;
}

static inline bool emit(TextStream *s, int c) {
    s->buf[s->pos++] = (ByteValue)c;
    return s->pos < sizeof s->buf || flushText(s);
}

static bool emitGroup(TextStream *s) {
    if (!s->count) return true;
    uint32_t value = s->bits << ((4 - s->count) * 8);
    ByteValue chars[5];
    for (int i = 4; i >= 0; --i) {
        chars[i] = digits[value % 85];
        value /= 85;
    }
    for (unsigned i = 0; i <= s->count; ++i)
        if (!emit(s, chars[i])) return false;
    s->bits = s->count = 0;
    return true;
}

static bool encodeBytes(TextStream *s, const ByteValue *p, size_t n) {
    while (n--) {
        s->bits = (s->bits << 8) | *p++;
        if (++s->count == 4 && !emitGroup(s)) return false;
    }
    return true;
}

static bool encodeInt(TextStream *s, uint64_t x) {
    do {
        ByteValue b = (x & 127) | (x >= 128 ? 128 : 0);
        if (!encodeBytes(s, &b, 1)) return false;
        x >>= 7;
    } while (x);
    return true;
}

static int nextChar(TextStream *s) {
    for (;;) {
        if (s->pos == s->length) {
            s->length = fread(s->buf, 1, sizeof s->buf, s->file);
            s->pos = 0;
            if (!s->length) return EOF;
        }
        int c = s->buf[s->pos++];
        if (c != ' ' && c != '\n' && c != '\r' && c != '\t') return c;
    }
}

static int digit85(int c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c >= '!' && c <= '/') return c - '!' + 62;
    if (c >= ':' && c <= '@') return c - ':' + 77;
    return c == '_' ? 84 : -1;
}

static bool readGroup(TextStream *s) {
    uint64_t x = 0;
    unsigned used = 0;
    for (; used < 5; ++used) {
        int c = nextChar(s);
        if (c == EOF) break;
        int d = digit85(c);
        if (d < 0) return false;
        x = x * 85 + (unsigned)d;
    }
    if (used < 2) return false;
    uint64_t prefix = x, scale = 1;
    for (unsigned i = used; i < 5; ++i) {
        x = x * 85 + 84;
        scale *= 85;
    }
    if (x > UINT32_MAX) return false;
    unsigned shift = 8 * (5 - used);
    if (((x >> shift) << shift) / scale != prefix) return false;
    s->bits = (unsigned)x;
    s->count = used - 1;
    return true;
}

static bool decodeBytes(TextStream *s, ByteValue *p, size_t n) {
    if (s->compact) {
        while (n--) {
            if (!s->count && !readGroup(s)) return false;
            *p++ = (ByteValue)(s->bits >> 24);
            s->bits <<= 8;
            --s->count;
        }
        return true;
    }
    while (n--) {
        while (s->count < 8) {
            int c = nextChar(s);
            unsigned value;
            if (c >= 'A' && c <= 'Z') value = c - 'A';
            else if (c >= 'a' && c <= 'z') value = c - 'a' + 26;
            else if (c >= '0' && c <= '9') value = c - '0' + 52;
            else if (c == '-') value = 62;
            else if (c == '_') value = 63;
            else return false;
            s->bits = (s->bits << 6) | value;
            s->count += 6;
        }
        s->count -= 8;
        *p++ = (ByteValue)(s->bits >> s->count);
    }
    return true;
}

static bool decodeInt(TextStream *s, uint64_t *value) {
    *value = 0;
    for (unsigned shift = 0; shift <= 56; shift += 7) {
        ByteValue b;
        if (!decodeBytes(s, &b, 1) || (shift && b == 0)) return false;
        *value |= (uint64_t)(b & 127) << shift;
        if (!(b & 128)) return true;
    }
    return false;
}

static bool validName(const char *name) {
    if (!name || !*name || strlen(name) >= sizeof(((TMInfo *)0)->name) ||
        !strcmp(name, ".") || !strcmp(name, "..")) return false;
    for (const unsigned char *p = (const unsigned char *)name; *p; ++p)
        if (*p == '/' || *p == '\\' || *p == ':' || *p < 32 || *p == 127) return false;
    return true;
}

static bool header(TextStream *s, TMInfo *info) {
    int c = nextChar(s);
    if (c == 0xEF && nextChar(s) == 0xBB && nextChar(s) == 0xBF) c = nextChar(s);
    uint64_t n;
    if (c != 'T' || nextChar(s) != 'M') return false;
    int version = nextChar(s);
    if ((version != '1' && version != '2') || nextChar(s) != '.') return false;
    s->compact = version == '2';
    if (!decodeInt(s, &info->size) || !decodeInt(s, &n) || !n || n >= sizeof info->name ||
        !decodeBytes(s, (ByteValue *)info->name, n)) return false;
    info->name[n] = 0;
    return strlen(info->name) == n && validName(info->name);
}

TMStatus tm_inspect(FILE *source, TMInfo *info) {
    TextStream s = { .file = source };
    return header(&s, info) ? TM_OK : (ferror(source) ? TM_IO : TM_INVALID);
}

static void startHash(Hash *hash, const char *name, uint64_t size) {
    ByteValue bytes[8];
    for (unsigned i = 0; i < 8; ++i) bytes[i] = (ByteValue)(size >> (8*i));
    initHash(hash);
    updateHash(hash, bytes, 8);
    updateHash(hash, name, (unsigned)strlen(name) + 1);
}

typedef struct { ByteValue current[BLOCK + 1], previous[BLOCK], packed[BLOCK]; } Work;

static TMStatus writeBlocks(FILE *input, TextStream *s, const char *name, Work *w,
                            TMProgress tick, void *ctx) {
    if (fseeko(input, 0, SEEK_END)) return TM_IO;
    off_t end = ftello(input);
    if (end < 0 || fseeko(input, 0, SEEK_SET)) return TM_IO;
    uint64_t total = (uint64_t)end;
    Hash hash;
    startHash(&hash, name, total);
    if (fputs("TM2.", s->file) == EOF || !encodeInt(s, total) ||
        !encodeInt(s, strlen(name)) ||
        !encodeBytes(s, (const ByteValue *)name, strlen(name))) return TM_IO;
    uint64_t repeats = 0;
    for (uint64_t done = 0; done < total;) {
        if (tick && !tick(ctx, done, total)) return TM_CANCELLED;
        unsigned n = total - done < BLOCK ? (unsigned)(total - done) : BLOCK;
        if (fread(w->current, 1, n, input) != n) return TM_IO;
        updateHash(&hash, w->current, n);
        if (done && !memcmp(w->current, w->previous, n)) {
            ++repeats;
        } else {
            if (repeats && (!encodeInt(s, 1) || !encodeInt(s, repeats))) return TM_IO;
            repeats = 0;
            if (!memcmp(w->current, w->current + 1, n - 1)) {
                if (!encodeInt(s, 2) || !encodeBytes(s, w->current, 1)) return TM_IO;
            } else {
                uLongf len = n;
                int z = compress2(w->packed, &len, w->current, n, Z_DEFAULT_COMPRESSION);
                // Skip expensive compression for near-random or very small data.
                // The previous block is no longer needed after the equality test.
                size_t lzma = 0;
#ifdef __APPLE__
                if (n >= 256 && z == Z_OK && len < n - n/100)
                    lzma = compression_encode_buffer(w->previous, len, w->current, n,
                                                     NULL, COMPRESSION_LZMA);
#endif
                if (lzma && lzma + 1 < len) {
                    if (!encodeInt(s, 3) || !encodeInt(s, lzma) ||
                        !encodeBytes(s, w->previous, lzma)) return TM_IO;
                } else if (z == Z_OK && len + 2 < n) {
                    if (!encodeInt(s, len + 3) || !encodeBytes(s, w->packed, len)) return TM_IO;
                } else if (!encodeInt(s, 0) || !encodeBytes(s, w->current, n)) return TM_IO;
            }
            memcpy(w->previous, w->current, n);
        }
        done += n;
    }
    if (fgetc(input) != EOF || ferror(input)) return TM_IO;
    if (repeats && (!encodeInt(s, 1) || !encodeInt(s, repeats))) return TM_IO;
    ByteValue digest[32];
    endHash(digest, &hash);
    if (!encodeBytes(s, digest, CHECK)) return TM_IO;
    if (!emitGroup(s)) return TM_IO;
    return flushText(s) && !fflush(s->file) ? TM_OK : TM_IO;
}

TMStatus tm_encode(FILE *source, FILE *output, const char *name,
                   TMProgress progress, void *context) {
    if (!validName(name)) return TM_INVALID;
    TextStream s = { .file = output };
    Work *w = malloc(sizeof *w);
    if (!w) return TM_MEMORY;
    TMStatus result = writeBlocks(source, &s, name, w, progress, context);
    free(w);
    return result;
}

static TMStatus readBlocks(TextStream *s, FILE *output, TMInfo *info,
                           Work *w, TMProgress tick, void *ctx) {
    Hash hash;
    startHash(&hash, info->name, info->size);
    uint64_t repeats = 0;
    for (uint64_t done = 0; done < info->size;) {
        if (tick && !tick(ctx, done, info->size)) return TM_CANCELLED;
        uint64_t left = info->size - done;
        unsigned n = left < BLOCK ? (unsigned)left : BLOCK;
        if (repeats) {
            --repeats;
        } else {
            uint64_t tag;
            if (!decodeInt(s, &tag)) return TM_INVALID;
            if (tag == 0) {
                if (!decodeBytes(s, w->current, n)) return TM_INVALID;
            } else if (tag == 1) {
                if (!done || !decodeInt(s, &repeats) || !repeats ||
                    repeats > 1 + (left - 1) / BLOCK) return TM_INVALID;
                --repeats;
            } else if (tag == 2) {
                ByteValue value;
                if (!decodeBytes(s, &value, 1)) return TM_INVALID;
                memset(w->current, value, n);
            } else if (tag == 3) {
#ifdef __APPLE__
                uint64_t len;
                if (!s->compact || !decodeInt(s, &len) || !len || len >= n ||
                    !decodeBytes(s, w->packed, len)) return TM_INVALID;
                if (compression_decode_buffer(w->current, n + 1, w->packed, len,
                                              NULL, COMPRESSION_LZMA) != n) return TM_INVALID;
#else
                return TM_INVALID;
#endif
            } else {
                if (tag - 3 >= n || !decodeBytes(s, w->packed, tag - 3)) return TM_INVALID;
                z_stream z = {0};
                z.next_in = w->packed;
                z.avail_in = (uInt)(tag - 3);
                z.next_out = w->current;
                z.avail_out = n;
                if (inflateInit(&z) != Z_OK) return TM_MEMORY;
                int result = inflate(&z, Z_FINISH);
                bool valid = result == Z_STREAM_END && !z.avail_out && !z.avail_in;
                inflateEnd(&z);
                if (!valid) return TM_INVALID;
            }
        }
        updateHash(&hash, w->current, n);
        if (fwrite(w->current, 1, n, output) != n) return TM_IO;
        done += n;
    }
    ByteValue digest[32], expected[CHECK];
    endHash(digest, &hash);
    if (!decodeBytes(s, expected, CHECK) || memcmp(expected, digest, CHECK) ||
        (s->compact ? s->count : (s->bits & ((1u << s->count) - 1))) || nextChar(s) != EOF) return TM_INVALID;
    return fflush(output) ? TM_IO : TM_OK;
}

TMStatus tm_decode(FILE *source, FILE *output, TMInfo *info, uint64_t limit,
                   TMProgress progress, void *context) {
    TextStream s = { .file = source };
    if (!header(&s, info)) return ferror(source) ? TM_IO : TM_INVALID;
    if (info->size > limit) return TM_LIMIT;
    Work *w = malloc(sizeof *w);
    if (!w) return TM_MEMORY;
    TMStatus result = readBlocks(&s, output, info, w, progress, context);
    free(w);
    return ferror(source) ? TM_IO : result;
}

// TG1 mode byte: 0 = TM2, 1 = TC1, 2 = TC2.
// TC1 adds eight size digits and TC2 adds sixteen. The remaining bytes are the
// verified TM2 binary stream, with no changes to its metadata or digest.
size_t glyph_size(size_t codeLength, unsigned mode) {
    if (mode > 2) return 0;
    size_t prefix = mode ? 9 + mode*8 : 4;
    if (codeLength <= prefix || codeLength > 2 * GLYPH_MAX) return 0;
    size_t digitCount = codeLength - prefix;
    if (digitCount % 5 == 1) return 0;
    size_t size = (4 + mode*8) + digitCount * 4 / 5;
    return size <= GLYPH_MAX ? size : 0;
}

static bool hexSize(const uint8_t *p) {
    for (int i = 0; i < 8; ++i)
        if (!(p[i] >= '0' && p[i] <= '9') && !(p[i] >= 'a' && p[i] <= 'f')) return false;
    return true;
}

TMStatus glyph_pack(FILE *code, uint8_t *out, size_t size) {
    if (size <= 4 || size > GLYPH_MAX) return TM_LIMIT;
    uint8_t prefix[25];
    if (fread(prefix, 1, 4, code) != 4) return TM_INVALID;
    unsigned tc = !memcmp(prefix,"TC1.",4) ? 1 : !memcmp(prefix,"TC2.",4) ? 2 : 0;
    memcpy(out,"TG1",3);
    out[3] = tc;
    if (tc) {
        size_t digits = 8*tc;
        if (size <= 4+digits || fread(prefix+4,1,digits+5,code) != digits+5 ||
            !hexSize(prefix+4) || (tc==2 && !hexSize(prefix+12)) ||
            memcmp(prefix+4+digits,".TM2.",5)) return TM_INVALID;
        memcpy(out+4,prefix+4,digits);
    } else if (memcmp(prefix,"TM2.",4)) return TM_INVALID;
    TextStream s = { .file = code, .compact = true };
    size_t headerSize = 4+8*tc;
    return decodeBytes(&s,out+headerSize,size-headerSize) && !s.count &&
           nextChar(&s)==EOF && !ferror(code) ? TM_OK : TM_INVALID;
}

TMStatus glyph_unpack(const uint8_t *p, size_t size, FILE *code) {
    if (size <= 4 || size > GLYPH_MAX || memcmp(p,"TG1",3) || p[3]>2) return TM_INVALID;
    size_t headerSize = 4+8*p[3];
    if (p[3]) {
        if (size <= headerSize || !hexSize(p+4) || (p[3]==2 && !hexSize(p+12))) return TM_INVALID;
        int digits = 8*p[3];
        if (fprintf(code,"TC%d.%.*s.",p[3],digits,(const char *)(p+4)) != 5+digits) return TM_IO;
    }
    TextStream s = { .file = code };
    return fputs("TM2.",code)!=EOF && encodeBytes(&s,p+headerSize,size-headerSize) &&
           emitGroup(&s) && flushText(&s) && !fflush(code) ? TM_OK : TM_IO;
}

// TG2 serializes the mode, binary length, zero-based part number, optional
// TC size digits and the SHA-256 of the entire canonical text in every part.
static unsigned tg_prefix(unsigned mode) { return mode ? 9 + 8 * mode : 4; }
static uint64_t tg_bytes(uint64_t length, unsigned mode) {
    if (mode > 2 || length <= tg_prefix(mode) || length > 2 * TG2_MAX) return 0;
    uint64_t digits = length - tg_prefix(mode);
    uint64_t bytes = digits * 4 / 5;
    return digits % 5 == 1 || bytes > TG2_MAX ? 0 : bytes;
}
uint32_t tg_parts(uint64_t length, unsigned mode) {
    return (uint32_t)((tg_bytes(length, mode) + TG2_BODY - 1) / TG2_BODY);
}
uint64_t tg_text_length(const TGPlan *p) {
    return tg_prefix(p->mode) + (p->bytes * 5 + 3) / 4;
}
size_t tg_size(const TGPlan *p, uint32_t index) {
    uint64_t offset = (uint64_t)index * TG2_BODY;
    if (offset >= p->bytes) return 0;
    uint64_t left = p->bytes - offset;
    return TG2_HEADER + (left < TG2_BODY ? (size_t)left : TG2_BODY);
}

static TMStatus tg_hash(FILE *code, uint64_t length, uint8_t digest[32],
                        TMProgress tick, void *ctx) {
    uint8_t buf[65536];
    Hash hash;
    initHash(&hash);
    if (fseeko(code,0,SEEK_SET)) return TM_IO;
    for (uint64_t pos = 0; pos < length;) {
        if (tick && !tick(ctx,pos,length)) return TM_CANCELLED;
        size_t n = length-pos > sizeof buf ? sizeof buf : (size_t)(length-pos);
        if (fread(buf,1,n,code)!=n) return ferror(code) ? TM_IO : TM_INVALID;
        updateHash(&hash,buf,(unsigned)n);
        pos += n;
    }
    if (fgetc(code)!=EOF || ferror(code)) return TM_INVALID;
    endHash(digest,&hash);
    return TM_OK;
}

TMStatus tg_plan(FILE *code, TGPlan *p, TMProgress tick, void *ctx) {
    *p = (TGPlan){0};
    if (fseeko(code,0,SEEK_END)) return TM_IO;
    off_t length = ftello(code);
    if (length < 0 || fseeko(code,0,SEEK_SET)) return TM_IO;
    uint8_t prefix[4];
    if (fread(prefix,1,4,code)!=4) return TM_INVALID;
    p->mode = !memcmp(prefix,"TC1.",4) ? 1 : !memcmp(prefix,"TC2.",4) ? 2 : 0;
    if (p->mode) {
        unsigned n = 8*p->mode;
        uint8_t suffix[5];
        if (fread(p->digits,1,n,code)!=n || !hexSize(p->digits) ||
            (n==16 && !hexSize(p->digits+8)) ||
            fread(suffix,1,5,code)!=5 || memcmp(suffix,".TM2.",5)) return TM_INVALID;
    } else if (memcmp(prefix,"TM2.",4)) return TM_INVALID;
    p->bytes = tg_bytes(length,p->mode);
    p->parts = tg_parts(length,p->mode);
    if (!p->parts) return TM_LIMIT;
    return tg_hash(code,length,p->digest,tick,ctx);
}

TMStatus tg_pack(FILE *code, const TGPlan *p, uint32_t index, uint8_t *packet) {
    size_t size = tg_size(p,index);
    if (!size) return TM_LIMIT;
    memcpy(packet,"TG2",3);
    packet[3] = (uint8_t)p->mode;
    for (unsigned i=0;i<8;i++) packet[4+i] = (uint8_t)(p->bytes >> (8*i));
    for (unsigned i=0;i<4;i++) packet[12+i] = (uint8_t)(index >> (8*i));
    memcpy(packet+16,p->digits,16);
    memcpy(packet+32,p->digest,32);
    uint64_t pos = tg_prefix(p->mode) + (uint64_t)index * (TG2_BODY/4*5);
    if (fseeko(code,(off_t)pos,SEEK_SET)) return TM_IO;
    TextStream s = { .file=code, .compact=true };
    if (!decodeBytes(&s,packet+TG2_HEADER,size-TG2_HEADER) || s.count ||
        (index+1==p->parts && nextChar(&s)!=EOF)) return TM_INVALID;
    return ferror(code) ? TM_IO : TM_OK;
}

TMStatus tg_parse(const uint8_t *packet, size_t size, TGPlan *p, uint32_t *index) {
    if (size<=TG2_HEADER || size>TG2_PACKET || memcmp(packet,"TG2",3) || packet[3]>2)
        return TM_INVALID;
    *p = (TGPlan){ .mode=packet[3] };
    for (unsigned i=0;i<8;i++) p->bytes |= (uint64_t)packet[4+i] << (8*i);
    if (!p->bytes || p->bytes>TG2_MAX) return TM_LIMIT;
    p->parts = tg_parts(tg_text_length(p),p->mode);
    *index = 0;
    for (unsigned i=0;i<4;i++) *index |= (uint32_t)packet[12+i] << (8*i);
    if (size!=tg_size(p,*index)) return TM_INVALID;
    memcpy(p->digits,packet+16,16);
    for (unsigned i=0;i<8*p->mode;i+=8) if (!hexSize(p->digits+i)) return TM_INVALID;
    for (unsigned i=8*p->mode;i<16;i++) if (p->digits[i]) return TM_INVALID;
    memcpy(p->digest,packet+32,32);
    return TM_OK;
}

TMStatus tg_write(FILE *code, const TGPlan *p, const uint8_t *packet, size_t size) {
    TGPlan incoming;
    uint32_t index;
    if (tg_parse(packet,size,&incoming,&index)!=TM_OK || incoming.mode!=p->mode ||
        incoming.bytes!=p->bytes || memcmp(incoming.digits,p->digits,16) ||
        memcmp(incoming.digest,p->digest,32)) return TM_INVALID;
    uint64_t pos = index ? tg_prefix(p->mode) + (uint64_t)index * (TG2_BODY/4*5) : 0;
    if (fseeko(code,(off_t)pos,SEEK_SET)) return TM_IO;
    if (!index) {
        int n = 8*p->mode;
        if (n && fprintf(code,"TC%u.%.*s.",p->mode,n,(const char *)p->digits)!=5+n) return TM_IO;
        if (fputs("TM2.",code)==EOF) return TM_IO;
    }
    TextStream s = { .file=code };
    return encodeBytes(&s,packet+TG2_HEADER,size-TG2_HEADER) && emitGroup(&s) &&
           flushText(&s) && !fflush(code) ? TM_OK : TM_IO;
}

TMStatus tg_verify(FILE *code, const TGPlan *p, TMProgress tick, void *ctx) {
    uint8_t digest[32];
    TMStatus status = tg_hash(code,tg_text_length(p),digest,tick,ctx);
    if (status!=TM_OK) return status;
    return memcmp(digest,p->digest,32) ? TM_INVALID : TM_OK;
}
