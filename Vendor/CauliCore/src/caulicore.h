#ifndef CAULICORE_H
#define CAULICORE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* FC1. Buffers are caller-owned except successful outputs, freed via fc_free.
   A non-NULL base (even for size 0) means a reference is available.
   Pass distinct output variables. On failure no data is returned. */
enum { FC_OK, FC_INVALID, FC_LIMIT, FC_MEMORY, FC_BASE, FC_VERIFY, FC_SEARCH };
enum { FC_RAW, FC_RECIPE, FC_DELTA, FC_REPAIR, FC_Z, FC_D1, FC_D1Z, FC_PREDICT };
#define FC_MAX ((size_t)268435456)
typedef struct { uint8_t *data; size_t size; } fc_buf;
void fc_free(fc_buf *buf);
const char *fc_error(int code);
/* Raw, recipe, optional reference and one ordinary DEFLATE trial. */
int fc_quick(const uint8_t *data,size_t len,const uint8_t *base,size_t base_len,fc_buf *out);
int fc_adaptive(const uint8_t *data,size_t len,const uint8_t *base,size_t base_len,int dictionary,fc_buf *out);
int fc_pack(const uint8_t *data, size_t len, const uint8_t *base, size_t base_len, fc_buf *out);
int fc_repair(const uint8_t *data, size_t len, size_t width, fc_buf *out);
int fc_restore(const uint8_t *code, size_t size, const uint8_t *base, size_t base_len,
               size_t max_output, fc_buf *out);
int fc_text(const uint8_t *code, size_t size, fc_buf *out);
int fc_parse(const uint8_t *text, size_t size, fc_buf *out);
#ifdef __cplusplus
}
#endif
#endif
