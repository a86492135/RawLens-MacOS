#include "../ParallelRaw.h"
#include <cstdio>
#include <cassert>
#include <cstring>
#include <memory>
#include <vector>

int main(int argc,char**argv){
    const unsigned need=LIBRAW_CAPS_X3FTOOLS | LIBRAW_CAPS_JPEG | LIBRAW_CAPS_ZLIB;
    assert((LibRaw::capabilities() & need)==need);
    assert(LibRaw::abi_version()==LIBRAW_ABI_VERSION);
    assert(LibRaw::versionNumber()==LIBRAW_VERSION);
    printf("PASS %s, %d camera list entries, X3F + JPEG + zlib\n",LibRaw::version(),LibRaw::cameraCount());
    for(int i=1;i<argc;i++){
        auto reference=std::make_unique<LibRaw>();
        auto parallel=std::make_unique<ParallelRaw>();
        assert(!reference->open_file(argv[i]) && !parallel->open_file(argv[i]));
        assert(!reference->unpack() && !parallel->unpack());
        const auto& a=reference->imgdata;
        const auto& b=parallel->imgdata;
        assert(a.sizes.raw_width==b.sizes.raw_width && a.sizes.raw_height==b.sizes.raw_height);
        if(a.rawdata.raw_image) {
            assert(b.rawdata.raw_image && a.sizes.raw_pitch && b.sizes.raw_pitch);
            for (int row=0;row<a.sizes.raw_height;row++)
                assert(!memcmp((char*)a.rawdata.raw_image+row*a.sizes.raw_pitch,
                               (char*)b.rawdata.raw_image+row*b.sizes.raw_pitch,2*a.sizes.raw_width));
        }else if(a.rawdata.color4_image) {
            assert(b.rawdata.color4_image);
            assert(!memcmp(a.rawdata.color4_image,b.rawdata.color4_image,size_t(a.sizes.raw_height)*a.sizes.raw_width*8));
        }else return 3;
        printf("PASS %s %dx%d samples identical\n",parallel->unpack_function_name(),a.sizes.raw_width,a.sizes.raw_height);
    }
}
