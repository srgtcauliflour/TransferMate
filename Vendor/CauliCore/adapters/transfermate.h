#ifndef CAULICORE_TRANSFERMATE_H
#define CAULICORE_TRANSFERMATE_H
#include "TMCodec.h"

/* Experimental. Seekable binary input, stable throughout each call.
   On success the caller owns a rewound temporary file and must fclose it.
   On error *result is NULL. Pass false for unknown or legacy receivers. */
#define CC_TM_MAX (4u * 1024u * 1024u)
TMStatus cc_tm_encode(FILE *source, FILE **result, const char *name,
                      bool supports_tc1, TMProgress tick, void *ctx);
/* Header only. Never export or trust the name before successful decode. */
TMStatus cc_tm_inspect(FILE *source, TMInfo *info);
TMStatus cc_tm_decode(FILE *source, FILE **result, TMInfo *info,
                      uint64_t limit, TMProgress tick, void *ctx);
#endif
