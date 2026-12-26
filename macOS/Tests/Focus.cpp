// Synthetic maker-note fixtures, with no image or camera serial data.
#include "../raw_engine.h"
#include "../AFFrame.h"
#include <cassert>
#include <cstdio>
static bool near(double v,double expected){return std::abs(v-expected)<1e-9;}
int main(){
    auto raw=std::make_unique<LibRaw>();
    auto &d=raw->imgdata;
    d.idata.maker_index=LIBRAW_CAMERAMAKER_Sony;
    auto &loc=d.makernotes.sony.FocusLocation;
    loc[0]=6000;loc[1]=4000;loc[2]=1200;loc[3]=1200;
    const double xy[][2]={{.2,.3},{.8,.3},{.2,.7},{.8,.7},{.3,.2},{.3,.8},{.7,.2},{.7,.8}};
    for(int flip=0;flip<8;flip++){
        d.sizes.flip=flip;
        auto a=af::read(d);
        assert(a.size()==1 && near(a[0].x,xy[flip][0]) && near(a[0].y,xy[flip][1]));
    }
    loc[0]=100;assert(af::read(d).empty());
    auto &m=d.makernotes;
    m.common.afcount=1;
    auto &a=m.common.afdata[0];
    // The LibRaw instance frees AFInfoData when it is destroyed.
    a.AFInfoData=(unsigned char*)calloc(128,1);
    auto set=[&](int i,int value){
        int b=a.AFInfoData_order==0x4d4d;
        a.AFInfoData[i+b]=value&255;
        a.AFInfoData[i+1-b]=(value>>8)&255;
    };
    for(auto order:{0x4949,0x4d4d}){
        a.AFInfoData_order=order;d.sizes.flip=0;
        memset(a.AFInfoData,0,128);
        d.idata.maker_index=LIBRAW_CAMERAMAKER_Canon;
        strcpy(d.idata.model,"EOS fixture");
        a.AFInfoData_tag=0x26;a.AFInfoData_length=34;
        set(0,34);set(4,2);set(6,2);set(12,6000);set(14,4000);
        set(16,360);set(18,100);set(20,320);set(22,240);
        set(24,-1200);set(26,300);set(28,600);set(30,0);set(32,1);
        auto regions=af::read(d);
        assert(regions.size()==1 && near(regions[0].x,.3) && near(regions[0].y,.35));
        set(32,3);assert(af::read(d).size()==2);
        set(32,0);assert(af::read(d).empty());
        set(32,1);set(4,65535);assert(af::read(d).empty());
        memset(a.AFInfoData,0,128);
        d.idata.maker_index=LIBRAW_CAMERAMAKER_Nikon;
        a.AFInfoData_tag=0xb7;a.AFInfoData_version=400;a.AFInfoData_length=76;
        m.nikon.HighSpeedCropFormat=2;
        m.nikon.SensorWidth=5408;m.nikon.SensorHeight=3608;
        auto &c=m.nikon.SensorHighSpeedCrop;
        c.cwidth=8280;c.cheight=5520;c.cleft=1436;c.ctop=956;
        auto &inset=d.sizes.raw_inset_crops[0];
        inset.cleft=inset.ctop=8;inset.cwidth=5392;inset.cheight=3592;
        set(58,8256);set(60,5504);set(62,2569);set(64,2990);set(66,1060);set(68,608);
        assert(af::read(d).empty());a.AFInfoData[3]=1;
        regions=af::read(d);
        assert(regions.size()==1 && near(regions[0].x,1137./5392) && near(regions[0].y,2034./3592));
        for(int len=0;len<70;len++){a.AFInfoData_length=len;assert(af::read(d).empty());}
        a.AFInfoData_length=76;a.AFInfoData_version=999;assert(af::read(d).empty());
    }
    puts("PASS camera focus flags, DX crop, rotation, multi-area bitsets, endian handling and malformed records");
}
