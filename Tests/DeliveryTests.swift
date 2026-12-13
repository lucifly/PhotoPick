import Foundation
import Darwin

extension Regression {
    @MainActor static func deliveryTests(_ samples: URL, _ root: URL) async throws {
        let fm = FileManager.default
        let folder = root.appendingPathComponent("Delivery24", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let sources = ["a.CR2": "canon.CR2", "a.jpg": "portrait.jpg", "b.NEF": "nikon.NEF"]
        for (name, source) in sources {
            try fm.copyItem(at: samples.appendingPathComponent(source), to: folder.appendingPathComponent(name))
        }
        let xml = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/" crs:Exposure2012="+0.70"><xmp:Rating>4</xmp:Rating><dc:subject><rdf:Bag><rdf:li>Travel</rdf:li></rdf:Bag></dc:subject></rdf:Description></rdf:RDF></x:xmpmeta>
        """
        let xmp = folder.appendingPathComponent("a.XMP")
        try Data(xml.utf8).write(to: xmp)
        try PhotoRatingMetadata.writeSidecar(.three, merging: nil, to: folder.appendingPathComponent("a.jpg.xmp"))
        let w = Workspace(journalURL: root.appendingPathComponent("deliver.json"))
        await w.open(folder)
        let raw = w.allPhotos.first { $0.id == "a.CR2" }!
        let jpg = w.allPhotos.first { $0.id == "a.jpg" }!
        check(w.rating(raw) == .four && w.rating(jpg) == .three, "RAW+JPEG paired sidecar ownership and element rating")
        w.select(jpg.id)
        w.rateSelection(.five)
        w.chooseRatingFilter(.atLeast(.four))
        let plan = ExportPlan(w, scope: .filtered, pending: [jpg.id])
        check(plan.rawCount == 1 && plan.pendingCount == 1 && plan.items.count == 2 && plan.bytes > 0, "filtered preflight counts and sizes")
        w.undo()
        check(!plan.matches(w, pending: []), "stale export plan rejected")
        w.redo()
        w.chooseRatingFilter(.atLeast(.four))
        await w.export(w.photosToExport(.filtered), from: w.folder!, to: root, scope: .filtered, embedJPEG: true)
        guard let output = w.notice?.folder else { throw StudioError(w.notice?.message ?? "missing output") }
        let exported = try PhotoLibrary.scan(output)
        check(exported.ratings == ["a.CR2": .four, "a.jpg": .five] && exported.sidecars.count == 2,
              "both XMP ratings round trip on RAW+JPEG export")
        check(PhotoRatingMetadata.readEmbedded(output.appendingPathComponent("a.jpg")) == .five,
              "standalone JPEG copy also carries XMP rating")
        check(try Data(contentsOf: jpg.url) == Data(contentsOf: samples.appendingPathComponent("portrait.jpg")), "JPEG source untouched")
        w.select(raw.id)
        w.rateSelection(.five)
        w.presentRatingSync(in: .selection([raw.id]))
        let entries = try await w.prepareRatingSync()
        let applied = await w.applyRatingSync(entries, choices: [raw.id: .write])
        w.ratingSyncPresented = false
        check(applied.applied.count == 1 && w.pendingRatingCount == 1 && PhotoRatingMetadata.readSidecar(xmp) == .five,
              "selected RAW only sync preserves JPEG pending change")
        let text = try String(contentsOf: xmp, encoding: .utf8)
        check(text.contains("+0.70") && text.contains("Travel"), "RAW XMP keeps adjustment and keywords")
        check(try FileProof.digest(raw.url) == FileProof.digest(samples.appendingPathComponent("canon.CR2")), "RAW original unchanged")
        let result = try await PhotoAnalysis.scan(w.allPhotos, concurrency: 2)
        check(result.unanalysedCount == 0 && result.quality.count == 3 && result.faces[jpg.id] != nil, "real RAW and portrait quality measurements")
        w.flushJournal()
        if ProcessInfo.processInfo.environment["PHOTOPICK_SCALE"] == "1" {
            let large = root.appendingPathComponent("RawScale", isDirectory: true)
            try fm.createDirectory(at: large, withIntermediateDirectories: true)
            var clones = 0
            for i in 0..<1000 {
                let name = i % 2 == 0 ? "canon.CR2" : "nikon.NEF"
                let source = samples.appendingPathComponent(name)
                let target = large.appendingPathComponent("\(i)-\(name)")
                if clonefile(source.path, target.path, 0) == 0 { clones += 1 }
                else { try fm.linkItem(at: folder.appendingPathComponent(i % 2 == 0 ? "a.CR2" : "b.NEF"), to: target) }
            }
            let start = ContinuousClock.now
            let opening = Task { await w.open(large) }
            while w.folder?.path != large.path && w.notice?.title != "无法打开文件夹" {
                try await Task.sleep(for: .milliseconds(5))
                if start.duration(to: .now) > .seconds(60) { throw StudioError("RAW open timed out") }
            }
            let first = start.duration(to: .now)
            check(!w.visiblePhotos.isEmpty && w.visiblePhotos[0].camera != nil, "first RAW page has camera metadata")
            await opening.value
            let cold = start.duration(to: .now)
            let next = ContinuousClock.now
            await w.open(large)
            let warm = next.duration(to: .now)
            check(w.visiblePhotos.count == 1000 && w.visiblePhotos.allSatisfy { $0.camera != nil }, "1000 real RAW entries fully hydrated")
            print("RAW SCALE · clones \(clones) · first selectable \(first) · cold \(cold) · warm \(warm)")
        }
    }
}
