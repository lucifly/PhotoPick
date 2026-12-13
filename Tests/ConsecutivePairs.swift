import Foundation

extension Regression {
    @MainActor static func consecutivePairs(_ root: URL) async throws {
        let folder = root.appendingPathComponent("PairSequence")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (group, size) in [5, 4, 2].enumerated() {
            for index in 0..<size {
                try BurstCheck.writeJPEG("\(group)-\(index).jpg", from: "01-sharp.jpg",
                    time: "2025:08:09 10:00:\(10 + group * 10)", fraction: "\(100 + index * 100)",
                    model: "PairTest", into: folder, scenes: root.appendingPathComponent("photos"))
            }
        }
        let w = Workspace(journalURL: root.appendingPathComponent("pairs.json"))
        await w.open(folder)
        w.startReview(.folder, kind: .burst)
        await w.analyseForReview { _ in }
        check(w.currentGroups.map { $0.photos.count } == [5, 4, 2], "three consecutive odd and even burst fixtures")
        let first = w.currentGroups[0]
        let second = w.currentGroups[1]
        let original = w.reviewStep!
        w.stageReviewPair(.reject)
        w.confirmReview()
        check(w.currentGroupIndex == 0 && w.reviewStep?.pendingCount == 3
            && w.status(original.reference!) == .reject && w.status(original.candidate) == .reject,
            "both rejected advances within the five-frame burst")
        let next = w.reviewStep!
        w.handleReviewKey(.right)
        w.handleReviewKey(.left)
        check(w.currentCandidate?.id == next.candidate.id && next.candidates.count == 2,
            "arrows cycle only through unmarked candidates")
        w.handleReviewKey(.shifted("k"))
        w.handleReviewKey(.confirm)
        let last = w.currentCandidate!
        check(w.currentGroupIndex == 0 && w.reviewStep?.reference == nil && w.reviewStep?.single == true
            && w.status(last) == .pending && w.count(.pending) == 7, "one remaining photo shows single review")
        w.handleReviewKey(.confirm)
        check(!w.handleReviewKey(.shifted("x")) && w.status(last) == .pending && w.currentGroupIndex == 0,
            "plain Return and pair keys cannot mark a lone photo")
        w.handleReviewKey(.character("x"))
        w.handleReviewKey(.confirm)
        check(w.currentGroupIndex == 1 && w.status(last) == .reject && w.decision(first, kind: .burst) == "已审"
              && w.reviewStep?.pendingCount == 4 && w.reviewCursor.singleChoice == nil,
            "final explicit decision advances to a fresh group")
        w.undo()
        check(w.currentGroupIndex == 0 && w.reviewCursor.singleChoice == .reject && w.currentCandidate?.id == last.id
            && w.status(last) == .pending, "undo across groups restores the lone photo and tentative choice")
        w.handleReviewKey(.space)
        w.handleReviewKey(.confirm)
        check(w.status(last) == .keep && w.currentGroupIndex == 1, "space and Return keep last photo")
        w.stageReviewPair(.keep)
        w.confirmReview(advance: false)
        check(w.currentGroupIndex == 1 && w.reviewStep?.pendingCount == 2 && w.reviewStep?.pairOnly == true,
            "mouse option does not prevent continuation within the group")
        let remaining = w.reviewStep!
        w.stageReviewPair(.reject)
        w.confirmReview(advance: false)
        check(w.currentGroupIndex == 1 && w.decision(second, kind: .burst) == "已审"
            && w.status(remaining.candidate) == .reject && w.status(remaining.reference!) == .reject,
            "disabled group advance stops only after the last pair")
        w.undo()
        w.confirmReview()
        check(w.currentGroupIndex == 2 && w.reviewStep?.pendingCount == 2 && w.count(.pending) == 2,
            "final pair advances exactly one group")
        w.undo()
        w.reviewPresented = false
        w.showAnalysis(.burst)
        check(w.currentGroupIndex == 1 && w.reviewStep?.reference?.id == remaining.reference?.id
            && w.currentCandidate?.id == remaining.candidate.id && w.reviewStep?.pendingCount == 2,
            "reopened review resumes the unmarked pair")
        w.handleReviewKey(.character("p"))
        w.confirmReview()
        check(w.currentGroupIndex == 2 && w.status(remaining.reference!) == .keep && w.status(remaining.candidate) == .reject,
            "P keeps current reference, never a previously confirmed recommendation")
        w.stageReviewPair(.keep)
        w.confirmReview()
        check(w.count(.pending) == 0 && w.currentGroupIndex == 2 && w.reviewStep?.pendingCount == 0,
            "last finished group stops at the end without wrapping")
        w.flushJournal()

        // The former whole-group action remains available as an explicit preview.
        let fresh = Workspace(journalURL: root.appendingPathComponent("whole-burst.json"))
        await fresh.open(folder)
        fresh.startReview(.folder, kind: .burst)
        await fresh.analyseForReview { _ in }
        check(SheetKey.decode(code: 36, text: "\r", modifiers: .shift) == .shifted("return"),
            "Shift-Return toggles whole-group preview")
        fresh.handleReviewKey(.shifted("return"))
        check(fresh.reviewCursor.finishGroup && fresh.count(.pending) == 11 &&
            fresh.reviewProposal(for: fresh.reviewStep!).count == 5, "whole-group preview does not change marks")
        fresh.handleReviewKey(.confirm)
        check(fresh.currentGroupIndex == 1 && fresh.count(.keep) == 1 && fresh.count(.reject) == 4,
            "explicit whole-group confirmation remains available for fresh bursts")
        fresh.flushJournal()
        try await directPickSequence(folder: folder, journal: root.appendingPathComponent("direct.json"))
        try await winnerSequence(folder: folder, journal: root.appendingPathComponent("winner.json"))
    }
}
