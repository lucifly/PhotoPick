import Foundation

extension Regression {
    @MainActor static func selectionPassTests(_ root: URL) async throws {
        let fm = FileManager.default
        let directory = root.appendingPathComponent("Passes")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for i in 1...4 {
            try BurstCheck.writeJPEG("p\(i).jpg", from: "01-sharp.jpg", time: "2025:08:09 10:00:10",
                fraction: "\(i * 100)", model: "RoundTest", into: directory, scenes: root.appendingPathComponent("photos"))
        }
        let journal = root.appendingPathComponent("passes.json")
        let w = Workspace(journalURL: journal)
        await w.open(directory)
        let photos = w.visiblePhotos
        let a = photos[0], b = photos[1], c = photos[2], d = photos[3]
        w.select(d.id)
        w.mark(.keep)
        w.beginPass("初筛")
        check(w.count(.pending) == 4 && w.count(.keep) == 0, "initial pass starts independent of library flags")
        check(!w.beginPass("复选") && w.workflow.stage == "初筛", "empty predecessor does not admit unrelated photos")
        w.select(a.id)
        w.rateSelection(.five)
        w.setLabel(.red)
        for photo in [a, b, c] { w.select(photo.id); w.mark(.keep) }
        w.select(d.id)
        w.mark(.reject)
        w.startReview(.folder, kind: .burst)
        await w.analyseForReview { _ in }
        check(w.decision(w.currentGroup!, kind: .burst) == "已审", "first pass reviewed")
        w.flagReview()
        w.reviewPresented = false
        w.chooseFilter(.reject)
        check(w.handleLibraryKey(code: 36, text: "\r", flags: .command) && w.workflow.stage == "复选", "command return starts next pass")
        w.handleLibraryKey(code: 36, text: "\r", flags: .command, repeated: true)
        check(w.workflow.stage == "复选", "holding return stays in current pass")
        check(w.visiblePhotos.map(\.id) == [a.id, b.id, c.id] && w.count(.all) == 3 && w.count(.pending) == 3,
              "second pass takes only upstream picks irrespective of current view")
        check(w.rating(a) == .five && w.label(a) == .red && w.starCounts[.five] == 1, "shared stars and labels")
        check(w.photosToExport(.kept).isEmpty && w.reviewResult == nil && w.session.decisions.isEmpty,
              "new pass inherits no old keep marks, group decisions or cached scope")
        w.startReview(.folder, kind: .burst)
        await w.analyseForReview { _ in }
        check(w.reviewStep?.pendingCount == 3 && w.reviewIDs.count == 3 && w.decision(w.currentGroup!, kind: .burst) == nil,
              "folder analysis stays in pass, inherited burst can be reviewed again")
        w.handleReviewKey(.character("1"))
        check(w.reviewStep?.pendingCount == 2 && w.reviewActions.count == 1, "second-pass comparison carries winner")
        w.handleReviewKey(.character("2"))
        check(w.count(.keep) == 1 && w.count(.reject) == 2 && w.workflow.active?.completed.count == 3,
              "second pass confirms fresh marks")
        let winner = w.photosToExport(.kept).first!
        w.reviewPresented = false
        w.beginPass("精修")
        check(w.visiblePhotos.map(\.id) == [winner.id] && w.status(winner) == .pending && w.reviewActions.isEmpty,
              "third pass gets only new winner and no other pass history")
        w.advancePass(skip: true)
        w.undo()
        check(w.workflow.active!.skipped.isEmpty, "skip is undoable in its own pass")
        w.redo()
        w.resumePass("复选")
        w.undo()
        check(w.count(.keep) == 0 && w.count(.pending) == 2 && w.workflow.passes["精修"]!.ids.isEmpty,
              "undo in second pass updates linked third pass")
        w.redo()
        w.resumePass("精修")
        check(w.workflow.active!.skipped.contains(winner.id), "restoring winner preserves later skip")
        w.mark(.keep)
        w.beginPass("交付")
        w.mark(.keep)
        check(w.photosToExport(.kept).map(\.id) == [winner.id], "kept export confined to active delivery pass")
        w.resumePass("复选")
        w.beginAnalysis(.folder)
        w.pauseAnalysis()
        w.resumePass("初筛")
        check(w.count(.keep) == 3 && w.status(d) == .reject && w.reviewActions.isEmpty && !w.session.decisions.isEmpty,
              "earlier pass keeps decisions and separate flags")
        w.select(winner.id)
        w.mark(.reject)
        check(w.workflow.passes["交付"]!.ids.isEmpty, "change propagates through linked passes")
        w.select(d.id)
        w.mark(.keep)
        w.enterNextStage()
        check(w.reviewIDs.isEmpty && w.analysisPhase == .idle, "updated pass invalidates paused analysis scope")
        check(w.visiblePhotos.contains { $0.id == d.id } && w.status(d) == .pending && w.count(.keep) == 0,
              "newly promoted photo pending, excluded winner hidden")
        w.resumePass("初筛")
        w.select(winner.id)
        w.mark(.keep)
        w.resumePass("复选")
        w.flushJournal()
        let resumed = Workspace(journalURL: journal)
        await resumed.restore()
        check(resumed.workflow.stage == "复选" && resumed.count(.keep) == 1 && resumed.reviewActions.count == 2 &&
              resumed.status(d) == .pending && resumed.label(a) == .red, "per-pass marks and review history persist across launch")
        resumed.clearFilters()
        check(resumed.status(d) == .keep && resumed.status(a) == .pending && resumed.count(.all) == 4,
              "exiting rounds restores unmodified library flags")
        resumed.chooseRatingFilter(.atLeast(.five))
        resumed.beginPass("复选", fromCurrentFilter: true)
        check(resumed.visiblePhotos.map(\.id) == [a.id] && resumed.reviewActions.isEmpty && !resumed.canUndo &&
              resumed.count(.pending) == 1 && resumed.rating(a) == .five, "manual reset clears only its own history and uses filtered scope")
        resumed.resumePass("初筛")
        check(resumed.count(.keep) == 4, "reset of subsequent stage leaves initial decisions intact")
        resumed.select(a.id)
        resumed.rateSelection(.four)
        resumed.resumePass("复选")
        resumed.resumePass("初筛")
        resumed.undo()
        check(resumed.rating(a) == .five, "unchanged shared rating history survives switching passes")
        resumed.resumePass("复选")
        resumed.rateSelection(.three)
        resumed.resumePass("初筛")
        resumed.redo()
        check(resumed.rating(a) == .three, "older round cannot redo over a newer shared rating")
        resumed.select(a.id)
        resumed.advancePass(skip: true)
        check(resumed.status(a) == .pending && !resumed.photosToExport(.kept).contains(where: { $0.id == a.id }),
              "skip removes an existing decision from keeper export")
        resumed.undo()
        check(resumed.status(a) == .keep, "undo skip restores a prior mark")
        resumed.flushJournal()

        var legacy = try PhotoJournal.read(from: journal)
        let path = directory.resolvingSymlinksInPath().path
        var flow = Workflow()
        flow.stage = "复选"
        let ids = Set([a.id, b.id])
        flow.passes["初筛"] = SelectionPass(ids: ids, reversed: false, completed: ids)
        flow.passes["复选"] = SelectionPass(ids: ids, reversed: false, completed: [a.id])
        legacy.folders[path]?.workflow = flow
        legacy.folders[path]?.marks = [a.id: .keep, b.id: .keep]
        let oldURL = root.appendingPathComponent("legacy-passes.json")
        try legacy.write(to: oldURL)
        let old = Workspace(journalURL: oldURL)
        await old.restore()
        check(old.status(a) == .keep && old.status(b) == .pending, "legacy second pass only imports explicitly completed IDs")
        old.resumePass("初筛")
        check(old.count(.keep) == 2, "legacy first pass retains completed flags")
        old.flushJournal()
    }
}
