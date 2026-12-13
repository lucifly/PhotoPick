# 评分与 Lightroom Classic · Ratings and XMP

## 从四星筛选到交付

1. 先用副本试验。如果 Lightroom Classic 的评分只保存在目录里，先在其中选择要交换的照片，执行「元数据 → 将元数据保存到文件」。[Adobe 元数据说明](https://helpx.adobe.com/lightroom-classic/desktop/organize-photos-in-lightroom-classic/metadata-basics-actions.html)
2. 在选片中打开目录或按 `⌘R` 重扫。完整文件名旁车（如 `IMG_01.CR2.xmp`）优先。同名 RAW 和 JPEG 并存时，短名 `IMG_01.xmp` 优先归 RAW。可读取的旁车评分优先于内嵌评分。
3. 按 `⌥⌘4` 筛选四星及以上，按 `⌘E` 核对文件名、星级、预计容量和目标目录。导出创建新子目录。将 JPEG 与 XMP 一起交付时，可选择同时把旁车评分嵌入 JPEG 副本。
4. 如需改动原文件的评分，在网格中选中目标，按 `⌘S` 预览写入位置和差异。冲突默认跳过。不要在两个程序中同时编辑同一文件。
5. 在 Lightroom Classic 中先核对未保存的修改，再对目标照片从文件读取元数据。外部元数据可能覆盖目录中的其他更改。[Adobe 冲突处理说明](https://helpx.adobe.com/lightroom-classic/desktop/organize-photos-in-lightroom-classic/advanced-metadata-actions.html)

## What has been checked

PhotoPick exchanges ratings through files. It does not edit Lightroom catalogs. Start with a disposable folder. In Lightroom Classic, [save catalog edits to files](https://helpx.adobe.com/lightroom-classic/desktop/organize-photos-in-lightroom-classic/metadata-basics-actions.html) before scanning. In PhotoPick, reload with `⌘R`. Select the intended grid items and press `⌘S` to inspect proposed writes. Conflicts default to skip. Check for unsaved catalog edits and [review conflicts](https://helpx.adobe.com/lightroom-classic/desktop/organize-photos-in-lightroom-classic/advanced-metadata-actions.html) before reading file metadata back into Lightroom.

The local tests cover embedded JPEG ratings, CR2/NEF sidecars, paired files, selected-only writes, explicit zero, rejection and preservation of sample keywords and Camera Raw adjustments. A live Lightroom Classic catalog test is pending. Keep the XMP next to its image and check [privacy guidance](../PRIVACY.md) before sharing exports.
