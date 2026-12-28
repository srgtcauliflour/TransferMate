#include "Transfer.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>

static void exercise(size_t size, bool ramp, bool modern, unsigned mode) {
    FILE *source=tmpfile(), *text=tmpfile(), *roundtrip=tmpfile(), *out=tmpfile();
    assert(source && text && roundtrip && out);
    uint32_t seed=13;
    for (size_t i=0;i<size;i++) {
        seed ^= seed<<13; seed ^= seed>>17; seed ^= seed<<5;
        fputc((int)(ramp ? (i+i/1048576)%256 : seed&255),source);
    }
    assert(transfer_encode(source,text,"demo.bin",modern,NULL,NULL)==TM_OK);
    long n=ftell(text);
    assert(n>0);
    rewind(text);
    char magic[4];
    assert(fread(magic,1,4,text)==4 && !memcmp(magic,mode==2?"TC2.":mode?"TC1.":"TM2.",4));
    rewind(text);
    size_t len=glyph_size((size_t)n,mode);
    assert(len && len <= (size_t)n);
    uint8_t *payload=malloc(len);
    assert(payload && glyph_pack(text,payload,len)==TM_OK);
    assert(glyph_unpack(payload,len,roundtrip)==TM_OK && ftell(roundtrip)==n);
    rewind(text); rewind(roundtrip);
    for (long i=0;i<n;i++) assert(fgetc(text)==fgetc(roundtrip));
    TMInfo info;
    assert(cc_tm_inspect(roundtrip,&info)==TM_OK && info.size==size);
    rewind(roundtrip);
    assert(transfer_decode(roundtrip,out,&info,size,NULL,NULL)==TM_OK);
    assert(!strcmp(info.name,"demo.bin") && (size_t)ftell(out)==size);
    rewind(source); rewind(out);
    for (size_t i=0;i<size;i++) assert(fgetc(source)==fgetc(out));
    if (mode || size==9001) {
        FILE *fixture=fopen(mode==2?"build/chunked.bin":mode?"build/compact.bin":"build/multi.bin","wb");
        assert(fixture && fwrite(payload,1,len,fixture)==len);
        fclose(fixture);
    }
    payload[0]='Z';
    assert(glyph_unpack(payload,len,out)==TM_INVALID);
    free(payload);
    fclose(source); fclose(text); fclose(roundtrip); fclose(out);
}
int main(void) {
    for(size_t i=0;i<12;i++) exercise(i,false,true,false);
    exercise(9001,false,true,false);
    exercise(131072,true,false,false);
    exercise(131072,true,true,true);
    exercise(CC_TM_MAX+1,true,true,2);
    assert(!glyph_size(0,true) && !glyph_size(2*GLYPH_MAX,false));
    puts("PASS TG1 framing, TC1 and TC2 selection, fallback, large input and restoration");
}
