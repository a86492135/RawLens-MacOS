// Compare the new Sony tile reader with the 2.0.8 reader in the same process.
#include "libraw/libraw.h"
#include <chrono>
#include <vector>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
#include <memory>
int main(int argc,char **argv) {
    for(int file=1;file<argc;file++){
        std::vector<unsigned short> reference;
        double times[2][6]={};
        for(int i=0;i<14;++i){
            int fast=(i^(i>>1))&1;
            if(fast)unsetenv("RAWLENS_SONY_LEGACY");
            else setenv("RAWLENS_SONY_LEGACY","1",1);
            auto decoder=std::make_unique<LibRaw>();
            if(decoder->open_file(argv[file]))return 2;
            auto start=std::chrono::steady_clock::now();
            if(decoder->unpack()!=LIBRAW_SUCCESS)return 3;
            double ms=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
            auto& d=decoder->imgdata;
            auto p=d.rawdata.raw_image;
            size_t n=size_t(d.sizes.raw_width)*d.sizes.raw_height;
            if(!p || !n || d.sizes.raw_pitch!=d.sizes.raw_width*2u)return 4;
            if(!i)reference.assign(p,p+n);
            else if(reference.size()!=n || memcmp(p,reference.data(),n*2))return 5;
            if(i>=2) times[fast][(i-2)/2]=ms;
        }
        printf("PASS %zu samples, byte-identical\n",reference.size());
        for(int fast:{0,1}){
            auto row=times[fast];
            std::sort(row,row+6);
            printf("%s",fast?"2.0.9":"2.0.8");
            for(int k=0;k<6;k++)printf(" %.2f",row[k]);
            printf(" ms, median %.2f\n",(row[2]+row[3])*.5);
        }
    }
    return argc<2;
}
