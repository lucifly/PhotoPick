import Foundation
import UniformTypeIdentifiers

@main
struct Regression {
    static func check(_ ok: Bool, _ title: String) {
        guard ok else { fatalError("FAIL: " + title) }
        print("PASS", title)
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        if let path=ProcessInfo.processInfo.environment["PHOTOPICK_CRASH_FIXTURE"] {
            let dir=URL(fileURLWithPath:path)
            let batch=Workspace(journalURL:dir.appendingPathComponent("crash.json"))
            await batch.open(dir)
            batch.beginPass("复选")
            batch.rateSelection(.five)
            batch.mark(.keep)
            batch.flushJournal()
            _exit(17)
        }
        let root = fm.temporaryDirectory.appendingPathComponent("PhotoPickTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try await ReviewCheck.run(root)
        try await visualSimilarityTests(root)
        try await reviewKeyboardCheck(root)
        try await consecutivePairs(root)
        try await libraryKeyboardCheck(root)
        surveyLayoutTests()
        try await auditPhotoPick(root)
        try await adversarialTests(root)
        try await revisionTests(root)
        try await selectionPassTests(root)
        try await ratingPassTests(root)
        try await BurstCheck.burstCheck(root: root, scenes: root.appendingPathComponent("photos"))
        try await auditBurst(root)
        try await studioCheck(root)
        try await checkV2(root)
        if let samples = ProcessInfo.processInfo.environment["PHOTOPICK_FIXTURES"] {
            try await checkSamples(URL(fileURLWithPath: samples), in: root)
            try await deliveryTests(URL(fileURLWithPath: samples), root)
        }
        if ProcessInfo.processInfo.environment["PHOTOPICK_SCALE"] == "1" {
            try await LibraryScale.run(root)
        }
        let sample = root.appendingPathComponent("photos/01-sharp.jpg")
        let different = root.appendingPathComponent("photos/05-unrelated.jpg")
        func group(_ name: String, _ files: [String]) throws -> URL {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in files {
                let url = folder.appendingPathComponent(file)
                if file.hasSuffix(".nef") { try Data("sensor".utf8).write(to: url) }
                else if file.hasSuffix(".bmp") { try ReviewCheck.image(ReviewCheck.scene(), to: url, type: .bmp) }
                else { try fm.copyItem(at: sample, to: url) }
            }
            return folder
        }
        let oldFolder = try group("legacy", ["old.jpg"])
        let legacyKey = oldFolder.resolvingSymlinksInPath().standardizedFileURL.path
        let oldURL = root.appendingPathComponent("legacy.json")
        let oldRecord = FolderRecord(marks: ["old.jpg": .keep], selectedID: "old.jpg",
                                     ratings: ["old.jpg": 4], ratingBaselines: ["old.jpg": 0])
        try PhotoJournal(lastFolderPath: legacyKey, folders: [legacyKey: oldRecord]).write(to: oldURL)
        let old = Workspace(journalURL: oldURL)
        await old.restore()
        check(old.count(.keep) == 1 && old.notice != nil, "legacy progress preserved and migration reported")
        old.presentRatingSync(in: .folder)
        check(try await old.prepareRatingSync().first?.defaultChoice == .skip, "legacy edit requires confirmation")
        old.flushJournal()
        let journal = root.appendingPathComponent("tests/Library.json")
        let w = Workspace(journalURL: journal)
        let grid = try group("grid", ["a.jpg","b.jpg","c.jpg"])
        await w.open(grid)
        w.mode = .grid
        w.select("a.jpg")
        for _ in 0..<2 { w.selectInGrid("b.jpg", extending: false, toggling: true) }
        w.mark(.keep)
        w.rateSelection(.four)
        check(w.selectedID == "b.jpg" && w.gridSelection.isEmpty && w.rating(w.visiblePhotos[1]) == .four && w.rating(w.visiblePhotos[0]) == .unrated, "grid and inspector agree after auto-advance")
        w.setLabel(.blue)
        w.chooseLabelFilter(.blue)
        check(w.visiblePhotos.map(\.id) == ["b.jpg"], "label filtering")
        w.undo()
        check(w.visiblePhotos.count == 3 && w.label(w.visiblePhotos[1]) == .none, "undo label restores view")
        w.rate(.five, for: w.visiblePhotos[0])
        w.presentReview()
        await w.analyseForReview { _ in }
        check(w.reviewResult?.duplicates.first?.photos.count == 3, "three duplicates")
        w.reviewPresented = false
        w.presentRatingSync(in: .folder)
        let all = try await w.prepareRatingSync()
        w.ratingSyncPresented = false
        w.select("a.jpg")
        w.presentRatingSync(in: w.defaultRatingSyncScope)
        w.select("b.jpg")
        let selected = try await w.prepareRatingSync()
        check(selected.map(\.id) == ["a.jpg"], "frozen selection")
        let result = await w.applyRatingSync(all, choices: ["a.jpg": .write, "b.jpg": .write])
        check(result.applied.map(\.id) == ["a.jpg"] && result.failed.isEmpty, "scoped write even with folder plan \(result.failed)")
        check(try Data(contentsOf: grid.appendingPathComponent("b.jpg")) == Data(contentsOf: sample), "unselected original unchanged")
        check(w.reviewResult == nil, "write clears cached review")
        w.ratingSyncPresented = false
        w.presentReview()
        await w.analyseForReview { _ in }
        check(w.reviewResult?.duplicates.first?.photos.count == 2, "duplicate list recomputed")
        w.reviewPresented = false
        w.backupPresented = true
        let backups = await w.backups()
        check(backups.count == 1, "one backup batch")
        check(await w.restoreBackup(backups[0]).isEmpty, "restore embedded")
        w.backupPresented = false
        check(try Data(contentsOf: grid.appendingPathComponent("a.jpg")) == Data(contentsOf: sample), "byte-exact JPEG recovery")
        check(w.status(w.visiblePhotos[0]) == .keep && w.rating(w.visiblePhotos[1]) == .four, "other edits retained after recovery")

        let b = grid.appendingPathComponent("b.jpg")
        try fm.moveItem(at: b, to: grid.appendingPathComponent("moved.jpg"))
        w.presentRatingSync(in: .folder)
        check(try await w.prepareRatingSync().first?.issue != nil, "missing edited photo visible as blocked")
        try fm.copyItem(at: different, to: b)
        check(try await w.prepareRatingSync().first?.issue != nil, "same-name replacement blocked before reload")
        w.ratingSyncPresented = false
        await w.open(grid)
        check(w.rating(w.visiblePhotos[1]) == .unrated && !w.canSyncRatings(in: .folder), "replacement does not inherit edits")
        let alias = try group("alias", ["foo.jpg","foo.jpg.nef"])
        let xmp = alias.appendingPathComponent("foo.jpg.xmp")
        try PhotoRatingMetadata.writeSidecar(.two, merging: nil, to: xmp)
        await w.open(alias)
        check(try PhotoLibrary.scan(alias).ratings == ["foo.jpg": .two], "unique XMP owner")
        w.select("foo.jpg.nef")
        w.rateSelection(.four)
        w.presentRatingSync(in: w.defaultRatingSyncScope)
        let ambiguous = try await w.prepareRatingSync()
        check(ambiguous.first?.issue != nil, "ambiguous write blocked")
        let rejected = await w.applyRatingSync(ambiguous, choices: ["foo.jpg.nef": .write])
        check(rejected.applied.isEmpty && PhotoRatingMetadata.readSidecar(xmp) == .two, "cannot override blocked XMP")
        w.ratingSyncPresented = false
        try deliveryPrivacyTests(root, sample: sample)
        let out = try group("export", ["IMG.bmp","IMG.jpg"])
        let ratings: [String: PhotoRating] = ["IMG.bmp": .four,"IMG.jpg": .five]
        let exported = try PhotoLibrary.export(PhotoLibrary.scan(out).photos, from: out, to: root, folderLabel: "test", ratings: ratings)
        check(try PhotoLibrary.scan(exported.folder).ratings == ratings, "BMP and JPEG star ratings round-trip")

        let pair = try group("pair", ["one.nef","one.jpg","two.nef","third.nef"])
        let existing = pair.appendingPathComponent("two.xmp")
        try PhotoRatingMetadata.writeSidecar(.one, merging: nil, to: existing)
        let bytes = try Data(contentsOf: existing)
        await w.open(pair)
        check(w.pairs.count == 2 && !w.linkPairs, "pairs opt in")
        w.linkPairs = true
        w.select("one.jpg")
        w.mark(.keep)
        check(w.count(.keep) == 2 && w.selectedID != "one.nef", "linked marks advance past partner")
        w.undo()
        check(w.count(.keep) == 0, "paired undo")
        w.select("one.nef")
        w.setLabel(.green)
        w.rateSelection(.five)
        check(w.visiblePhotos.filter { w.rating($0) == .five && w.label($0) == .green }.count == 2, "linked rating and label")
        w.selectInGrid("two.nef", extending: false, toggling: true)
        w.rateSelection(.four)
        w.presentRatingSync(in: w.defaultRatingSyncScope)
        let edits = try await w.prepareRatingSync()
        check(Set(edits.map(\.id)) == ["one.nef", "two.nef"], "pair linking does not widen write scope")
        let sync = await w.applyRatingSync(edits, choices: ["one.nef": .write, "two.nef": .write])
        check(sync.applied.count == 2, "both RAW writes \(sync.failed)")
        w.ratingSyncPresented = false
        w.backupPresented = true
        let batch = await w.backups()[0]
        check(await w.restoreBackup(batch).isEmpty, "restore XMP")
        check(try Data(contentsOf: existing) == bytes && !fm.fileExists(atPath: pair.appendingPathComponent("one.xmp").path), "remove only created sidecar and restore old XMP")
        w.backupPresented = false
        w.linkPairs = false
        w.select("two.nef")
        w.rateSelection(.five)
        try PhotoRatingMetadata.writeSidecar(.three, merging: nil, to: existing)
        w.presentRatingSync(in: w.defaultRatingSyncScope)
        let conflicts = try await w.prepareRatingSync()
        check(conflicts.first?.defaultChoice == .skip, "external rating conflict defaults to skip")
        try PhotoRatingMetadata.writeSidecar(.four, merging: nil, to: existing)
        check(await w.applyRatingSync(conflicts, choices: ["two.nef": .write]).failed.count == 1, "stale preview refused")
        let fresh = try await w.prepareRatingSync()
        check(await w.applyRatingSync(fresh, choices: ["two.nef": .write]).applied.count == 1, "fresh explicit conflict resolution")
        w.ratingSyncPresented = false
        try PhotoRatingMetadata.writeSidecar(.two, merging: nil, to: existing)
        w.backupPresented = true
        let unsafe = await w.backups()[0]
        check(await w.restoreBackup(unsafe) == ["two.nef"] && PhotoRatingMetadata.readSidecar(existing) == .two, "restore skips external modifications")
        w.backupPresented = false
        w.flushJournal()
        let reopened = Workspace(journalURL: journal)
        await reopened.restore()
        check(reopened.visiblePhotos.filter { reopened.label($0) == .green }.count == 2, "labels persist on restart")
        reopened.flushJournal()
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let map = KeyMap(defaults: defaults)
        map.bind(.keep, to: "2")
        check(map.action("1") == .reject && KeyMap(defaults: defaults).action("2") == .keep, "shortcut swap and persistence")
        map.reset()
        let eye = [CGPoint(x: 0, y: 0), CGPoint(x: 8, y: 1), CGPoint(x: 16, y: 0), CGPoint(x: 12, y: -1), CGPoint(x: 4, y: -1)]
        check(PhotoAnalysis.eyeRatio(eye)! < 0.17 && PhotoAnalysis.eyeRatio(eye.map { CGPoint(x: $0.x, y: 4 * $0.y) })! > 0.17, "closed/open eye geometry")
    }
}
