import Foundation

extension Regression {
    @MainActor static func directPickSequence(folder: URL, journal: URL) async throws {
        check(SheetKey.decode(code: 18, text: "1", modifiers: []) == .character("1")
            && SheetKey.decode(code: 84, text: "2", modifiers: .numericPad) == .character("2")
            && SheetKey.decode(code: 19, text: "2", modifiers: .option) == .rating(.two)
            && SheetKey.decode(code: 18, text: "1", modifiers: .command) == .zoom(.actual)
            && !SheetKey.character("1").repeats && !SheetKey.character("2").repeats,
            "direct pick keys separate from rating, zoom and auto-repeat")
        let w = Workspace(journalURL: journal)
        await w.open(folder)
        w.startReview(.folder, kind: .burst)
        await w.analyseForReview { _ in }
        let first = w.reviewStep!
        let a = first.reference!
        let b = first.candidate
        w.toggleGroupFinish()
        w.handleReviewKey(.character("2"))
        check(w.status(a) == .reject && w.status(b) == .pending && w.count(.reject) == 1 &&
            w.reviewStep?.reference?.id == b.id && w.reviewStep?.pendingCount == 4,
            "2 picks right immediately and cannot accidentally apply the whole group")
        let c = w.currentCandidate!
        w.stageReviewPair(.keep)
        w.handleReviewKey(.character("1"))
        check(w.status(c) == .reject && w.count(.keep) == 0 && w.reviewStep?.reference?.id == b.id &&
            w.reviewStep?.pendingCount == 3, "1 picks left immediately and overrides staged keep-both")
        let d = w.currentCandidate!
        w.handleReviewKey(.character("2"))
        let e = w.currentCandidate!
        check(w.status(b) == .reject && w.reviewStep?.reference?.id == d.id &&
            w.reviewStep?.pendingCount == 2, "back-to-back numbers replace the current leader")
        w.handleReviewKey(.character("2"))
        check(w.status(e) == .keep && w.status(d) == .reject && w.count(.reject) == 4 && w.count(.keep) == 1 &&
            w.currentGroupIndex == 1, "last numeric pick commits the winner and advances without Return")
        w.undo()
        check(w.reviewStep?.reference?.id == d.id && w.currentCandidate?.id == e.id &&
            w.count(.keep) == 0 && w.currentGroupIndex == 0, "undo direct decision across groups")
        w.handleReviewKey(.character("1"))
        check(w.status(d) == .keep && w.status(e) == .reject && w.currentGroupIndex == 1,
            "1 overrides restored right-side choice and completes the group")
        w.flushJournal()
    }

    @MainActor static func winnerSequence(folder: URL, journal: URL) async throws {
        let w = Workspace(journalURL: journal)
        await w.open(folder)
        w.startReview(.folder, kind: .burst)
        await w.analyseForReview { _ in }
        let start = w.reviewStep!
        let a = start.reference!
        let b = start.candidate
        check(start.carriesWinner && w.reviewProposal(for: start) == [b.id: .reject],
            "first Return previews one loser, not a mass rejection")
        w.handleReviewKey(.confirm)
        check(w.status(a) == .pending && w.status(b) == .reject && w.count(.keep) == 0 &&
            w.reviewStep?.reference?.id == a.id && w.currentGroupIndex == 0, "first Return keeps left provisionally")
        w.undo()
        w.handleReviewKey(.right)
        let c = w.currentCandidate!
        w.handleReviewKey(.space)
        check(w.reviewProposal(for: w.reviewStep!) == [a.id: .reject] && w.count(.pending) == 11,
            "right winner stages only elimination of left")
        w.confirmReview(advance: false)
        check(w.reviewStep?.reference?.id == c.id && w.currentCandidate?.id == b.id &&
            w.status(c) == .pending && w.status(a) == .reject, "selected right beats initial reference, skipped candidate returns")
        w.moveReviewGroup(1)
        w.moveReviewGroup(-1)
        check(w.reviewStep?.reference?.id == c.id, "group navigation preserves left winner")
        w.reviewPresented = false
        w.undo()
        w.showAnalysis(.burst)
        check(w.reviewStep?.reference?.id == a.id && w.count(.pending) == 11, "library undo rolls back the leader")
        w.reviewPresented = false
        w.redo()
        w.showAnalysis(.burst)
        check(w.reviewStep?.reference?.id == c.id && w.status(a) == .reject, "library redo restores the leader")
        w.reviewPresented = false
        w.flushJournal()

        let resumed = Workspace(journalURL: journal)
        await resumed.open(folder)
        resumed.startReview(.folder, kind: .burst)
        await resumed.analyseForReview { _ in }
        check(resumed.reviewStep?.reference?.id == c.id && resumed.currentCandidate?.id == b.id &&
            resumed.status(c) == .pending, "journal restart restores a non-first left winner")
        resumed.handleReviewKey(.character("p"))
        resumed.handleReviewKey(.confirm)
        let d = resumed.currentCandidate!
        check(resumed.status(b) == .reject && resumed.reviewStep?.reference?.id == c.id &&
            resumed.reviewStep?.pendingCount == 3 && resumed.count(.keep) == 0, "leader can win several rounds")
        resumed.handleReviewKey(.space)
        resumed.handleReviewKey(.confirm)
        let e = resumed.currentCandidate!
        check(resumed.reviewStep?.reference?.id == d.id && resumed.status(c) == .reject &&
            resumed.status(d) == .pending && resumed.count(.keep) == 0, "former leader can lose in the next round")
        resumed.handleReviewKey(.space)
        resumed.handleReviewKey(.confirm)
        check(resumed.status(e) == .keep && resumed.status(d) == .reject && resumed.count(.keep) == 1 &&
            resumed.count(.reject) == 4 && resumed.currentGroupIndex == 1, "last duel selects one winner then advances")
        resumed.undo()
        check(resumed.reviewStep?.reference?.id == d.id && resumed.currentKeeper?.id == e.id &&
            resumed.currentGroupIndex == 0 && resumed.count(.keep) == 0, "undo across groups restores last duel")
        resumed.undo()
        check(resumed.reviewStep?.reference?.id == c.id && resumed.currentCandidate?.id == d.id &&
            resumed.currentKeeper?.id == d.id, "nested undo restores earlier champion and staged challenger")
        resumed.stageReviewPair(.reject)
        resumed.confirmReview()
        check(resumed.reviewStep?.single == true && resumed.currentCandidate?.id == e.id &&
            resumed.reviewStep?.hasLeader == false, "both rejected clears the leader, leaving an odd single")
        resumed.undo()
        resumed.stageReviewPair(.keep)
        resumed.confirmReview()
        check(resumed.status(c) == .keep && resumed.status(d) == .keep && resumed.currentCandidate?.id == e.id,
            "explicit both keep still commits both without a provisional winner")
        resumed.undo()
        resumed.handleReviewKey(.space)
        try Data("changed winner".utf8).write(to: d.url)
        resumed.confirmReview()
        check(resumed.reviewWarning != nil && resumed.status(c) == .pending && resumed.status(d) == .pending &&
            resumed.reviewStep?.reference?.id == c.id, "validate provisional winner as well as loser before any changes")
        resumed.flushJournal()
    }
}
