// RawLens macOS, 2026-12-23. GPL-3.0-only.
#pragma once
#include <atomic>
#include <dispatch/dispatch.h>
#include "libraw/libraw.h"

// LibRaw supplies the per-strip kernels. Each apply is a synchronous barrier,
// in particular between coefficient decoding and the two inverse transforms.
// Never let a C++ exception escape through the libdispatch callback.
class ParallelRaw final : public LibRaw {
    const std::atomic<int>* cancel;
    template<class F> int workers(int count, F work) {
        if (count < 1) return -1;
        std::atomic<bool> failed{false};
        auto run = [&](size_t i) noexcept {
            if (failed.load(std::memory_order_relaxed)) return;
            try {
                if ((cancel && cancel->load(std::memory_order_relaxed)) || work(int(i)) != 0)
                    failed.store(true);
            } catch (...) { failed.store(true); }
        };
        if (count == 1) run(0);
        else dispatch_apply_f(count, DISPATCH_APPLY_AUTO, &run, [](void *ctx, size_t i) {
            (*static_cast<decltype(run)*>(ctx))(i);
        });
        return failed.load() ? -1 : 0;
    }
    int nikonhe_decode_loop1(int n,int h,const void* tiles,void* dec) override {
        return workers(n,[&](int i){return nikonhe_decode_loop1_body(i,n,h,tiles,dec);});
    }
    int nikonhe_decode_loop2(int n,int h,void* dec) override {
        return workers(n,[&](int i){return nikonhe_decode_loop2_body(i,n,h,dec);});
    }
    int nikonhe_decode_loop3(int n,int h,void* dec) override {
        return workers(n,[&](int i){return nikonhe_decode_loop3_body(i,n,h,dec);});
    }
    void crxLoadFinalizeLoopE3(void* data,int rows) override {
        if (workers(rows,[&](int i){crxConvertPlaneLineDf(data,i);return 0;}))
            throw LIBRAW_EXCEPTION_DECODE_RAW;
    }
    void fuji_decode_loop(struct fuji_compressed_params* info,int n,INT64* offsets,
                           unsigned* sizes,uchar* bases) override {
        const int step = (get_internal_data_pointer()->unpacker_data.fuji_total_lines+15)&~15;
        if (workers(n,[&](int i){
            fuji_decode_strip(info,i,offsets[i],sizes[i],bases ? bases + i*step : nullptr);
            return 0;
        })) throw LIBRAW_EXCEPTION_DECODE_RAW;
    }
    void pana8_decode_loop(void* data) override {
        const auto& t = get_internal_data_pointer()->unpacker_data.pana8;
        const int n = t.tile_c*t.tile_r;
        if (n<1 || n>12) throw LIBRAW_EXCEPTION_IO_CORRUPT;
        // Reject overlapping destinations before writing from multiple workers.
        for (int i=0;i<n;i++) for (int j=0;j<i;j++) {
            if (t.tile_left[i] < t.tile_left[j]+t.tile_wi[j] &&
                t.tile_left[j] < t.tile_left[i]+t.tile_wi[i] &&
                t.tile_top[i] < t.tile_top[j]+t.tile_he[j] &&
                t.tile_top[j] < t.tile_top[i]+t.tile_he[i])
                throw LIBRAW_EXCEPTION_IO_CORRUPT;
        }
        if (workers(n,[&](int i){return pana8_decode_strip(data,i);}))
            throw LIBRAW_EXCEPTION_DECODE_RAW;
    }
public:
    explicit ParallelRaw(const std::atomic<int>* stop=nullptr):cancel(stop){}
};
