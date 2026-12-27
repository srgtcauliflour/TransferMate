#ifndef FC_DIGEST_H
#define FC_DIGEST_H
#include <stddef.h>
#include <stdint.h>
void fc_sha256(const uint8_t *data, size_t len, uint8_t out[32]);
#endif
