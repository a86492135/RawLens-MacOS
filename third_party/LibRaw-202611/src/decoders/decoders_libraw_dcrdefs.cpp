/* -*- C++ -*-
 * Copyright 2019-2026 LibRaw LLC (info@libraw.org)
 *
 LibRaw is free software; you can redistribute it and/or modify
 it under the terms of the one of two licenses as you choose:

1. GNU LESSER GENERAL PUBLIC LICENSE version 2.1
   (See file LICENSE.LGPL provided in LibRaw distribution archive for details).

2. COMMON DEVELOPMENT AND DISTRIBUTION LICENSE (CDDL) Version 1.0
   (See file LICENSE.CDDL provided in LibRaw distribution archive for details).

 */

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#include <memory>
#include <atomic>
#include <mutex>
#include <algorithm>
#include <cstdlib>
#include <vector>
#include <cstring>
// RawLens macOS, 2026-12-23. Fast path for Sony's single-table lossless
// JPEG, predictor 1, four interleaved components, no restart segments.
// A failed probe leaves the LibRaw input cursor and predictor untouched.
static bool readSonyTile(const unsigned char *data,size_t size,
                         const unsigned short *codes,int precision,
                         unsigned short *dst,int stride,
                         std::vector<unsigned char>& scratch) {
  const int depth=codes[0];
  if(depth<1 || depth>11 || precision!=14)return false;
  // The table packs total bit consumption and difference width together.
  unsigned short lookup[2048];
  for(int j=0;j<(1<<depth);++j){
    unsigned prefix=codes[j+1]>>8, extra=codes[j+1]&255;
    if(extra>14 || prefix>unsigned(depth))return false;
    lookup[j]=prefix ? ((prefix+extra)<<8)|extra : 0;
  }
  // Remove FF stuffing once per tile rather than per sample. The final
  // padding supports bounded word reads, never extra decoded samples.
  scratch.resize(size+8);
  size_t n=0,i=0;
  while(i<size){
    unsigned byte=data[i++];
    if(byte==255){
      if(i==size)return false;
      if(data[i]==0xd9)break;
      if(data[i++]!=0)return false;
    }
    scratch[n++]=static_cast<unsigned char>(byte);
  }
  if(i==size || data[i]!=0xd9 || n==0)return false;
  memset(scratch.data()+n,0,8);
  unsigned pos=0;
  int initial[4]={8192,8192,8192,8192};
  for(int y=0;y<256;++y){
    auto top=dst+2*y*stride;
    auto bottom=top+stride;
    int rgb[4]={initial[0],initial[1],initial[2],initial[3]};
    for(int x=0;x<256;++x){
      for(int c=0;c<4;++c){
        if((pos>>3)>=n)return false;
        unsigned word;
        memcpy(&word,scratch.data()+(pos>>3),4);
        word=__builtin_bswap32(word)<<(pos&7);
        unsigned entry=lookup[word>>(32-depth)];
        unsigned used=entry>>8,extra=entry&255;
        if(!used)return false;
        pos+=used;
        int mask=(1<<extra)-1;
        int value=(word>>(32-used))&mask;
        rgb[c]+=value-((value<(1<<extra)/2)?mask:0);
        if(unsigned(rgb[c])>=16384)return false;
      }
      if(!x)memcpy(initial,rgb,sizeof rgb);
      top[2*x]=rgb[0];top[2*x+1]=rgb[1];
      bottom[2*x]=rgb[2];bottom[2*x+1]=rgb[3];
    }
  }
  return pos<=8*n && 8*n-pos<8;
}

#endif
#include "../../internal/dcraw_defs.h"


void LibRaw::packed_tiled_dng_load_raw()
{
  ushort *rp;
  unsigned row, col;

  int ss = shot_select;
  shot_select = libraw_internal_data.unpacker_data.dng_frames[LIM(ss, 0, (LIBRAW_IFD_MAXCOUNT * 2 - 1))] & 0xff;
  std::vector<ushort> pixel;

  try
  {
    int ntiles = 1 + (raw_width) / tile_width;
    if ((unsigned)ntiles * tile_width > raw_width * 2u) throw LIBRAW_EXCEPTION_ALLOC;
    pixel.resize(tile_width * ntiles * tiff_samples);
  }
  catch (...)
  {
    throw LIBRAW_EXCEPTION_ALLOC; // rethrow
  }
  try
  {
      unsigned trow = 0, tcol = 0;
      INT64 save;
      while (trow < raw_height)
      {
        checkCancel();
        save = ftell(ifp);
        if (tile_length < INT_MAX)
          fseek(ifp, get4(), SEEK_SET);

        for (row = 0; row < tile_length && (row + trow) < raw_height; row++)
        {
          if (tiff_bps == 16)
            read_shorts(pixel.data(), tile_width * tiff_samples);
          else
          {
            getbits(-1);
            for (col = 0; col < tile_width * tiff_samples; col++)
              pixel[col] = getbits(tiff_bps);
          }
          for (rp = pixel.data(), col = 0; col < tile_width; col++)
            adobe_copy_pixel(trow+row, tcol+col, &rp);
        }
        fseek(ifp, save + 4, SEEK_SET);
        if ((tcol += tile_width) >= raw_width)
          trow += tile_length + (tcol = 0);
      }
  }
  catch (...)
  {
    shot_select = ss;
    throw;
  }
  shot_select = ss;
}


#pragma push_macro("data_error")
#undef data_error
void LibRaw::sony_ljpeg_load_raw()
{
#ifdef __APPLE__
  // RawLens macOS, 2026-12-22. Only independent four-channel Sony JPEG
  // tiles with exact sensor coverage. Never share the input cursor or
  // predictor state between workers. Keep the original reader as fallback.
  if (raw_image && tile_width==512 && tile_length==512 && raw_width%512==0 &&
      raw_height%512==0 && raw_width && raw_height && !dng_version &&
      !std::getenv("RAWLENS_SONY_SERIAL")) {
    const int nx=raw_width/512, nt=nx*(raw_height/512);
    const INT64 table=ftell(ifp), fileSize=ifp->size();
    bool cancelled=false;
    auto parallel=[&]() -> bool {
      if(nt<4 || nt>1024 || table<0 || table+nt*4LL>fileSize)return false;
      std::vector<INT64> logical(nt);
      for(int i=0;i<nt;++i) {
        logical[i]=get4();
        if(logical[i]<table+nt*4LL || logical[i]>=fileSize)return false;
      }
      // The TIFF directory is row-major, Sony stores the payload in
      // column order. Sort only the boundaries, not the output positions.
      auto off=logical;
      std::sort(off.begin(),off.end());
      off.push_back(fileSize);
      // The final tile can have a trailing preview. Bound total memory
      // independently of the size reported by the TIFF directory.
      const INT64 cap=2LL<<20;
      off[nt]=std::min<INT64>(fileSize,off[nt-1]+cap);
      for(int i=0;i<nt;++i)if(off[i+1]-off[i]>cap||off[i+1]-off[i]<32)return false;
      const INT64 length=off[nt]-off[0];
      if(length<=0||length>192LL*1024*1024)return false;
      // RawLens macOS 2026-12-26. Stream physical runs of tiles while
      // other workers decode the previous run. Only the reader touches
      // ifp. The release/acquire boundary publishes complete tiles, never
      // partial data. Logical positions still identify disjoint outputs.
      std::vector<int> destination(nt);
      for(int k=0;k<nt;++k)
        destination[std::lower_bound(off.begin(),off.end(),logical[k])-off.begin()]=k;
      std::unique_ptr<unsigned char[]> payload(new unsigned char[size_t(length)]);
      if(fseek(ifp,off[0],SEEK_SET))return false;
      const bool fast=!std::getenv("RAWLENS_SONY_LEGACY");
      std::atomic<int> next{0},ready{0};
      std::atomic<bool> failed{false};
      std::mutex inputLock;
      auto ensureTile=[&](int index) -> bool {
        constexpr int run=12;
        int available=ready.load(std::memory_order_acquire);
        if(available==nt || index+run<available)return true;
        std::unique_lock<std::mutex> lock(inputLock,std::defer_lock);
        if(index>=available)lock.lock();
        else if(!lock.try_lock())return true;
        if(failed.load())return false;
        int first=ready.load(std::memory_order_relaxed);
        if(first==nt || (first!=available && index<first))return true;
        if(callbacks.progress_cb && callbacks.progress_cb(callbacks.progresscb_data,
              LIBRAW_PROGRESS_LOAD_RAW,first,nt)){
          cancelled=true;
          failed=true;
          return false;
        }
        const int end=std::min(nt,std::max(first+run,index+1));
        const INT64 bytes=off[end]-off[first];
        if(fread(payload.get()+(off[first]-off[0]),1,bytes,ifp)!=bytes){
          failed=true;
          return false;
        }
        ready.store(end,std::memory_order_release);
        return true;
      };
      auto worker=[&](size_t) {
        try{
          std::vector<unsigned char> scratch;
          auto decoder=std::make_unique<LibRaw>();
          while(!failed.load(std::memory_order_relaxed)){
            const int index=next.fetch_add(1,std::memory_order_relaxed);
            if(index>=nt || !ensureTile(index))break;
            const int k=destination[index];
            const auto len=off[index+1]-off[index];
            auto tile=payload.get()+(off[index]-off[0]);
            LibRaw_buffer_datastream stream(tile,len);
            struct jhead head={};
            decoder->ifp=&stream;
            try {
              if(!decoder->ljpeg_start(&head,0) || head.algo!=0xc3 || head.clrs!=4 ||
                 head.sraw || head.wide!=256 || head.high!=256 || head.bits<1 ||
                 head.bits>16 || !head.row || !head.restart)
                failed=true;
              else {
                const int top=k/nx*512,left=k%nx*512;
                const auto start=stream.tell();
                bool direct=fast && head.psv==1 && head.restart==INT_MAX &&
                    head.huff[0] && head.huff[0]==head.huff[1] &&
                    head.huff[0]==head.huff[2] && head.huff[0]==head.huff[3] &&
                    start>0 && start<len &&
                    readSonyTile(tile+start,len-start,
                                 head.huff[0],head.bits,&RAW(top,left),raw_width,scratch);
                if(!direct)for(int y=0;y<256;++y){
                  auto src=decoder->ljpeg_row(y,&head);
                  auto even=&RAW(top+y*2,left);
                  auto odd=even+raw_width;
                  for(int x=0;x<256;++x,src+=4){
                    even[2*x]=src[0];even[2*x+1]=src[1];
                    odd[2*x]=src[2];odd[2*x+1]=src[3];
                  }
                }
                if(decoder->libraw_internal_data.unpacker_data.data_error)failed=true;
              }
            }catch(...){failed=true;}
            decoder->ifp=nullptr;
            decoder->ljpeg_end(&head);
          }
        }catch(...){failed=true;}
      };
      dispatch_apply_f(std::min(8,nt),DISPATCH_APPLY_AUTO,&worker,[](void *context,size_t i){
          (*static_cast<decltype(worker)*>(context))(i);
      });
      return !failed.load();
    };
    bool decoded=false;
    checkCancel();
    try { decoded=parallel(); }catch(...){decoded=false;}
    if(cancelled)throw LIBRAW_EXCEPTION_CANCELLED_BY_CALLBACK;
    checkCancel();
    if(fseek(ifp,table+(decoded?4LL*nt:0),SEEK_SET))throw LIBRAW_EXCEPTION_IO_CORRUPT;
    if(decoded)return;
  }
#endif

  unsigned trow = 0, tcol = 0, jrow, jcol, row, col;
  INT64 save;
  struct jhead jh;

  while (trow < raw_height)
  {
    checkCancel();
    save = ftell(ifp); // We're at
    if (tile_length < INT_MAX)
      fseek(ifp, get4(), SEEK_SET);
    if (!ljpeg_start(&jh, 0))
      break;
    try
    {
      for (row = jrow = 0; jrow < (unsigned)jh.high && trow+row < raw_height-1; jrow++, row += 2)
      {
        checkCancel();
        ushort(*rowp)[4] = (ushort(*)[4])ljpeg_row(jrow, &jh);
        for (col = jcol = 0; jcol < (unsigned)jh.wide && tcol+col < raw_width-1; jcol++, col += 2)
        {
          RAW(trow + row, tcol + col) = rowp[jcol][0];
          RAW(trow + row, tcol + col + 1) = rowp[jcol][1];
          RAW(trow + row + 1, tcol + col) = rowp[jcol][2];
          RAW(trow + row + 1, tcol + col + 1) = rowp[jcol][3];
        }
      }
    }
    catch (...)
    {
      ljpeg_end(&jh);
      throw;
    }
    fseek(ifp, save + 4, SEEK_SET);
    if ((tcol += tile_width) >= raw_width)
      trow += tile_length + (tcol = 0);
    ljpeg_end(&jh);
  }
}

#pragma pop_macro("data_error")

void LibRaw::nikon_coolscan_load_raw()
{
  int clrs = colors == 3 ? 3 : 1;

  if (clrs == 3 && !image)
    throw LIBRAW_EXCEPTION_IO_CORRUPT;

  if(clrs == 1 && !raw_image)
    throw LIBRAW_EXCEPTION_IO_CORRUPT;

  int bypp = tiff_bps <= 8 ? 1 : 2;
  int bufsize = width * clrs * bypp;
  unsigned char *buf = (unsigned char *)calloc(bufsize,1);
  unsigned short *ubuf = (unsigned short *)buf;

  if (tiff_bps <= 8)
    gamma_curve(1.0 / imgdata.rawparams.coolscan_nef_gamma, 0., 1, 255);
  else
    gamma_curve(1.0 / imgdata.rawparams.coolscan_nef_gamma, 0., 1, 65535);
  fseek(ifp, data_offset, SEEK_SET);
  for (int row = 0; row < raw_height; row++)
  {
	  if (tiff_bps <= 8)
	  {
		  if (fread(buf, 1, bufsize, ifp) < bufsize)
			  derror(); // will raise EOF exception on eof
	  }
      else
          read_shorts(ubuf,width*clrs);

    unsigned short(*ip)[4] = (unsigned short(*)[4])image + row * width;
    unsigned short *rp =  raw_image + row * raw_width;

    if (is_NikonTransfer == 2)
    { // it is also (tiff_bps == 8)
        if (clrs == 3)
        {
          for (int col = 0; col < width; col++)
          {
            ip[col][0] = ushort(((float)curve[buf[col * 3]]) / 255.0f);
            ip[col][1] = ushort(((float)curve[buf[col * 3 + 1]]) / 255.0f);
            ip[col][2] = ushort(((float)curve[buf[col * 3 + 2]]) / 255.0f);
            ip[col][3] = 0;
          }
        }
        else
        {
          for (int col = 0; col < width; col++)
            rp[col] = ushort(((float)curve[buf[col]]) / 255.0f);
        }
    }
    else if (tiff_bps <= 8)
    {
        if (clrs == 3)
        {
          for (int col = 0; col < width; col++)
          {
            ip[col][0] = curve[buf[col * 3]];
            ip[col][1] = curve[buf[col * 3 + 1]];
            ip[col][2] = curve[buf[col * 3 + 2]];
            ip[col][3] = 0;
          }
        }
        else
        {
          for (int col = 0; col < width; col++)
            rp[col] = curve[buf[col]];
        }
    }
    else
    {
        if (clrs == 3)
        {
          for (int col = 0; col < width; col++)
          {
            ip[col][0] = curve[ubuf[col * 3]];
            ip[col][1] = curve[ubuf[col * 3 + 1]];
            ip[col][2] = curve[ubuf[col * 3 + 2]];
            ip[col][3] = 0;
          }
        }
        else
        {
          for (int col = 0; col < width; col++)
            rp[col] = curve[ubuf[col]];
        }
    }
  }
  free(buf);
}

void LibRaw::broadcom_load_raw()
{
  uchar *dp;
  int rev, row, col, c;
  rev = 3 * (order == 0x4949);
  std::vector<uchar> data(raw_stride * 2);

  for (row = 0; row < raw_height; row++)
  {
    if (fread(data.data() + raw_stride, 1, raw_stride, ifp) < raw_stride)
      derror();
    FORC(raw_stride) data[c] = data[raw_stride + (c ^ rev)];
    for (dp = data.data(), col = 0; col < raw_width; dp += 5, col += 4)
      FORC4 RAW(row, col + c) = (dp[c] << 2) | (dp[4] >> (c << 1) & 3);
  }
}

void LibRaw::android_tight_load_raw()
{
  uchar *data, *dp;
  int bwide, row, col, c;

  bwide = -(-5 * raw_width >> 5) << 3;
  data = (uchar *)calloc(bwide,1);
  for (row = 0; row < raw_height; row++)
  {
    if (fread(data, 1, bwide, ifp) < bwide)
      derror();
    for (dp = data, col = 0; col < raw_width; dp += 5, col += 4)
      FORC4 RAW(row, col + c) = (dp[c] << 2) | (dp[4] >> (c << 1) & 3);
  }
  free(data);
}

void LibRaw::android_loose_load_raw()
{
  uchar *data, *dp;
  int bwide, row, col, c;
  UINT64 bitbuf = 0;

  bwide = (raw_width + 5) / 6 << 3;
  data = (uchar *)calloc(bwide,1);
  for (row = 0; row < raw_height; row++)
  {
    if (fread(data, 1, bwide, ifp) < bwide)
      derror();
    for (dp = data, col = 0; col < raw_width; dp += 8, col += 6)
    {
      FORC(8) bitbuf = (bitbuf << 8) | dp[c ^ 7];
      FORC(6) RAW(row, col + c) = (bitbuf >> c * 10) & 0x3ff;
    }
  }
  free(data);
}

void LibRaw::unpacked_load_raw_reversed()
{
  int row, col, bits = 0;
  while (1 << ++bits < (int)maximum)
    ;
  for (row = raw_height - 1; row >= 0; row--)
  {
    checkCancel();
    read_shorts(&raw_image[row * raw_width], raw_width);
    for (col = 0; col < raw_width; col++)
      if ((RAW(row, col) >>= load_flags) >> bits &&
          (unsigned)(row - top_margin) < height &&
          (unsigned)(col - left_margin) < width)
        derror();
  }
}

#ifdef USE_6BY9RPI

void LibRaw::rpi_load_raw8()
{
	uchar  *data, *dp;
	int rev, dwide, row, col, c;
	double sum[] = { 0,0 };
	rev = 3 * (order == 0x4949);
	if (raw_stride == 0)
		dwide = raw_width;
	else
		dwide = raw_stride;
    data = (uchar *)calloc(dwide, 2);
	for (row = 0; row < raw_height; row++) {
		if (fread(data + dwide, 1, dwide, ifp) < dwide) derror();
		FORC(dwide) data[c] = data[dwide + (c ^ rev)];
		for (dp = data, col = 0; col < raw_width && col < dwide; dp++, col++)
			RAW(row, col) = *dp;
	}
	free(data);
	maximum = 0xff;
	if (!strcmp(make, "OmniVision") ||
		!strcmp(make, "Sony") ||
		!strcmp(make, "RaspberryPi")) return;

	row = raw_height / 2;
	FORC(width - 1) {
		sum[c & 1] += SQR(RAW(row, c) - RAW(row + 1, c + 1));
		sum[~c & 1] += SQR(RAW(row + 1, c) - RAW(row, c + 1));
	}
	if (sum[1] > sum[0]) filters = 0x4b4b4b4b;
}

void LibRaw::rpi_load_raw12()
{
	uchar  *data, *dp;
	int rev, dwide, row, col, c;
	double sum[] = { 0,0 };
	rev = 3 * (order == 0x4949);
	if (raw_stride == 0)
		dwide = (raw_width * 3 + 1) / 2;
	else
		dwide = raw_stride;
    data = (uchar *)calloc(dwide, 2);
	for (row = 0; row < raw_height; row++) {
		if (fread(data + dwide, 1, dwide, ifp) < dwide) derror();
		FORC(dwide) data[c] = data[dwide + (c ^ rev)];
		for (dp = data, col = 0; col < raw_width; dp += 3, col += 2)
			FORC(2) RAW(row, col + c) = (dp[c] << 4) | (dp[2] >> (c << 2) & 0xF);
	}
	free(data);
	maximum = 0xfff;
	if (!strcmp(make, "OmniVision") ||
		!strcmp(make, "Sony") ||
		!strcmp(make, "RaspberryPi")) return;

	row = raw_height / 2;
	FORC(width - 1) {
		sum[c & 1] += SQR(RAW(row, c) - RAW(row + 1, c + 1));
		sum[~c & 1] += SQR(RAW(row + 1, c) - RAW(row, c + 1));
	}
	if (sum[1] > sum[0]) filters = 0x4b4b4b4b;
}

void LibRaw::rpi_load_raw14()
{
	uchar  *data, *dp;
	int rev, dwide, row, col, c;
	double sum[] = { 0,0 };
	rev = 3 * (order == 0x4949);
	if (raw_stride == 0)
		dwide = ((raw_width * 7) + 3) >> 2;
	else
		dwide = raw_stride;
    data = (uchar *)calloc(dwide, 2);
	for (row = 0; row < raw_height; row++) {
		if (fread(data + dwide, 1, dwide, ifp) < dwide) derror();
		FORC(dwide) data[c] = data[dwide + (c ^ rev)];
		for (dp = data, col = 0; col < raw_width; dp += 7, col += 4) {
			RAW(row, col + 0) = (dp[0] << 6) | (dp[4] >> 2);
			RAW(row, col + 1) = (dp[1] << 6) | ((dp[4] & 0x3) << 4) | ((dp[5] & 0xf0) >> 4);
			RAW(row, col + 2) = (dp[2] << 6) | ((dp[5] & 0xf) << 2) | ((dp[6] & 0xc0) >> 6);
			RAW(row, col + 3) = (dp[3] << 6) | ((dp[6] & 0x3f) << 2);
		}
	}
	free(data);
	maximum = 0x3fff;
	if (!strcmp(make, "OmniVision") ||
		!strcmp(make, "Sony") ||
		!strcmp(make, "RaspberryPi")) return;

	row = raw_height / 2;
	FORC(width - 1) {
		sum[c & 1] += SQR(RAW(row, c) - RAW(row + 1, c + 1));
		sum[~c & 1] += SQR(RAW(row + 1, c) - RAW(row, c + 1));
	}
	if (sum[1] > sum[0]) filters = 0x4b4b4b4b;
}

void LibRaw::rpi_load_raw16()
{
	uchar  *data, *dp;
	int rev, dwide, row, col, c;
	double sum[] = { 0,0 };
	rev = 3 * (order == 0x4949);
	if (raw_stride == 0)
		dwide = (raw_width * 2);
	else
		dwide = raw_stride;
    data = (uchar *)calloc(dwide, 2);
	for (row = 0; row < raw_height; row++) {
		if (fread(data + dwide, 1, dwide, ifp) < dwide) derror();
		FORC(dwide) data[c] = data[dwide + (c ^ rev)];
		for (dp = data, col = 0; col < raw_width && col < dwide/2; dp += 2, col++)
			RAW(row, col) = (dp[1] << 8) | dp[0];
	}
	free(data);
	maximum = 0xffff;
	if (!strcmp(make, "OmniVision") ||
		!strcmp(make, "Sony") ||
		!strcmp(make, "RaspberryPi")) return;

	row = raw_height / 2;
	FORC(width - 1) {
		sum[c & 1] += SQR(RAW(row, c) - RAW(row + 1, c + 1));
		sum[~c & 1] += SQR(RAW(row + 1, c) - RAW(row, c + 1));
	}
	if (sum[1] > sum[0]) filters = 0x4b4b4b4b;
}

#endif
