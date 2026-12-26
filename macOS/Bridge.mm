// RawLens macOS, GPL-3.0-only.
#import "Bridge.h"
#import <CoreImage/CoreImage.h>
#include "raw_engine.h"
#include "ParallelRaw.h"
#include "AFFrame.h"

// Decode sensor data, never the camera JPEG. Render directly into the
// 16-bit buffer used by the same AgX path as native LibRaw frames.
bool AppleRawLinear(const std::wstring &path,const DecodeOptions &opt,LinearRaw &out) {
    @autoreleasepool {
        @try {
            static CIContext *context;
            static dispatch_once_t once;
            dispatch_once(&once, ^{
                context=[CIContext contextWithOptions:@{kCIContextCacheIntermediates:@NO}];
            });
            auto url=[NSURL fileURLWithPath:@(NarrowUtf8(path).c_str())];
            CIRAWFilter *filter=[CIRAWFilter filterWithImageURL:url];
            if(!filter || opt.cancelled()) return false;
            filter.draftModeEnabled=NO;
            filter.scaleFactor=1;
            filter.boostAmount=0;
            // Retain the camera's baseline. Leave one stop of highlight
            // headroom before AgX metering and the user's exposure offset.
            filter.exposure=-1;
            if(filter.isSharpnessSupported) filter.sharpnessAmount=0;
            if(!opt.chroma && filter.isColorNoiseReductionSupported) filter.colorNoiseReductionAmount=0;
            if(!opt.luma && filter.isLuminanceNoiseReductionSupported) filter.luminanceNoiseReductionAmount=0;
            CIImage *image=filter.outputImage;
            if(!image || opt.cancelled()) return false;
            CGRect rect=image.extent;
            auto w=rect.size.width,h=rect.size.height;
            if(!std::isfinite(w) || !std::isfinite(h) || w<32 || h<32 || w>20000 || h>20000 ||
               w*h>120000000 || w!=floor(w) || h!=floor(h)) return false;
            out.width=int(w); out.height=int(h);
            const size_t count=size_t(w)*size_t(h);
            out.pixels.reset(new LinearPixel[count]());
            auto dest=[[CIRenderDestination alloc] initWithBitmapData:out.pixels.get()
                width:out.width height:out.height bytesPerRow:out.width*sizeof(LinearPixel) format:kCIFormatRGBA16];
            auto space=CGColorSpaceCreateWithName(kCGColorSpaceLinearITUR_2020);
            if(!space) return false;
            dest.colorSpace=space;
            CGColorSpaceRelease(space);
            dest.flipped=YES;
            NSError *error=nil;
            auto task=[context startTaskToRender:image fromRect:rect toDestination:dest atPoint:CGPointZero error:&error];
            if(!task || ![task waitUntilCompletedAndReturnError:&error] || error || opt.cancelled()) return false;
            // A missing platform codec can yield a transparent placeholder.
            return out.pixels[count/2][3]!=0;
        } @catch(NSException *exception) { return false; }
    }
}

static NSArray<NSValue *> *Regions(const af::Regions &focus) {
    auto areas=[NSMutableArray array];
    for(const auto &r:focus)
        [areas addObject:[NSValue valueWithRect:CGRectMake(r.x-r.w/2,r.y-r.h/2,r.w,r.h)]];
    return areas;
}

@implementation RLFrame {

    CGImageRef _image, _fitImage;
    std::shared_ptr<ImageData> _payload;
}
-(std::shared_ptr<ImageData>)payload {return _payload;}
-(NSUInteger)linearCost {return _payload ? size_t(_payload->w)*_payload->h*8 : 0;}
-(double)adjustmentMs {return _payload ? _payload->adjustmentMs : 0;}
-(CGImageRef)image{return _image;}
-(CGImageRef)fitImage{return _fitImage;}
-(void)dealloc{if(_image)CGImageRelease(_image);if(_fitImage)CGImageRelease(_fitImage);}
-(void)load:(std::shared_ptr<ImageData>)data {
    auto &d=*data;
    if(d.w<=0||d.h<=0||(!d.sharedPixels && d.bgra.size()!=size_t(d.w)*d.h*4)){self.error=@"图像尺寸异常";return;}
    // A layer transition needs only final pixels, not the linear exposure
    // buffer or any metadata once the owning photo has been evicted.
    auto keeper=new std::shared_ptr<void>(d.sharedPixels ? d.sharedPixels : std::shared_ptr<void>(data));
    auto provider=CGDataProviderCreateWithData(keeper,d.pixels(),size_t(d.w)*d.h*4,[](void* value,const void*,size_t){
        delete static_cast<std::shared_ptr<void>*>(value);
    });
    auto space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _image=CGImageCreate(d.w,d.h,8,32,d.w*4,space,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,provider,nullptr,true,kCGRenderingIntentDefault);
    if(d.fitPixels && d.previewW>0 && d.previewH>0) {
        auto storage=new std::shared_ptr<void>(d.fitPixels);
        auto fit=CGDataProviderCreateWithData(storage,d.fitPixels.get(),size_t(d.previewW)*d.previewH*4,
            [](void *p,const void*,size_t){delete static_cast<std::shared_ptr<void>*>(p);});
        if(fit) {
            _fitImage=CGImageCreate(d.previewW,d.previewH,8,32,d.previewW*4,space,
                kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,fit,nullptr,true,kCGRenderingIntentDefault);
            CGDataProviderRelease(fit);
        }else delete storage;
    }
    CGColorSpaceRelease(space);CGDataProviderRelease(provider);
    self.focusAreas=Regions(d.exif.focus);
    if(!_image){self.error=@"图像创建失败";return;}
    if(d.exposureSource) _payload=data;
    self.ms=d.totalMs; self.gain=d.sceneGain;
    self.systemRaw=d.systemRaw;
    self.engine=d.systemRaw?@"macOS RAW · AgX":d.metal?(d.quality==90?@"Metal · X-Trans":@"Metal · 边缘导向"):(d.cfa?@"CPU · CFA":@"CPU · LibRaw");
    auto rows=[NSMutableArray array];
    for(auto &kv:d.exif.rows){
        auto key=@(NarrowUtf8(kv.first).c_str());
        if([key isEqual:@"文件夹"]||[key isEqual:@"输出尺寸"]||[key isEqual:@"文件"])continue;
        [rows addObject:@[key,@(NarrowUtf8(kv.second).c_str())]];
    }
    if(!d.metal && !d.cfa && !d.systemRaw){
        NSDictionary *names=@{@0:@"双线性",@2:@"PPG",@3:@"AHD",@4:@"DCB",@11:@"DHT",@12:@"AAHD"};
        [rows addObject:@[@"去马赛克",names[@(d.quality)]?:@"LibRaw"]];
    }
    [rows addObject:@[@"配置文件",d.systemRaw?@"macOS RAW":d.externalDcp?@"Adobe Standard":d.dualProfile?@"DNG 双光源":@"相机矩阵"]];
    [rows addObject:@[@"打开",[NSString stringWithFormat:@"%.0f ms",d.openMs]]];
    if(!d.systemRaw) [rows addObject:@[@"解包",[NSString stringWithFormat:@"%.0f ms",d.unpackMs]]];
    [rows addObject:@[@"显影",[NSString stringWithFormat:@"%.0f ms",d.processMs]]];
    [rows addObject:@[@"转换",[NSString stringWithFormat:@"%.0f ms",d.convertMs]]];
    // Include setup, queue waits, EXIF and other work outside timed passes.
    double overhead=d.totalMs-d.openMs-d.unpackMs-d.processMs-d.convertMs;
    if(overhead>=0.5)[rows addObject:@[@"准备与其他",[NSString stringWithFormat:@"%.0f ms",overhead]]];
    self.rows=rows;
    NSMutableData *bins=[NSMutableData data];
    for(auto c:{d.histR,d.histG,d.histB,d.histL})[bins appendBytes:c length:1024];
    self.bins=bins;
}
@end

@implementation RLRequest {
    std::atomic<int> _cancelled;
}
-(instancetype)init {
    if((self=[super init]))_cancelled.store(0);
    return self;
}
-(void)cancel {_cancelled.store(1);}
-(BOOL)isCancelled {return _cancelled.load()!=0;}
-(RLFrame *)adjust:(RLFrame *)previous exposure:(double)ev {
    try {
        auto data=[previous payload];
        if (!data || !data->exposureSource || !std::isfinite(ev) || std::abs(ev)>1 || self.isCancelled) return nil;
        auto next=std::make_shared<ImageData>(*data);
        DecodeOptions opt;opt.cancel=&_cancelled;opt.exposureEV=ev;
        if (!MetalReExpose(*next,opt) || self.isCancelled) return nil;
        RLFrame *f=[RLFrame new]; f.error=@"";
        [f load:next];
        return f.image ? f : nil;
    } catch(...) {return nil;}
}
-(RLFrame *)decode:(NSString *)path settings:(RLSettings)c {
    RLFrame *f=[RLFrame new];f.rows=@[];f.focusAreas=@[];f.error=@"";f.engine=@"";f.bins=[NSData data];
    try{
        DecodeOptions o;o.cancel=&_cancelled;o.metal=c.metal;o.demosaic=c.demosaic;o.sharpen=c.sharpen;o.colorMode=c.embedded;
        if (auto cb=self.onUnpacked) o.unpacked=[cb](){cb();};
        o.dcp=c.dcp;o.xtrans=c.xtrans;o.noiseReduction=c.noise;o.quality=c.quality;o.tone=c.tone;o.lockedGain=c.locked;o.chroma=!c.disableChroma;
        o.exposureEV=c.exposureEV;o.luma=c.luma;o.preferSystem=c.preferSystem;
        std::shared_ptr<ImageData> data;
        std::wstring err;
        if(DecodeFullRaw(WidenUtf8(path.fileSystemRepresentation),o,&_cancelled,0,data,err)){
            [f load:data];
        }else f.error=err.empty()?@"无法显影此 RAW":@(NarrowUtf8(err).c_str());
    }catch(...){f.error=@"解码失败，请检查文件是否完整或可用内存是否充足";}
    return f;
}
@end
RLFrame *RLDecode(NSString *path,RLSettings c){
    return [[RLRequest new] decode:path settings:c];
}
@implementation RLMetadata
@end
RLMetadata *RLReadMetadata(NSString *path){
    // Read only the container, even if macOS has no decoder for this camera.
    try {
        auto raw=std::make_unique<LibRaw>();
        if(raw->open_file(path.fileSystemRepresentation)!=0)return nil;
        const auto &meta=raw->imgdata.idata;
        auto result=[RLMetadata new];
        result.focusAreas=Regions(af::read(raw->imgdata));
        if(!meta.xmpdata || !meta.xmplen || meta.xmplen>8*1024*1024)return result;
        auto n=meta.xmplen;
        while(n && meta.xmpdata[n-1]==0)--n;
        if(n)result.packet=[NSData dataWithBytes:meta.xmpdata length:n];
        return result;
    }catch(...){return nil;}
}

NSData *RLPreview(NSString *path,int *flip,int edge){
    try {
        auto storage=std::make_unique<LibRaw>(); auto &raw=*storage;
        if(raw.open_file(path.fileSystemRepresentation)!=0)return nil;
        // Many NEF/CR3 files have a 1620 px preview alongside a 20+ MP JPEG.
        // Select the smallest suitable image only for transient previews.
        const auto &items=raw.imgdata.thumbs_list;
        int index=-1,best=INT_MAX;
        if(edge>0 && edge<=1900){
            const int target=std::min(edge,1500);
            for(int i=0;i<items.thumbcount && i<LIBRAW_THUMBNAIL_MAXCOUNT;++i){
                const auto &item=items.thumblist[i];
                int size=std::max(item.twidth,item.theight);
                if(item.tformat!=LIBRAW_INTERNAL_THUMBNAIL_JPEG || size<target || size>=best
                   || std::min(item.twidth,item.theight)<target/4 || !item.tlength)continue;
                index=i; best=size;
            }
        }
        if(index>=0 && raw.unpack_thumb_ex(index)==0){
            const auto &t=raw.imgdata.thumbnail;
            if(t.tformat==LIBRAW_THUMBNAIL_JPEG && t.thumb && t.tlength){
                *flip=raw.imgdata.sizes.flip;
                return [NSData dataWithBytes:t.thumb length:t.tlength];
            }
        }
        if(index>=0){
            raw.recycle();
            if(raw.open_file(path.fileSystemRepresentation)!=0)return nil;
        }
        if(raw.unpack_thumb()!=0)return nil;
        auto &t=raw.imgdata.thumbnail;
        *flip=raw.imgdata.sizes.flip;
        if(t.tformat==LIBRAW_THUMBNAIL_JPEG&&t.thumb&&t.tlength)return [NSData dataWithBytes:t.thumb length:t.tlength];
    }catch(...){}
    return nil;
}

// Last resort for DNGs and other RAWs that have no embedded preview.
CGImageRef RLReduced(NSString *path) {
    try {
        auto raw=std::make_unique<ParallelRaw>();
        auto &p=raw->imgdata.params;
        p.half_size=1;p.use_camera_wb=1;p.user_qual=0;p.output_bps=8;p.output_color=1;
        if(raw->open_file(path.fileSystemRepresentation)||raw->unpack()||raw->dcraw_process())return nullptr;
        int code=0;
        auto mem=raw->dcraw_make_mem_image(&code);
        if(!mem)return nullptr;
        if(code||mem->colors!=3||mem->bits!=8||!mem->width||!mem->height||mem->data_size<size_t(mem->width)*mem->height*3){
            LibRaw::dcraw_clear_mem(mem);return nullptr;
        }
        auto space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        auto provider=CGDataProviderCreateWithData(mem,mem->data,mem->data_size,[](void *info,const void *,size_t){
            LibRaw::dcraw_clear_mem(static_cast<libraw_processed_image_t*>(info));
        });
        auto result=CGImageCreate(mem->width,mem->height,8,24,mem->width*3,space,kCGImageAlphaNone,provider,nullptr,true,kCGRenderingIntentDefault);
        CGColorSpaceRelease(space);CGDataProviderRelease(provider);
        return result;
    }catch(...){return nullptr;}
}
