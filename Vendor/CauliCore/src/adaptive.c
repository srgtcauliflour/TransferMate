#include "caulicore.h"
#include "d1.h"
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

#define TOKENS (sizeof(d1)/sizeof(d1[0]))
/* Compile an index by first byte. Longer matches win, lower token breaks ties. */
static size_t encode_words(const uint8_t *x,size_t n,uint8_t *y){
    int first[128]={0},next[TOKENS];
    size_t sizes[TOKENS],j=0;
    for(int i=(int)TOKENS-1;i>=0;i--){
        unsigned c=(unsigned char)d1[i][0];
        next[i]=first[c];first[c]=i+1;sizes[i]=strlen(d1[i]);
    }
    for(size_t i=0;i<n;){
        if(x[i]>=128){y[j++]=255;y[j++]=x[i++];continue;}
        size_t best=0;int word=0;
        for(int k=first[x[i]]-1;k>=0;k=next[k]-1){
            size_t count=sizes[k];
            if(count>best && count<=n-i && !memcmp(x+i,d1[k],count)){
                best=count;word=k;
            }
        }
        if(best){y[j++]=(uint8_t)(128+word);i+=best;}
        else y[j++]=x[i++];
    }
    return j;
}
static int expand(const uint8_t *x,size_t n,uint8_t *y,size_t m){
    size_t j=0;
    for(size_t i=0;i<n;i++){
        if(j>=m)return FC_INVALID;
        unsigned c=x[i];
        if(c<128)y[j++]=(uint8_t)c;
        else if(c==255){
            if(++i>=n || x[i]<128)return FC_INVALID;
            y[j++]=x[i];
        }else{
            if(c-128>=TOKENS)return FC_INVALID;
            const char *s=d1[c-128];size_t length=strlen(s);
            if(length>m-j)return FC_INVALID;
            memcpy(y+j,s,length);j+=length;
        }
    }
    return j==m?FC_OK:FC_INVALID;
}
static void attempt(fc_buf *best,int mode,const uint8_t *x,size_t n,int step){
    size_t offset=step?41:40;
    if(best->size<=offset+1)return;
    uint8_t *temp=malloc(best->size);
    if(!temp)return;
    uLongf count=(uLongf)(best->size-offset-1);
    if(compress2(temp+offset,&count,x,(uLong)n,6)==Z_OK){
        memcpy(temp,best->data,40);temp[3]=(uint8_t)mode;
        if(step)temp[40]=(uint8_t)step;
        fc_free(best);best->data=temp;best->size=offset+count;
    }else free(temp);
}
int fc_quick(const uint8_t *x,size_t n,const uint8_t *base,size_t m,fc_buf *out){
    int e=fc_pack(x,n,base,m,out);
    if(!e && n)attempt(out,FC_Z,x,n,0);
    return e;
}
int fc_adaptive(const uint8_t *x,size_t n,const uint8_t *base,size_t m,int dictionary,fc_buf *out){
    int e=fc_quick(x,n,base,m,out);
    if(e || !n)return e;
    uint8_t *tmp=malloc(dictionary?2*n:n);
    if(!tmp)return FC_OK; /* Smaller alternatives are optional. */
    for(int stride=1;stride<=4;stride*=2){
        if(n<=(size_t)stride)break;
        for(size_t i=0;i<n;i++)tmp[i]=(uint8_t)(x[i]-(i<(size_t)stride?0:x[i-stride]));
        attempt(out,FC_PREDICT,tmp,n,stride);
    }
    if(dictionary){
        size_t size=encode_words(x,n,tmp);
        if(size+40<out->size){
            out->data[3]=FC_D1;memcpy(out->data+40,tmp,size);out->size=40+size;
        }
        attempt(out,FC_D1Z,tmp,size,0);
    }
    free(tmp);return FC_OK;
}
/* Called after the framing and output bounds have been checked. */
int fc_unfilter(int mode,const uint8_t *p,size_t size,uint8_t *x,size_t n){
    if(mode==FC_D1)return expand(p,size,x,n);
    size_t stride=0;
    if(mode==FC_PREDICT){
        if(!size || (*p!=1 && *p!=2 && *p!=4))return FC_INVALID;
        stride=*p++;size--;
    }
    uLongf cap=(uLongf)(mode==FC_D1Z?2*n:n);
    uLong used=(uLong)size;
    uint8_t *tmp=mode==FC_D1Z?malloc(cap?cap:1):x;
    if(!tmp)return FC_MEMORY;
    int e=FC_INVALID;
    if(uncompress2(tmp,&cap,p,&used)==Z_OK && used==size){
        if(mode==FC_D1Z)e=expand(tmp,cap,x,n);
        else if(cap==n){
            if(stride)for(size_t i=stride;i<n;i++)x[i]=(uint8_t)(x[i]+x[i-stride]);
            e=FC_OK;
        }
    }
    if(tmp!=x)free(tmp);
    return e;
}
