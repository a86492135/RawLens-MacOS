# RawLens for macOS 2.0.10

**macOS 版作者　Jingtian.W**　·　[使用指南](../README.md)　·　[第三方组件](../THIRD_PARTY.md)

目标平台为 macOS 13 或更新版本，架构为 arm64。程序沿用 GPL-3.0-only 许可，不包含 Adobe 的相机配置文件。

## 本地构建

在 Apple Silicon Mac 上安装 Xcode 和命令行开发工具，准备 Python 3。已在 Xcode 27.0、Swift 6.4 的 Swift 5 兼容模式构建。进入解压后的仓库根目录运行以下命令。

```sh
bash macOS/build.sh
bash macOS/Tests/run.sh
```

产物位于 macOS/dist/RawLens.app，使用 ad hoc 本地签名，部署目标 macOS 13.0 arm64。LibRaw 初次构建会从仓库源代码生成静态库，使用系统 zlib。修改 LibRaw 或跨平台切换后，请先执行 bash macOS/libraw.sh 重建。无需 Homebrew、网络、CUDA、Windows SDK 或额外的 Metal 工具链。Metal 计算内核从应用资源运行时编译。测试脚本在 macOS/.build 产生临时文件，可附加自有 Bayer RAW 路径进行解码回归。命令行进程没有 Metal 设备时使用 CPU。可在图形桌面打开样片检查 Metal 和直方图。

## 实现与范围

- SwiftUI、AppKit 负责窗口、拖放、快捷键、视口和胶片条，ImageIO 处理常规图片和嵌入式缩略图。Photos.swift 实现限量缓存、预取和独立标记存储，Session.swift 负责目录选择、筛选、复制及系统废纸篓交互。
- raw_engine.cpp、common.cpp、dcp.h 由原项目同名文件适配，复用 src/profile.h。保留项目内的 LibRaw 0.22.3 改动、曝光统计、AgX（旧曲线只用于兼容测试）、传感器预处理及相机信息。CPU 分支使用 Apple Clang，不依赖 OpenMP，通过 GCD 分段并行处理像素，并合并每段的直方图。
- Sensor.h 改编自 src/dx_decode.cpp，Develop.metal 改编自 src/develop.hlsl。Metal.mm 调用五个计算内核，校验直方图总量，失败时转 CPU。CR3 解包仍在 CPU 上。DCP 查询 /Library/Application Support/Adobe/CameraRaw/CameraProfiles/Adobe Standard。
- 颜色、速度与 Windows 版不保证一致。测试包括合成 Bayer DNG 的四种方向、损坏文件、直方图、锁定增益、无 JPEG 预览的缩略图和标记持久化。大图验证包括合成未压缩 DNG 和一张 Sony ILCE-1M2 无损压缩 v2 ARW。其他机身、压缩变体及 CR3、NEF、RAF 尚未做完整回归。普通图的直方图由缩小采样生成。操作说明见同目录使用说明.txt。

## 2.0.10 预览曝光与细节

- 预览补偿以 EV 为单位传入同一条 AgX 曲线，CPU 和 Metal 默认均为 +0.60 EV。右栏以 0.10 EV 微调。旧版手动设置的三分之一档值保持原精度，首次微调时落到所选方向相邻的 0.10 EV 刻度。
- 亮度降噪在平坦区域参考对角像素，色差滤波的权重略有增加。捕获锐化系数由 78 调至 86，仍限制高对比轮廓的增强幅度。
- 使用固定种子的合成 DNG，在 M1 Max 上锁定 2× 增益，测试 CPU 路径。将旧版处理参数与新参数置于相同的 +0.60 EV 下比较，启用捕获锐化和亮度降噪时，暗部亮度标准差从 3.233 降至 3.162，边缘亮度差从 130.522 变为 130.544。关闭锐化和亮度降噪、仅启用彩噪抑制时，色差波动从 2.963 降至 2.768。这些结果只适用于该样片与测试条件。
- 回归测试覆盖旧版偏好设置、新默认值、曝光范围、色调曲线单调性、细线增强和孤立噪点抑制。

## 2.0.9 显影与浏览

- Metal 在 Bayer 内区对四个有效采样点按方向配对，按绿色与色差的变化抑制跨边缘插值。绿色插值允许相邻样本支持的小幅曲率。高光按多通道饱和程度分配去色强度。边界与 X-Trans 使用通用邻域插值。
- CPU 与 Metal 在 3 × 3 邻域内检查两侧线条的连续性，减轻单像素细线被降噪抹平的情况，并限制强轮廓上的锐化。回归测试覆盖细线、平坦区域、孤立噪点与强边缘。显示仍为 8 位 sRGB，未对照 Adobe Camera Raw 做色差或分辨率标定。
- 长边超过 4096 像素的图片放大至接近 100% 或更高时，手势停止后从已解码图像裁取可见区域及边缘余量。滚动和拖动期间沿用图层变换。主图切换、胶片条居中与页面切换支持系统「减少动态效果」。
- 将 Metal 编译预热提前到应用启动阶段。首次调入时，新建的相邻图预取任务会等待当前图，降低资源争用。右栏总计包含解码期间的等待、初始化和元数据开销，不含 UI 合成。缓存命中显示该图原来的解码耗时。

### Sony 无损 ARW 解包对照

M1 Max，Sony α1 II，8704 × 6144，14 位无损压缩 v2。每张先给两种路径各预热一次，随后交替计时各 6 次，取中位数。计时区间仅为 LibRaw 的 unpack 调用。每次检查全部 53,477,376 个传感器采样值。

| 样片 | 2.0.8 并行读取 | 2.0.9 优化读取 | 传感器数据 |
| --- | ---: | ---: | --- |
| A | 101.25 ms | 72.31 ms | 逐字节相同 |
| B | 98.55 ms | 61.89 ms | 逐字节相同 |

优化只针对符合条件的 512 × 512 分块、四通道、单表、预测器 1 的 14 位无损 JPEG 数据。遇到不支持的布局或检查失败，回退到原有读取路径。环境变量 RAWLENS_SONY_LEGACY=1 可关闭新读取器。其他机型、压缩、磁盘及缓存状态可能得到不同结果。复测请使用自己的兼容样片。

```sh
cd macOS
bash compile.sh
lib=../third_party/LibRaw-0.22.3
clang++ -std=c++17 -O3 -I"$lib" Tests/Unpack.cpp "$lib/lib/libraw.a" -lz -o .build/unpack
.build/unpack /path/to/A.ARW /path/to/B.ARW
```

## 2.0.8 单击缩放、网格和预览显影

- 缩放动画使用相同的时间曲线同步改变位置与倍率，时长 235 毫秒。开启系统「减少动态效果」时直接切换。文件夹网格按需生成可见缩略图，使用现有队列和缓存。
- Detail.h 由 C++ 直接引用，构建脚本也将其拼接到 Metal 源码开头。两条路径按局部梯度抑制平坦区域的亮度噪点，并对边缘做限制幅度的锐化。曝光补偿与自动测光分开计算，默认 +1/3 EV，0 EV 恢复旧版曝光。
- 在 M1 Max 的合成 DNG 对照测试中，固定 2× 增益，开启捕获锐化，预览补偿设为 0 EV。开启亮度降噪后，暗部亮度标准差由 2.865 降至 2.017，边缘亮度差由 130.104 变为 130.166。默认 +1/3 EV 下暗部均值为 64.726，标准差为 2.474。以上数据只适用于本次 CPU 合成图测试。

## 2.0.7 缩放与彩噪回归

- Viewer.swift 使用裁剪的 Core Animation 图层。滚轮、捏合和拖动只更新照片的变换及倍率读数。Geometry.swift 检查横竖图、不同屏幕倍率、缩放中心和 30,000 组边界条件。
- Metal 在线性数据上按感光度、亮度差和色差调整邻域权重，保留亮度分量，之后再应用 AgX。白点固定时跳过最大值扫描。GPU 中间缓冲为 16 位无符号定点，最终窗口显示仍为 8 位 sRGB。CPU 在半分辨率上滤波并按局部色差限制混合。
- 固定随机种子的合成 DNG，锁定 2× 增益并关闭锐化。在 M1 Max 上，CPU 输出暗部的色差波动（R−G 和 B−G 方差之和的平方根）由 4.300 降至 2.663，边缘两侧平均亮度差由 130.103 变为 130.077。该数值仅针对这张测试图和 CPU 路径，不能代表所有机型和实际场景。

## 2.0.6 性能验证

- 仅在满足 512 × 512 分块和完整覆盖等条件时，对 Sony 无损 JPEG 分块使用独立解码器并行处理。条件不符或并行失败时回退原路径。可设置环境变量 RAWLENS_SONY_SERIAL=1 强制串行做对照。
- 在 M1 Max 上用同一张 8704 × 6144 ARW 各解包四次，平均耗时约从 654 ms 降至 101 ms，原始传感器数据逐字节一致。这不含后续显影及界面显示。
- 以横竖两个方向的 8256 × 5464 合成 DNG 各做三次 CPU AgX 显影，六次平均从 4.09 s 降至 2.67 s。两种色调曲线下均核对了输出像素及四组直方图。硬件、文件、缓存及后台负载都会影响结果。
- Metal 复用中间缓冲区，空闲约 5 秒后释放。显示图像持有独立的最终输出缓冲区，避免再次复制全图。连续切换时优先预读浏览方向，停止过期任务。修改与显影无关的显示选项保留当前结果。

可在 macOS 目录执行以下指令复查 CPU 结果。使用旧版静态库编译的基准程序先用 record 写入独立临时目录，再用新版程序和同一输入执行 verify。测试会在本机保存未压缩像素，使用后请清理临时文件。

```sh
clang++ -std=c++17 -O3 -fobjc-arc Tests/Benchmark.mm .build/libRawLens.a -framework Foundation -framework CoreGraphics -framework Metal -lz -o .build/bench
.build/bench sample.dng .build/reference record
.build/bench sample.dng .build/reference verify
```
