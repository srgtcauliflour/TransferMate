#pragma once
#include "TMCodec.h"
#include "transfermate.h"

// Only opt in when targeting a TC1-capable installation.
TMStatus transfer_encode(FILE *src, FILE *dst, const char *name, bool modern,
                         TMProgress progress, void *context);
TMStatus transfer_decode(FILE *src, FILE *dst, TMInfo *info, uint64_t limit,
                         TMProgress progress, void *context);
