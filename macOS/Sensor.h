// RawLens macOS port, adapted from src/ for Apple platforms, 2026-12-22. GPL-3.0-only.
using UINT = unsigned;
struct Params{
    UINT w,h,flip,tone;
    UINT black[4];
    float wb[4],rows[3][4];
    UINT nh,ns,sharp,xt,phases[36];
    float white,clipValue;UINT fixedWhite;float floorG;UINT crop[4];
};
static_assert(sizeof(Params)==288);
bool prepare(LibRaw& raw,const DecodeOptions&opt,Params&p){
    auto &d=raw.imgdata;
    auto &s=d.sizes;
    auto &c=d.color;
    auto &i=d.idata;
    if(!d.rawdata.raw_image || i.colors!=3 || d.rawdata.ioparams.zero_is_bad ||
       d.rawdata.ioparams.fuji_width || s.pixel_aspect!=1. || s.raw_pitch<2u*s.raw_width ||
       (s.raw_pitch&1) || s.width<32 || s.height<32 || s.width>16384 || s.height>16384 ||
       s.left_margin+s.width>s.raw_width || s.top_margin+s.height>s.raw_height ||
       d.params.bad_pixels||d.params.dark_frame||opt.noiseReduction||!opt.demosaic)return false;
    p.w=s.width;p.h=s.height;p.flip=s.flip&7;p.tone=opt.tone;
    p.nh=opt.luma ? 1u:0u;
    p.sharp=opt.sharpen?ClampI(opt.sharpenAmount,0,150):0;
    float iso=d.other.iso_speed;
    p.ns=UINT(std::min(12800.f,std::max(100.f,iso)));
    p.crop[3]=opt.chroma ? p.ns : 0;
    p.sharp|=UINT(SharpenThreshold(iso))<<8;
    p.floorG=iso>=400.f?std::min(1050.f,5.f*std::sqrt(iso))/65535.f:0.f;
    p.xt=i.filters==9;
    if(p.xt&&!opt.xtrans)return false;
    if(!p.xt){
        UINT f=i.filters & ~((i.filters&0x55555555u)<<1);
        if(f!=0x16161616u&&f!=0x61616161u&&f!=0x49494949u&&f!=0x94949494u)return false;
    }
    UINT nr=c.cblack[4],nc=c.cblack[5];
    if((nr==0)!=(nc==0)||nr>(p.xt?1:2)||nc>(p.xt?1:2))return false;
    int counts[4]{};
    UINT common=65535;
    int side=p.xt?6:2;
    for(int y=0;y<side;y++)for(int x=0;x<side;x++){
        int k=raw.COLOR(y,x);
        if(k<0||k>(p.xt?2:3))return false;
        p.phases[y*side+x]=k;
        uint64_t b=uint64_t(c.black)+c.cblack[k];
        if(nr)b+=c.cblack[6+(y%nr)*nc+x%nc];
        if(b>65535||(counts[k] && p.black[k]!=b))return false;
        common=std::min(common,UINT(b));
        p.black[k]=UINT(b);counts[k]++;
    }
    if(p.xt && (counts[0]!=8||counts[1]!=20||counts[2]!=8))return false;
    if(c.maximum<=common || c.maximum>65535)return false;
    p.white=float(c.maximum-common);
    libraw_decoder_info_t info{};
    p.fixedWhite=raw.get_decoder_info(&info)!=LIBRAW_SUCCESS || (info.decoder_flags&LIBRAW_DECODER_FIXEDMAXC);
    double sums[4]{};int samples[4]{};
    for(int y=0;y<8;y++)for(int x=0;x<8;x++){
        int k=p.phases[(y%side)*side+x%side];
        sums[k]+=c.white[y][x];samples[k]++;
    }
    float largest=0;
    for(int k=0;k<4;k++){
        float v=c.as_shot_wb_applied?1.f:sums[0]&&sums[1]&&sums[2]&&sums[3]?
            float(samples[k]/sums[k]):c.cam_mul[k];
        if(k==3 && !v)v=p.wb[1];
        if(!std::isfinite(v)||v<=0)return false;
        p.wb[k]=v;largest=std::max(largest,v);
    }
    for(float&v:p.wb)v/=largest;
    p.clipValue=std::min({p.wb[0],p.wb[1],p.wb[2]});
    const double wide[3][3]={{.627452,.329249,.043299},{.069109,.919531,.011360},{.016398,.088030,.895572}};
    for(int a=0;a<3;a++)for(int b=0;b<3;b++){
        for(int k=0;k<3;k++)p.rows[a][b]+=float((p.tone?wide[a][k]:double(a==k))*c.rgb_cam[k][b]);
        if(!std::isfinite(p.rows[a][b]))return false;
    }
    return true;
}

