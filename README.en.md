<p align="center"><img src="Assets/PhotoPickIcon.png" width="94" height="94" alt="PhotoPick app icon"></p>
<h1 align="center">PhotoPick · 选片</h1>
<p align="center">Pick a favorite from a burst, one pair at a time, on your Mac.</p>
<p align="center"><a href="README.md">简体中文</a> · <strong>English</strong> · <a href="docs/shortcuts.md">Shortcuts (中文)</a> · <a href="docs/lightroom.md">XMP workflow</a> · <a href="CHANGELOG.md">Changelog</a></p>

![PhotoPick showing a grid of sailboats, star ratings, a histogram and a photo inspector](docs/images/library.png)

**2.5.3 preview · macOS 14+ · Apple Silicon · Simplified Chinese interface**

PhotoPick is a native photo culling app built with SwiftUI and AppKit. Open a folder, group shots by scene, composition, color distribution or burst, then compare the same detail side by side. Read ratings from embedded metadata or XMP sidecars and export just the frames rated four stars or higher.

## Try a burst

1. Press `⌘O` to open a folder and `⇧⌘A` to start review. Choose 相似 (similar shots) or 连拍 (bursts). Scene, composition and color matches have separate tabs, also available in multi-image review with `M`. Open 相似设置 to adjust composition and color matching with separate sliders. Move right for stricter matches or switch either option off.
2. Press `1` for the left frame or `2` for the right. The winner stays on the left as the next challenger appears. Only the final winner gets a keep flag.
3. Use `⌘Z` to undo, `H` to revisit an earlier decision, or click a rejected thumbnail to put it back in the running.

![Five-frame review showing a right pick, an undo, a different choice and the final keeper](docs/images/review.gif)

The screenshots and animation show the real app with procedurally drawn sample images. The animation adds a keyboard guide below the app. [View a still comparison](docs/images/compare.png).

## Review in passes

Open the pass panel with `⇧⌘D` and start the first pass from the current filter. Press `⌘↩` to carry the keepers into the next pass as undecided photos, or resume its saved progress. In the second pass, press `⌥1–5` to rate a single photo, mark it reviewed and advance. All Photos clears filters within the current pass. Linked passes follow earlier picks. Each pass tracks flags, skips and review history independently. Stars and color labels stay shared. Use `⇧⌘E` to export this pass’s keepers.

## Build and run

On an Apple Silicon Mac with Xcode installed, unpack the source archive and run these commands in the directory containing `build-app.sh`.

```bash
./build-app.sh
open "dist/选片.app"
```

Try a folder of copies first. The preview uses an ad hoc signature. Developer ID signing and Apple notarization are pending. See the [release procedure](docs/releasing.md). GitHub's automatic source archives require compilation.

## Keyboard workflow

| Task | Default controls |
| --- | --- |
| Cull in the library | `1` keeps, `2` rejects, `0` resets. Rejecting a photo only changes its flag. |
| Inspect a pair | Zoom and pan in sync. During review, press `F` to align faces, `E` to inspect eyes, or hold the grave accent key to swap views temporarily. |
| Keep or reject both | In automatic comparison, press `⇧K` or `⇧X`, then Return to confirm the pair. |
| Export four stars and up | Rate with `⌥1–5`, filter with `⌥⌘4`, then press `⌘E` to review and export the filtered list. |
| Sync selected files | Select photos in the grid and press `⌘S` to preview file and local ratings before confirming writeback. |
| Find a command | Press `?` for shortcuts or `⌘,` in the library to customize common keys. |

## Originals and privacy

- Duplicate detection, similarity, exposure, focus and face analysis run locally. Suggestions are estimates based on previews. You make the final call.
- Export creates copies. Confirmed writeback modifies source metadata or sidecars after backup. Since build 28 the manifest uses relative paths. Review file names, GPS and sidecar metadata before sharing.
- RAW decoding depends on macOS support. File-level tests cover JPEG, CR2, NEF and XMP. A full Lightroom Classic catalog round trip is still pending.

[Privacy](PRIVACY.md) · [Roadmap](ROADMAP.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)
