#include "Transfer.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// iOS cannot rely on write access to /tmp. Use private, anonymous files
// in the app sandbox, inheriting the app's data protection.
static FILE *private_stage(void) {
    const char *dir = getenv("TMPDIR");
#ifdef __APPLE__
    if (!dir || !*dir) return NULL;
#else
    if (!dir || !*dir) dir = "/tmp";
#endif
    char name[4096];
    int n = snprintf(name, sizeof name, "%s/tmp-transfer-XXXXXX", dir);
    if (n < 0 || (size_t)n >= sizeof name) return NULL;
    int fd = mkstemp(name);
    if (fd < 0) return NULL;
    if (unlink(name)) { close(fd); return NULL; }
    FILE *stream = fdopen(fd, "w+b");
    if (!stream) close(fd);
    return stream;
}
#define tmpfile private_stage
#include "../Vendor/CauliCore/adapters/transfermate.c"
#undef tmpfile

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
    if (!modern || size > CC_TM_MAX)
        return tm_encode(src, dst, name, tick, ctx);
    FILE *stage = NULL;
    TMStatus status = cc_tm_encode(src, &stage, name, true, tick, ctx);
    return status == TM_OK ? publish(stage, dst, tick, ctx) : status;
}

TMStatus transfer_decode(FILE *src, FILE *dst, TMInfo *info, uint64_t limit,
                         TMProgress tick, void *ctx) {
    // TC1 is bounded. Preserve the direct streaming route for large TM1/TM2.
    if (limit > CC_TM_MAX) return tm_decode(src, dst, info, limit, tick, ctx);
    FILE *stage = NULL;
    TMStatus status = cc_tm_decode(src, &stage, info, limit, tick, ctx);
    return status == TM_OK ? publish(stage, dst, tick, ctx) : status;
}
