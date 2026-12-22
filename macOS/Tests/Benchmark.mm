// CPU benchmark and byte-for-byte regression fixture. Run from macOS/.
#import "../Bridge.h"
#include <cstdio>
#include <cstring>
#include <cassert>
int main(int argc,char**argv) {
    if(argc!=4) return 2;
    @autoreleasepool {
        NSString *path=@(argv[1]);
        RLSettings cfg={false,true,true,false,false,false,false,11,1,0};
        for(int pass=0;pass<4;pass++) @autoreleasepool {
            cfg.tone=pass==3 ? 0:1;
            auto frame=RLDecode(path,cfg);
            assert(frame.image);
            printf("pass %d %zux%zu %.1f ms\n",pass,CGImageGetWidth(frame.image),CGImageGetHeight(frame.image),frame.ms);
            fflush(stdout);
            if(pass==2||pass==3){
                NSData *pixels=CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(frame.image)));
                NSString *name=[NSString stringWithFormat:@"%s-%d",argv[2],cfg.tone];
                if(!strcmp(argv[3],"record")){
                    assert([pixels writeToFile:name atomically:YES]);
                    assert([frame.bins writeToFile:[name stringByAppendingString:@".bins"] atomically:YES]);
                } else {
                    assert([pixels isEqualToData:[NSData dataWithContentsOfFile:name]]);
                    assert([frame.bins isEqualToData:[NSData dataWithContentsOfFile:[name stringByAppendingString:@".bins"]]]);
                    printf("PASS pixels and bins\n");
                }
            }
        }
    }
}
