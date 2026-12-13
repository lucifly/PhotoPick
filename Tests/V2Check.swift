import Foundation
import ImageIO

extension Regression {
    @MainActor static func checkV2(_ temp: URL) async throws {
        let fm = FileManager.default
        let root = temp.resolvingSymlinksInPath().appendingPathComponent("v2-选择与交付")
        func folder(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let src = try folder("卡 1")
        let second = try folder("卡 2")
        let main = try folder("主目录")
        let backup = try folder("备份")
        let sample = temp.appendingPathComponent("photos/01-sharp.jpg")
        let other = temp.appendingPathComponent("photos/05-unrelated.jpg")
        for url in [src, second] { try fm.copyItem(at: sample, to: url.appendingPathComponent("A.jpg")) }
        try fm.copyItem(at: sample, to: src.appendingPathComponent("B.jpg"))
        try fm.copyItem(at: other, to: src.appendingPathComponent("C.jpg"))
        try fm.copyItem(at: other, to: src.appendingPathComponent("D.jpg"))
        try PhotoRatingMetadata.writeSidecar(.rejected, merging: nil, to: src.appendingPathComponent("A.xmp"))
        try PhotoRatingMetadata.writeSidecar(.unrated, merging: nil, to: src.appendingPathComponent("B.xmp"))
        let plan = try TransferPlan.plan(source: src, main: main, backup: backup, prefix: "婚礼-")
        check(
            plan.duplicates.count == 1 && plan.files.count == 5 && plan.conflicts.isEmpty,
            "import groups by content, preserving -1 vs 0 XMP")
        check(
            (try? TransferPlan.plan(source: src, main: src, backup: nil, prefix: "")) == nil,
            "reject overlapping import directories")
        let tempBackup = backup.deletingLastPathComponent().appendingPathComponent("unplugged")
        try fm.moveItem(at: backup, to: tempBackup)
        let log = root.appendingPathComponent("log.json")
        let partial = try await plan.run(log: log)
        check(
            partial.failures.count == 5 && partial.entries.count == 10 && !fm.fileExists(atPath: backup.path),
            "unavailable backup does not cancel main or recreate volume")
        try fm.moveItem(at: tempBackup, to: backup)
        let full = try await plan.run(log: log, copy: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        check(full.failures.count == 5 && full.entries.count == 10, "simulated disk full isolated to backup")
        try fm.moveItem(at: backup, to: tempBackup)
        try fm.createDirectory(at: backup, withIntermediateDirectories: true)
        let replaced = try await plan.run(log: log)
        let untouched = try fm.contentsOfDirectory(atPath: backup.path)
        check(
            replaced.failures.count == 5 && untouched.isEmpty, "same path replacement not treated as original destination")
        try fm.moveItem(at: backup, to: root.appendingPathComponent("different-volume"))
        try fm.moveItem(at: tempBackup, to: backup)
        let retry = try await plan.run(log: log)
        check(
            retry.failures.isEmpty && retry.entries.filter { $0.result.contains("已存在") }.count == 5,
            "resumable transfer verifies existing files")
        let target = main.appendingPathComponent(plan.files[0].name)
        try Data("different".utf8).write(to: target)
        let conflict = try TransferPlan.plan(source: src, main: main, backup: backup, prefix: "婚礼-")
        check(conflict.conflicts.count == 1, "import preflight finds conflicting destination")
        let stale = try await plan.run(log: log)
        let bytes = try Data(contentsOf: target)
        check(stale.failures.count == 1 && bytes == Data("different".utf8), "stale transfer will not overwrite changes")
        let crash = try folder("恢复模拟")
        try fm.copyItem(at: sample, to: crash.appendingPathComponent("A.jpg"))
        let child = Process()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.environment = ProcessInfo.processInfo.environment.merging(["PHOTOPICK_CRASH_FIXTURE": crash.path]) { _, v in v
        }
        try child.run()
        child.waitUntilExit()
        let restored = Workspace(journalURL: crash.appendingPathComponent("crash.json"))
        await restored.restore()
        check(
            child.terminationStatus == 17 && restored.count(.keep) == 1 && restored.pendingRatingCount == 1
                && restored.workflow.passes["复选"]?.completed.count == 1,
            "abrupt subprocess exit after saved changes preserves round, rating and keep")
        try PhotoRatingMetadata.writeSidecar(.unrated, merging: nil, to: crash.appendingPathComponent("A.xmp"))
        restored.presentRatingSync(in: .folder)
        let conflictZero = try await restored.prepareRatingSync()
        check(
            conflictZero.first?.conflict == true && conflictZero.first?.defaultChoice == .skip,
            "missing to explicit zero is an external change after restart")
        restored.flushJournal()
        let journal = root.appendingPathComponent("progress.json")
        let w = Workspace(journalURL: journal)
        try await w.createProject(name: "项目一", roots: [src, second])
        check(
            w.visiblePhotos.count == 5 && Set(w.visiblePhotos.map(\.id)).count == 5,
            "multiple sources with same filenames have isolated project IDs")
        let key = w.folder!
        let initial = w.visiblePhotos
        w.useRules(CatalogFilter(disk: "文件拒绝"), name: "拒绝")
        check(w.visiblePhotos.count == 1 && w.rating(w.visiblePhotos[0]) == .rejected, "XMP rejection filter")
        w.useRules(CatalogFilter(disk: "显式零分"))
        check(
            w.visiblePhotos.count == 1 && w.visiblePhotos.first?.name == "B.jpg",
            "explicit zero distinct from absent rating")
        w.clearFilters()
        w.select(initial.last!.id)
        w.rateSelection(.five)
        w.beginAnalysis(.folder)
        w.pauseAnalysis()
        w.beginPass("初筛")
        w.advancePass(skip: true)
        w.flushJournal()
        let v = Workspace(journalURL: journal)
        await v.restore()
        check(
            v.workflow.passes["初筛"]?.skipped.count == 1 && v.analysisPhase == .paused && v.workflow.albums.count == 1,
            "round, album and analysis restart")
        v.resumeAnalysis()
        await v.waitForAnalysis()
        check(
            v.reviewResult != nil && v.analysisPhase == .complete && v.count(.pending) == 5,
            "resume to complete with no automatic decisions")
        v.clearFilters()
        v.prepareOffline(limit: 4)
        await v.preparation?.value
        let index = try OfflineIndex.load(v.offlineLocation!)
        check(index.count == 5 && index.proofs.count == 5, "offline preview cache with SHA-256 proofs")
        let newRoot = root.appendingPathComponent("卡改名")
        try fm.moveItem(at: second, to: newRoot)
        await v.open(key)
        check(
            v.offline && !v.canSyncRatings(in: .folder) && !v.canExport(.four),
            "unplug falls back to offline with writes blocked")
        let frame = await PhotoPreview.load(v.visiblePhotos.last!, maximumPixelSize: 3000)
        check(frame?.image != nil, "offline cached frame decodes without source")
        v.select(initial.last!.id)
        v.rateSelection(.four)
        do {
            try await v.reconnect(1, root: main)
            check(false, "reject incorrect directory")
        } catch { check(v.offline, "incorrect re-link rejected") }
        try await v.reconnect(1, root: newRoot)
        check(
            !v.offline && v.pendingRatingCount == 1 && v.photosToExport(.four).count == 1
                && v.photosToExport(.five).isEmpty, "relink preserves local stars without automatic write")
        try v.deleteOffline()
        v.useAlbum(v.workflow.albums[0])
        check(v.visiblePhotos.count == 1, "offline cache deletion keeps saved album")
        v.clearFilters()
        await v.export(v.photosToExport(.four), from: key, to: root, scope: .four)
        check(v.workflow.lastManifest != nil && v.deliveredCount == 1, "four-star delivery creates verified manifest")
        let receipt = try JSONDecoder().decode(DeliveryManifest.self, from: Data(contentsOf: v.workflow.lastManifest!))
        check(receipt.entries.first?.digest.count == 64 && receipt.failures.isEmpty, "delivery records SHA-256")
        v.useRules(CatalogFilter(delivery: "尚未导出"))
        check(v.visiblePhotos.count == 4, "delivery smart album excludes verified files")
        try await v.createProject(name: "项目二", roots: [src, newRoot])
        check(
            v.pendingRatingCount == 0 && v.workflow.albums.isEmpty, "separate project on same files does not inherit edits")
        v.forgetProject(key.path)
        check(fm.fileExists(atPath: newRoot.appendingPathComponent("A.jpg").path), "remove project leaves originals")
        let series = try folder("十二张")
        for i in 1...12 { try fm.copyItem(at: i % 2 == 0 ? sample : other, to: series.appendingPathComponent("\(i).jpg")) }
        await v.open(series)
        var round = SurveyRound(order: v.visiblePhotos, pinned: "2.jpg")
        round.remove("3.jpg")
        check(
            round.pageItems(9).count == 9 && round.pageItems(4)[0].id == "2.jpg"
                && !round.pageItems(4).contains { $0.id == "3.jpg" }, "survey 9 to 4 with pin and substitution")
        v.rateSelection(.four)
        v.presentSurvey()
        check(!v.commitSurvey(["other.jpg": .keep]), "outside survey cannot be marked")
        check(v.commitSurvey(["1.jpg": .keep, "2.jpg": .keep]), "confirm two keepers together")
        v.surveying = false
        v.undo()
        check(v.count(.keep) == 0 && v.rating(v.visiblePhotos[0]) == .four, "survey undo preserves manual rating")
        v.presentSurvey()
        try Data("changed".utf8).write(to: series.appendingPathComponent("1.jpg"))
        check(!v.commitSurvey(["1.jpg": .reject]), "changed file cannot be marked by survey")
        v.surveying = false
        v.beginAnalysis(.folder)
        await v.open(src)
        await v.waitForAnalysis()
        check(v.reviewResult == nil && v.folder?.path == src.path, "old analysis cannot publish into another library")
        v.flushJournal()
        if ProcessInfo.processInfo.environment["PHOTOPICK_STRESS"] == "1" {
            try await stress(root: root, sample: sample)
        }
    }
}
extension Regression {
    @MainActor static func stress(root: URL, sample: URL) async throws {
        let fm = FileManager.default
        let catalog = root.appendingPathComponent("独立文件")
        let bytes = try Data(contentsOf: sample)
        for i in 0..<10000 {
            let dir = catalog.appendingPathComponent("batch\(i / 3000)")
            if i % 3000 == 0 { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
            try (bytes + Data(String(i).utf8)).write(to: dir.appendingPathComponent("\(i).jpg"))
        }
        let w = Workspace(journalURL: root.appendingPathComponent("stress.json"))
        let start = ContinuousClock.now
        let job = Task { await w.open(catalog) }
        while w.visiblePhotos.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let first = start.duration(to: .now)
        w.rateSelection(.five)
        await job.value
        check(
            w.visiblePhotos.count == 10000 && w.pendingRatingCount == 1
                && Set(w.visiblePhotos.compactMap { $0.stamp?.inode }).count == 10000,
            "10K independent JPEG files and first-screen rating survives hydration")
        print("10K independent JPEG entries · first selectable \(first) · full \(start.duration(to:.now))")
        for i in 0..<21 { w.rate(.four, for: w.visiblePhotos[i]) }
        w.select(w.visiblePhotos[0].id)
        w.selectInGrid(w.visiblePhotos[19].id, extending: true, toggling: false)
        check(w.bulkCount == 20, "range selection includes both endpoints")
        let excluded = w.visiblePhotos[20].url
        let prior = try Data(contentsOf: excluded)
        w.presentRatingSync(in: w.defaultRatingSyncScope)
        let entries = try await w.prepareRatingSync()
        check(entries.count == 20, "preview exactly the 20 selected edits")
        let sync = await w.applyRatingSync(
            entries, choices: Dictionary(uniqueKeysWithValues: entries.map { ($0.id, RatingSyncChoice.write) }))
        let after = try Data(contentsOf: excluded)
        check(
            sync.applied.count == 20 && w.pendingRatingCount == 1 && prior == after,
            "write 20 selected, preserve the unselected 21st · applied \(sync.applied.count) pending \(w.pendingRatingCount) \(sync.failed.prefix(1))"
        )
        w.ratingSyncPresented = false
        w.flushJournal()
        let main = root.appendingPathComponent("mass-main")
        let backup = root.appendingPathComponent("mass-backup")
        for url in [main, backup] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        if let fixtures = ProcessInfo.processInfo.environment["PHOTOPICK_FIXTURES"] {
            let base = URL(fileURLWithPath: fixtures)
            for (index, name) in ["canon.CR2", "nikon.NEF"].enumerated() {
                try fm.moveItem(
                    at: catalog.appendingPathComponent("batch1/\(3000+index).jpg"),
                    to: root.appendingPathComponent("excluded\(index).jpg"))
                try fm.copyItem(at: base.appendingPathComponent(name), to: catalog.appendingPathComponent("batch1/" + name))
            }
        }
        let plan = try TransferPlan.plan(
            source: catalog.appendingPathComponent("batch1"), main: main, backup: backup, prefix: "")
        let receipt = try await plan.run(log: root.appendingPathComponent("mass-log.json"))
        check(
            receipt.failures.isEmpty && receipt.entries.count == 6000,
            "3000 files copied and verified twice, RAW count \(plan.files.filter { PhotoLibrary.isRaw($0.source) }.count)")
    }
}
