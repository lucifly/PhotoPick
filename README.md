<p align="center"><img src="Assets/PhotoPickIcon.png" width="94" height="94" alt="选片应用图标"></p>
<h1 align="center">PhotoPick · 选片</h1>
<p align="center">在 Mac 上逐张比较连拍，留下最喜欢的一帧。</p>
<p align="center"><strong>简体中文</strong> · <a href="README.en.md">English</a> · <a href="docs/guide.zh-CN.md">使用指南</a> · <a href="docs/shortcuts.md">快捷键</a> · <a href="CHANGELOG.md">更新日志</a></p>

![选片网格，按拍摄顺序浏览风帆系列，右栏显示直方图、评分和拍摄信息](docs/images/library.png)

**2.4.0 测试版 · macOS 14+ · Apple Silicon · 简体中文界面**

PhotoPick 是用 SwiftUI 和 AppKit 编写的本地选片工具。打开文件夹，先按相似度或连拍分组，再用两张照片对比相同位置的细节。星级可以从照片或 XMP 读取，选好后可以只导出四星及以上的照片。

## 试一次连拍选优

1. 按 `⌘O` 打开照片文件夹，按 `⇧⌘A` 进入自动筛选，选择「相似」或「连拍」。
2. 按 `1` 选左图、`2` 选右图。胜出图固定在左侧，右侧自动换上下一张，最后一轮才标记保留。
3. 选错了按 `⌘Z`，或按 `H` 找回较早的决定。也可以点已淘汰的缩略图，让它重新参选。

![五帧连拍的真实审阅过程，选择右图、撤销、改选，直到保留一张](docs/images/review.gif)

截图和动图取自应用的实际界面。帆船系列为程序生成的演示样片，动图底部另加了按键提示。[查看静态对比图](docs/images/compare.png)

## 从源码运行

在安装了 Xcode 的 Apple Silicon Mac 上，下载并解压源码，进入包含 `build-app.sh` 的目录运行：

```bash
./build-app.sh
open "dist/选片.app"
```

首次使用建议先选一份照片副本。本地预览使用临时签名，尚未通过 Developer ID 签名和 Apple 公证。[正式发包流程](docs/releasing.md)单独验证分发签名和公证。GitHub 自动生成的 Source code 压缩包需要自行编译。

## 常用操作

| 想做什么 | 操作 |
| --- | --- |
| 快速过片 | 主窗口用 `1` 保留、`2` 淘汰、`0` 重置。淘汰只改变标记。 |
| 检查细节 | 双图同步缩放和拖动。审阅时按 `F` 定位人脸、`E` 看眼部，按住反引号临时互换画面。 |
| 两张都好或都不要 | 自动双图审阅中按 `⇧K` 或 `⇧X`，再按回车确认当前两张。 |
| 只导出四星以上 | `⌥1–5` 评分，`⌥⌘4` 筛选四星及以上，`⌘E` 核对清单并导出当前筛选。 |
| 只同步一批 | 在网格中多选，按 `⌘S` 预览每张的文件评分和本机评分，核对后确认回写。 |
| 查找按键 | `?` 查看当前界面快捷键，主窗口 `⌘,` 可修改常用单键。 |

## 原片与隐私

- 重复、模糊、曝光、人脸及相似度分析在本机执行。推荐依据来自预览估算，最终决定由你确认。
- 导出创建副本。确认回写会修改原图元数据或旁车文件，写入前会备份。构建 28 起交付清单只用相对路径。分享前请检查文件名、照片定位和旁车元数据。
- RAW 支持取决于系统解码能力。已做 JPEG、CR2、NEF 和 XMP 文件级验证，Lightroom Classic 应用内往返仍待验证。

[评分与 Lightroom](docs/lightroom.md) · [隐私说明](PRIVACY.md) · [路线图](ROADMAP.md) · [参与开发](CONTRIBUTING.md) · [MIT 许可证](LICENSE)
