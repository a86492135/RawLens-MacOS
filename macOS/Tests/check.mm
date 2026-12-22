#import "../Bridge.h"
#include <cassert>
#include <cstdio>
int main(int argc, char **argv){@autoreleasepool{
    NSLog(@"%@",RLMetalStatus());
    RLSettings s={YES,YES,YES,NO,NO,NO,NO,11,1,0};
    for(int i=1;i<argc;i++){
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
