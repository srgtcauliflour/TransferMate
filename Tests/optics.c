#include "Optics.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

static uint8_t source[TM_SIDE*TM_SIDE*4], rotated[sizeof source], rendered[sizeof source];
static uint8_t symbols[TM_SYMBOLS], grid[TM_GRID*TM_GRID], palette[40];

int main(void) {
    assert(!tm_sample(NULL,0,0,symbols));
    assert(!tm_sample(source,TM_SIDE,TM_SIDE,symbols));
    assert(!tm_sample(source,SIZE_MAX,TM_SIDE,symbols));
    grid[0]=10;
    assert(!tm_render(grid,palette,rendered));
    assert(fread(palette,1,40,stdin)==40);
    int count=0;
    while (fread(grid,1,sizeof grid,stdin)==sizeof grid) {
        assert(fread(source,1,sizeof source,stdin)==sizeof source);
        assert(tm_render(grid,palette,rendered));
        assert(!memcmp(source,rendered,sizeof source));
        for (int turn=0;turn<4;turn++) {
            assert(tm_sample(source,TM_SIDE,TM_SIDE,symbols));
            for (int y=0;y<85;y++)
                assert(!memcmp(symbols+96*y,grid+TM_GRID*(14+y)+8,96));
            for (int y=0;y<TM_SIDE;y++) for (int x=0;x<TM_SIDE;x++) {
                const uint8_t *p=source+4*(TM_SIDE*y+x);
                uint8_t *q=rotated+4*(TM_SIDE*x+TM_SIDE-1-y);
                for (int c=0;c<3;c++) q[c]=(uint8_t)(p[c]*.94+3);
                q[3]=255;
            }
            memcpy(source,rotated,sizeof source);
        }
        assert(fwrite(symbols,1,sizeof symbols,stdout)==sizeof symbols);
        count++;
    }
    assert(count>0 && feof(stdin));
    return 0;
}
