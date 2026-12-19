# PhotoPick 隐私说明 · Privacy

适用于 2.5.3 构建 41 · 2026-12-19

PhotoPick 在 Mac 上分析你选择的目录及子目录。它使用系统图像框架和 Vision 分析画面构图、颜色分布、人脸位置与眼部细节。当前版本无需账户，没有内置照片上传、第三方统计或遥测服务。选择云同步文件夹、网络卷或外部编辑器时，文件可能由对应服务传输或处理。

## 哪些数据保留在本机

| 位置 | 内容与处理方式 |
| --- | --- |
| `~/Library/Application Support/PhotoPick/Library.json` | 最近目录、项目来源、文件身份、标记、评分、审阅历史和进度。移除会丢失未回写的本机记录。 |
| 同目录的 `Cache/` 和 `Offline/` | 分析特征、人脸区域、拍摄参数、目录索引与离线预览。退出后可清理，离线预览需重新生成。 |
| 同目录的 `Backups/`、`Transfers/` 和迁移备份 | 评分写入前的原文件或 XMP 副本、进度备份、导入记录与废纸篓原位置。确认无需恢复后再移除。 |
| `~/Library/Caches/PhotoPick/Thumbnails-v1/` | 可识别画面内容的缩略图，缓存预算为 512 MiB。退出后可删除。 |
| macOS 应用偏好设置 | 自定义键位、缩略图大小、审阅跳转偏好等。 |

## 分享之前

- 标记淘汰只改变本机记录。单独确认移入废纸篓才会移动文件。确认回写会修改支持的照片文件或 XMP。
- 导出会保留照片与旁车中已有的元数据，可能包含位置、相机序列号、姓名和关键词。从构建 28 起，`交付清单.json` 仅记录格式版本、已验证文件的相对路径、SHA-256、文件类型、可用评分及失败类别。文件名和子目录名仍可能含个人信息。旧版清单不会自动重写，可能含完整路径和错误详情。分享前请检查清单和照片元数据。
- 提交问题时使用合成样片，遮盖路径、姓名、照片和地理信息。不要公开上传图库、恢复记录或整份日志。
- 要清除本机数据，请退出应用，备份仍需保留的进度和原件，再清理上述数据目录与应用偏好。导出的文件、原图、旁车、外部编辑器记录及系统备份需分别管理。

## English

PhotoPick 2.5.3 analyzes the folders you select, including subfolders, on your Mac using system image frameworks and Vision. It measures composition, color distribution, face locations and eye detail. The app has no account requirement, built-in photo upload, analytics SDK or telemetry. Cloud folders, network volumes and external editors may transfer files under their own settings.

The paths above contain the local catalog, ratings, edit history, derived features, face regions, previews, file identities, transfer logs and recovery copies. Thumbnails may reveal image content. Settings and shortcuts also use macOS preferences. Quit the app before clearing caches. Back up local work and recovery copies before removing app data. Removing the catalog loses unsynced edits.

Rejecting an image records a decision. Moving it to Trash and writing ratings to source files or XMP require separate confirmation. Exports may retain GPS coordinates, camera identifiers, names and keywords. Starting with build 28, `交付清单.json` contains a format version, relative paths of verified files, SHA-256 digests, file kinds, available ratings and failure categories. Review file and folder names and embedded metadata before sharing. Older manifests may still contain absolute paths and error details. Use synthetic fixtures in public reports. External copies, backups and editor catalogs have their own retention settings.
