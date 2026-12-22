<p align="center"><img src="docs/RawLens.png" alt="RawLens 图标" width="104"></p>
<h1 align="center">RawLens for macOS</h1>
<p align="center">在 Mac 上浏览全尺寸 RAW，比较连拍焦点，留下最喜欢的那一帧。</p>
<p align="center"><strong>2.0.8</strong> · Apple Silicon · macOS 13 及以上 · <a href="LICENSE">GPL-3.0-only</a></p>

**感谢 [9v7dvs8mp4-a11y](https://github.com/9v7dvs8mp4-a11y) 开发并开源 [RawLens](https://github.com/9v7dvs8mp4-a11y/RawLens)。** 原作者公开了 RAW 显影引擎、GPU 着色器和测试方法，让我们能把逐张看焦点、比较曝光和标记原片的工作流程带到 Mac 上。

**Jingtian.W** 于 2026 年 12 月 22 日基于 [RawLens 2.0.5 的这次提交](https://github.com/9v7dvs8mp4-a11y/RawLens/tree/808e80aebc550dc6f727a3f98fef6fedc9129f22) 完成独立 macOS 移植。本仓库维护 Mac 版。使用 Windows 或想支持原作者，请前往[原项目主页](https://github.com/9v7dvs8mp4-a11y/RawLens#readme)。

## 下载安装

**[下载 RawLens 2.0.8 · Apple Silicon 版 DMG](https://github.com/a86492135/RawLens-macOS/releases/download/v2.0.8/RawLens-2.0.8-arm64.dmg)**　·　[发布说明与校验值](https://github.com/a86492135/RawLens-macOS/releases/tag/v2.0.8)

打开 DMG，将左侧的 RawLens 拖到右侧的 Applications（应用程序）文件夹。复制完成后推出磁盘映像，从「应用程序」启动。升级前请先退出旧版，出现同名提示时选择「替换」。

适用于搭载 Apple 芯片、运行 macOS 13 或更新版本的 Mac。应用采用本地临时签名，未经 Apple 公证，首次打开时系统可能会阻止运行。也可以按下文说明从源码构建。

## 从一组连拍中选片

从首页选择本机磁盘、外接硬盘或已挂载的存储卡，也可以直接拖入照片文件夹。点击右上角的「网格」查看整个文件夹，点击缩略图进入单张模式。把光标移到想检查的细节，单击平滑放大到实际像素，再点一次恢复全图。用方向键逐张切换，放大倍率和查看位置会保留。主图会先显示可用的预览，等右栏出现显影方式和耗时后，再判断焦点和色彩。

| 操作 | 快捷键 |
| --- | --- |
| 打开照片或文件夹 | ⌘O |
| 前后翻图 | ← / → |
| 实际像素、适应窗口 | Z / F |
| 切换网格和单张 | ⌘2，Esc 返回单张 |
| 放大检查、恢复全图 | 单击切换，右键或 ⌥ 单击恢复全图 |
| 在 AgX 下锁定或释放增益 | L |
| 标记保留或取消保留 | Q 或空格 |
| 评分、清除评分 | 1–5、0 |
| 复制本组已保留的原片 | ⌘E |
| 在访达中显示当前文件 | ⌘R |

**打星和保留是两个独立操作。** 批量清理会包含打过星但没有标记保留的照片。请先在「未保留」里逐张核对并备份。评分和保留标记保存在本机，显影结果不会写入 RAW。详见[使用说明](macOS/使用说明.txt)。

## 在 Mac 上构建

在 Apple Silicon Mac 上准备好 Xcode、命令行开发工具和 Python 3。在仓库根目录执行以下命令。

```sh
bash macOS/build.sh
bash macOS/Tests/run.sh
```

生成的应用位于 `macOS/dist/RawLens.app`，采用本地临时签名，未经 Apple 公证。将应用移到「应用程序」即可使用。升级时先退出旧版，再替换同名应用。更多细节见[构建、测试与兼容性说明](macOS/README.md)。

## 2.0.8 更新

- 单击照片直接放大到 100%，再次单击适应窗口。放大期间可以拖动，也可用滚轮或触控板调整倍率。小图在适应窗口时已达到 100% 或以上，单击会放大到适应倍率的两倍。
- 右上角的网格支持小、中、大三档缩略图。网格显示当前文件夹的全部支持格式，单张模式依旧按 RAW 与普通图片分组，避免误清理其他类型的原片。
- RAW 预览默认增加 1/3 EV，并逐渐减小高光区域的补偿。右栏可按 1/3 档调整，范围为 −1 至 +1 EV，点击数值回到 0 EV。
- Metal 和 CPU 共用亮度降噪与边缘锐化逻辑。设置中可分别关闭亮度降噪、彩噪抑制和锐化。以上调整不改写原片。

## macOS 版改动

- 使用 SwiftUI 和 AppKit 实现原生窗口、胶片条、拖放、缩放、快捷键和废纸篓操作。
- 将原项目的 GPU 显影流程移植到 Metal，复用中间缓冲区。遇到不支持的算法或设备时改用 CPU。
- 根据翻图方向预读相邻照片，取消过期解码任务。对部分索尼无损 ARW 并行解包，其他布局沿用原路径。

在 M1 Max 上，用同一张 Sony α1 II 的 8704 × 6144 无损 ARW 各测试 4 次，平均解包耗时从 654 ms 降至 101 ms，解包后的传感器数据逐字节一致。此项只衡量解包。显影、显示和整组连拍的实际速度还会受文件、设备和缓存影响。详见[测试方法和适用范围](macOS/README.md)。

## 开源许可与致谢

原项目及贡献者保留各自的版权。本移植版整体按 [GNU GPL 第 3 版（GPL-3.0-only）](LICENSE) 发布，在适用法律允许的范围内不提供担保。再分发二进制版本时，请同时提供该版本完整对应源码及构建脚本的获取方式。

感谢 LibRaw、dcraw、zlib、Blender 和 AgX 社区。各组件的著作权、许可及修改记录见[第三方声明](THIRD_PARTY.md)。原项目的 Windows 源码、构建工具和测试记录保留在仓库中。

反馈 Mac 版问题时，请在本仓库的 Issues 中附上 macOS 版本、芯片型号、相机型号、RAW 压缩方式及复现步骤。公开截图前请检查照片定位和文件路径等个人信息。
