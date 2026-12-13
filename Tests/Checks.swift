import Foundation
import ImageIO

@MainActor func auditPhotoPick(_ root: URL) async throws {
    let fm = FileManager.default
    let folder = root.appendingPathComponent("rating-check", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let shot = folder.appendingPathComponent("test.jpg")
    try fm.copyItem(at: root.appendingPathComponent("photos/01-sharp.jpg"), to: shot)
    let w = Workspace(journalURL: root.appendingPathComponent("audit.json"))
    await w.open(folder)
    w.rateSelection(.five)
    w.setLabel(.red)
    w.mark(.keep)
    w.flushJournal()
    let before = try Data(contentsOf: shot)
    try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -240)], ofItemAtPath: shot.path)
    await w.open(folder)
    let p = w.visiblePhotos[0]
    Regression.check(try before == Data(contentsOf: shot) && w.status(p) == .pending, "isolate changed file")
    w.flushJournal()
    let resumed = Workspace(journalURL: root.appendingPathComponent("audit.json"))
    await resumed.restore()
    Regression.check(resumed.recoverable.count == 1, "time-only recovery available after restart")
    resumed.recoverProgress([p.id])
    Regression.check(
        resumed.status(p) == .keep && resumed.label(p) == .red && resumed.rating(p) == .five, "recover reviewed local state"
    )
    resumed.flushJournal()
    let rawFolder = root.appendingPathComponent("xmp-check", isDirectory: true)
    try fm.createDirectory(at: rawFolder, withIntermediateDirectories: true)
    for (name, rating) in [("a", ""), ("b", " xmp:Rating=\"-1\""), ("c", " xmp:Rating=\"4\"")] {
        try Data("simulated raw".utf8).write(to: rawFolder.appendingPathComponent(name + ".nef"))
        let xml = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:extra="https://example.invalid/photopick/" extra:KeepMe="opaque-567" crs:Exposure2012="+0.50"\(rating)><dc:subject><rdf:Bag><rdf:li>Mountain</rdf:li></rdf:Bag></dc:subject></rdf:Description></rdf:RDF></x:xmpmeta>
            """
        try Data(xml.utf8).write(to: rawFolder.appendingPathComponent(name + ".xmp"))
    }
    await w.open(rawFolder)
    let external = rawFolder.appendingPathComponent("c.xmp")
    try PhotoRatingMetadata.writeSidecar(.two, merging: external, to: external)
    await w.export(w.photosToExport(.filtered), from: w.folder!, to: root, scope: .filtered)
    Regression.check(
        w.notice?.folder == nil && w.notice?.message.contains("c.nef") == true, "external XMP change stops stale export")
    await w.open(rawFolder)
    await w.export(w.photosToExport(.filtered), from: w.folder!, to: root, scope: .filtered)
    let out = w.notice!.folder!
    for name in ["a", "b", "c"] {
        let xmp = out.appendingPathComponent(name + ".xmp")
        let bytes = try? Data(contentsOf: xmp)
        let meta = bytes.flatMap { CGImageMetadataCreateFromXMPData($0 as CFData) }
        let score = meta.flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "xmp:Rating" as CFString) } as String?
        let source = try Data(contentsOf: rawFolder.appendingPathComponent(name + ".xmp"))
        Regression.check(bytes == source && score == ["b": "-1", "c": "2"][name], "export exact XMP " + name)
    }
    w.select("a.nef")
    w.rateSelection(.four)
    await w.export(w.photosToExport(.filtered), from: w.folder!, to: root, scope: .filtered)
    let merged = w.notice!.folder!.appendingPathComponent("a.xmp")
    Regression.check(
        try String(contentsOf: merged, encoding: .utf8).contains("+0.50")
            && PhotoRatingMetadata.readSidecar(merged) == .four, "preserve edits on manual export")
    let packet = try String(contentsOf:merged,encoding:.utf8)
    Regression.check(packet.contains("opaque-567") && packet.contains("Mountain"),"preserve keyword bag and unknown XMP namespace on merge")
    w.flushJournal()
}
