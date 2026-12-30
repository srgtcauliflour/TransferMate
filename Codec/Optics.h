#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

// CC1 depth 3. The palette comes from the installed CauliGlyph revision.
enum { TM_GRID = 112, TM_SYMBOLS = 96 * 85, TM_SIDE = TM_GRID * 4 };
bool tm_render(const uint8_t *grid, const uint8_t *palette, uint8_t *rgba);
// Input can be either packed RGBA or BGRA. The observed calibration strips
// and the data cells always have the same channel ordering.
bool tm_sample(const uint8_t *rgba, size_t width, size_t height, uint8_t *symbols);
