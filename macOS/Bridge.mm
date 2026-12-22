// RawLens macOS, GPL-3.0-only.
#import "Bridge.h"
#include "raw_engine.h"
#include "libraw/libraw.h"

@implementation RLFrame {

    CGImageRef _image;
}
-(CGImageRef)image{return _image;}
-(void)dealloc{if(_image)CGImageRelease(_image);}
-(void)load:(std::shared_ptr<ImageData>)data {
    auto &d=*data;
    if(d.w<=0||d.h<=0||(!d.sharedPixels && d.bgra.size()!=size_t(d.w)*d.h*4)){self.error=@"图像尺寸异常";return;}
    auto keeper=new std::shared_ptr<ImageData>(data);
    auto provider=CGDataProviderCreateWithData(keeper,d.pixels(),size_t(d.w)*d.h*4,[](void* value,const void*,size_t){
        delete static_cast<std::shared_ptr<ImageData>*>(value);
    });
    auto space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    _image=CGImageCreate(d.w,d.h,8,32,d.w*4,space,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,provider,nullptr,true,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);CGDataProviderRelease(provider);
    if(!_image){self.error=@"图像创建失败";return;}
    self.ms=d.totalMs; self.gain=d.sceneGain;
    self.engine=d.metal?(d.quality==90?@"Metal · X-Trans":@"Metal · 边缘导向"):(d.cfa?@"CPU · CFA":@"CPU · LibRaw");
    auto rows=[NSMutableArray array];
    for(auto &kv:d.exif.rows){
        auto key=@(NarrowUtf8(kv.first).c_str());
        if([key isEqual:@"文件夹"]||[key isEqual:@"输出尺寸"]||[key isEqual:@"文件"])continue;
        [rows addObject:@[key,@(NarrowUtf8(kv.second).c_str())]];
    }
    if(!d.metal && !d.cfa){
        NSDictionary *names=@{@0:@"双线性",@2:@"PPG",@3:@"AHD",@4:@"DCB",@11:@"DHT",@12:@"AAHD"};
        [rows addObject:@[@"去马赛克",names[@(d.quality)]?:@"LibRaw"]];
    }
    [rows addObject:@[@"配置文件",d.externalDcp?@"Adobe Standard":d.dualProfile?@"DNG 双光源":@"相机矩阵"]];
    [rows addObject:@[@"打开",[NSString stringWithFormat:@"%.0f ms",d.openMs]]];
    [rows addObject:@[@"解包",[NSString stringWithFormat:@"%.0f ms",d.unpackMs]]];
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
-(RLFrame *)decode:(NSString *)path settings:(RLSettings)c {
    RLFrame *f=[RLFrame new];f.rows=@[];f.error=@"";f.engine=@"";f.bins=[NSData data];
    try{
        DecodeOptions o;o.cancel=&_cancelled;o.metal=c.metal;o.demosaic=c.demosaic;o.sharpen=c.sharpen;o.colorMode=c.embedded;
        o.dcp=c.dcp;o.xtrans=c.xtrans;o.noiseReduction=c.noise;o.quality=c.quality;o.tone=c.tone;o.lockedGain=c.locked;o.chroma=!c.disableChroma;
        o.exposureThirds=c.exposureThirds;o.luma=c.luma;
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
NSData *RLPreview(NSString *path,int *flip){
    try {
        auto storage=std::make_unique<LibRaw>(); auto &raw=*storage;
        if(raw.open_file(path.fileSystemRepresentation)!=0||raw.unpack_thumb()!=0)return nil;
        auto &t=raw.imgdata.thumbnail;
        *flip=raw.imgdata.sizes.flip;
        if(t.tformat==LIBRAW_THUMBNAIL_JPEG&&t.thumb&&t.tlength)return [NSData dataWithBytes:t.thumb length:t.tlength];
    }catch(...){}
    return nil;
}

// Last resort for DNGs and other RAWs that have no embedded preview.
CGImageRef RLReduced(NSString *path) {
    try {
        auto raw=std::make_unique<LibRaw>();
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
