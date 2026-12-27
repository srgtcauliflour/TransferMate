#include "transfermate.h"
#include "caulicore.h"
#include <stdlib.h>
#include <string.h>
#define CHECK(x) do { if (!(x)) {fprintf(stderr,"line %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static FILE *stream(const void *p, size_t n) {
    FILE *f=tmpfile();
    CHECK(f && fwrite(p,1,n,f)==n);
    rewind(f);
    return f;
}
static long length(FILE *f) {
    CHECK(!fseek(f,0,SEEK_END));
    long n=ftell(f);
    CHECK(n>=0);
    rewind(f);
    return n;
}
static void same(FILE *f, const void *p, size_t n) {
    CHECK(ftell(f)==0 && length(f)==(long)n);
    unsigned char *v=malloc(n+1);
    CHECK(v && fread(v,1,n,f)==n && !memcmp(v,p,n));
    free(v);
    rewind(f);
}
static bool stop(void *ctx, uint64_t done, uint64_t total) {
    (void)done; (void)total;
    return --*(int *)ctx>0;
}
static void rejected(FILE *code, uint64_t limit, TMStatus expected) {
    FILE *out=code;
    TMInfo info={123,"unchanged"};
    CHECK(cc_tm_decode(code,&out,&info,limit,NULL,NULL)==expected);
    CHECK(!out && info.size==123 && !strcmp(info.name,"unchanged"));
}
static void check_file(const char *name, const unsigned char *x, size_t n, int expect) {
    FILE *src=stream(x,n), *legacy=tmpfile(), *code, *out;
    CHECK(legacy && tm_encode(src,legacy,name,NULL,NULL)==TM_OK);
    long plain=length(legacy);
    unsigned char *v=malloc((size_t)plain+1);
    CHECK(v && fread(v,1,plain,legacy)==(size_t)plain);
    CHECK(cc_tm_encode(src,&code,name,false,NULL,NULL)==TM_OK);
    same(code,v,plain);
    fclose(code);
    CHECK(cc_tm_encode(src,&code,name,true,NULL,NULL)==TM_OK);
    long selected=length(code);
    CHECK(selected<=plain);
    bool wrapped=selected<plain;
    if (expect>=0) CHECK(wrapped==expect);
    if (!wrapped) same(code,v,plain);
    else {
        TMInfo old;
        CHECK(tm_inspect(code,&old)==TM_INVALID);
        rewind(code);
        CHECK(fread(v,1,4,code)==4 && !memcmp(v,"TC1.",4));
    }
    TMInfo meta,info;
    CHECK(cc_tm_inspect(code,&meta)==TM_OK && meta.size==n && !strcmp(meta.name,name));
    CHECK(cc_tm_decode(code,&out,&info,n,NULL,NULL)==TM_OK);
    CHECK(info.size==n && !strcmp(info.name,name));
    same(out,x,n);
    fclose(out);
    if (n) rejected(code,n-1,TM_LIMIT);
    /* Corrupt the filename field of a known, small TM2 header. */
    if (!strcmp(name,"tiny.bin")) {
        CHECK(!fseek(code,9,SEEK_SET));
        int old=fgetc(code);
        CHECK(!fseek(code,9,SEEK_SET));
        fputc(old=='B'?'C':'B',code);
        rejected(code,UINT64_MAX,TM_INVALID);
        CHECK(!fseek(code,9,SEEK_SET));
        fputc(old,code);
    }
    printf("%s %zu bytes, TM2 %ld, selected %ld (%s)\n",name,n,plain,selected,wrapped?"TC1":"TM2");
    if (wrapped) {
        int count=2;
        CHECK(cc_tm_decode(code,&out,&info,n,stop,&count)==TM_CANCELLED && !out);
        count=2;
        CHECK(cc_tm_encode(src,&out,name,true,stop,&count)==TM_CANCELLED && !out);
        FILE *spaced=tmpfile();
        CHECK(spaced);
        fputs("\xef\xbb\xbf",spaced);
        rewind(code);
        for (int c;(c=fgetc(code))!=EOF;) {fputc(c,spaced);fputs(" \r\n",spaced);}
        CHECK(cc_tm_decode(spaced,&out,&info,n,NULL,NULL)==TM_OK);
        same(out,x,n); fclose(out); fclose(spaced);
        CHECK(!fseek(code,11,SEEK_SET));
        int c=fgetc(code);
        CHECK(!fseek(code,11,SEEK_SET));
        fputc(c=='0'?'1':'0',code);
        rejected(code,UINT64_MAX,n==CC_TM_MAX?TM_LIMIT:TM_INVALID);
        CHECK(!fseek(code,11,SEEK_SET)); fputc(c,code);
    }
    CHECK(!fseek(code,selected-7,SEEK_SET));
    int c=fgetc(code);
    CHECK(!fseek(code,selected-7,SEEK_SET));
    fputc(c=='A'?'B':'A',code);
    rejected(code,UINT64_MAX,TM_INVALID);
    free(v); fclose(src); fclose(legacy); fclose(code);
}

int main(int argc, char **argv) {
    unsigned char *x=malloc(CC_TM_MAX+1);
    CHECK(x);
    for (size_t i=0;i<=CC_TM_MAX;i++) x[i]=(unsigned char)i;
    check_file("empty",x,0,0);
    check_file("tiny.bin",x,1,0);
    check_file("ramp.bin",x,131072,1);
    check_file("caf\xc3\xa9 \xf0\x9f\xa6\x98.dat",x,131072,1);
    check_file("boundary.bin",x,CC_TM_MAX,-1);
    check_file("large.bin",x,CC_TM_MAX+1,0);
    fc_buf packet;
    CHECK(fc_adaptive(x,131072,NULL,0,1,&packet)==FC_OK);
    check_file("intentional.ccore",packet.data,packet.size,-1);
    packet.data[8]^=1;
    FILE *raw=stream(packet.data,packet.size), *bad=tmpfile(), *out;
    CHECK(bad && fputs("TC1.00020000.",bad)>=0 && tm_encode(raw,bad,"good.bin",NULL,NULL)==TM_OK);
    rejected(bad,UINT64_MAX,TM_INVALID);
    fclose(raw); fclose(bad); fc_free(&packet);
    const char *legacy="TM1.FAloZWxsby50eHQAQmVhbSBtZSB1cCwgU2NvdHR5IQqhzfUUDJqiSbm5xuoBo0Zw";
    FILE *src=stream(legacy,strlen(legacy));
    TMInfo info;
    CHECK(cc_tm_decode(src,&out,&info,20,NULL,NULL)==TM_OK && !strcmp(info.name,"hello.txt"));
    same(out,"Beam me up, Scotty!\n",20);
    fclose(out);
    const char *names[]={"../escape","a:b","a\\b","..","\xc0\x80","\xed\xa0\x80","\xf4\x90\x80\x80","\xe2"};
    for (size_t i=0;i<sizeof names/sizeof *names;i++)
        CHECK(cc_tm_encode(src,&out,names[i],true,NULL,NULL)==TM_INVALID && !out);
    fclose(src);
    const char *invalid[]={"","TC2.","TC1.0000000z.TM2.","TC1.00000001.TM1.","TC1.00000000.TM2.","FC1.abc"};
    for (size_t i=0;i<sizeof invalid/sizeof *invalid;i++) {
        bad=stream(invalid[i],strlen(invalid[i]));
        rejected(bad,UINT64_MAX,TM_INVALID); fclose(bad);
    }
    bad=stream("TC1.00400001.",13);
    rejected(bad,UINT64_MAX,TM_LIMIT); fclose(bad);
    for (int i=1;i<argc;i++) {
        FILE *f=fopen(argv[i],"rb");
        CHECK(f);
        size_t n=fread(x,1,CC_TM_MAX+1,f);
        CHECK(feof(f) && !ferror(f));
        const char *name=strrchr(argv[i],'/');
        check_file(name?name+1:argv[i],x,n,-1);
        fclose(f);
    }
    free(x);
    puts("PASS TransferMate adapter");
}
