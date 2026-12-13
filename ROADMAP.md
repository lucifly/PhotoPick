# PhotoPick 路线图 · Roadmap

当前基线为 2.4.0，构建 28。已实现的工作见 [Changelog](CHANGELOG.md)，以下是公开测试前后需要补齐的验证。

| 优先项 | 验收方式 |
| --- | --- |
| Lightroom Classic 往返 | 在隔离目录用 RAW、JPEG、同名配对验证从目录保存、只回写所选、读取、零分、冲突、关键词和显影参数。记录软件版本与文件类型。 |
| 不同拍摄题材 | 用有权使用的风光、活动、婚礼与合影样片，分别记录推荐命中、误报、无法判读和人工改选比例。 |
| 实际大型图库 | 在本地 SSD、移动硬盘、网络卷上记录首屏、冷启动、热启动、连续对比延迟和峰值内存，区分独立照片和克隆样片。 |
| 连续工作与恢复 | 覆盖断开、重新连接、换盘、同名替换、备份恢复和跨版本迁移，验证无意外改写。 |
| 分发 | 完成 Apple Silicon 上的干净安装测试，使用[发包流程](docs/releasing.md)完成真实 Developer ID 签名、公证和分发验证。版本包和校验值由维护者复核后发布。 |

## Release criteria

1. Verify the Lightroom Classic catalog round trip, including edit conflicts and paired files, in a disposable catalog.
2. Measure recommendation quality with permissioned, independently reviewed shoots and report uncertain cases separately.
3. Benchmark diverse RAW libraries and interrupted sessions on real storage devices.
4. Check migration and recovery, then verify distribution signing, notarization and installation on a clean Mac.

No release date is committed. The current interface is Simplified Chinese.
