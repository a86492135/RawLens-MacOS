#import "../Bridge.h"
#include <cassert>
#include <cstdio>
#include <cmath>
#include "../Detail.h"
#include "../raw_engine.h"
static void checkDetail(NSString* path,RLSettings s) {
    s.metal=false;s.locked=2048;s.sharpen=true;
    double sigma[4],mean[4],edge[4];
    const double ev[]={0,0,0.60,0.60};
    for(int k=0;k<4;k++)@autoreleasepool{
        s.luma=(k==1||k==2);s.exposureEV=ev[k];
        RLFrame *f=RLDecode(path,s);
        assert(f.image);
        CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(f.image));
        auto bytes=CFDataGetBytePtr(data);
        double sum=0,ss=0,n=0,contrast=0;
        for(int y=16;y<496;y++){
            auto row=bytes+y*CGImageGetBytesPerRow(f.image);
            auto light=[&](int x){return .2126*row[4*x+2]+.7152*row[4*x+1]+.0722*row[4*x];};
            contrast+=light(386)-light(381);
            for(int x=16;x<360;x++){double a=light(x);sum+=a;ss+=a*a;n++;}
        }
        CFRelease(data);
        mean[k]=sum/n;sigma[k]=sqrt(ss/n-mean[k]*mean[k]);edge[k]=contrast/480;
        NSLog(@"luma %d EV %.2f mean %.3f std %.3f edge %.3f",s.luma,s.exposureEV,mean[k],sigma[k],edge[k]);
    }
    assert(sigma[1]<sigma[0] && fabs(edge[1]/edge[0]-1)<.02 && mean[2]>mean[1]);
    assert(sigma[2]<sigma[3] && fabs(edge[2]/edge[3]-1)<.02);
    const auto defaults=DecodeOptions{};
    assert(defaults.exposureEV==0.60 && defaults.sharpenAmount==86);
    // Compare the same supported ridge, preserving the hard-edge cap.
    auto ridge=[](int amt){return textureDelta(111,111,111,92,92,92,92,92,92,amt,9,true);};
    assert(ridge(defaults.sharpenAmount)>ridge(78));
    assert(textureDelta(92,92,92,92,92,86,86,86,86,86,9,false)==0);
    assert(textureDelta(92,92,92,92,92,86,86,86,86,86,9,true)<0);
    assert(textureDelta(92,92,92,92,92,5,5,5,5,86,9,true)==0);
    assert(detailDelta(92,60,92,92,92,78,9,true)>0);
    assert(detailDelta(93,92,92,92,92,78,9,true)<0);
    // Continuous 1 px detail survives; an unsupported speck is not sharpened.
    assert(textureDelta(108,92,92,92,92,108,92,92,108,78,9,true)>0);
    assert(textureDelta(108,92,92,92,92,92,108,108,92,78,9,true)>0);
    assert(textureDelta(108,108,108,92,92,92,92,92,92,78,9,true)>0);
    assert(textureDelta(76,92,92,76,76,92,92,92,92,78,9,true)<0);
    assert(textureDelta(100,92,92,92,92,92,92,92,92,78,9,true)<=0);
    assert(textureDelta(92,92,92,92,92,92,92,92,92,78,9,true)==0);
    assert(textureDelta(200,25,200,200,200,25,200,25,200,78,9,true)<=8);
    for(int step=-10;step<=10;step++){
        std::vector<float> curve;
        BuildAgxYLut(8,curve,step/10.0);
        assert(curve.size()==65536 && std::is_sorted(curve.begin(),curve.end()));
        assert(curve.front()>=0 && curve.back()<=1 && curve[62000]<curve.back());
    }
    std::vector<float> third,actual,twoThirds;
    BuildAgxYLut(2,third,1./3);
    BuildAgxYLut(2,actual,defaults.exposureEV);
    BuildAgxYLut(2,twoThirds,2./3);
    assert(third[4096]<actual[4096] && actual[4096]<twoThirds[4096]);
}
static void checkChroma(NSString* path,RLSettings s) {
    s.sharpen=false;s.locked=2048;s.exposureEV=0.60;
    double sigma[2],contrast[2];
    for(int k=0;k<2;k++){
        s.disableChroma=(k==0);
        RLFrame *f=RLDecode(path,s);
        assert(f.image);
        CFDataRef data=CGDataProviderCopyData(CGImageGetDataProvider(f.image));
        const auto bytes=CFDataGetBytePtr(data);
        double l=0,r=0,u=0,v=0,ss=0,n=0;
        for(int y=16;y<496;y++){
            auto row=bytes+y*CGImageGetBytesPerRow(f.image);
            auto light=[&](int x){return .2126*row[4*x+2]+.7152*row[4*x+1]+.0722*row[4*x];};
            l+=light(381);r+=light(386);
            for(int x=16;x<360;x++){
                auto p=row+4*x;
                int a=p[2]-p[1],b=p[0]-p[1];
                u+=a;v+=b;ss+=a*a+b*b;n++;
            }
        }
        CFRelease(data);
        sigma[k]=sqrt(ss/n-(u*u+v*v)/(n*n));
        contrast[k]=(r-l)/480;
        NSLog(@"%@ filter %d chroma std %.3f, edge contrast %.3f",f.engine,k,sigma[k],contrast[k]);
    }
    assert(sigma[1]<sigma[0]*.96 && contrast[0]>20 && fabs(contrast[1]/contrast[0]-1)<.03);
}
int main(int argc, char **argv){@autoreleasepool{
    NSLog(@"%@",RLMetalStatus());
    RLSettings s={YES,YES,YES,NO,NO,NO,NO,11,1,0};
    for(int i=1;i<argc;i++){
        if([@(argv[i]) hasSuffix:@"/Chroma.dng"]){
            RLSettings t={YES,YES,NO,NO,NO,NO,NO,11,1,0};
            checkDetail(@(argv[i]),t);checkChroma(@(argv[i]),t);t.metal=false;checkChroma(@(argv[i]),t);continue;
        }
        for(int pass=0;pass<4;pass++)@autoreleasepool{
            s.metal=pass==0; s.tone=pass==2?0:1;s.demosaic=pass!=3;s.locked=pass==1?2048:0;
            RLFrame *frame=RLDecode(@(argv[i]),s);
            if([@(argv[i]) containsString:@"损坏"]){assert(!frame.image&&frame.error.length);break;}
            NSLog(@"%@ %@ %@ %zux%zu %.2fx %.1fms",@(argv[i]),frame.engine,frame.error,CGImageGetWidth(frame.image),CGImageGetHeight(frame.image),frame.gain,frame.ms);
            assert(frame.image);assert(frame.bins.length==4096);
            if(pass==1)assert(frame.gain==2);
            if([@(argv[i]) containsString:@"测试 02"])assert(CGImageGetWidth(frame.image)==642);
            auto h=(const unsigned*)frame.bins.bytes;
            for(int c=0;c<4;c++){
                size_t sum=0,bins=0;
                for(int j=0;j<256;j++){sum+=h[j+256*c];bins+=h[j+256*c]>0;}
                assert(sum==CGImageGetWidth(frame.image)*CGImageGetHeight(frame.image)&&bins>10);
            }
        }
    }
}}
