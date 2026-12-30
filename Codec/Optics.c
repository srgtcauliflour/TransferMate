#include "Optics.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

bool tm_render(const uint8_t *grid, const uint8_t *palette, uint8_t *rgba) {
    const size_t stride = TM_SIDE * 4;
    for (unsigned y=0; y<TM_GRID; y++) {
        uint8_t *line = rgba + 4*y*stride;
        for (unsigned x=0; x<TM_GRID; x++) {
            unsigned ink = *grid++;
            if (ink >= 10) return false;
            for (unsigned i=0; i<4; i++) memcpy(line+16*x+4*i,palette+4*ink,4);
        }
        for (unsigned i=1; i<4; i++) memcpy(line+i*stride,line,stride);
    }
    return true;
}

typedef struct { double x,y; } Point;

// Locate isolated rings in the outer quadrants. A clean, well-framed
// image is the common case. The upstream decoder handles difficult scenes.
static bool rings(const uint8_t *pixels, int w, int h, Point out[4]) {
    int n=w*h, side=w<h?w:h;
    uint8_t *dark=malloc((size_t)n);
    int *queue=malloc((size_t)n*sizeof(int));
    if (!dark || !queue) { free(queue); free(dark); return false; }
    double best[4]={1,1,1,1};
    for (int i=0;i<n;i++) {
        const uint8_t *p=pixels+4*i;
        dark[i]=(p[0]+2*p[1]+p[2]<4*68);
    }
    for (int i=0;i<n;i++) {
        if (!dark[i]) continue;
        int x0=w,y0=h,x1=0,y1=0,tail=1;
        int64_t sx=0,sy=0;
        queue[0]=i;
        dark[i]=0;
        for (int head=0;head<tail;head++) {
            int k=queue[head], x=k%w, y=k/w;
            sx+=x; sy+=y;
            if (x<x0) x0=x;
            if (x>x1) x1=x;
            if (y<y0) y0=y;
            if (y>y1) y1=y;
            if (x && dark[k-1]) { dark[k-1]=0; queue[tail++]=k-1; }
            if (x+1<w && dark[k+1]) { dark[k+1]=0; queue[tail++]=k+1; }
            if (y && dark[k-w]) { dark[k-w]=0; queue[tail++]=k-w; }
            if (y+1<h && dark[k+w]) { dark[k+w]=0; queue[tail++]=k+w; }
        }
        double dx=x1-x0+1,dy=y1-y0+1;
        if (dx<.02*side || dy<.02*side || dx>.16*side || dy>.16*side ||
            dx>1.6*dy || dy>1.6*dx) continue;
        double fill=tail/(dx*dy);
        if (fill<.4 || fill>.91) continue;
        Point c={(double)sx/tail+.5,(double)sy/tail+.5};
        const uint8_t *p=pixels+4*((int)c.y*w+(int)c.x);
        if (p[0]+p[1]+p[2]<460) continue;
        int corner=c.y<h*.5 ? (c.x<w*.5?0:1) : (c.x<w*.5?3:2);
        double score=fabs(fill-.75)+.25*fabs(log(dx/dy))+.6*fabs(log(sqrt(dx*dy)/(.07*side)));
        if (score<best[corner]) { best[corner]=score; out[corner]=c; }
    }
    free(queue); free(dark);
    return best[0]<1 && best[1]<1 && best[2]<1 && best[3]<1;
}

typedef struct {
    const uint8_t *pixels;
    int w,h;
    Point origin,u,v;
    double g,k;
} Plane;

static const uint8_t *sample(const Plane *p, double x, double y) {
    double u=(x-6)*.01, v=(y-6)*.01;
    double z=1+p->g*u+p->k*v;
    if (z<.25) return NULL;
    double a=(p->origin.x+p->u.x*u+p->v.x*v)/z;
    double b=(p->origin.y+p->u.y*u+p->v.y*v)/z;
    if (!(a>=0 && a<p->w && b>=0 && b<p->h)) return NULL;
    return p->pixels+4*((int)b*p->w+(int)a);
}

// Fit a projective transform between the four ring centres. Read only
// the central pixel per cell. The CC1 decoder still checks RS and CRC.
static bool classify(Plane p, Point a, Point b, Point c, Point d, uint8_t *out) {
    double bx=b.x-c.x,by=b.y-c.y,dx=d.x-c.x,dy=d.y-c.y;
    double r=a.x-b.x+c.x-d.x,s=a.y-b.y+c.y-d.y,det=bx*dy-by*dx;
    if (fabs(det)<100) return false;
    p.g=(r*dy-s*dx)/det;
    p.k=(s*bx-r*by)/det;
    p.origin=a;
    p.u=(Point){(1+p.g)*b.x-a.x,(1+p.g)*b.y-a.y};
    p.v=(Point){(1+p.k)*d.x-a.x,(1+p.k)*d.y-a.y};
    const uint8_t *top[8],*bottom[8];
    for (int j=0;j<8;j++) {
        top[j]=sample(&p,21+10*j,10.5);
        bottom[j]=sample(&p,21+10*j,101.5);
        if (!top[j] || !bottom[j]) return false;
    }
    for (int ch=0;ch<3;ch++)
        if (top[1][ch]-top[0][ch]<45 || bottom[1][ch]-bottom[0][ch]<45) return false;
    for (int y=0;y<85;y++) {
        int palette[8][3];
        for (int j=0;j<8;j++) for (int ch=0;ch<3;ch++)
            palette[j][ch]=((87-y)*top[j][ch]+(y+4)*bottom[j][ch]+45)/91;
        for (int x=0;x<96;x++) {
            const uint8_t *q=sample(&p,8.5+x,14.5+y);
            if (!q) return false;
            int best=INT32_MAX,ink=0;
            for (int j=0;j<8;j++) {
                int u=q[0]-palette[j][0], v=q[1]-palette[j][1], w=q[2]-palette[j][2];
                int e=u*u+v*v+w*w;
                if (e<best) { best=e; ink=j; }
            }
            *out++=(uint8_t)ink;
        }
    }
    return true;
}

bool tm_sample(const uint8_t *rgba, size_t w, size_t h, uint8_t *symbols) {
    if (!rgba || !symbols || w<220 || h<220 || w>4096 || h>4096 || w*h>5000000) return false;
    Point pts[4];
    if (!rings(rgba,(int)w,(int)h,pts)) return false;
    Plane p={.pixels=rgba,.w=(int)w,.h=(int)h};
    for (int i=0;i<4;i++)
        if (classify(p,pts[i],pts[(i+1)%4],pts[(i+2)%4],pts[(i+3)%4],symbols)) return true;
    return false;
}
