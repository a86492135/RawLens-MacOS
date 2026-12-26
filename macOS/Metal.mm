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
    id<MTLBuffer> scratch=nil, sensorUpload=nil, curve=nil, agxEncoding=nil, rawEncoding=nil;
    float lastGain=-1;
    double lastEV=0;
    uint64_t frame=0;
    void recycleLater(){
        uint64_t ticket=++frame;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),
            dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
                std::lock_guard<std::mutex> guard(lock);
                if(ticket==frame){scratch=nil;sensorUpload=nil;}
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
bool MetalAvailable(){return engine().ready;}
NSString *RLMetalStatus(){return engine().status;}

// This buffer belongs to a photo, never to the reusable engine scratch.
// It remains read-only across rapid EV changes and concurrent requests.
struct ExposureSource {
    Params params;
    id<MTLBuffer> linear,profile;
    uint hues=0,sats=0;
    float gain;
    int p50;
};

static bool render(LibRaw *raw,const DecodeOptions &opt,ImageData &out,
                   const float *table=nullptr,uint hues=0,uint sats=0) try {
    const auto prior=out.exposureSource;
    Params p{};
    if(prior) p=prior->params;
    else if(!raw || !prepare(*raw,opt,p)) return false;
    Engine& e=engine();
    if(!e.ready)return false;
    std::lock_guard<std::mutex> guard(e.lock);
    if(opt.cancelled())return false;
    auto dev=e.device;
    const size_t count=size_t(p.w)*p.h;
    auto start=std::chrono::steady_clock::now();
    auto allocate=[&](size_t len){return [dev newBufferWithLength:len options:MTLResourceStorageModeShared];};
    auto upload=[&](const void *ptr,size_t len){return [dev newBufferWithBytes:ptr length:len options:MTLResourceStorageModeShared];};
    // The upload buffer is owned by the serialized engine until both
    // command buffers complete. Never pool the per-photo output buffers.
    id<MTLBuffer> bins=allocate(4100), sensor=nil, linear=nil;
    // The DCP hue/saturation map belongs to this photo, including EV re-renders.
    id<MTLBuffer> profile=nil;
    if(prior){
        profile=prior->profile; hues=prior->hues; sats=prior->sats;
    }else if(hues || sats){
        if(!table || hues<2 || hues>360 || sats<2 || sats>256)return false;
        profile=upload(table,sizeof(float)*3*hues*sats);
        if(!profile)return false;
    }
    e.recycleLater();
    if(prior) linear=prior->linear;
    else {
        const auto& s=raw->imgdata.sizes;
        p.crop[0]=s.raw_pitch/2; p.crop[1]=s.left_margin; p.crop[2]=s.top_margin;
        size_t bytes=size_t(s.raw_pitch)*s.raw_height;
        if(p.crop[0]<s.raw_width||bytes>dev.maxBufferLength||count*8>dev.maxBufferLength ||
           count*20>dev.recommendedMaxWorkingSetSize/2)return false;
        if(!raw->imgdata.rawdata.raw_image || !bytes)return false;
        if(e.sensorUpload.length<bytes || e.sensorUpload.length>2*bytes)
            e.sensorUpload=allocate(bytes);
        sensor=e.sensorUpload;
        if(!sensor)return false;
        memcpy(sensor.contents,raw->imgdata.rawdata.raw_image,bytes);
        if(opt.cancelled())return false;
        linear=[dev newBufferWithLength:count*8 options:MTLResourceStorageModePrivate];
    }
    if(e.scratch.length<count*4 || e.scratch.length>count*8)
        e.scratch=[dev newBufferWithLength:count*4 options:MTLResourceStorageModePrivate];
    if(!bins||!e.scratch||!linear)return false;
    const uint w=p.flip&4?p.h:p.w,h=p.flip&4?p.w:p.h;
    // Generate the scrolling/fit rendition inside the final shader.
    // One extra byte per source pixel, no readback or separate GPU pass.
    const uint fw=(w+1)/2,fh=(h+1)/2;
    const size_t fitBytes=size_t(fw)*fh*4;
    id<MTLBuffer> fit=nil;
    if(std::max(w,h)>=5000 && fitBytes<=96000000 && count*21<=dev.recommendedMaxWorkingSetSize/2)
        fit=allocate(fitBytes);
    id<MTLCommandBuffer> cmd=nil;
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
        if(index==3){
            const uint dims[]={hues,sats};
            [enc setBuffer:(profile ?: bins) offset:0 atIndex:6];
            [enc setBytes:dims length:sizeof dims atIndex:7];
        }
        if(index==4){
            const uint makeFit=fit!=nil;
            [enc setBuffer:(fit ?: bins) offset:(fit ? 0:4096) atIndex:4];
            [enc setBytes:&makeFit length:sizeof(makeFit) atIndex:5];
        }
        auto group=MTLSizeMake(16,16,1);
        if(index==4)[enc dispatchThreadgroups:MTLSizeMake((w+15)/16,(h+15)/16,1) threadsPerThreadgroup:group];
        else [enc dispatchThreads:MTLSizeMake(index<3?p.w:w,index<3?p.h:h,1) threadsPerThreadgroup:group];
        [enc endEncoding];
    };
    auto complete=[&](){[cmd commit];[cmd waitUntilCompleted];return cmd.status==MTLCommandBufferStatusCompleted;};
    if(!prior){
        cmd=[e.queue commandBuffer];
        if(!p.fixedWhite)run(0,sensor,nil);
        run(1,sensor,e.scratch);run(2,e.scratch,linear);
        if(!complete()||opt.cancelled())return false;
        sensor=nil;
    }
    auto mid=std::chrono::steady_clock::now();
    auto hist=static_cast<unsigned*>(bins.contents);
    float gain=prior ? prior->gain : 1;
    int p50=prior ? prior->p50 : -1;
    if(p.tone){
        if(!prior) gain=opt.lockedGain?opt.lockedGain/1024.f:SceneGainFromHistogram(hist,((p.w+3)/4)*((p.h+3)/4),&p50);
        if(!e.curve || e.lastGain!=gain || e.lastEV!=opt.exposureEV){
            std::vector<float> y;
            BuildAgxYLut(gain,y,opt.exposureEV);
            e.lastEV=opt.exposureEV;
            if(e.curve.length!=4*y.size()) e.curve=allocate(4*y.size());
            if(e.curve) memcpy(e.curve.contents,y.data(),4*y.size());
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
    // On EV re-render even an allocation failure must drop the old fit image.
    out.fitPixels.reset();
    out.previewW=out.previewH=0;
    if(fit){
        out.fitPixels=std::shared_ptr<void>(std::make_shared<Storage>(fit),fit.contents);
        out.previewW=fw;out.previewH=fh;
    }
    memcpy(out.histR,hist,1024);memcpy(out.histG,hist+256,1024);
    memcpy(out.histB,hist+512,1024);memcpy(out.histL,hist+768,1024);
    out.w=w;out.h=h;out.metal=true;out.quality=p.xt?90:91;out.sceneGain=gain;out.sceneP50Bin=p50;
    if(prior){
        // Leave original per-stage decode timings intact.
        out.adjustmentMs=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
        return true;
    }
    if(p.tone && count*12<=dev.recommendedMaxWorkingSetSize/5 && count*12<=800000000){
        auto source=std::make_shared<ExposureSource>();
        source->profile=profile;source->hues=hues;source->sats=sats;
        source->params=p;source->linear=linear;source->gain=gain;source->p50=p50;
        out.exposureSource=std::move(source);
    }
    out.processMs=std::chrono::duration<double,std::milli>(mid-start).count();
    out.convertMs=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-mid).count();
    return true;
}catch(...){return false;}

bool MetalDevelop(LibRaw &raw,const DecodeOptions &opt,ImageData &out,
                  const float *table,uint hues,uint sats) {
    return render(&raw,opt,out,table,hues,sats);
}
bool MetalReExpose(ImageData &out,const DecodeOptions &opt) {
    return out.exposureSource && render(nullptr,opt,out);
}
