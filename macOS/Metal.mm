// RawLens for macOS, 2026-12-22. GPL-3.0-only.
#import "Bridge.h"
#import <Metal/Metal.h>
#include "raw_engine.h"
#include "libraw/libraw.h"
#include "Sensor.h"

namespace {
struct Engine {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLComputePipelineState> pipelines[5];
    NSString *status = @"无 Metal 设备，使用 CPU";
    bool ready=false;
    std::mutex lock;
    // The command queue is serialized. The green plane is dead by the
    // time display starts, so the same scratch buffer serves both passes.
    id<MTLBuffer> scratch=nil, linear=nil, curve=nil, agxEncoding=nil, rawEncoding=nil;
    float lastGain=-1;
    int lastThirds=0;
    uint64_t frame=0;
    void recycleLater(){
        uint64_t ticket=++frame;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),
            dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
                std::lock_guard<std::mutex> guard(lock);
                if(ticket==frame){scratch=nil;linear=nil;}
            });
    }
    Engine(){
        if (!device || !queue) return;
        NSError *error=nil;
        NSURL *url=[NSBundle.mainBundle URLForResource:@"Develop" withExtension:@"metal"];
        NSString *src=url?[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error]:nil;
        auto lib=src?[device newLibraryWithSource:src options:nil error:&error]:nil;
        if (!lib){status=error.localizedDescription ?: @"缺少 Develop.metal";return;}
        int i=0;
        for(NSString *name in @[@"maximumRAW",@"greenRAW",@"developRAW",@"displayRAW",@"finishRAW"]){
            id<MTLFunction> fn=[lib newFunctionWithName:name];
            pipelines[i]=fn?[device newComputePipelineStateWithFunction:fn error:&error]:nil;
            if(!pipelines[i++]){status=error.localizedDescription ?: name;return;}
        }
        ready=true; status=device.name;
    }
};
Engine& engine(){static Engine e;return e;}
}
NSString *RLMetalStatus(){return engine().status;}

bool MetalDevelop(LibRaw &raw,const DecodeOptions &opt,ImageData &out) try {
    Params p{};
    if(!prepare(raw,opt,p))return false;
    Engine& e=engine();
    if(!e.ready)return false;
    std::lock_guard<std::mutex> guard(e.lock);
    if(opt.cancelled())return false;
    auto dev=e.device;
    const auto& s=raw.imgdata.sizes;
    p.crop[0]=s.raw_pitch/2; p.crop[1]=s.left_margin; p.crop[2]=s.top_margin;
    size_t count=size_t(p.w)*p.h, bytes=size_t(s.raw_pitch)*s.raw_height;
    if(p.crop[0]<s.raw_width||bytes>dev.maxBufferLength||count*8>dev.maxBufferLength ||
       count*20>dev.recommendedMaxWorkingSetSize/2)return false;
    auto start=std::chrono::steady_clock::now();
    auto allocate=[&](size_t len){return [dev newBufferWithLength:len options:MTLResourceStorageModeShared];};
    auto upload=[&](const void *ptr,size_t len){return [dev newBufferWithBytes:ptr length:len options:MTLResourceStorageModeShared];};
    id<MTLBuffer> bins=allocate(4096), sensor=upload(raw.imgdata.rawdata.raw_image,bytes);
    e.recycleLater();
    if(e.scratch.length!=count*4 || e.linear.length!=count*8){
        e.scratch=nil;e.linear=nil;
        e.scratch=[dev newBufferWithLength:count*4 options:MTLResourceStorageModePrivate];
        e.linear=[dev newBufferWithLength:count*8 options:MTLResourceStorageModePrivate];
    }
    id<MTLBuffer> green=e.scratch,linear=e.linear;
    if(!bins||!sensor||!green||!linear)return false;
    const uint w=p.flip&4?p.h:p.w,h=p.flip&4?p.w:p.h;
    id<MTLCommandBuffer> cmd=[e.queue commandBuffer];
    auto run=[&](int index,id<MTLBuffer> input,id<MTLBuffer> output,id<MTLBuffer> curve=nil,id<MTLBuffer> encode=nil){
        if(index==0 || index==2 || index==4){
            auto clear=[cmd blitCommandEncoder];
            [clear fillBuffer:bins range:NSMakeRange(0,4096) value:0];
            [clear endEncoding];
        }
        auto enc=[cmd computeCommandEncoder];
        [enc setComputePipelineState:e.pipelines[index]];
        [enc setBytes:&p length:sizeof p atIndex:0];
        [enc setBuffer:input offset:0 atIndex:1];
        if(output)[enc setBuffer:output offset:0 atIndex:2];
        [enc setBuffer:bins offset:0 atIndex:3];
        if(curve)[enc setBuffer:curve offset:0 atIndex:4];
        if(encode)[enc setBuffer:encode offset:0 atIndex:5];
        auto group=MTLSizeMake(16,16,1);
        if(index==4)[enc dispatchThreadgroups:MTLSizeMake((w+15)/16,(h+15)/16,1) threadsPerThreadgroup:group];
        else [enc dispatchThreads:MTLSizeMake(index<3?p.w:w,index<3?p.h:h,1) threadsPerThreadgroup:group];
        [enc endEncoding];
    };
    auto complete=[&](){[cmd commit];[cmd waitUntilCompleted];return cmd.status==MTLCommandBufferStatusCompleted;};
    if(!p.fixedWhite)run(0,sensor,nil);
    run(1,sensor,green);run(2,green,linear);
    if(!complete()||opt.cancelled())return false;
    sensor=nil;green=nil;
    auto mid=std::chrono::steady_clock::now();
    auto hist=static_cast<unsigned*>(bins.contents);
    float gain=1;int p50=-1;
    if(p.tone){
        gain=opt.lockedGain?opt.lockedGain/1024.f:SceneGainFromHistogram(hist,((p.w+3)/4)*((p.h+3)/4),&p50);
        if(!e.curve || e.lastGain!=gain || e.lastThirds!=opt.exposureThirds){
            std::vector<float> y;
            BuildAgxYLut(gain,y,opt.exposureThirds);
            e.lastThirds=opt.exposureThirds;
            e.curve=upload(y.data(),4*y.size());
            e.lastGain=gain;
        }
        if(!e.agxEncoding){
            const auto &lut=GetAgxOetf();
            e.agxEncoding=upload(lut.data(),2*lut.size());
        }
    }else if(!e.rawEncoding){
        std::vector<uint16_t> lut;
        BuildDisplayLut(lut);
        e.rawEncoding=upload(lut.data(),2*lut.size());
    }
    id<MTLBuffer> curve=p.tone?e.curve:bins,encode=p.tone?e.agxEncoding:e.rawEncoding;
    id<MTLBuffer> display=e.scratch,result=allocate(count*4);
    if(!display||!result||!curve||!encode)return false;
    cmd=[e.queue commandBuffer];
    run(3,linear,display,curve,encode); run(4,display,result);
    if(!complete()||opt.cancelled())return false;
    for(int i=0;i<4;i++){
        size_t n=0;for(int k=0;k<256;k++)n+=hist[i*256+k];
        if(n!=count)return false;
    }
    // An aliasing shared_ptr points at mapped BGRA bytes, but owns a strong
    // Metal buffer reference. Never recycle a result still used by the UI.
    struct Storage {id<MTLBuffer> buffer; explicit Storage(id<MTLBuffer> b):buffer(b){}};
    out.sharedPixels=std::shared_ptr<void>(std::make_shared<Storage>(result),result.contents);
    memcpy(out.histR,hist,1024);memcpy(out.histG,hist+256,1024);
    memcpy(out.histB,hist+512,1024);memcpy(out.histL,hist+768,1024);
    out.w=w;out.h=h;out.metal=true;out.quality=p.xt?90:91;out.sceneGain=gain;out.sceneP50Bin=p50;
    out.processMs=std::chrono::duration<double,std::milli>(mid-start).count();
    out.convertMs=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-mid).count();
    return true;
}catch(...){return false;}
