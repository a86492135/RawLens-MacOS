// RawLens macOS (2026-12-22), adapted from src/develop.hlsl, GPL-3.0-only
#include <metal_stdlib>
using namespace metal;
struct Frame {
    uint w,h,flip,tone;
    uint4 black;
    float4 wb,r0,r1,r2;
    uint nh,ns,sharp,xt;
    uint phases[36];
    float white,clipValue; uint fixedWhite;float floorG;
    uint pitch,left,top,reserved;
};
uint chan(constant Frame& f,int2 p){
    uint k=f.xt ? uint(p.y%6)*6+uint(p.x%6) : (p.y&1)*2+(p.x&1);
    return f.phases[k];
}
uint signalAt(constant Frame& f,device const ushort* sensor,int2 p){
    return uint(max(0,int(sensor[(f.top+p.y)*f.pitch+f.left+p.x])-int(f.black[chan(f,p)])));
}
kernel void maximumRAW(constant Frame& f [[buffer(0)]], device const ushort* sensor [[buffer(1)]],
                       device atomic_uint* hist [[buffer(3)]],uint2 pos [[thread_position_in_grid]]) {
    uint v=signalAt(f,sensor,int2(pos));
    uint peak=simd_max(v);
    if(simd_is_first()) atomic_fetch_max_explicit(hist,peak,memory_order_relaxed);
}
float cfa(constant Frame& f, device const ushort* sensor,int2 p,float norm){
    p=int2(abs(p));
    p=min(p,2*int2(f.w-1,f.h-1)-p);
    return saturate(signalAt(f,sensor,p)*f.wb[chan(f,p)]*norm);
}
kernel void greenRAW(constant Frame& f [[buffer(0)]],device const ushort* sensor [[buffer(1)]],
        device half2* target [[buffer(2)]], device const uint* hist [[buffer(3)]],uint2 pos [[thread_position_in_grid]]){
    int2 p=int2(pos);
    float m=hist[0];
    float norm=1/(f.fixedWhite==0 && m>f.white*.75 && m<f.white?m:f.white);
    float v=cfa(f,sensor,p,norm),g=v;
    if((chan(f,p)&1)==0){
        if(f.xt){
            float value=0,weight=0;
             for(int axis=0;axis<4;++axis){
                int2 dir=int2(axis==1?0:1,axis==0?0:axis==3?-1:1);
                float2 pair=0,dist=0;
                 for(int side=0;side<2;side++){
                     for(int n=1;n<=3;n++){
                        int2 q=p+dir*(side?1:-1)*n;
                        if(any(q<0)||any(q>=int2(f.w,f.h)))break;
                        if(chan(f,q)==1){pair[side]=cfa(f,sensor,q,norm);dist[side]=n;break;}
                    }
                }
                float span=dist.x+dist.y;
                if(span>0){
                    bool both=dist.x*dist.y>0;
                    float est=both?dot(pair,dist.yx)/span:pair.x+pair.y;
                    float wt=1/(span*(both?.001465+abs(pair.x-pair.y):.125));
                    value+=est*wt;weight+=wt;
                }
            }
            if(weight>0)g=value/weight;
        }else{
            // Hamilton-Adams green reconstruction with a continuous direction weight.
            int2 x=int2(1,0),y=int2(0,1);
            float l=cfa(f,sensor,p-x,norm),r=cfa(f,sensor,p+x,norm),u=cfa(f,sensor,p-y,norm),d=cfa(f,sensor,p+y,norm);
            float dx=2*v-cfa(f,sensor,p-2*x,norm)-cfa(f,sensor,p+2*x,norm);
            float dy=2*v-cfa(f,sensor,p-2*y,norm)-cfa(f,sensor,p+2*y,norm);
            float ex=abs(l-r)+abs(dx)+.0005,ey=abs(u-d)+abs(dy)+.0005;
            float gx=clamp(.5*(l+r)+.25*dx,min(l,r),max(l,r));
            float gy=clamp(.5*(u+d)+.25*dy,min(u,d),max(u,d));
            g=mix(gx,gy,ex*ex/(ex*ex+ey*ey));
            float ax=ex-.0005,ay=ey-.0005;
            float activity=min(ax,ay);
            float gate=.000733+.65*f.floorG+.11*(l+r+u+d);
            if(activity>gate && all(p>=2) && all(p<int2(f.w,f.h)-2)){
                float ps=12*v-2*(dx+dy);
                float gs=2*(l+r+u+d);
                for(int i=-1;i<=1;i+=2){
                    for(int j=-1;j<=1;j+=2){
                        ps+=cfa(f,sensor,p+2*i*x+2*j*y,norm);
                        gs+=cfa(f,sensor,p+i*x+2*j*y,norm)+cfa(f,sensor,p+2*i*x+j*y,norm);
                    }
                }
                float k=saturate((activity-gate)/gate)*saturate(3*(min(gs,ps)/max(.00001,max(gs,ps))-.42));
                g=mix(g,saturate(v*(gs+.000488)/(ps+.000488)),k);
            }
        }
    }

    target[p.y*f.w+p.x]=half2(v,g);
}
float3 matmul(float3x3 m,float3 v){return v*m;}
float3 hsv(float3 a){
    float v=max(a.r,max(a.g,a.b)),diff=v-min(a.r,min(a.g,a.b));
    if(diff<1e-8)return float3(0,0,v);
    float hue=(v==a.r?(a.g-a.b)/diff:v==a.g?2+(a.b-a.r)/diff:4+(a.r-a.g)/diff);
    return float3(fract(hue/6),diff/v,v);
}
float3 rgb(float3 c){
    return c.z*mix(float3(1.0),saturate(abs(fract(c.x+float3(0,2./3.,1./3.))*6-3)-1),c.y);
}

kernel void developRAW(constant Frame& f [[buffer(0)]],device const half2* plane [[buffer(1)]],
        device half4* target [[buffer(2)]],device atomic_uint* hist [[buffer(3)]],uint2 pos [[thread_position_in_grid]]){
    int2 p=int2(pos);
    float2 vg=float2(plane[p.y*f.w+p.x]);
    float2 sum=0,weights=0;
    uint own=chan(f,p);
    int radius=f.xt?3:1;
    for(int y=-radius;y<=radius;y++)for(int x=-radius;x<=radius;x++){
        int2 q=p+int2(x,y);
        if(any(q<0)||any(q>=int2(f.w,f.h)))continue;
        uint color=chan(f,q);
        if(color==own||(color&1))continue;
        float2 t=float2(plane[q.y*f.w+q.x]);
        float range=f.xt?.002441:max(.002441,f.floorG*(1+52.43*vg.y));
        float a=1/((x*x+y*y)*(range+abs(t.y-vg.y)));
        float2 wt=color==0?float2(a,0):float2(0,a);
        sum+=wt*(t.x-t.y);weights+=wt;
    }
    float2 rb=vg.y+sum/max(weights,1e-6);
    float3 c=saturate(float3(own==0?vg.x:rb.x,vg.y,own==2?vg.x:rb.y));
    if(max(c.x,max(c.y,c.z))>f.clipValue){
        float3 cc=min(c,f.clipValue);
        float avg=dot(c,float3(1./3.));
        float3 d=c-avg,dc=cc-dot(cc,float3(1./3.));
        c=avg+d*sqrt(dot(dc,dc)/max(1e-12,dot(d,d)));
    }
    c=saturate(float3(dot(c,f.r0.xyz),dot(c,f.r1.xyz),dot(c,f.r2.xyz)));

    target[p.y*f.w+p.x]=half4(half3(c),1);
    if(f.tone && ((pos.x|pos.y)&3)==0){
        uint3 t=uint3(round(c*65535));
        atomic_fetch_add_explicit(hist+((t.x*17216u+t.y*44433u+t.z*3887u)>>24),1,memory_order_relaxed);
    }
}
float3 agx(float3 c, device const float* curve){
    float3 a=matmul(float3x3(.85662715,.09512124,.04825161,.13731897,.76124199,.10143904,.11189821,.07679942,.81130237),c);
    uint3 i=(uint3)round(saturate(a)*65535);
    float3 formed=hsv(float3(curve[i.x],curve[i.y],curve[i.z]));
    formed.x=hsv(a).x;
    formed.y+=1.55*formed.z*(1-formed.z)*formed.y*(1-formed.y);
    a=matmul(float3x3(1.12710058,-.11060664,-.01649394,-.14132976,1.15782370,-.01649394,-.14132976,-.11060664,1.25193641),rgb(formed));
    a=matmul(float3x3(1.66047916,-.58765041,-.07283903,-.12454959,1.13291777,-.00834818,-.01815063,-.10058048,1.11856325),a);
    float lo=min(a.r,min(a.g,a.b)),hi=max(a.r,max(a.g,a.b));
    float l=saturate(dot(a,float3(.2126,.7152,.0722))),k=1;
    if(lo<.35*l){
        float e=.35*l-lo;
        k=(.65*l+.35*l*e/(.35*l+e))/(l-lo);
    }
    if(hi>1)k=min(k,(1-l)/(hi-l));
    return saturate(l+k*(a-l));
}

kernel void displayRAW(constant Frame& f [[buffer(0)]],device const half4* plane [[buffer(1)]],
        device uchar4* target [[buffer(2)]], device const float* curve [[buffer(4)]],
        device const ushort* encode [[buffer(5)]],uint2 pos [[thread_position_in_grid]]){
    uint2 p=(f.flip&4)?pos.yx:pos;
    if(p.x>=f.w||p.y>=f.h)return;
    if(f.flip&1)p.x=f.w-1-p.x;
    if(f.flip&2)p.y=f.h-1-p.y;
    float3 c=float3(plane[p.y*f.w+p.x].rgb);
    if(f.tone)c=agx(c,curve);
    uint3 i=(uint3)round(saturate(c)*65535);
    uint3 e=uint3(encode[i.x],encode[i.y],encode[i.z]);
    uint t=pos.x*0x9e3779b9u+pos.y*0x85ebca6bu;
    t=(t^(t>>16))*0x7feb352du;t=(t^(t>>15))*0x846ca68bu;t^=t>>16;
    uint3 a=uint3(t,t>>10,t>>20);
    float3 noise=(float3(a&31)-float3((a>>5)&31))/64.;

    target[pos.y*((f.flip&4)?f.h:f.w)+pos.x]=uchar4(uchar3(clamp(floor(float3(e)/64.+noise),0.f,255.f)),255);
}
int luma(int3 c){return (77*c.r+150*c.g+29*c.b)>>8;}
kernel void finishRAW(constant Frame& f [[buffer(0)]],device const uchar4* plane [[buffer(1)]],
        device uchar4* target [[buffer(2)]],device atomic_uint* hist [[buffer(3)]],
        uint2 pos [[thread_position_in_grid]],uint tid [[thread_index_in_threadgroup]]){
    threadgroup atomic_uint localBins[1024];
    for(uint i=tid;i<1024;i+=256) atomic_store_explicit(localBins+i,0,memory_order_relaxed);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint w=(f.flip&4)?f.h:f.w,h=(f.flip&4)?f.w:f.h;
    if(pos.x<w && pos.y<h){
        uint j=pos.y*w+pos.x;
        int3 c=int3(plane[j].rgb);
        int amt=f.sharp&255,th=f.sharp>>8;
        if(amt && pos.x>0 && pos.y>0 && pos.x+1<w && pos.y+1<h){
            int a=luma(int3(plane[j-1].rgb)),b=luma(int3(plane[j+1].rgb));
            int u=luma(int3(plane[j-w].rgb)),v=luma(int3(plane[j+w].rgb));
            int hp=4*luma(c)-a-b-u-v;
            th=max(3,th-int(abs(a-b))-int(abs(u-v)));
            hp=hp>th?hp-th:hp< -th?hp+th:0;
            c=clamp(c+(hp*amt+(hp>0?200:-200))/400,0,255);
        }
        target[j]=uchar4(uchar3(c.bgr),255);
        int4 bin=int4(c,luma(c));
        for(int k=0;k<4;k++)atomic_fetch_add_explicit(localBins+k*256+bin[k],1,memory_order_relaxed);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for(uint i=tid;i<1024;i+=256){
        uint n=atomic_load_explicit(localBins+i,memory_order_relaxed);
        if(n)atomic_fetch_add_explicit(hist+i,n,memory_order_relaxed);
    }
}
