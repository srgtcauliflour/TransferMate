#include "Transfer.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static FILE *scratch(void) {
    char path[]="build/volume-XXXXXX";
    int fd=mkstemp(path);
    assert(fd>=0 && !unlink(path));
    return fdopen(fd,"w+b");
}

static bool cancel(void *ctx, uint64_t pos, uint64_t length) {
    (void)ctx; (void)pos; (void)length;
    return false;
}

static void exercise(uint64_t length, bool patterned) {
    FILE *src=scratch(), *text=scratch(), *received=scratch(), *out=scratch();
    assert(src && text && received && out);
    uint8_t a[65536], b[65536];
    uint32_t x=231;
    for (uint64_t pos=0;pos<length;pos+=sizeof a) {
        for (size_t i=0;i<sizeof a;i++) {
            x^=x<<13; x^=x>>17; x^=x<<5;
            a[i]=patterned ? (uint8_t)(i+pos/1048576) : (uint8_t)x;
        }
        size_t n=length-pos<sizeof a ? length-pos : sizeof a;
        assert(fwrite(a,1,n,src)==n);
    }
    assert(transfer_encode(src,text,"large.bin",patterned,NULL,NULL)==TM_OK);
    TGPlan plan;
    assert(tg_plan(text,&plan,cancel,NULL)==TM_CANCELLED);
    assert(tg_plan(text,&plan,NULL,NULL)==TM_OK);
    assert(plan.mode==(patterned ? (length>CC_TM_MAX ? 2u : 1u) : 0u));
    assert(plan.parts && tg_text_length(&plan)==(uint64_t)ftello(text));
    if (length>GLYPH_MAX && !patterned) assert(plan.bytes>GLYPH_MAX);
    uint8_t *packet=malloc(TG2_PACKET);
    assert(packet && tg_pack(text,&plan,plan.parts,packet)==TM_LIMIT);
    for (uint32_t n=plan.parts;n>0;n--) {
        size_t size=tg_size(&plan,n-1);
        assert(tg_pack(text,&plan,n-1,packet)==TM_OK);
        if (n==plan.parts) {
            assert(tg_write(received,&plan,packet,size-1)==TM_INVALID);
            packet[32]^=1;
            assert(tg_write(received,&plan,packet,size)==TM_INVALID);
            packet[32]^=1;
            packet[15]^=128;
            assert(tg_write(received,&plan,packet,size)==TM_INVALID);
            packet[15]^=128;
            assert(tg_write(received,&plan,packet,size)==TM_OK);
        }
        assert(tg_write(received,&plan,packet,size)==TM_OK);
    }
    free(packet);
    fclose(text);
    assert(tg_verify(received,&plan,cancel,NULL)==TM_CANCELLED);
    assert(tg_verify(received,&plan,NULL,NULL)==TM_OK);
    TMInfo info;
    rewind(received);
    assert(transfer_decode(received,out,&info,length,NULL,NULL)==TM_OK);
    assert(info.size==length && !strcmp(info.name,"large.bin") && (uint64_t)ftello(out)==length);
    rewind(src); rewind(out);
    for (uint64_t pos=0;pos<length;pos+=sizeof a) {
        size_t n=length-pos<sizeof a ? length-pos : sizeof a;
        assert(fread(a,1,n,src)==n && fread(b,1,n,out)==n && !memcmp(a,b,n));
    }
    rewind(received);
    assert(fputc('?',received)!=EOF && tg_verify(received,&plan,NULL,NULL)==TM_INVALID);
    fclose(src); fclose(out); fclose(received);
    printf("PASS TG2 %llu bytes, %u parts, exact file and name\n",(unsigned long long)length,plan.parts);
}
int main(int argc,char **argv) {
    assert(!tg_parts(UINT64_MAX,0) && !tg_parts(5,0));
    assert(tg_parts(4+TG2_BODY/4*5,0)==1 && tg_parts(6+TG2_BODY/4*5,0)==2);
    assert(tg_parts(4+TG2_MAX/4*5,0) && !tg_parts(6+TG2_MAX/4*5,0));
    if (argc==2) exercise(strtoull(argv[1],NULL,10),false);
    else {
        exercise(131072,true);
        exercise(CC_TM_MAX+1,true);
        for (int i=0;i<4;i++) exercise(TG2_BODY+i,false);
        exercise(GLYPH_MAX+17,false);
    }
}
