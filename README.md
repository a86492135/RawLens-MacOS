<p align="center">
  <img src="docs/RawLens.png" alt="RawLens" width="90">
</p>
<h1 align="center">RawLens for macOS</h1>
<p align="center"><strong>放大看焦点，左右比连拍，一键留下原片。</strong></p>
<p align="center">macOS 版作者 <strong>Jingtian.W</strong>　·　Apple Silicon　·　macOS 13+</p>
<p align="center">
  <a href="https://github.com/a86492135/RawLens-MacOS/releases/download/v2.0.15/RawLens-2.0.15-arm64.dmg"><strong>下载 2.0.15 安装镜像（DMG）</strong></a>
  　·　<a href="https://github.com/a86492135/RawLens-MacOS/releases/tag/v2.0.15">更新记录与校验值</a>
  　·　<a href="macOS/使用说明.txt">完整使用说明</a>
</p>

![单张模式操作示意图。① 切换网格，② 单击要检查的细节，③ 胶片条切换照片，④ 评分和保留。](docs/mac-guide.svg)

## 2.0.15 更新

- **导入 Photoshop**　单张模式点「导入 PS」或按 <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>P</kbd>，网格中可以右击任意照片选择「用 Photoshop 打开原片」。RAW 交由 Adobe Camera Raw 处理，保留相机原始数据。RawLens 里的预览曝光和锐化不会写入原片。
- **访达缩略图**　按需请求高清预览。RawLens 只声明支持的照片类型，仍可拖入文件夹，不参与文件夹默认打开程序的选择。
- **开发者签名**　RawLens.app 和安装镜像均已使用 Developer ID Application 签名，通过 Apple 公证并附有公证票据。

### 上一版主要功能

- **解码与预取**　内置尼康 HE 与 HE* 解码，更新佳能、索尼、富士、松下等 RAW 读取支持。多核 CPU 解包配合 Metal 显影，按内存和温度安排相邻照片预取。
- **原位调曝光**　点击右栏曝光数字直接输入，回车确认，Esc 取消。调整时保持照片位置、放大倍率和右栏滚动位置。
- **混合选片与评分**　支持纯 JPG 和 RAW 混合目录。读取照片与 XMP 旁车中的星级，支持恢复文件评分，或导出带评分的副本。

## 第一次使用

1. **安装**　打开 DMG，把 RawLens 拖到右侧「应用程序」，等复制完成后推出磁盘映像。升级前先退出旧版，出现同名提示时选「替换」。
2. **打开一组照片**　从「应用程序」启动 RawLens。把文件夹拖到首页，或点「选择照片或文件夹」。也可以从磁盘、存储卡选择目录。按 <kbd>⌘</kbd> <kbd>O</kbd> 直接打开一张照片。
3. **等全尺寸显影完成**　主图会先显示预览。等「正在解码全尺寸」提示消失，再判断焦点、噪点和色彩。

请从本仓库的 Releases 下载，核对发布页的 SHA-256。首次启动时 macOS 可能会询问是否打开从互联网下载的应用。仅支持 Apple 芯片的 Mac。也可以[从源码构建](macOS/README.md)。

<details>
<summary>校验 2.0.15 安装镜像</summary>

在终端运行下面的命令。如果文件保存在其他目录，请将命令中的路径换成实际位置。

```bash
shasum -a 256 ~/Downloads/RawLens-2.0.15-arm64.dmg
```

结果开头的 64 位校验值应与下方一致。

```text
68ec4462b6712d289d0703dcb12a357188cb1919318e2ba8a418a8dadb1d19d8
```

</details>

### 访达的缩略图大小不一致怎么办

1. 打开照片文件夹，按 <kbd>⌘</kbd> <kbd>1</kbd> 切换到图标视图，按 <kbd>⌘</kbd> <kbd>J</kbd> 调整「图标大小」并勾选「显示图标预览」。
2. 若个别 NEF 仍显示很小，在 RawLens 中打开该文件夹，选择「文件 → 请求访达高清缩略图」。操作只针对当前列表，可以从同一菜单停止。不会写入自定义图标，也不会改动照片内容或访达设置。
3. 高清缩略图由 macOS 快速查看提供，实际显示大小和缓存刷新由访达决定。系统不支持某种 RAW 时，仍可使用 RawLens 的网格浏览。

## 从一组连拍中挑出清晰的一张

| 图中位置 | 操作 | 提示 |
| :--- | :--- | :--- |
| **① 网格** | 按 <kbd>⌘</kbd> <kbd>2</kbd> 看当前列表，点缩略图进入单张 | 金星表示评分，左上角的勾表示已保留 |
| **② 照片** | 单击眼睛、机身编号等细节，直接放大到 100% | 拖动平移，滚轮或捏合缩放。再单击或按 <kbd>F</kbd> 看全图 |
| **③ 胶片条** | 按 <kbd>←</kbd> <kbd>→</kbd> 对比相邻照片 | 保持查看位置与倍率。按 <kbd>L</kbd> 可锁定当前 AgX 增益，便于比较曝光 |
| **④ 评分与保留** | 按 <kbd>1</kbd> 至 <kbd>5</kbd> 打星，<kbd>0</kbd> 清除。按 <kbd>Q</kbd> 或空格标记保留 | 选完按 <kbd>⌘</kbd> <kbd>E</kbd> 复制当前组的已保留原片 |

> [!IMPORTANT]
> **打星不会自动保留。** 批量清理只处理按钮所示类别，会把该类别所有未标记保留的照片移到废纸篓，包括已打星的照片。先切到「未保留」逐张核对并备份，再回到「全部照片」操作。

## 尼康 NEF 和佳能 CR3

默认使用内置引擎。Nikon Z8、Z9 高效率压缩 NEF 和 Canon EOS R6 Mark II CR3 样片均通过独立解码测试。遇到内置引擎无法解包的 RAW，会自动尝试 Mac 自带的 RAW 解码，无需安装其他软件。其他机型和压缩方式仍需分别验证。

| 右侧信息栏的提示 | 当前看到的内容 |
| --- | --- |
| Metal 或 CPU | RawLens 直接显影的 RAW |
| macOS RAW · AgX | 系统解码的全尺寸 RAW，继续由 RawLens 处理曝光、色调与细节 |
| 相机内嵌预览 | 两种解码均不可用时显示的相机预览，可评分和复制原片，无法调整 RAW 曝光 |

如果照片能打开但画面异常，请点工具栏「显影与浏览设置」，勾选 **优先使用系统 RAW**，再看右侧显示的引擎。如果正在查看 CFA，请先按 **D** 开启去马赛克。

## 看图时常用的设置

<details>
<summary><strong>放大后看起来有点软，怎么确认正在看全尺寸？</strong></summary>

按 <kbd>Z</kbd> 切换到实际像素，确认顶栏显示 100%。小图若已按 100% 或更大倍率适应窗口，单击会放大到适应倍率的两倍。网格优先使用相机内嵌预览，检查细节请进入单张模式。

按 <kbd>I</kbd> 打开右侧信息栏，查看输出尺寸与显影引擎。按 <kbd>S</kbd> 对比捕获锐化效果。设置里还可独立切换亮度降噪与自动彩噪抑制。

</details>

<details>
<summary><strong>画面偏暗，或同一组连拍忽明忽暗怎么办？</strong></summary>

在右栏「显影与预览」中调整「预览曝光」。默认 +0.60 EV，右栏的加减按钮每次微调 0.10 EV，范围为 −1 至 +1 EV。点中间的数字可直接输入，例如 `-0.35`。按回车确认，Esc 取消，右键可归零。修改期间保持照片位置和放大倍率。升级时会保留手动设置，想用新默认值可在设置的「预览曝光」中选「+0.60 EV 默认」。按 <kbd>L</kbd> 锁定当前增益，再按一次恢复自动测光。调整只影响预览，复制时仍得到原文件。

</details>

<details>
<summary><strong>如何混合浏览 RAW、JPG 和读取原片星级？</strong></summary>

仅读取当前目录。纯 JPG 文件夹可直接打开。混合目录的单张和网格默认一起显示，点「全部格式」选择仅 RAW、仅 JPG 或其他图片。可叠加「已评分」「四星及以上」等筛选。

原片评分自动读取。同名 RAW 和 JPG 独立打星。本机修改优先于 XMP 旁车和原片。网格下方可直接点星，右键可恢复文件评分。单张时点星级来源菜单也可恢复。标记保存在本机 <code>~/Library/Application Support/RawLens/rawlens_tags.tsv</code>，按完整路径匹配。移动或重命名文件可能影响匹配。

「文件 → 导出评分副本」只导出当前列表的已评分或已清星照片。JPG 副本内嵌评分，其他格式生成原文件副本与独立的评分 XMP，不改动原片和现有旁车。外部软件能否读取取决于其文件格式支持。⌘E 仍按格式范围复制已保留原片。

</details>

<details>
<summary><strong>翻图时的耗时怎么看？</strong></summary>

右栏向下滚动到「完整解码耗时」，可分开查看打开、解包、显影和转换。首次使用 Metal 的准备开销、等待和元数据处理等计入「准备与其他」。总计是该照片上一次完整解码耗时，不包含界面绘制时间。使用 Metal 线性缓存时，「显影与预览」会单独显示本次调曝光耗时。命中预取缓存时，显示的耗时可能比实际等待时间长。

</details>

## 在应用内检查更新

从 2.0.11 开始，首页右上角、菜单栏的「RawLens」菜单和「关于 RawLens」窗口都可以**检查更新**。默认每 24 小时最多自动检查一次 GitHub 正式版。只有发现新版时才会主动弹窗。取消勾选「自动检查更新」后，仍然可以手动检查。

1. 在弹窗里看更新内容和安装包大小，点**下载新版**。下载只在点击后开始，可随时取消。
2. 校验完成后点**在访达中显示**，退出 RawLens，再打开下载好的 DMG。
3. 把 RawLens 拖到「应用程序」，选**替换**，推出磁盘映像。原片和选片标记不受影响。

检查失败时可点「重试」或打开 GitHub 发布页。自动检查不上传照片、文件路径或选片记录。

[构建与测试方法](macOS/README.md)　·　[回归测试](macOS/Tests/README.md)　·　[全部版本](https://github.com/a86492135/RawLens-MacOS/releases)

## 作者、来源与许可

**macOS 版作者为 Jingtian.W。** 本版基于 [RawLens 2.0.5 的源码快照](https://github.com/9v7dvs8mp4-a11y/RawLens/tree/808e80aebc550dc6f727a3f98fef6fedc9129f22) 开发。感谢原作者 [9v7dvs8mp4-a11y](https://github.com/9v7dvs8mp4-a11y) 开源 RAW 显影引擎、GPU 着色器和测试方法。Windows 用户可前往[原项目主页](https://github.com/9v7dvs8mp4-a11y/RawLens)。

原作者及各贡献者保留各自的版权。项目按 [GPL-3.0-only](LICENSE) 发布，不提供担保。感谢 LibRaw、dcraw、zlib、Blender 和 AgX 社区。组件许可与修改记录详见[第三方声明](THIRD_PARTY.md)。
