# PhotoPick 发布指南

当前候选为 2.5.3 构建 41，适用于 Apple Silicon 和 macOS 14 以上版本。发布操作请使用装好完整 Xcode 的 Apple Silicon Mac。所有命令均在项目根目录执行。脚本不会推送 Git、创建标签或发布 GitHub Release。

## 本地验证与预览

```bash
./test.sh -O
./scripts/package.sh
```

预览只写入 `dist/previews/`，文件名含 `adhoc`，仅供本机测试。GitHub Actions 的打包任务由预发布标签或手动触发，也只产出临时签名预览。正式标签不会自动发布。不要将旧版 `dist/artifacts/` 中的构建 27 当成本次候选。

在 Git 工作区先检查 `git status --short` 和 `git diff --cached --check`，暂存明确要发布的文件后运行 `python3 scripts/check-public.py`。该命令检查 Git 索引。核对提交作者、图片、图标、许可证、版本及变更记录。使用干净的提交或已核验 SHA-256 的公开源码压缩包进行发布。不要上传整个工作目录。

## 首次配置签名

1. 加入 Apple Developer Program 后，由有权限的人员在 Xcode 或开发者账户创建 [Developer ID Application 证书](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)。签名 Mac 的钥匙串中需要同时存在证书和对应私钥。该 ZIP 内是应用程序，使用 Application 类型。
2. 用 `security find-identity -v -p codesigning` 查看可用身份。脚本自动使用唯一的 Developer ID Application。存在多个时，在当前终端用环境变量 `PHOTOPICK_SIGN_SHA1` 指定其中一个身份的 40 位指纹。
3. 通过下面的交互命令把公证凭据保存到本机钥匙串。按工具提示使用 App Store Connect API 密钥或 Apple 账号、团队 ID 和 App 专用密码。不要把私钥、密码或配置文件放进项目、聊天或 GitHub 日志。已有其他配置时，通过 `PHOTOPICK_NOTARY_PROFILE` 指定其名称。

```bash
xcrun notarytool store-credentials PhotoPick
./scripts/package.sh --check
```

预检查询本机签名身份，并通过 Apple 公证历史接口检查认证，不上传应用。预检成功后还需在签名时授权钥匙串使用私钥。

## 签名、公证与验收

```bash
./scripts/package.sh --release v2.5.3
```

仅在准备将候选包提交给 Apple 公证时执行。已签名预发布版可使用 `--release v2.5.3-beta.2`。脚本要求标签基础版本匹配 Info.plist。它会运行回归测试、构建隔离副本、检查可执行文件路径、启用 Hardened Runtime 并加盖安全时间戳，向 Apple 提交签名 ZIP。只有收到 Accepted 后才会附加票据并重新压缩。最终解压后校验文件、签名、时间戳、公证票据、系统分发策略和 Gatekeeper，再生成 SHA-256。任何步骤失败都会终止，不自动降级为预览。

公证的本机结果位于命令输出所示的 `.build/notary.*/result.json`。超时后 Apple 可能仍在处理。先用 `xcrun notarytool history --keychain-profile PhotoPick` 查看记录。被拒时将提交 ID 作为 `xcrun notarytool log` 的位置参数，附加相同的钥匙串参数查看原因。修复后重新打包。旧的成功包可能仍在磁盘，必须以本次命令成功及最终校验为准。详见 [Apple 公证工作流](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。

```bash
(cd dist/releases && shasum -a 256 -c PhotoPick-2.5.3-macOS-arm64.zip.sha256)
```

在干净的 Mac 上用浏览器下载最终 ZIP，保留系统隔离属性，解压并首次启动。可以运行 `./scripts/verify-distribution.sh "/Applications/选片.app"` 复核已安装的副本。验证最低系统、首次授权、脱机启动、开图库、同步对比、撤销、四星筛选、含 XMP 的交付和旧库恢复。用独立 Lightroom Classic 目录验证评分读写和冲突，核对[其余验收项](../ROADMAP.md)。请勿要求用户关闭系统防护。

手工核对要发布的版本、提交、标签和检查结果，仅选择 `dist/releases/` 中对应的最终 ZIP 及同名 SHA-256 文件。最终 ZIP 在生成校验值后不可再次修改。
