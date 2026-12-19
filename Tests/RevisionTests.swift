import Foundation

extension Regression {
    @MainActor static func revisionTests(_ root: URL) async throws {
        let bright = Clipping([UInt8](repeating: 255, count: 200))
        let dark = Clipping([UInt8](repeating: 0, count: 200))
        check(bright.warning == "疑似过曝" && dark.warning == "疑似欠曝" && Clipping([120]).warning == nil, "exposure thresholds")
        let face = PortraitInfo(faces: 2, closed: 1, soft: 1, assessed: 2, sharpness: 0.22)
        let weakFace = FrameQuality(focus: 0.9, clipping: nil, portrait: face)
        let clear = FrameQuality(focus: 0.6, clipping: nil, portrait: nil)
        check(weakFace.score(.portrait)! < clear.score(.portrait)! && weakFace.score(.landscape)! > clear.score(.landscape)!, "portrait and landscape use different priorities")
        check(weakFace.score(.wedding)! < weakFace.score(.event)!, "group eye penalty matters for wedding")
        let fm = FileManager.default
        let scenes = root.appendingPathComponent("photos")
        let folder = root.appendingPathComponent("Revision", isDirectory: true)
        let journal = root.appendingPathComponent("revision.json")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for i in 1...5 {
            try BurstCheck.writeJPEG("p\(i).jpg", from: "01-sharp.jpg", time: "2025:08:09 10:00:10",
                                     fraction: "\(i*100)", model: "PairTest", into: folder, scenes: scenes)
        }
        let w = Workspace(journalURL: journal)
        await w.open(folder)
        let p = w.selectedPhoto!
        w.rateSelection(.four)
        var rules = CatalogFilter()
        rules.delivery = "待回写"
        w.useRules(rules)
        w.undo()
        check(w.pendingRatingCount == 0 && w.photosToExport(.filtered).isEmpty, "undo removes pending export candidates")
        w.redo()
        check(w.photosToExport(.filtered).map(\.id) == [p.id], "redo restores pending export scope")
        w.undo()
        w.useRules(CatalogFilter())
        w.beginPass("初筛")
        w.advancePass(skip: true)
        w.select(p.id)
        w.mark(.keep)
        w.beginPass("复选")
        w.undo()
        check(w.workflow.passes["初筛"]!.completed.contains(p.id) && w.status(p) == .pending, "fresh pass cannot undo earlier pass")
        w.resumePass("初筛")
        w.undo()
        check(w.workflow.passes["初筛"]!.skipped.contains(p.id) && w.workflow.passes["初筛"]!.completed.isEmpty, "undo restores original skip")
        w.redo()
        check(w.workflow.passes["初筛"]!.completed.contains(p.id) && w.workflow.passes["复选"]!.completed.isEmpty, "redo isolated to original pass")
        w.undo()
        w.clearFilters()
        func enter(_ model: Workspace) async {
            model.startReview(.folder, kind: .burst)
            await model.analyseForReview { _ in }
        }
        await enter(w)
        w.handleReviewKey(.right)
        w.requireRenderedPair = true
        w.handleReviewKey(.character("2"))
        check(w.reviewStep?.pendingCount == 5, "direct selection waits for both frames")
        let chosen = w.currentCandidate!
        w.renderedPair = [w.reviewStep!.reference!.previewKey, chosen.previewKey]
        w.swappingPreview = true
        w.confirmReview()
        check(w.reviewStep?.pendingCount == 5, "temporary swap blocks confirmation")
        w.swappingPreview = false
        w.handleReviewKey(.character("2"))
        check(w.reviewStep?.hasLeader == true && w.reviewStep?.reference?.id == chosen.id, "initial duel lead")
        w.handleReviewKey(.character("1"))
        check(w.reviewStep?.pendingCount == 4, "previous pair render token cannot commit next pair")
        w.setShootingStyle(.portrait)
        check(w.reviewStep?.reference?.id == chosen.id, "style preserves provisional winner")
        w.moveCandidate(1)
        let lastCandidate = w.currentCandidate!.id
        w.reviewPresented = false
        w.select(chosen.id)
        w.rateSelection(.five)
        w.presentRatingSync(in: .selection([chosen.id]))
        let entries = try await w.prepareRatingSync()
        let synced = await w.applyRatingSync(entries, choices: [chosen.id: .write])
        check(synced.applied.first?.wroteFile == true, "metadata-only sync succeeded")
        w.ratingSyncPresented = false
        w.flushJournal()
        let resumed = Workspace(journalURL: journal)
        await resumed.restore()
        check(resumed.reviewIDs.count == 5, "metadata writeback preserves analysis scope")
        resumed.startReview(.folder)
        await resumed.analyseForReview { _ in }
        check(resumed.currentKind == .burst && resumed.currentCandidate?.id == lastCandidate, "resume category and challenger after relaunch")
        check(resumed.shootingStyle == .portrait, "style saved per library")
        check(resumed.reviewStep?.hasLeader == true && resumed.reviewStep?.reference?.id == chosen.id, "verified sync preserves leader after relaunch")
        let loser = resumed.currentGroup!.photos.first { resumed.status($0) == .reject }!
        let entry = resumed.reviewActions.last!
        resumed.reselect(loser, as: .pending)
        check(resumed.currentCandidate?.id == loser.id && resumed.reviewStep?.reference?.id == chosen.id, "bring back a rejected challenger")
        resumed.undo()
        check(resumed.status(loser) == .reject, "undo re-entry")
        resumed.restoreReviewAction(entry)
        check(resumed.status(loser) == .pending && resumed.rating(resumed.reviewStep!.group.photos.first { $0.id == chosen.id }!) == .five, "restore individual review without affecting stars")
        resumed.undo()
        resumed.restartGroup()
        check(resumed.reviewStep?.pendingCount == 5, "restart group only")
        resumed.undo()
        resumed.undo()
        check(resumed.reviewStep?.pendingCount == 5 && resumed.reviewActions.isEmpty, "undo persisted decision")
        resumed.reviewPresented = false
        resumed.showAnalysis(.burst)
        resumed.handleReviewKey(.character("1"))
        resumed.reviewPresented = false
        resumed.select(chosen.id)
        resumed.rateSelection(.three)
        resumed.showAnalysis(.burst)
        resumed.undo()
        resumed.reviewPresented = false
        resumed.undo()
        check(resumed.rating(chosen) == .five && resumed.reviewActions.isEmpty, "review undo after closing preserves unrelated library rating undo")
        resumed.redo()
        resumed.redo()
        check(resumed.reviewActions.count == 1 && resumed.rating(chosen) == .three, "library redo restores review history")
        resumed.undo()
        check(resumed.reviewActions.isEmpty, "library undo removes review history")
        resumed.beginPass("精修", fromCurrentFilter: true)
        let old = resumed.selectedPhoto!
        resumed.advancePass(skip: false)
        let skipped = resumed.selectedPhoto!
        resumed.advancePass(skip: true)
        resumed.flushJournal()
        for photo in [old, skipped] {
            try Data(contentsOf: scenes.appendingPathComponent("05-unrelated.jpg")).write(to: photo.url, options: .atomic)
        }
        let updated = Workspace(journalURL: journal)
        await updated.restore()
        let pass = updated.workflow.passes["精修"]!
        check(!pass.completed.contains(old.id) && !pass.skipped.contains(skipped.id), "replacement resets completed and skipped across restarts")
    }
}
