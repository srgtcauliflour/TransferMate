#include "Transfer.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static TMStatus publish(FILE *stage, FILE *dst, TMProgress tick, void *ctx) {
    uint8_t block[32768];
    size_t n;
    TMStatus status = TM_OK;
    while ((n = fread(block, 1, sizeof block, stage))) {
        if (tick && !tick(ctx, 0, 0)) { status = TM_CANCELLED; break; }
        if (fwrite(block, 1, n, dst) != n) { status = TM_IO; break; }
    }
    if (ferror(stage) || fflush(dst)) status = TM_IO;
    fclose(stage);
    return status;
}

TMStatus transfer_encode(FILE *src, FILE *dst, const char *name, bool modern,
                         TMProgress tick, void *ctx) {
    if (fseeko(src, 0, SEEK_END)) return TM_IO;
    off_t size = ftello(src);
    if (size < 0 || fseeko(src, 0, SEEK_SET)) return TM_IO;
    if (!modern || (uint64_t)size > CC_TM_CHUNKED_MAX)
        return tm_encode(src, dst, name, tick, ctx);
    FILE *stage = NULL;
    TMStatus status = cc_tm_encode_large(src, &stage, name, tick, ctx);
    return status == TM_OK ? publish(stage, dst, tick, ctx) : status;
}

TMStatus transfer_decode(FILE *src, FILE *dst, TMInfo *info, uint64_t limit,
                         TMProgress tick, void *ctx) {
    // Raw TM1/TM2 need no additional staging copy, even with wrapped text.
    TMInfo baseline;
    rewind(src);
    bool plain = tm_inspect(src, &baseline) == TM_OK;
    rewind(src);
    if (plain) return tm_decode(src, dst, info, limit, tick, ctx);
    FILE *stage = NULL;
    TMStatus status = cc_tm_decode(src, &stage, info, limit, tick, ctx);
    return status == TM_OK ? publish(stage, dst, tick, ctx) : status;
}
