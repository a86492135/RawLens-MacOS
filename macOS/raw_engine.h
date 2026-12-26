// RawLens macOS port, adapted from src/ for Apple platforms, 2026-12-22. GPL-3.0-only.
#pragma once
#include "common.h"
#include <algorithm>
#include <cmath>
#include <functional>

struct DecodeOptions {
    bool demosaic = true;
    int quality = 11;
    bool chroma = true;
    bool noiseReduction = false;
    int nrThreshold = 100;
    bool sharpen = true;
    int sharpenAmount = 86;
    double exposureEV = 0.60;
    bool luma = true;
    int colorMode = 0;
    int tone = 1;              // 0=RawLens 场景曲线, 1=AgX（默认）
    const std::atomic<int> *cancel=nullptr;
    bool cancelled() const {return cancel && cancel->load(std::memory_order_relaxed)!=0;}
    std::function<void()> unpacked;
    bool metal = true;
    bool preferSystem = false;
    int lockedGain = 0; // 1/1024, zero = automatic
    bool dcp = false;
    bool xtrans = false; // experimental
};

namespace af {
// Normalized coordinates with top-left origin in the *displayed* image.
// Point-only records have zero extents. Never substitute the image center.
struct Region { double x,y,w,h; };
using Regions = std::vector<Region>;

}
struct ExifInfo {
    af::Regions focus;
    std::wstring camera;
    std::wstring lens;
    std::wstring date;
    std::wstring fileName;
    std::wstring ext;
    std::wstring format;
    std::wstring compression;
    std::wstring focal;
    std::wstring aperture;
    std::wstring shutter;
    std::wstring iso;
    std::wstring focal35;
    std::wstring folder;
    int width = 0;
    int height = 0;
    int rawWidth = 0;
    int rawHeight = 0;
    int bits = 0;
    bool compressed = false;
    std::vector<std::pair<std::wstring, std::wstring>> rows;
};

struct ExposureSource;
struct ImageData {
    std::shared_ptr<ExposureSource> exposureSource;
    double adjustmentMs = 0;
    int w = 0;
    int h = 0;
    std::vector<uint8_t> bgra;
    // Retain the output MTLBuffer until the last Core Graphics provider releases it.
    std::shared_ptr<void> sharedPixels;
    std::shared_ptr<void> fitPixels;
    const void *pixels() const {return sharedPixels ? sharedPixels.get() : bgra.data();}
    std::vector<uint8_t> preview; // 面积平均缩小代理，供适应窗口/低倍率显示
    int previewW = 0;
    int previewH = 0;
    bool previewReady = false;
    uint32_t histR[256] = {};
    uint32_t histG[256] = {};
    uint32_t histB[256] = {};
    uint32_t histL[256] = {};
    ExifInfo exif;
    bool externalDcp=false;
    bool dualProfile = false;
    bool cfa = false;
    bool metal=false;
    bool systemRaw=false;
    int quality = -1;      // 实际生效的去马赛克算法（RCD 在 CPU 上回退为 AAHD）
    float sceneGain = 1.0f; // AgX 前的场景线性曝光增益
    int sceneP50Bin = -1;   // 线性亮度中位数所在 bin（0..255）
    double openMs = 0, unpackMs = 0, processMs = 0, convertMs = 0, totalMs = 0;

};

bool MetalAvailable();
bool MetalReExpose(ImageData &data, const DecodeOptions &opt);

// System demosaicing produces four interleaved linear Rec.2020 components.
using LinearPixel = uint16_t[4];
struct LinearRaw {
    std::unique_ptr<LinearPixel[]> pixels;
    int width=0, height=0;
};
bool AppleRawLinear(const std::wstring &path,const DecodeOptions &opt,LinearRaw &out);
bool DecodeFullRaw(const std::wstring &path, const DecodeOptions &opt,
                   const std::atomic<int> *cancelGen, int myGen,
                   std::shared_ptr<ImageData> &out, std::wstring &err,
                   bool lowPriority = false);

void ApplyFlipBGRA(std::vector<uint8_t> &pixels, int &w, int &h, int flip);
// 显示映射：场景线性 16-bit（白点=65535）-> sRGB 8-bit 定点 LUT。
// 白点归一化 + 中灰 0.18 轻微 S + 0.60 起 C1 幂函数肩部 + gamma2.2 暗部 toe。
void BuildDisplayLut(std::vector<uint16_t> &lut);
// AgX 输入为线性 Rec.2020。yLut 把线性通道值（传感器满量程 0..1）映射到 sigmoid
// 后的线性值，oetf 把线性 sRGB 值映射到 g*255*64 定点。oetf 与曝光无关，
// 进程内只构建一次；yLut 按图像的场景曝光增益构建。
// 增益把画面中灰放到 AgX 的 0.18 场景参考点，传感器满量程仍留在 AgX 的
// log 域内，由 AgX 原生 shoulder 做高光 rolloff，不做 AgX 前硬裁切。
void BuildAgxYLut(float sceneGain, std::vector<float> &yLut, double exposureEV=0);
const std::vector<uint16_t> &GetAgxOetf();
// 去马赛克后的 16-bit 线性 RGB：stride-4 采样、Rec.709 亮度、256 bin 直方图。
// CPU 与 CUDA 使用完全相同的采样网格和整数公式，保证两边增益一致。
void ComputeSceneHistogram(const unsigned short (*src)[4], int w, int h,
                           int colors, uint32_t hist[256], uint64_t &count);
// p50 映射到 AgX 0.10 中灰所需的线性曝光增益，限制在 [1, 8]：
// 只抬中灰、不压暗正常曝光；上限保证满量程 1.0 * gain * 2^0.7 仍在 AgX 域内。
// p50Bin 可选出参，返回中位数所在的 0..255 bin。
float SceneGainFromHistogram(const uint32_t hist[256], uint64_t count,
                             int *p50Bin = nullptr);
// 亮度通道捕获锐化：3x3 高通、阈值去平场、按百分比缩放。不是降噪。
void SharpenBgra(std::vector<uint8_t> &bgra, int w, int h, int amountPct,int threshold=3,bool smoothNoise=false);
// Laplacian is four times the centre-to-neighbour difference. Do not
// sharpen weak responses at elevated ISO. No change to input pixels below it.
inline int SharpenThreshold(float iso){
    return iso>=400.f?int(std::min(32.f,0.46f*std::sqrt(iso))):3;
}
// 生成面积平均缩小代理（长边不超过 maxDim），供适应窗口显示。
bool BuildFitPreview(ImageData &img, int maxDim = 3072);
