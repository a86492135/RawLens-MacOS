// Read-only latency check. Measure unpack() separately, with no JPEG or
// display work and no application prefetch. Pass one or more RAW files.
#include "../ParallelRaw.h"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <memory>
#include <vector>

int main(int argc, char **argv) {
    if (argc<2) return 2;
    using Clock=std::chrono::steady_clock;
    std::vector<double> times;
    for (int i=1;i<argc;++i) {
        auto raw=std::make_unique<ParallelRaw>();
        const auto start=Clock::now();
        int error=raw->open_file(argv[i]);
        const auto opened=Clock::now();
        if (!error) error=raw->unpack();
        const auto finish=Clock::now();
        if (error) {
            std::fprintf(stderr,"#%d: %s\n",i,libraw_strerror(error));
            continue;
        }
        using Millis=std::chrono::duration<double,std::milli>;
        const double ms=Millis(finish-opened).count();
        times.push_back(ms);
        std::printf("#%d %s  open %.2f ms  unpack %.2f ms\n",i,
                    raw->unpack_function_name(),Millis(opened-start).count(),ms);
    }
    if (times.empty()) return 1;
    std::sort(times.begin(),times.end());
    const size_t n=times.size();
    const double median=(times[(n-1)/2]+times[n/2])/2;
    const auto fast=std::lower_bound(times.begin(),times.end(),100.0)-times.begin();
    std::printf("unpacked %zu/%d  median %.2f ms  p95 %.2f ms  max %.2f ms  <100 ms %td/%zu\n",
                n,argc-1,median,times[(n*95-1)/100],times.back(),fast,n);
    return n==size_t(argc-1) ? 0:1;
}
