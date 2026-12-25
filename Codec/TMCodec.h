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
#endif
