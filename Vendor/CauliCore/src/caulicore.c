#include "caulicore.h"
#include "digest.h"
#include <stdlib.h>
#include <string.h>
#define HEAD 40
#define SLOTS 262144u
#define A 0x9e3779b1u
#define B 0x85ebca77u

void fc_free(fc_buf *b){free(b->data); b->data=NULL; b->size=0;}
const char *fc_error(int e){
    static const char *const msg[]={"ok","invalid or incomplete code","size or width limit exceeded",
      "out of memory","missing or incompatible reference","could not reconstruct verified bytes",
      "too many candidate matches"};
    return e>=0 && e<=FC_SEARCH ? msg[e] : "unknown error";
}
static int allocbuf(fc_buf *b,size_t n){
    b->size=0;b->data=(uint8_t*)malloc(n?n:1);
    if(!b->data)return FC_MEMORY;
    b->size=n;return FC_OK;
}
static uint32_t get32(const uint8_t *p){
    return p[0]|((uint32_t)p[1]<<8)|((uint32_t)p[2]<<16)|((uint32_t)p[3]<<24);
}
static void put32(uint8_t *p,uint32_t v){for(int i=0;i<4;i++)p[i]=(uint8_t)(v>>(8*i));}
static void header(uint8_t *p,int mode,const uint8_t *x,size_t n){
    memcpy(p,"FC1",3);p[3]=(uint8_t)mode;put32(p+4,(uint32_t)n);fc_sha256(x,n,p+8);
}
static int verified(const uint8_t *x,size_t n,const uint8_t *hash){
    uint8_t d[32]; fc_sha256(x,n,d);return !memcmp(d,hash,32);
}
static uint32_t poly(const uint8_t *x,size_t n,uint32_t r){
    uint32_t h=0;while(n)h=h*r+x[--n];return h;
}
int fc_repair(const uint8_t *x,size_t n,size_t w,fc_buf *out){
    *out=(fc_buf){0};
    if(!x && n)return FC_INVALID;
    if(n>FC_MAX || w>n)return FC_LIMIT;
    if(allocbuf(out,48+w))return FC_MEMORY;
    uint8_t *p=out->data;
    header(p,FC_REPAIR,x,n);
    put32(p+40,poly(x,n,A));put32(p+44,poly(x,n,B));
    if(w){
        memcpy(p+48,x,w);
        for(size_t i=w;i<n;i++)p[48+i%w]^=x[i];
    }
    return FC_OK;
}
/* One unknown edit. At candidate s the prefix [0,s) and suffix [s+w,n)
   are copied from opposite ends of the reference. The w missing target
   bytes occupy exactly one slot per parity column. Moving one byte to the
   right alters only positions s and s+w, even for a length-changing edit. */
static int recover(const uint8_t *p,size_t w,const uint8_t *ref,size_t m,uint8_t *x,size_t n){
    if(!ref || w>n || m<n-w)return FC_BASE;
    size_t skip=m-(n-w);
    if(n>w)memcpy(x+w,ref+skip,n-w);
    if(w){
        memcpy(x,p+48,w);
        for(size_t i=w;i<n;i++)x[i%w]^=x[i];
    }
    uint32_t ha=poly(x,n,A),hb=poly(x,n,B),ta=get32(p+40),tb=get32(p+44);
    uint32_t aw=1,bw=1,as=1,bs=1;
    for(size_t i=0;i<w;i++){aw*=A;bw*=B;}
    int tries=0,changed=1;
    for(size_t s=0;;s++){
        if(changed && ha==ta && hb==tb){
            if(++tries>16)return FC_SEARCH;
            if(verified(x,n,p+8))return FC_OK;
        }
        if(s==n-w)break;
        uint8_t old=x[s],v=ref[s];
        changed=old!=v;
        if(changed){
            uint32_t d=(uint32_t)v-old;
            x[s]=v;
            ha+=as*d;hb+=bs*d;
            if(w){
                uint8_t last=x[s+w];
                x[s+w]^=old^v;
                d=(uint32_t)x[s+w]-last;
                ha+=aw*d;hb+=bw*d;
            }
        }
        as*=A;bs*=B;aw*=A;bw*=B;
    }
    return FC_VERIFY;
}

typedef struct {uint8_t *p;size_t at,cap;int full;} writer;
static void emit(writer *z,uint8_t b){
    if(z->at<z->cap)z->p[z->at++]=b;else z->full=1;
}
static void number(writer *z,size_t a){
    while(a>=128){emit(z,(uint8_t)(128|(a&127)));a>>=7;}
    emit(z,(uint8_t)a);
}
static void literal(writer *z,const uint8_t *p,size_t n){
    if(!n)return;
    emit(z,0);number(z,n);
    if(n>z->cap-z->at){z->full=1;return;}
    memcpy(z->p+z->at,p,n);z->at+=n;
}
static uint32_t slot(const uint8_t *p){return (get32(p)*2654435761u)>>14;}
static size_t match(const uint8_t *x,size_t n,const uint8_t *y,size_t m){
    size_t t=0,lim=n<m?n:m;
    while(t<lim && x[t]==y[t])t++;
    return t;
}
/* Greedy LZ references plus a generator for little-endian 32-bit series.
   Only the decoder defines the wire format. Encoders may use other parsers. */
static int recipe(const uint8_t *x,size_t n,const uint8_t *base,size_t m,fc_buf *best){
    size_t start=base?72:40;
    if(best->size<=start+3)return FC_OK;
    uint32_t *tab=(uint32_t*)calloc(base?2*SLOTS:SLOTS,sizeof(*tab));
    if(!tab)return FC_MEMORY;
    writer z={(uint8_t*)malloc(best->size),start,best->size,0};
    if(!z.p){free(tab);return FC_MEMORY;}
    for(size_t j=0;j+4<=m;j++)tab[SLOTS+slot(base+j)]=(uint32_t)j+1;
    size_t lit=0,i=0;
    while(i+4<=n && !z.full){
        uint32_t k=slot(x+i);
        size_t len=0,arg=0;
        uint8_t op=0;
        if(tab[k]){
            size_t j=tab[k]-1;
            len=match(x+i,n-i,x+j,n-j);op=1;arg=i-j;
        }
        /* In-place edits are common. A direct check survives index collisions. */
        if(base && i<m){
            size_t count=match(x+i,n-i,base+i,m-i);
            if(count>len){len=count;arg=i;op=2;}
        }
        if(base && tab[SLOTS+k] && tab[SLOTS+k]-1!=i){
            size_t j=tab[SLOTS+k]-1;
            size_t count=match(x+i,n-i,base+j,m-j);
            if(count>len){len=count;arg=j;op=2;}
        }
        if(i+16<=n && len<16){
            uint32_t a=get32(x+i),step=get32(x+i+4)-a;
            size_t t=8;
            while(t+4<=n-i && get32(x+i+t)==a+step*(uint32_t)(t/4))t+=4;
            if(t>=16){op=3;len=t;}
        }
        if(len<7){tab[k]=(uint32_t)i+1;i++;continue;}
        literal(&z,x+lit,i-lit);emit(&z,op);number(&z,len);
        if(op==3){for(int j=0;j<8;j++)emit(&z,x[i+j]);}
        else number(&z,arg);
        lit=i+len;
        for(;i<lit;i++)if(i+4<=n)tab[slot(x+i)]=(uint32_t)i+1;
    }
    if(!z.full)literal(&z,x+lit,n-lit);
    free(tab);
    if(z.full || z.at>=best->size){free(z.p);return FC_OK;}
    memcpy(z.p,best->data,HEAD);z.p[3]=base?FC_DELTA:FC_RECIPE;
    if(base)fc_sha256(base,m,z.p+HEAD);
    fc_free(best);best->data=z.p;best->size=z.at;return FC_OK;
}
int fc_pack(const uint8_t *x,size_t n,const uint8_t *base,size_t m,fc_buf *out){
    *out=(fc_buf){0};
    if((!x && n)||(!base && m))return FC_INVALID;
    if(n>FC_MAX || m>FC_MAX)return FC_LIMIT;
    if(allocbuf(out,HEAD+n))return FC_MEMORY;
    header(out->data,FC_RAW,x,n);
    if(n)memcpy(out->data+HEAD,x,n);
    int e=recipe(x,n,NULL,0,out);
    if(!e && base)e=recipe(x,n,base,m,out);
    if(e)fc_free(out);
    return e;
}
static int readnum(const uint8_t **p,const uint8_t *end,size_t *dst){
    size_t v=0;
    for(int i=0;i<5 && *p<end;i++){
        unsigned c=*(*p)++;
        if(i==4 && c>1)return 0;
        v|=(size_t)(c&127)<<(i*7);
        if(c<128){if(i && !c)return 0;*dst=v;return 1;}
    }
    return 0;
}
static int run(const uint8_t *p,const uint8_t *end,const uint8_t *base,size_t m,uint8_t *x,size_t n){
    size_t at=0;
    while(p<end){
        int op=*p++;
        size_t len,arg;
        if(!readnum(&p,end,&len)||!len||len>n-at)return FC_INVALID;
        if(op==0){
            if((size_t)(end-p)<len)return FC_INVALID;
            memcpy(x+at,p,len);p+=len;
        }else if(op==1){
            if(!readnum(&p,end,&arg)||!arg||arg>at)return FC_INVALID;
            for(size_t j=0;j<len;j++)x[at+j]=x[at+j-arg];
        }else if(op==2){
            if(!base||!readnum(&p,end,&arg)||arg>m||len>m-arg)return FC_INVALID;
            memcpy(x+at,base+arg,len);
        }else if(op==3){
            if(len<8 || len%4 || end-p<8)return FC_INVALID;
            uint32_t v=get32(p),step=get32(p+4)-v;p+=8;
            for(size_t j=0;j<len;j+=4,v+=step)put32(x+at+j,v);
        }else return FC_INVALID;
        at+=len;
    }
    return at==n?FC_OK:FC_INVALID;
}
int fc_unfilter(int mode,const uint8_t *p,size_t size,uint8_t *x,size_t n);
int fc_restore(const uint8_t *p,size_t sz,const uint8_t *base,size_t m,size_t limit,fc_buf *out){
    *out=(fc_buf){0};
    if(!p||sz<HEAD||memcmp(p,"FC1",3)||p[3]>7||(!base && m))return FC_INVALID;
    size_t n=get32(p+4);
    if(n>limit||n>FC_MAX||sz>FC_MAX+48||m>FC_MAX)return FC_LIMIT;
    int mode=p[3],e=FC_OK;
    if((mode==0 && sz!=n+HEAD)||(mode==3 && (sz<48||sz>48+n)))return FC_INVALID;
    if(mode==2 && (sz<72 || !base || !verified(base,m,p+HEAD)))return FC_BASE;
    if(mode==3 && (!base||m<n-(sz-48)))return FC_BASE;
    if(allocbuf(out,n))return FC_MEMORY;
    if(mode==3)e=recover(p,sz-48,base,m,out->data,n);
    else{
        if(mode==0)memcpy(out->data,p+HEAD,n);
        else if(mode>=4)e=fc_unfilter(mode,p+HEAD,sz-HEAD,out->data,n);
        else e=run(p+(mode==2?72:40),p+sz,mode==2?base:NULL,m,out->data,n);
        if(!e && !verified(out->data,n,p+8))e=FC_VERIFY;
    }
    if(e)fc_free(out);
    return e;
}

static const char abc[]="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
int fc_text(const uint8_t *p,size_t n,fc_buf *out){
    *out=(fc_buf){0};
    if(!p||n<HEAD)return FC_INVALID;
    if(n>FC_MAX+48)return FC_LIMIT;
    if(allocbuf(out,4+(8*n+5)/6))return FC_MEMORY;
    memcpy(out->data,"FC1.",4);
    uint32_t v=0,bits=0;
    size_t j=4;
    for(size_t i=0;i<n;i++){
        v=(v<<8)|p[i];bits+=8;
        while(bits>=6){bits-=6;out->data[j++]=abc[(v>>bits)&63];}
    }
    if(bits)out->data[j]=abc[(v<<(6-bits))&63];
    return FC_OK;
}
int fc_parse(const uint8_t *p,size_t n,fc_buf *out){
    *out=(fc_buf){0};
    if(!p||n<4||memcmp(p,"FC1.",4))return FC_INVALID;
    if(n>2*FC_MAX)return FC_LIMIT;
    if(allocbuf(out,(n-4)/4*3+3))return FC_MEMORY;
    uint32_t v=0,bits=0;
    size_t j=0;
    for(size_t i=4;i<n;i++){
        if(p[i]==' '||p[i]=='\n'||p[i]=='\r'||p[i]=='\t')continue;
        const char *c=strchr(abc,p[i]);
        if(!c||!p[i])goto fail;
        v=(v<<6)|(uint32_t)(c-abc);bits+=6;
        if(bits>=8){bits-=8;out->data[j++]=(uint8_t)(v>>bits);}
    }
    if(bits>=6 || (v&((1u<<bits)-1)) || j<HEAD||j>FC_MAX+48)goto fail;
    out->size=j;return FC_OK;
fail:
    fc_free(out);return FC_INVALID;
}
