(function(root, factory) {
  'use strict';
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.CauliGlyph = factory();
})(globalThis, function() {
'use strict';
const MAX=16*1024*1024+48;
const u32=(p,i)=>(p[i]|p[i+1]<<8|p[i+2]<<16|p[i+3]<<24)>>>0;
function put(p,i,v){for(let j=0;j<4;j++)p[i+j]=v>>>(j*8)}
function check(ok,msg='Invalid optical frame.'){if(!ok)throw Error(msg)}
async function sha(p){
  check(globalThis.crypto?.subtle,'Web Crypto is required.');
  return new Uint8Array(await crypto.subtle.digest('SHA-256',p));
}
const equal=(x,y)=>x.length===y.length && x.every((v,i)=>v===y[i]);
// CauliGlyph optical v1. No dependency on the DOM. Symbols use RGB, input uses RGBA.
const ink=[[28,33,57],[239,239,227],[22,211,217],[233,47,65],
           [43,65,230],[241,213,37],[209,48,206],[42,207,66]];
const cells=112;
function capacity(depth){check([1,2,3].includes(depth));return depth*764-32}
function crc(a){
  let v=-1;for(const c of a){v^=c;for(let i=0;i<8;i++)v=(v>>>1)^((v&1)?0xedb88320:0)}
  return (~v)>>>0;
}
// Systematic Reed-Solomon (255,191), roots alpha^0 .. alpha^63 over GF(256).
const ex=new Uint8Array(510),lg=new Uint8Array(256);
for(let i=0,v=1;i<255;i++){ex[i]=ex[i+255]=v;lg[v]=i;v<<=1;if(v&256)v^=285}
const times=(a,b)=>a&&b?ex[lg[a]+lg[b]]:0;
const inv=a=>{check(a);return ex[255-lg[a]]};
const generator=[1];
for(let i=0;i<64;i++){
  generator.push(0);
  for(let j=i+1;j>=1;j--)generator[j]^=times(generator[j-1],ex[i]);
}
function protect(data){
  const w=new Uint8Array(255);w.set(data);
  for(let i=0;i<191;i++){
    const v=w[i];for(let k=1;k<=64;k++)w[i+k]^=times(v,generator[k]);
  }
  w.set(data);return w;
}
function syndromes(w){
  const s=new Uint8Array(64);
  for(let i=0;i<64;i++){let v=0;for(const a of w)v=times(v,ex[i])^a;s[i]=v}
  return s;
}
function correct(w){
  const s=syndromes(w);
  if(!s.some(Boolean))return 0;
  // Berlekamp-Massey, followed by root search and a Vandermonde solve.
  let c=new Uint8Array(65),b=new Uint8Array(65),l=0,m=1,last=1;
  c[0]=b[0]=1;
  for(let n=0;n<64;n++){
    let d=s[n];for(let i=1;i<=l;i++)d^=times(c[i],s[n-i]);
    if(!d){m++;continue}
    const old=c.slice(),k=times(d,inv(last));
    for(let i=m;i<=64;i++)c[i]^=times(k,b[i-m]);
    if(2*l<=n){l=n+1-l;b=old;last=d;m=1}else m++;
  }
  check(l&&l<=32);
  const pos=[];
  for(let i=0;i<255;i++){
    let v=0;for(let j=l;j>=0;j--)v=times(v,ex[i+1])^c[j];
    if(!v)pos.push(i);
  }
  check(pos.length===l);
  const mat=Array.from({length:l},(_,r)=>[...pos.map(i=>ex[((254-i)*r)%255]),s[r]]);
  for(let j=0;j<l;j++){
    let r=j;while(r<l&&!mat[r][j])r++;check(r<l);
    [mat[j],mat[r]]=[mat[r],mat[j]];
    const k=inv(mat[j][j]);for(let a=j;a<=l;a++)mat[j][a]=times(mat[j][a],k);
    for(let i=0;i<l;i++)if(i!==j){
      const f=mat[i][j];for(let a=j;a<=l;a++)mat[i][a]^=times(f,mat[j][a]);
    }
  }
  for(let i=0;i<l;i++)w[pos[i]]^=mat[i][l];
  check(!syndromes(w).some(Boolean));return l;
}
function scramble(a){
  let s=0x43535431;
  for(let i=0;i<a.length;i++){s^=s<<13;s^=s>>>17;s^=s<<5;a[i]^=s&255}
}
// CP1 is systematic: original CC1 images stay unchanged. Each group
// has disjoint Cauchy row and column coordinates in the existing field.
const GROUP=80,ROWS=16;
function repairCount(total){return Math.ceil(total/5)}
function combine(target,source,factor){
  if(!factor)return;
  for(let i=0;i<source.length;i++)target[i]^=times(source[i],factor);
}
function coefficient(row,column){return inv((GROUP+row)^column)}
function frameBytes(p,depth,index,repair=false){
  const cap=capacity(depth),total=Math.max(1,Math.ceil(p.length/cap));
  check(Number.isInteger(index)&&index>=0&&index<total+(repair?repairCount(total):0));
  if(index<total)return p.subarray(index*cap,(index+1)*cap);
  const out=new Uint8Array(cap),r=index-total,start=Math.floor(r/ROWS)*GROUP;
  for(let i=start;i<Math.min(start+GROUP,total);i++){
    combine(out,p.subarray(i*cap,(i+1)*cap),coefficient(r%ROWS,i-start));
  }
  return out;
}

// Subtract known columns, then solve only the missing columns (at most 16).
function recoverGroup(parts,parity,{size,total,depth},group){
  const start=group*GROUP,end=Math.min(total,start+GROUP),cap=capacity(depth);
  const missing=[],rows=[];
  for(let i=start;i<end;i++)if(!parts.has(i))missing.push(i);
  if(!missing.length||missing.length>ROWS)return [];
  for(let r=0;r<ROWS&&rows.length<missing.length;r++){
    const block=parity.get(total+group*ROWS+r);
    if(block)rows.push({r,block});
  }
  if(rows.length<missing.length)return [];
  const matrix=rows.map(({r,block})=>{
    const rhs=block.slice();
    for(let i=start;i<end;i++)if(parts.has(i))combine(rhs,parts.get(i),coefficient(r,i-start));
    return {rhs,a:Uint8Array.from(missing,i=>coefficient(r,i-start))};
  });
  for(let j=0;j<matrix.length;j++){
    // Every square Cauchy submatrix is invertible, including leading minors.
    const pivot=matrix[j],scale=inv(pivot.a[j]);
    for(const v of [pivot.a,pivot.rhs])for(let k=0;k<v.length;k++)v[k]=times(v[k],scale);
    for(const other of matrix)if(other!==pivot){
      const factor=other.a[j];
      combine(other.a,pivot.a,factor);
      combine(other.rhs,pivot.rhs,factor);
    }
  }
  return missing.map((i,j)=>[i,matrix[j].rhs.slice(0,Math.min(cap,size-i*cap))]);
}
function optical(p,depth,index,id,repair=false){
  const cap=capacity(depth),blocks=4*depth;
  check(p.length<=MAX&&id.length>=16);
  const bytes=frameBytes(p,depth,index,repair);
  const data=new Uint8Array(cap+32);
  data.set([67,index>=Math.max(1,Math.ceil(p.length/cap))?80:67,49,depth]);
  put(data,4,p.length);put(data,8,index);
  data.set(id.subarray(0,16),12);data.set(bytes,28);
  put(data,cap+28,crc(data.subarray(0,cap+28)));
  const stream=new Uint8Array(blocks*255);
  for(let i=0;i<blocks;i++){
    const w=protect(data.subarray(i*191,i*191+191));
    for(let j=0;j<255;j++)stream[j*blocks+i]=w[j];
  }
  scramble(stream);
  const grid=new Uint8Array(cells*cells).fill(8);
  function rect(x,y,w,h,z){for(let r=y;r<y+h;r++)grid.fill(z,r*cells+x,r*cells+x+w)}
  for(const x of [6,106])for(const y of [6,106]){
    rect(x-4,y-4,8,8,9);rect(x-2,y-2,4,4,8);
  }
  for(let i=0;i<8;i++)for(const y of [9,100])rect(16+i*10,y,10,3,i);
  // 96 x 85 modules, bit stream MSB first.
  let bit=0;
  for(let y=14;y<99;y++)for(let x=8;x<104;x++){
    let v=0;for(let j=0;j<depth;j++){v=2*v+((stream[bit>>3]>>(7-bit%8))&1);bit++}
    grid[y*cells+x]=v;
  }
  return grid;
}
function raster(grid,scale=8){
  check(Number.isInteger(scale)&&scale>=2&&scale<=19&&grid.length===cells*cells);
  const width=scale*cells,colors=[...ink,[255,255,255],[0,0,0]],data=new Uint8ClampedArray(width*width*4);
  for(let y=0,i=0;y<width;y++)for(let x=0;x<width;x++){
    const color=colors[grid[Math.floor(y/scale)*cells+Math.floor(x/scale)]];
    data[i++]=color[0];data[i++]=color[1];data[i++]=color[2];data[i++]=255;
  }
  return {data,width,height:width};
}
function frameData(values,depth,attempt){
  const k=depth*4,stream=new Uint8Array(255*k);
  let bit=0;
  for(const symbol of values)for(let j=depth-1;j>=0;j--){
    stream[bit>>3]|=((symbol>>j)&1)<<(7-bit%8);bit++;
  }
  scramble(stream);
  const a=new Uint8Array(191*k);
  let repairs=0;
  for(let i=0;i<k;i++){
    const w=new Uint8Array(255);
    for(let j=0;j<255;j++)w[j]=stream[j*k+i];
    if(attempt)attempt.stage='correction';
    const count=correct(w);
    if(attempt)attempt.blockRepairs.push(count);
    repairs+=count;a.set(w.subarray(0,191),i*191);
    if(!i){
      if(attempt)attempt.stage='header';
      check(u32(a,0)===((depth<<24)|0x314343)||u32(a,0)===((depth<<24)|0x315043));
    }
  }
  if(attempt)attempt.stage='crc';
  check(crc(a.subarray(0,-4))===u32(a,a.length-4));
  const size=u32(a,4),index=u32(a,8),cap=capacity(depth),total=Math.max(1,Math.ceil(size/cap));
  if(attempt)attempt.stage='bounds';
  const parity=a[1]===80;
  check(size<=MAX&&(parity?index>=total&&index<total+repairCount(total):index<total));
  if(attempt)attempt.stage='decoded';
  return {size,index,total,depth,repairs,parity,id:a.slice(12,28),bytes:a.slice(28,28+(parity?cap:Math.min(size-index*cap,cap)))};
}
// Find four isolated dark rings around a light centre, one per quadrant.
function markers({width:w,height:h,data:d},diag,threshold){
  check(w*h<=5000000&&w>=220&&h>=220&&d.length===4*w*h,'Use a clear, closer view.');
  if(diag){
    diag.stage='markers';
    diag.markerThreshold=threshold;
    diag.markers=Array.from({length:4},()=>({candidates:0,score:null}));
  }
  const dark=new Uint8Array(w*h),q=new Int32Array(w*h);
  for(let i=0;i<w*h;i++)dark[i]=d[4*i]+2*d[4*i+1]+d[4*i+2]<4*threshold;
  const pts=[],best=[Infinity,Infinity,Infinity,Infinity];
  for(let i=0;i<dark.length;i++)if(dark[i]){
    let head=0,tail=1,l=w,r=0,t=h,b=0,sx=0,sy=0;
    dark[i]=0;q[0]=i;
    while(head<tail){
      const p=q[head++],x=p%w,y=Math.floor(p/w);
      sx+=x;sy+=y;l=Math.min(l,x);r=Math.max(r,x);t=Math.min(t,y);b=Math.max(b,y);
      if(x&&dark[p-1]){dark[p-1]=0;q[tail++]=p-1}
      if(x<w-1&&dark[p+1]){dark[p+1]=0;q[tail++]=p+1}
      if(y&&dark[p-w]){dark[p-w]=0;q[tail++]=p-w}
      if(y<h-1&&dark[p+w]){dark[p+w]=0;q[tail++]=p+w}
    }
    const dx=r-l+1,dy=b-t+1,side=Math.sqrt(dx*dy),fill=tail/(dx*dy);
    if(side<Math.min(w,h)*.022||side>Math.min(w,h)*.17||fill<.31||fill>.93||dx>dy*1.7||dy>dx*1.7)continue;
    const x=sx/tail+.5,y=sy/tail+.5,o=4*(Math.floor(y)*w+Math.floor(x));
    if(d[o]+d[o+1]+d[o+2]<460)continue;
    const corner=y<h/2?(x<w/2?0:1):(x<w/2?3:2);
    const score=Math.abs(fill-.75)+Math.abs(Math.log(dx/dy))*.25+Math.abs(Math.log(side/(Math.min(w,h)*.07)))*.6;
    if(diag)diag.markers[corner].candidates++;
    if(score<best[corner]){
      pts[corner]=[x,y];best[corner]=score;
      if(diag)diag.markers[corner].score=score;
    }
  }
  return best.every(Number.isFinite)?pts:null;
}
function projection([a,b,c,d]){
  const [i,j]=[b[0]-c[0],b[1]-c[1]],[k,l]=[d[0]-c[0],d[1]-c[1]];
  const r=a[0]-b[0]+c[0]-d[0],s=a[1]-b[1]+c[1]-d[1],det=i*l-k*j;
  check(Math.abs(det)>100);
  const g=(r*l-k*s)/det,h=(i*s-r*j)/det;
  return (x,y)=>{
    const u=(x-6)/100,v=(y-6)/100,z=1+g*u+h*v;
    return [0,1].map(m=>((1-u-v)*a[m]+(1+g)*u*b[m]+(1+h)*v*d[m])/z);
  };
}
// Minimum pairwise RGB distance on either calibration strip.
function separation(top,bottom,depth){
  let min=Infinity;
  for(const strip of [top,bottom])for(let i=1;i<1<<depth;i++)for(let j=0;j<i;j++){
    const a=strip[i],b=strip[j];
    min=Math.min(min,Math.hypot(a[0]-b[0],a[1]-b[1],a[2]-b[2]));
  }
  return min;
}
function readOptical(image){return readFrame(image)}
function inspectOptical(image,{recovery=true}={}){
  const now=()=>globalThis.performance?.now()??Date.now();
  const start=now(),diagnostics={stage:'input',orientations:[],attempts:[]};
  let frame=null,error=null;
  try{
    frame=readFrame(image,diagnostics,recovery);
    diagnostics.stage='decoded';
  }catch(e){
    error=e.message;
  }
  diagnostics.elapsedMs=now()-start;
  return {frame,error,diagnostics};
}
// A binary threshold shifts a small ring's centroid by a fraction of a cell.
// Reweight the original luminance inside a local window around each candidate.
function refineMarkers({data,width:w,height:h},points){
  return points.map(([x,y],i)=>{
    const [ax,ay]=points[(i+1)%4],[bx,by]=points[(i+3)%4];
    const cell=Math.min(Math.hypot(ax-x,ay-y),Math.hypot(bx-x,by-y))/100;
    const radius=5.8*cell;
    let sx=0,sy=0,mass=0;
    for(let v=Math.max(0,Math.floor(y-radius));v<h&&v<=y+radius;v++){
      for(let u=Math.max(0,Math.floor(x-radius));u<w&&u<=x+radius;u++){
        const p=4*(v*w+u);
        const weight=Math.max(0,200-(data[p]+2*data[p+1]+data[p+2])/4);
        sx+=(u+.5)*weight;sy+=(v+.5)*weight;mass+=weight;
      }
    }
    if(!mass||Math.hypot(sx/mass-x,sy/mass-y)>cell*.6)return [x,y];
    return [sx/mass,sy/mass];
  });
}

// Symmetric, unit-gain, regularised inverse of a [1,2,1]/4 blur.
// Cosine coefficients of H/(H²+0.015), H=(1+cos(w))/2, truncated
// to radius six and normalised. Keep intermediate RGB unclipped.
const sharpen=[2.050854,-.444463,-.272763,.453597,-.385350,.246469,-.122917];
function recoverPixels(image,points){
  const refined=refineMarkers(image,points);
  const xs=refined.map(p=>p[0]),ys=refined.map(p=>p[1]);
  const left=Math.max(0,Math.floor(Math.min(...xs))-12);
  const top=Math.max(0,Math.floor(Math.min(...ys))-12);
  const width=Math.min(image.width,Math.ceil(Math.max(...xs))+12)-left;
  const height=Math.min(image.height,Math.ceil(Math.max(...ys))+12)-top;
  // Only the marker bounding box and a small border enter this retry.
  const data=new Float32Array(width*height*4);
  for(let y=0;y<height;y++){
    const start=4*((y+top)*image.width+left);
    for(let i=0;i<4*width;i++)data[4*y*width+i]=image.data[start+i];
  }
  const line=new Float32Array(Math.max(width,height));
  function filter(start,stride,n){
    for(let ch=0;ch<3;ch++){
      for(let i=0;i<n;i++)line[i]=data[start+stride*i+ch];
      for(let i=6;i<n-6;i++){
        let value=line[i]*sharpen[0];
        for(let j=1;j<sharpen.length;j++)value+=sharpen[j]*(line[i-j]+line[i+j]);
        data[start+stride*i+ch]=value;
      }
    }
  }
  for(let y=0;y<height;y++)filter(y*width*4,4,width);
  for(let x=0;x<width;x++)filter(x*4,width*4,height);
  return {image:{width,height,data},points:refined.map(([x,y])=>[x-left,y-top])};
}
function readFrame(image,diag,recovery=true){
  // Bright screens and lifted video shadows can put black rings above 68.
  // Retry only when the first pass could not populate all four quadrants.
  let points=markers(image,diag,68);
  if(!points&&recovery){
    // A data patch can resemble a missing ring. Compare the weakest corner
    // in each complete set before selecting a brighter threshold.
    const mid={},high={};
    const a=markers(image,mid,115),b=markers(image,high,160);
    const worst=d=>Math.max(...d.markers.map(m=>m.score));
    const useHigh=!a||(b&&worst(high)<worst(mid));
    points=useHigh?b:a;
    if(diag)Object.assign(diag,useHigh?high:mid);
  }
  check(points,'Could not locate the four corners. Centre the entire frame against a plain background.');
  // Adjacent marker centres are 100 cells apart. Average all four edges.
  const pitch=points.reduce((sum,[x,y],i)=>{
    const [a,b]=points[(i+1)%4];
    return sum+Math.hypot(a-x,b-y);
  },0)/400;
  if(diag)diag.pixelsPerCell=pitch;
  const frame=scanFrame(image,points,diag,'standard');
  if(frame)return frame;
  if(recovery&&pitch>=1.25&&pitch<=2.75){
    const retry=recoverPixels(image,points);
    const restored=scanFrame(retry.image,retry.points,diag,'recovery');
    if(restored)return restored;
  }else if(recovery&&pitch>2.75){
    const restored=scanFrame(image,points,diag,'colour');
    if(restored)return restored;
    if(pitch>=4){
      const aligned=scanFrame(image,points,diag,'aligned');
      if(aligned)return aligned;
    }
  }
  if(diag){
    // Report the furthest validated candidate, never the last guess by default.
    const rank=a=>a.stage==='bounds'?100:a.stage==='crc'?99:
      a.stage==='header'?1:2*a.blockRepairs.length;
    const best=diag.attempts.reduce((b,a)=>!b||rank(a)>rank(b)?a:b,null);
    diag.stage=best?.stage??'calibration';
  }
  throw Error('Frame failed error correction. Try a sharper image or a lower colour depth.');
}
// Use the pooled within-colour covariance of one band. The diagonal
// floor keeps the distance well defined for nearly flat colours.
function colourMetric(samples,values,means,start,end){
  let a=10,b=0,c=0,d=10,e=0,f=10;
  for(let i=start;i<end;i++){
    const k=3*values[i],x=samples[3*i]-means[k],
      y=samples[3*i+1]-means[k+1],z=samples[3*i+2]-means[k+2];
    const n=end-start;
    a+=x*x/n;b+=x*y/n;c+=x*z/n;d+=y*y/n;e+=y*z/n;f+=z*z/n;
  }
  // The common positive determinant does not affect the nearest mean.
  const xx=d*f-e*e,yy=a*f-c*c,zz=a*d-b*b,
    xy=2*(c*e-b*f),xz=2*(b*e-c*d),yz=2*(b*c-a*e);
  return (x,y,z)=>xx*x*x+yy*y*y+zz*z*z+xy*x*y+xz*x*z+yz*y*z;
}
// On a photographed display the small cells may look quite different from
// the large swatches. Start with the strip labels, then estimate a local
// colour for each symbol in five horizontal bands. Never reuse a palette
// across depths, orientations or frames.
function adaptColours(samples,values,depth,weighted=false,band=17*96){
  const colours=1<<depth;
  for(let start=0;start<values.length;start+=band){
    const end=start+band;
    for(let round=0;round<(weighted?4:2);round++){
      const sums=new Float64Array(3*colours),counts=new Uint16Array(colours);
      for(let i=start;i<end;i++){
        const label=values[i];
        counts[label]++;
        for(let c=0;c<3;c++)sums[3*label+c]+=samples[3*i+c];
      }
      // Keep the original decisions if even one colour is poorly supported.
      if(counts.some(n=>n<16))break;
      for(let k=0;k<colours;k++)for(let c=0;c<3;c++)sums[3*k+c]/=counts[k];
      const distance=weighted?colourMetric(samples,values,sums,start,end):null;
      let changed=false;
      for(let i=start;i<end;i++){
        let score=Infinity,chosen=values[i];
        for(let k=0;k<colours;k++){
          const x=samples[3*i]-sums[3*k],y=samples[3*i+1]-sums[3*k+1],z=samples[3*i+2]-sums[3*k+2];
          const e=distance?distance(x,y,z):x*x+y*y+z*z;
          if(e<score){score=e;chosen=k}
        }
        if(values[i]!==chosen){changed=true;values[i]=chosen}
      }
      if(!changed)break;
    }
  }
}
// Estimate the local cell centres from periodic edge strength. Camera
// distortion can bend the grid between the four registration marks.
function alignGrid(project,data,w,h){
  const nx=6,ny=5,offsets=[];
  for(let j=0;j<ny;j++)for(let i=0;i<nx;i++){
    const pair=[];
    for(let axis=0;axis<2;axis++){
      let a=0,b=0;
      for(let k=0;k<8;k++){
        const phase=k/8;
        let energy=0;
        for(let y=0;y<17;y+=2)for(let x=0;x<16;x+=2){
          const u=8.5+16*i+x,v=14.5+17*j+y;
          const [l,t]=axis?project(u,v+phase-.16):project(u+phase-.16,v);
          const [r,d]=axis?project(u,v+phase+.16):project(u+phase+.16,v);
          if(Math.min(l,r,t,d)<0||Math.max(l,r)>=w||Math.max(t,d)>=h)continue;
          const p=4*(Math.floor(t)*w+Math.floor(l)),q=4*(Math.floor(d)*w+Math.floor(r));
          for(let c=0;c<3;c++)energy+=(data[p+c]-data[q+c])**2;
        }
        a-=energy*Math.cos(2*Math.PI*phase);
        b-=energy*Math.sin(2*Math.PI*phase);
      }
      let delta=Math.atan2(b,a)/(2*Math.PI);
      const near=j?offsets[(j-1)*nx+i]:i?offsets[i-1]:null;
      if(near)delta+=Math.round(near[axis]-delta);
      pair.push(delta);
    }
    offsets.push(pair);
  }
  return (x,y)=>{
    const u=(x-16)/16,v=(y-22.5)/17;
    const i=Math.max(0,Math.min(nx-2,Math.floor(u))),j=Math.max(0,Math.min(ny-2,Math.floor(v)));
    const p=i+nx*j,f=u-i,g=v-j;
    const shift=c=>(1-g)*((1-f)*offsets[p][c]+f*offsets[p+1][c])+
      g*((1-f)*offsets[p+nx][c]+f*offsets[p+nx+1][c]);
    return project(x+shift(0),y+shift(1));
  };
}
// Video chroma subsampling can blend adjacent cells even with good
// luminance edges. Sharpen the colour differences more than brightness.
function sharpenGrid(samples){
  const out=new Float32Array(samples.length);
  for(let i=0;i<8160;i++){
    const p=3*i,l=i%96?p-3:p,r=i%96===95?p:p+3;
    const u=i<96?p:p-288,d=i>=8064?p:p+288;
    let y=0;
    for(let c=0;c<3;c++){
      const diff=samples[p+c]-(samples[l+c]+samples[r+c]+samples[u+c]+samples[d+c])/4;
      out[p+c]=diff;
      y+=diff*(c===0 ? .21 : c===1 ? .72 : .07);
    }
    for(let c=0;c<3;c++)out[p+c]=samples[p+c]+1.5*(out[p+c]-y)+.1*y;
  }
  return out;
}
function scanFrame({width:w,height:h,data},points,diag,pass){
  if(diag)diag.pass=pass;
  for(let turn=0;turn<4;turn++){
    if(diag)diag.stage='projection';
    let project=projection(points);
    if(diag)diag.stage='sampling';
    function sample(x,y){
      const v=[0,0,0];
      for(const [i,j] of [[0,0],[.16,0],[-.16,0],[0,.16],[0,-.16]]){
        const [a,b]=project(x+i,y+j),u=Math.floor(a),t=Math.floor(b);
        check(u>=0&&u<w&&t>=0&&t<h);
        const p=4*(t*w+u);for(let m=0;m<3;m++)v[m]+=data[p+m]/5;
      }
      return v;
    }
    const top=ink.map((_,i)=>sample(21+10*i,10.5)),bottom=ink.map((_,i)=>sample(21+10*i,101.5));
    const contrast=top[1].reduce((s,c,i)=>s+c-top[0][i],0);
    if(diag)diag.orientations.push({pass,turn,contrast});
    if(contrast>130){
      if(pass==='aligned')project=alignGrid(project,data,w,h);
      const values=[null,new Uint8Array(8160),new Uint8Array(8160),new Uint8Array(8160)];
      const samples=(pass==='colour'||pass==='aligned')?new Float32Array(8160*3):null;
      for(let y=0,n=0;y<85;y++){
        const f=(y+4)/91,palette=top.map((v,k)=>v.map((c,i)=>c*(1-f)+bottom[k][i]*f));
        for(let x=0;x<96;x++){
          const p=sample(8.5+x,14.5+y);let score=Infinity,chosen=0;
          if(samples)samples.set(p,3*n);
          for(let k=0;k<8;k++){
            const a=palette[k],e=(a[0]-p[0])**2+(a[1]-p[1])**2+(a[2]-p[2])**2;
            if(e<score){score=e;chosen=k}
            if(k===1)values[1][n]=chosen;
            if(k===3)values[2][n]=chosen;
            if(k===7)values[3][n]=chosen;
          }
          n++;
        }
      }
      for(const depth of [3,2,1]){
        const attempt=diag && {pass,turn,depth,separation:separation(top,bottom,depth),blockRepairs:[]};
        if(diag)diag.attempts.push(attempt);
        if(samples)adaptColours(samples,values[depth],depth);
        try{return frameData(values[depth],depth,attempt)}catch{}
        if(pass==='aligned'&&depth===3){
          const sharp=sharpenGrid(samples);
          // Seed weak bands from all cells before fitting local colours.
          adaptColours(sharp,values[depth],depth,true,values[depth].length);
          adaptColours(sharp,values[depth],depth,true);
          const retry=diag&&{...attempt,pass:'sharpened',blockRepairs:[]};
          if(diag)diag.attempts.push(retry);
          try{
            const frame=frameData(values[depth],depth,retry);
            if(diag)diag.pass='sharpened';
            return frame;
          }catch{}
        }
      }
    }
    points.push(points.shift());
  }
  return null;
}
class Assembly{
  constructor(){this.parts=new Map();this.parity=new Map();this.recovered=0}
  has(index){return this.parts.has(index)||this.parity.has(index)}
  clone(){
    return Object.assign(new Assembly(),{first:this.first,parts:new Map(this.parts),
      parity:new Map(this.parity),recovered:this.recovered});
  }
  ingest(frame){
    const {index,total,id,depth,bytes,size}=frame;
    const cap=capacity(depth);
    check(Number.isInteger(size)&&size>=0&&size<=MAX&&total===Math.max(1,Math.ceil(size/cap)));
    const isRepair=frame.parity===true;
    check(Number.isInteger(index)&&index>=0&&id.length===16);
    check(isRepair?index>=total&&index<total+repairCount(total):index<total);
    check(bytes.length===(isRepair?cap:Math.min(cap,size-index*cap)));
    if(!this.first)this.first={size,total,depth,id:Uint8Array.from(id)};
    check(equal(this.first.id,id)&&this.first.depth===depth&&this.first.size===size,'Different transfer or colour depth. Reset before switching.');
    const store=isRepair?this.parity:this.parts;
    if(store.has(index))check(equal(store.get(index),bytes));
    else{
      store.set(index,Uint8Array.from(bytes));
      const group=isRepair?Math.floor((index-total)/ROWS):Math.floor(index/GROUP);
      if(this.parity.size){
        const fixed=recoverGroup(this.parts,this.parity,this.first,group);
        for(const [i,b] of fixed)this.parts.set(i,b);
        this.recovered+=fixed.length;
      }
    }
  }
  async add(frame){
    this.ingest(frame);
    const {size,depth,total,id}=this.first;
    if(this.parts.size!==total)return null;
    const p=new Uint8Array(size);
    for(const [i,b] of this.parts)p.set(b,i*capacity(depth));
    check(equal((await sha(p)).subarray(0,16),id),'Payload digest mismatch. Reset and retry.');
    return p;
  }
}

// Prepare once and render lazily. Keep a snapshot so later input edits cannot mix frames.
async function encode(bytes,{depth=3,repair=false}={}){
  check(bytes instanceof Uint8Array && bytes.length<=MAX,'Expected a Uint8Array within the payload limit.');
  const payload=Uint8Array.from(bytes),id=await sha(payload),cap=capacity(depth);
  check(typeof repair==='boolean','Expected a boolean repair option.');
  const dataCount=Math.max(1,Math.ceil(payload.length/cap));
  return Object.freeze({dataCount,count:dataCount+(repair?repairCount(dataCount):0),depth,
    frame(index,scale=8){return raster(optical(payload,depth,index,id,repair),scale)}});
}
async function decode(images){
  const assembly=new Assembly();
  let result=null;
  for await(const image of images){
    const frame=readOptical(image);
    // Validate trailing frames without rehashing a completed file for each repair.
    if(result)assembly.ingest(frame);
    else result=await assembly.add(frame);
  }
  check(result,'Missing frames. Received '+assembly.parts.size+' of '+(assembly.first?.total??'?'));
  return result;
}
// Fixed version 10-M, byte mode, mask 0. ASCII payloads only.
function qr(s){
  check(s.length<=213);
  const data=new Uint8Array(216);
  let cursor=0;
  function write(v,n){while(n--){data[cursor>>3]|=((v>>n)&1)<<(7-cursor%8);cursor++}}
  write(4,4);write(s.length,16);
  for(const c of s)write(c.charCodeAt(0),8);
  write(0,4);
  for(let i=cursor/8,j=0;i<216;i++,j++)data[i]=j%2?17:236;
  function mul(a,b){
    let z=0;
    while(b){if(b&1)z^=a;b>>=1;a<<=1;if(a&256)a^=285}
    return z;
  }
  const g=[1];
  for(let i=0,a=1;i<26;i++,a=mul(a,2)){
    g.push(0);for(let j=i+1;j>0;j--)g[j]^=mul(g[j-1],a);
  }
  const parts=[],ec=[],words=[];
  for(let k=0;k<5;k++){
    const part=data.slice(43*k,k===4?216:43*(k+1)),temp=new Uint8Array(part.length+26);
    temp.set(part);
    for(let i=0;i<part.length;i++){
      const c=temp[i];for(let j=0;j<=26;j++)temp[i+j]^=mul(c,g[j]);
    }
    parts.push(part);ec.push(temp.slice(-26));
  }
  for(let j=0;j<44;j++)for(const part of parts)if(j<part.length)words.push(part[j]);
  for(let j=0;j<26;j++)for(const part of ec)words.push(part[j]);
  const n=57,m=Array.from({length:n},()=>Array(n).fill(null));
  function set(x,y,v){if(x>=0&&x<n&&y>=0&&y<n)m[y][x]=Number(v)}
  for(let i=0;i<n;i++){set(6,i,1-i%2);set(i,6,1-i%2)}
  function square(cx,cy,finder){
    const a=finder?4:2;
    for(let y=-a;y<=a;y++)for(let x=-a;x<=a;x++){
      const d=Math.max(Math.abs(x),Math.abs(y));
      set(cx+x,cy+y,finder?d!==2&&d!==4:d!==1);
    }
  }
  square(3,3,true);square(53,3,true);square(3,53,true);
  for(const i of [6,28,50])for(const j of [6,28,50])
    if(!(i===6&&j!==28 || j===6&&i!==28))square(i,j,false);
  const f=i=>(0x5412>>i)&1;
  for(let i=0;i<=5;i++)set(8,i,f(i));
  set(8,7,f(6));set(8,8,f(7));set(7,8,f(8));
  for(let i=9;i<15;i++)set(14-i,8,f(i));
  for(let i=0;i<8;i++)set(56-i,8,f(i));
  for(let i=8;i<15;i++)set(8,42+i,f(i));
  set(8,49,1);
  let v=10<<12;
  for(let i=17;i>=12;i--)if((v>>i)&1)v^=0x1f25<<(i-12);
  v|=10<<12;
  for(let i=0;i<18;i++){
    const a=46+i%3,b=Math.floor(i/3),c=(v>>i)&1;
    set(a,b,c);set(b,a,c);
  }
  let bit=0,up=true;
  for(let col=56;col>0;col-=2){
    if(col===6)col--;
    for(let j=0;j<57;j++){
      const y=up?56-j:j;
      for(let x=col;x>col-2;x--)if(m[y][x]===null){
        set(x,y,((words[bit>>3]>>(7-bit%8))&1)^Number((x+y)%2===0));bit++;
      }
    }
    up=!up;
  }
  check(bit===words.length*8);
  return m;
}
function drawQR(s,canvas){
  const m=qr(s),c=canvas.getContext('2d');
  canvas.width=canvas.height=520;
  c.fillStyle='white';c.fillRect(0,0,520,520);c.fillStyle='#091729';
  m.forEach((row,y)=>row.forEach((v,x)=>{if(v)c.fillRect((x+4)*8,(y+4)*8,8,8)}));
}

return Object.freeze({encode,decode,readOptical,inspectOptical,Assembly,capacity,frameBytes,repairCount,qr,drawQR,sha,equal,crc,optical,raster,protect,correct,MAX});
});
