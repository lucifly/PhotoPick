import CoreGraphics
import Foundation

@MainActor func studioCheck(_ root: URL) async throws {
    let w = Workspace(journalURL: root.appendingPathComponent("studio/Library.json"))
    await w.open(root.appendingPathComponent("Bursts"))
    let n = w.visiblePhotos.count
    w.chooseFolderFilter("backup")
    Regression.check(w.visiblePhotos.count == 1, "subfolder filter")
    w.clearFilters()
    w.search("test b")
    Regression.check(w.visiblePhotos.map(\.name) == ["different-camera.jpg"], "search EXIF camera")
    w.search("z-first")
    Regression.check(w.visiblePhotos.count == 2, "search relative paths")
    w.clearFilters()
    let photo = w.visiblePhotos.first!
    w.select(photo.id)
    w.flipOrder()
    Regression.check(w.visiblePhotos.last?.id == photo.id && w.selectionIndex == n - 1, "reverse order preserves selection")
    w.compare()
    Regression.check(w.reference?.id == photo.id && w.selectionIndex == 0, "manual comparison")
    let candidate = w.selectedID
    w.select(photo.id)
    Regression.check(w.reference?.id == candidate, "switch comparison sides")
    w.select(candidate!)
    w.keepCompared(photo)
    Regression.check(w.status(photo) == .keep && w.reference?.id == photo.id, "keep reference without moving candidate")
    w.undo()
    w.mode = .grid
    w.select(photo.id)
    w.rateSelection(.five)
    w.undo()
    w.redo()
    Regression.check(w.rating(photo) == .five && w.starCounts[.five] == 1, "rating redo and counts")
    w.setLabel(.blue)
    w.undo()
    w.setLabel(.green)
    Regression.check(!w.canRedo && w.label(photo) == .green, "new action clears redo")
    let rows = PhotoLine.layout(w.visiblePhotos, width: 770, target: 165)
    Regression.check(
        rows.flatMap { $0.range } == Array(0..<n) && rows.allSatisfy { $0.height > 0 }, "wall covers all photos")
    for row in rows {
        let width = w.visiblePhotos[row.range].reduce(0.0) { $0 + $1.aspect * row.height } + Double(row.range.count - 1) * 4
        Regression.check(width <= 770.01, "layout fits viewport")
    }
    let preview = PhotoPreview.decode(photo.url, maximumPixelSize: 768)
    let store = ThumbnailStore(directory: root.appendingPathComponent("thumbs"), limit: 500_000)
    store.put(preview, for: photo.previewKey)
    let hit = store.read(photo.previewKey)
    Regression.check(
        hit?.width == preview.width && hit?.rasterPixels == preview.rasterPixels
            && store.read(photo.previewKey + "2") == nil, "thumbnail version isolation")
    let histogram = PreviewMetrics(preview.image!)
    Regression.check(histogram?.channels.count == 3 && histogram?.channels.first?.count == 128, "RGB preview histogram")
    let region = CGRect(x: 0.25, y: 0.625, width: 0.5, height: 0.25)
    Regression.check(
        FaceDetail.bounds(region, width: 400, height: 200) == CGRect(x: 100, y: 25, width: 200, height: 50),
        "face coordinate orientation")
    let details = FaceDetail.inspect(preview.image!, fallback: [region])
    Regression.check(!details.isEmpty && details[0].closed == nil && details[0].eyes == nil, "unknown eyes stay unknown")
    let both = PortraitInfo(faces: 2, closed: 0, soft: 0, assessed: 1, sharpness: nil)
    Regression.check(both.summary.contains("1/2") && both.summary.contains("不确定"), "partial face coverage")
    let concurrent = await withTaskGroup(of: Int.self) { group in
        for _ in 0..<18 {
            group.addTask { await PhotoPreview.load(photo, maximumPixelSize: 1600)?.rasterPixels ?? 0 }
        }
        var lengths = [Int]()
        for await value in group { lengths.append(value) }
        return lengths
    }
    Regression.check(concurrent.count == 18 && concurrent.allSatisfy { $0 > 0 }, "shared decode completes all callers")
    let cancel = Task {
        await PhotoPreview.load(photo, maximumPixelSize: 1601, preferEmbedded: false)
    }
    cancel.cancel()
    _ = await cancel.value
    let next = await PhotoPreview.load(photo, maximumPixelSize: 1601, preferEmbedded: false)
    Regression.check(next?.image != nil, "canceled preview does not poison later request")
    w.flushJournal()
}

// Optional integration test. Copy public fixtures into the disposable test workspace.
@MainActor func checkSamples(_ samples: URL, in root: URL) async throws {
    let folder = root.appendingPathComponent("CameraSamples", isDirectory: true)
    let w = Workspace(journalURL: root.appendingPathComponent("real/Library.json"))
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in ["canon.CR2", "nikon.NEF", "portrait.jpg"] {
        try fm.copyItem(at: samples.appendingPathComponent(name), to: folder.appendingPathComponent(name))
    }
    await w.open(folder)
    Regression.check(w.visiblePhotos.count == 3, "real camera inputs")
    for photo in w.visiblePhotos {
        let fast = await PhotoPreview.load(photo, maximumPixelSize: 1600)
        let detail = await PhotoPreview.load(photo, maximumPixelSize: 3200, preferEmbedded: false)
        print("DECODE", photo.name, photo.camera ?? "-", fast?.rasterPixels ?? 0, detail?.rasterPixels ?? 0)
        Regression.check(fast?.image != nil && detail?.image != nil, "actual decode \(photo.name)")
        w.select(photo.id)
        if PhotoLibrary.isRaw(photo.url) {
            w.rateSelection(.four)
        } else {
            let image = detail!.image!
            let faces = FaceDetail.inspect(image, fallback: [])
            Regression.check(faces.first?.eyes != nil && faces.first?.closed != nil, "portrait landmark and eyes")
        }
    }
    w.chooseRatingFilter(.atLeast(.four))
    let chosen = w.photosToExport(.filtered)
    Regression.check(chosen.count == 2, "only rated RAW exported")
    await w.export(chosen, from: w.folder!, to: root, scope: .filtered)
    let copy = try PhotoLibrary.scan(w.notice!.folder!)
    Regression.check(copy.ratings == ["canon.CR2": .four, "nikon.NEF": .four], "round trip two real RAW with XMP")
    for photo in copy.photos {
        let original = try Data(contentsOf: folder.appendingPathComponent(photo.name))
        Regression.check(try original == Data(contentsOf: photo.url), "byte-exact RAW \(photo.name)")
    }
    w.flushJournal()
}
