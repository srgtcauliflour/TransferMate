#include "transfermate.h"
#include "caulicore.h"
#include <stdlib.h>
#include <string.h>

/* TMCodec validates path components. Also reject malformed UTF-8 and C1
   controls before handing a name to a native string API. */
static bool valid_utf8(const char *name) {
    if (!name) return false;
    const unsigned char *p=(const unsigned char *)name;
    while (*p) {
        unsigned c=*p++;
        if (c<128) continue;
        if (c<194 || c>244) return false;
        unsigned n=c<224?1:c<240?2:3;
        unsigned v=c & (63u>>n);
        for (unsigned i=0;i<n;i++) {
            if ((*p & 192)!=128) return false;
            v=(v<<6)|(*p++ & 63);
        }
        if (v<160 || (n==2 && v<2048) || (n==3 && v<65536) ||
            (v>=0xd800 && v<=0xdfff) || v>0x10ffff) return false;
    }
    return true;
}

static TMStatus finish(FILE *file, FILE **result, TMStatus status) {
    if (status==TM_OK && (fflush(file) || fseek(file,0,SEEK_SET))) status=TM_IO;
    if (status==TM_OK) *result=file;
    else fclose(file);
    return status;
}

/* TC1.<eight lowercase hex digits>.TM2...  The TM2 filename and binary
   packet are covered together by TM2's integrity check. */
static TMStatus candidate(FILE *source, FILE *code, const char *name, size_t n,
                          TMProgress tick, void *ctx) {
    uint8_t *data=malloc(n?n:1);
    if (!data) return TM_MEMORY;
    if (fseek(source,0,SEEK_SET) || fread(data,1,n,source)!=n) {
        free(data);
        return TM_IO;
    }
    fc_buf packet;
    int e=fc_adaptive(data,n,NULL,0,1,&packet);
    free(data);
    if (e) return e==FC_MEMORY?TM_MEMORY:TM_INVALID;
    FILE *raw=tmpfile();
    TMStatus status=TM_IO;
    if (raw && fwrite(packet.data,1,packet.size,raw)==packet.size &&
        fprintf(code,"TC1.%08x.",(unsigned)n)==13)
        status=tm_encode(raw,code,name,tick,ctx);
    fc_free(&packet);
    if (raw) fclose(raw);
    return status;
}

TMStatus cc_tm_encode(FILE *source, FILE **result, const char *name,
                      bool supports_tc1, TMProgress tick, void *ctx) {
    *result=NULL;
    if (!valid_utf8(name)) return TM_INVALID;
    FILE *best=tmpfile();
    if (!best) return TM_IO;
    TMStatus status=tm_encode(source,best,name,tick,ctx);
    if (status!=TM_OK || !supports_tc1) return finish(best,result,status);
    /* A failed optional trial must not lose a complete streaming result.
       tm_encode may stop reading early, so measure the source explicitly. */
    long n;
    if (fseek(source,0,SEEK_END) || (n=ftell(source))<0 || n>CC_TM_MAX)
        return finish(best,result,TM_OK);
    if (tick && !tick(ctx,0,(uint64_t)n)) return finish(best,result,TM_CANCELLED);
    FILE *trial=tmpfile();
    if (trial) {
        status=candidate(source,trial,name,(size_t)n,tick,ctx);
        long a=ftell(best), b=ftell(trial);
        if (status==TM_OK && b>=0 && b<a) {
            fclose(best);
            best=trial;
        } else fclose(trial);
        if (status==TM_CANCELLED) return finish(best,result,status);
    }
    return finish(best,result,TM_OK);
}

static int next(FILE *f) {
    int c;
    do c=fgetc(f); while (c==' ' || c=='\n' || c=='\r' || c=='\t');
    return c;
}

/* Position the stream at the inner TM2 or rewind for unchanged TM1/TM2. */
static TMStatus route(FILE *source, bool *wrapped, uint32_t *size) {
    if (fseek(source,0,SEEK_SET)) return TM_IO;
    int c=next(source);
    if (c==0xef && next(source)==0xbb && next(source)==0xbf) c=next(source);
    *wrapped=c=='T' && next(source)=='C';
    if (!*wrapped) return ferror(source)||fseek(source,0,SEEK_SET)?TM_IO:TM_OK;
    if (next(source)!='1' || next(source)!='.') return TM_INVALID;
    *size=0;
    for (int i=0;i<8;i++) {
        c=next(source);
        if (c>='0' && c<='9') c-='0';
        else if (c>='a' && c<='f') c=c-'a'+10;
        else return TM_INVALID;
        *size=(*size<<4)|(unsigned)c;
    }
    if (next(source)!='.') return TM_INVALID;
    if (*size>CC_TM_MAX) return TM_LIMIT;
    fpos_t pos;
    if (fgetpos(source,&pos)) return TM_IO;
    if (next(source)!='T' || next(source)!='M' || next(source)!='2' || next(source)!='.')
        return TM_INVALID;
    return fsetpos(source,&pos)?TM_IO:TM_OK;
}

TMStatus cc_tm_inspect(FILE *source, TMInfo *info) {
    bool wrapped;
    uint32_t size=0;
    TMStatus s=route(source,&wrapped,&size);
    if (s!=TM_OK) return s;
    TMInfo tmp={0};
    s=tm_inspect(source,&tmp);
    if (s!=TM_OK) return s;
    if (!valid_utf8(tmp.name)) return TM_INVALID;
    if (wrapped) {
        if (tmp.size<40 || tmp.size>size+40u) return TM_INVALID;
        tmp.size=size;
    }
    *info=tmp;
    return TM_OK;
}

TMStatus cc_tm_decode(FILE *source, FILE **result, TMInfo *info,
                      uint64_t limit, TMProgress tick, void *ctx) {
    *result=NULL;
    bool wrapped;
    uint32_t size=0;
    TMStatus s=route(source,&wrapped,&size);
    if (s!=TM_OK) return s;
    if (wrapped && size>limit) return TM_LIMIT;
    FILE *stage=tmpfile();
    if (!stage) return TM_IO;
    TMInfo tmp={0};
    s=tm_decode(source,stage,&tmp,wrapped?size+40u:limit,tick,ctx);
    if (s==TM_OK && !valid_utf8(tmp.name)) s=TM_INVALID;
    if (s==TM_OK && wrapped) {
        if (tmp.size<40) return finish(stage,result,TM_INVALID);
        if (tick && !tick(ctx,0,size)) return finish(stage,result,TM_CANCELLED);
        size_t n=(size_t)tmp.size;
        uint8_t *packet=malloc(n);
        if (!packet) return finish(stage,result,TM_MEMORY);
        fc_buf restored={0};
        if (fseek(stage,0,SEEK_SET) || fread(packet,1,n,stage)!=n) s=TM_IO;
        else {
            int e=fc_restore(packet,n,NULL,0,size,&restored);
            if (e==FC_MEMORY) s=TM_MEMORY;
            else if (e || restored.size!=size) s=TM_INVALID;
        }
        free(packet);
        fclose(stage);
        if (s!=TM_OK) { fc_free(&restored); return s; }
        stage=tmpfile();
        if (!stage) { fc_free(&restored); return TM_IO; }
        if (tick && !tick(ctx,size,size)) s=TM_CANCELLED;
        else if (fwrite(restored.data,1,size,stage)!=size) s=TM_IO;
        fc_free(&restored);
        tmp.size=size;
    }
    s=finish(stage,result,s);
    if (s==TM_OK) *info=tmp;
    return s;
}
