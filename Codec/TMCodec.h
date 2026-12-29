#ifndef TM_CODEC_H
#define TM_CODEC_H
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>

// All streams belong to the caller. Discard the output on any error.
typedef enum { TM_OK, TM_IO, TM_INVALID, TM_CANCELLED, TM_MEMORY, TM_LIMIT } TMStatus;
typedef struct { uint64_t size; char name[1024]; } TMInfo;
typedef bool (*TMProgress)(void *context, uint64_t done, uint64_t total);

TMStatus tm_encode(FILE *source, FILE *output, const char *filename,
                   TMProgress progress, void *context);
// Reads just the header. Treat it as untrusted and rewind before decoding.
TMStatus tm_inspect(FILE *source, TMInfo *info);
TMStatus tm_decode(FILE *source, FILE *output, TMInfo *info, uint64_t limit,
                   TMProgress progress, void *context);
// TG1 carries the selected binary body without Base85 expansion.
#define GLYPH_MAX (16u * 1024u * 1024u + 48u)
size_t glyph_size(size_t codeLength, unsigned mode);
TMStatus glyph_pack(FILE *code, uint8_t *out, size_t size);
TMStatus glyph_unpack(const uint8_t *payload, size_t size, FILE *code);
// TG2 splits the Base85 body into independent groups of 80 CauliGlyph frames.
// All offsets are 64-bit. Only a single group is decoded into memory at once.
#define TG2_MAX (UINT64_C(65) << 30)
enum { TG2_HEADER = 64, TG2_PACKET = 80 * 2260, TG2_BODY = TG2_PACKET - TG2_HEADER };
typedef struct {
    uint64_t bytes;
    uint32_t parts;
    unsigned mode;
    uint8_t digits[16], digest[32];
} TGPlan;
uint32_t tg_parts(uint64_t textLength, unsigned mode);
size_t tg_size(const TGPlan *plan, uint32_t index);
uint64_t tg_text_length(const TGPlan *plan);
TMStatus tg_plan(FILE *code, TGPlan *plan, TMProgress tick, void *context);
TMStatus tg_pack(FILE *code, const TGPlan *plan, uint32_t index, uint8_t *packet);
TMStatus tg_parse(const uint8_t *packet, size_t size, TGPlan *plan, uint32_t *index);
TMStatus tg_write(FILE *code, const TGPlan *plan, const uint8_t *packet, size_t size);
TMStatus tg_verify(FILE *code, const TGPlan *plan, TMProgress tick, void *context);
#endif
