#import "../Bridge.h"
#include <cassert>
#include <cstdio>
#include <cmath>
static void checkChroma(NSString* path,RLSettings s) {
    s.sharpen=false;s.locked=2048;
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
            checkChroma(@(argv[i]),t);t.metal=false;checkChroma(@(argv[i]),t);continue;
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
