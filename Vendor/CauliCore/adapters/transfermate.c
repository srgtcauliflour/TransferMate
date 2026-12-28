#include "transfermate.h"
#include "caulicore.h"
#include <inttypes.h>
#include <sys/types.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>

/* Large jobs may need a disk-backed staging directory. */
static FILE *temporary(void) {
    const char *dir=getenv("TMPDIR");
    if (!dir || !*dir) return tmpfile();
    size_t n=strlen(dir)+sizeof "/caulicore-XXXXXX";
    char *path=malloc(n);
    if (!path) return NULL;
    snprintf(path,n,"%s/caulicore-XXXXXX",dir);
    int fd=mkstemp(path);
    FILE *file=NULL;
    if (fd>=0) {
        if (!unlink(path)) file=fdopen(fd,"w+b");
        if (!file) close(fd);
    }
    free(path);
    return file;
}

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
    FILE *raw=temporary();
    TMStatus status=TM_IO;
    if (raw && fwrite(packet.data,1,packet.size,raw)==packet.size &&
        fprintf(code,"TC1.%08x.",(unsigned)n)==13)
        status=tm_encode(raw,code,name,tick,ctx);
    fc_free(&packet);
    if (raw) fclose(raw);
    return status;
}

/* Each TC2 record is a little-endian packet length and one complete FC1.
   The enclosing TM2 checksum binds the filename, packet order and lengths. */
enum { CHUNK=1024*1024 };

static uint64_t packed_limit(uint64_t size) {
    return size+44*((size+CHUNK-1)/CHUNK);
}

static TMStatus pack_chunks(FILE *source, FILE *raw, uint64_t size,
                            TMProgress tick, void *ctx) {
    if (fseeko(source,0,SEEK_SET)) return TM_IO;
    uint8_t *data=malloc(CHUNK);
    if (!data) return TM_MEMORY;
    TMStatus status=TM_OK;
    for (uint64_t pos=0;pos<size;pos+=CHUNK) {
        if (tick && !tick(ctx,pos,size)) { status=TM_CANCELLED; break; }
        size_t n=size-pos<CHUNK?(size_t)(size-pos):CHUNK;
        if (fread(data,1,n,source)!=n) { status=TM_IO; break; }
        fc_buf packet;
        int e=fc_quick(data,n,NULL,0,&packet);
        if (e) { status=e==FC_MEMORY?TM_MEMORY:TM_INVALID; break; }
        uint8_t prefix[4];
        for (int i=0;i<4;i++) prefix[i]=(uint8_t)(packet.size>>(8*i));
        if (fwrite(prefix,1,4,raw)!=4 ||
            fwrite(packet.data,1,packet.size,raw)!=packet.size) status=TM_IO;
        fc_free(&packet);
        if (status!=TM_OK) break;
    }
    free(data);
    if (status==TM_OK && (fgetc(source)!=EOF || ferror(source))) return TM_IO;
    return status;
}

static TMStatus unpack_chunks(FILE *raw, FILE *out, uint64_t size,
                              TMProgress tick, void *ctx) {
    if (fseeko(raw,0,SEEK_SET)) return TM_IO;
    uint8_t *packet=malloc(CHUNK+40);
    if (!packet) return TM_MEMORY;
    TMStatus status=TM_OK;
    for (uint64_t pos=0;pos<size;pos+=CHUNK) {
        if (tick && !tick(ctx,pos,size)) { status=TM_CANCELLED; break; }
        size_t n=size-pos<CHUNK?(size_t)(size-pos):CHUNK;
        uint8_t prefix[4];
        if (fread(prefix,1,4,raw)!=4) { status=ferror(raw)?TM_IO:TM_INVALID; break; }
        uint32_t length=0;
        for (int i=0;i<4;i++) length|=(uint32_t)prefix[i]<<(8*i);
        if (length<40 || length>n+40) { status=TM_INVALID; break; }
        if (fread(packet,1,length,raw)!=length) { status=ferror(raw)?TM_IO:TM_INVALID; break; }
        fc_buf decoded;
        int e=fc_restore(packet,length,NULL,0,n,&decoded);
        if (e) { status=e==FC_MEMORY?TM_MEMORY:TM_INVALID; break; }
        if (decoded.size!=n) status=TM_INVALID;
        else if (fwrite(decoded.data,1,n,out)!=n) status=TM_IO;
        fc_free(&decoded);
        if (status!=TM_OK) break;
    }
    free(packet);
    if (status==TM_OK && fgetc(raw)!=EOF) return TM_INVALID;
    return ferror(raw)?TM_IO:status;
}

static TMStatus large_candidate(FILE *source, FILE *code, const char *name,
                                uint64_t size, TMProgress tick, void *ctx) {
    FILE *raw=temporary();
    if (!raw) return TM_IO;
    TMStatus s=pack_chunks(source,raw,size,tick,ctx);
    if (s==TM_OK) {
        if (fprintf(code,"TC2.%016" PRIx64 ".",size)!=21) s=TM_IO;
        else s=tm_encode(raw,code,name,tick,ctx);
    }
    fclose(raw);
    return s;
}

static TMStatus encode(FILE *source, FILE **result, const char *name,
                       int version, TMProgress tick, void *ctx) {
    *result=NULL;
    if (!valid_utf8(name)) return TM_INVALID;
    FILE *best=temporary();
    if (!best) return TM_IO;
    TMStatus status=tm_encode(source,best,name,tick,ctx);
    if (status!=TM_OK || !version) return finish(best,result,status);
    /* A failed optional trial must not lose a complete streaming result.
       tm_encode may stop reading early, so measure the source explicitly. */
    off_t n;
    if (fseeko(source,0,SEEK_END) || (n=ftello(source))<0 ||
        (uint64_t)n>(version==2?CC_TM_CHUNKED_MAX:CC_TM_MAX))
        return finish(best,result,TM_OK);
    if (tick && !tick(ctx,0,(uint64_t)n)) return finish(best,result,TM_CANCELLED);
    FILE *trial=temporary();
    if (trial) {
        status=n>CC_TM_MAX ? large_candidate(source,trial,name,(uint64_t)n,tick,ctx)
                           : candidate(source,trial,name,(size_t)n,tick,ctx);
        off_t a=ftello(best), b=ftello(trial);
        if (status==TM_OK && b>=0 && b<a) {
            fclose(best);
            best=trial;
        } else fclose(trial);
        if (status==TM_CANCELLED) return finish(best,result,status);
    }
    return finish(best,result,TM_OK);
}

TMStatus cc_tm_encode(FILE *source, FILE **result, const char *name,
                      bool supports_tc1, TMProgress tick, void *ctx) {
    return encode(source,result,name,supports_tc1?1:0,tick,ctx);
}

TMStatus cc_tm_encode_large(FILE *source, FILE **result, const char *name,
                            TMProgress tick, void *ctx) {
    return encode(source,result,name,2,tick,ctx);
}

static int next(FILE *f) {
    int c;
    do c=fgetc(f); while (c==' ' || c=='\n' || c=='\r' || c=='\t');
    return c;
}

/* Position the stream at the inner TM2 or rewind for unchanged TM1/TM2. */
static TMStatus route(FILE *source, int *wrapped, uint64_t *size) {
    if (fseek(source,0,SEEK_SET)) return TM_IO;
    int c=next(source);
    if (c==0xef && next(source)==0xbb && next(source)==0xbf) c=next(source);
    *wrapped=c=='T' && next(source)=='C';
    if (!*wrapped) return ferror(source)||fseek(source,0,SEEK_SET)?TM_IO:TM_OK;
    *wrapped=next(source)-'0';
    if ((*wrapped!=1 && *wrapped!=2) || next(source)!='.') return TM_INVALID;
    *size=0;
    for (int i=0;i<8*(*wrapped);i++) {
        c=next(source);
        if (c>='0' && c<='9') c-='0';
        else if (c>='a' && c<='f') c=c-'a'+10;
        else return TM_INVALID;
        *size=(*size<<4)|(unsigned)c;
    }
    if (next(source)!='.') return TM_INVALID;
    if (*size>(*wrapped==2?CC_TM_CHUNKED_MAX:CC_TM_MAX)) return TM_LIMIT;
    if (*wrapped==2 && *size<=CC_TM_MAX) return TM_INVALID;
    fpos_t pos;
    if (fgetpos(source,&pos)) return TM_IO;
    if (next(source)!='T' || next(source)!='M' || next(source)!='2' || next(source)!='.')
        return TM_INVALID;
    return fsetpos(source,&pos)?TM_IO:TM_OK;
}

TMStatus cc_tm_inspect(FILE *source, TMInfo *info) {
    int wrapped;
    uint64_t size=0;
    TMStatus s=route(source,&wrapped,&size);
    if (s!=TM_OK) return s;
    TMInfo tmp={0};
    s=tm_inspect(source,&tmp);
    if (s!=TM_OK) return s;
    if (!valid_utf8(tmp.name)) return TM_INVALID;
    if (wrapped) {
        uint64_t min=wrapped==2?44*((size+CHUNK-1)/CHUNK):40;
        if (tmp.size<min || tmp.size>(wrapped==2?packed_limit(size):size+40)) return TM_INVALID;
        tmp.size=size;
    }
    *info=tmp;
    return TM_OK;
}

TMStatus cc_tm_decode(FILE *source, FILE **result, TMInfo *info,
                      uint64_t limit, TMProgress tick, void *ctx) {
    *result=NULL;
    int wrapped;
    uint64_t size=0;
    TMStatus s=route(source,&wrapped,&size);
    if (s!=TM_OK) return s;
    if (wrapped && size>limit) return TM_LIMIT;
    FILE *stage=temporary();
    if (!stage) return TM_IO;
    TMInfo tmp={0};
    uint64_t cap=wrapped==2?packed_limit(size):wrapped?size+40:limit;
    s=tm_decode(source,stage,&tmp,cap,tick,ctx);
    if (s==TM_OK && !valid_utf8(tmp.name)) s=TM_INVALID;
    if (s==TM_OK && wrapped==2) {
        FILE *out=temporary();
        if (!out) return finish(stage,result,TM_IO);
        s=unpack_chunks(stage,out,size,tick,ctx);
        fclose(stage);
        stage=out;
        tmp.size=size;
    } else if (s==TM_OK && wrapped) {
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
        stage=temporary();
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
