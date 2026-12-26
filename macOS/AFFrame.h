// RawLens macOS • GPL-3.0-only
#pragma once
#include "libraw/libraw.h"
#include <algorithm>
#include <vector>
#include <cstring>

namespace af {
inline void add(Regions &out,int flip,double w,double h,double x,double y,double bw,double bh) {
    if(w<16 || h<16 || x<0 || y<0 || x>=w || y>=h || bw<0 || bh<0 || bw>w || bh>h ||
       (bw==0)!=(bh==0) || flip<0 || flip>7 || out.size()>=256) return;
    Region r{x/w,y/h,bw/w,bh/h};
    if(flip&1) r.x=1-r.x;
    if(flip&2) r.y=1-r.y;
    if(flip&4) {std::swap(r.x,r.y);std::swap(r.w,r.h);}
    out.push_back(r);
}

inline Regions read(const libraw_data_t &d) {
    Regions out;
    const auto &m=d.makernotes;
    const auto make=d.idata.maker_index;
    const int flip=d.sizes.flip;
    if(make==LIBRAW_CAMERAMAKER_Sony) {
        const auto &p=m.sony.FocusLocation;
        if(p[2] || p[3]) add(out,flip,p[0],p[1],p[2],p[3],0,0);
        return out;
    }
    for(int j=0;j<m.common.afcount && j<LIBRAW_AFDATA_MAXCOUNT;j++) {
        const auto &a=m.common.afdata[j];
        const auto bytes=a.AFInfoData;
        const unsigned len=a.AFInfoData_length;
        if(!bytes || len<16 || len>1024*1024 ||
           (a.AFInfoData_order!=0x4949 && a.AFInfoData_order!=0x4d4d)) continue;
        auto word=[&](unsigned k)->int {
            return a.AFInfoData_order==0x4949 ? bytes[k]+256*bytes[k+1] : bytes[k+1]+256*bytes[k];
        };
        if(make==LIBRAW_CAMERAMAKER_Nikon && a.AFInfoData_tag==0xb7) {
            // LibRaw has already removed the four ASCII version bytes.
            unsigned pos=a.AFInfoData_version==400 ? 58 : a.AFInfoData_version==300 ? 38 : 0;
            if(!pos || len<pos+12 || bytes[3]!=1) continue;
            double w=word(pos),h=word(pos+2),x=word(pos+4),y=word(pos+6);
            const auto &n=m.nikon;
            const auto &crop=n.SensorHighSpeedCrop;
            const auto &inset=d.sizes.raw_inset_crops[0];
            // Nikon DX captures can reference the entire FX image. Translate
            // through the recorded sensor crop and the final active inset.
            if(n.HighSpeedCropFormat && n.SensorWidth && n.SensorHeight &&
               (w>n.SensorWidth+64 || h>n.SensorHeight+64)) {
                if(crop.cwidth<w || crop.cheight<h || crop.cwidth-w>128 || crop.cheight-h>128 ||
                   crop.cleft+n.SensorWidth>crop.cwidth || crop.ctop+n.SensorHeight>crop.cheight ||
                   inset.cleft+inset.cwidth>n.SensorWidth || inset.ctop+inset.cheight>n.SensorHeight) continue;
                x+=(crop.cwidth-w)/2-crop.cleft-inset.cleft;
                y+=(crop.cheight-h)/2-crop.ctop-inset.ctop;
                w=inset.cwidth;h=inset.cheight;
            }
            if(word(pos+8) && word(pos+10))add(out,flip,w,h,x,y,word(pos+8),word(pos+10));
        } else if(make==LIBRAW_CAMERAMAKER_Canon && (a.AFInfoData_tag==0x26 || a.AFInfoData_tag==0x3c) &&
                  std::strncmp(d.idata.model,"EOS",3)==0) {
            // Canon EOS AFInfo2 stores variable-length planes followed by
            // a bitset of in-focus areas. Ignore merely selectable AF points.
            const unsigned count=word(4),valid=word(6),mask=16+8*count;
            if(unsigned(word(0))!=len || !count || !valid || valid>count || count>4096 ||
               mask+2*((count+15)/16)>len) continue;
            const double w=word(12),h=word(14);
            for(unsigned i=0;i<valid && out.size()<256;i++){
                if(!(word(mask+2*(i/16)) & (1<<(i%16))))continue;
                const unsigned k=16+2*i;
                int bw=word(k),bh=word(k+2*count);
                if(!bw || !bh)continue;
                add(out,flip,w,h,w/2+int16_t(word(k+4*count)),h/2-int16_t(word(k+6*count)),bw,bh);
            }
        }
    }
    return out;
}
}
