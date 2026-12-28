#include "transfermate.h"
#include "caulicore.h"
#include <stdlib.h>
#include <string.h>
#include <inttypes.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) {fprintf(stderr,"line %d: %s\n",__LINE__,#x);exit(1);} } while(0)
enum { MB=1048576 };
static unsigned char block[MB], copy[MB];

static void fill(uint64_t i) {
    for (size_t j=0;j<MB;j++) block[j]=(unsigned char)(j+i);
}
static bool cancel(void *context,uint64_t pos,uint64_t size) {
    (void)size;
    if (pos==0) ++*(int *)context;
    return *(int *)context<2 || pos<MB;
}
static void roundtrip(uint64_t size) {
    char path[]="stress-XXXXXX";
    int fd=mkstemp(path);
    CHECK(fd>=0 && !unlink(path));
    FILE *src=fdopen(fd,"w+b"), *code, *out;
    CHECK(src);
    for (uint64_t i=0;i<size;i+=MB) {
        fill(i/MB);
        size_t n=size-i<MB?(size_t)(size-i):MB;
        CHECK(fwrite(block,1,n,src)==n);
    }
    CHECK(cc_tm_encode_large(src,&code,"large.bin",NULL,NULL)==TM_OK);
    fclose(src);
    CHECK(fread(copy,1,4,code)==4 && !memcmp(copy,"TC2.",4));
    TMInfo info;
    CHECK(cc_tm_inspect(code,&info)==TM_OK && info.size==size && !strcmp(info.name,"large.bin"));
    CHECK(cc_tm_decode(code,&out,&info,size-1,NULL,NULL)==TM_LIMIT && !out);
    int phase=0;
    CHECK(cc_tm_decode(code,&out,&info,size,cancel,&phase)==TM_CANCELLED && !out);
    CHECK(cc_tm_decode(code,&out,&info,size,NULL,NULL)==TM_OK);
    CHECK(info.size==size && !strcmp(info.name,"large.bin"));
    for (uint64_t i=0;i<size;i+=MB) {
        fill(i/MB);
        size_t n=size-i<MB?(size_t)(size-i):MB;
        CHECK(fread(copy,1,n,out)==n && !memcmp(block,copy,n));
    }
    CHECK(fgetc(out)==EOF && !ferror(out));
    CHECK(!fseek(code,0,SEEK_END));
    printf("PASS %" PRIu64 " original bytes, %ld TC2 characters\n",size,ftell(code));
    fclose(out);
    fclose(code);
}
/* Recompute the outer checksum so each bad record reaches the inner reader. */
static void malformed(void) {
    fill(0);
    fc_buf packet;
    CHECK(fc_quick(block,MB,NULL,0,&packet)==FC_OK);
    for (int mode=0;mode<5;mode++) {
        FILE *raw=tmpfile(), *code=tmpfile(), *out;
        CHECK(raw && code);
        for (int i=0;i<5;i++) {
            uint32_t len=mode==0 && i==4 ? UINT32_MAX : (uint32_t)packet.size;
            for (int j=0;j<4;j++) fputc((len>>(8*j))&255,raw);
            if (mode==1 && i==4) packet.data[8]^=1;
            CHECK(fwrite(packet.data,1,packet.size-(mode==2 && i==4),raw)==packet.size-(mode==2 && i==4));
            if (mode==1 && i==4) packet.data[8]^=1;
        }
        if (mode==3) fputc(1,raw);
        CHECK(fprintf(code,"TC2.%016x.",5*MB-(mode==4))==21);
        CHECK(tm_encode(raw,code,"bad.bin",NULL,NULL)==TM_OK);
        TMInfo info={123,"unchanged"};
        CHECK(cc_tm_decode(code,&out,&info,5*MB,NULL,NULL)==TM_INVALID && !out);
        CHECK(info.size==123 && !strcmp(info.name,"unchanged"));
        fclose(raw); fclose(code);
    }
    fc_free(&packet);
    FILE *bad=tmpfile();
    TMInfo info;
    CHECK(bad && fputs("TC2.0000001000000001.TM2.",bad)>=0);
    CHECK(cc_tm_inspect(bad,&info)==TM_LIMIT);
    fclose(bad);
}
int main(int argc,char **argv) {
    malformed();
    roundtrip(CC_TM_MAX+1);
    roundtrip(6*MB);
    if (argc==2 && !strcmp(argv[1],"--stress")) roundtrip((UINT64_C(4)<<30)+17);
    return 0;
}
