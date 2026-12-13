import AppKit

extension Regression {
    @MainActor static func reviewKeyboardCheck(_ root: URL) async throws {
        check(
            SheetKey.decode(code: 36, text: "\r", modifiers: []) == .confirm
                && SheetKey.decode(code: 76, text: "", modifiers: [.numericPad]) == .confirm
                && SheetKey.decode(code: 36, text: "", modifiers: .command) == nil,
            "Return and keypad Enter, excluding modified Return")
        check(
            SheetKey.decode(code: 123, text: "", modifiers: [.numericPad, .function]) == .left
                && SheetKey.decode(code: 1, text: "S", modifiers: .capsLock) == .character("s")
                && SheetKey.decode(code: 6, text: "z", modifiers: .command) == .undo
                && SheetKey.decode(code: 1, text: "s", modifiers: .command) == nil,
            "arrow flags and exact shortcut modifiers")
        check(
            !SheetKey.confirm.repeats && !SheetKey.space.repeats && !SheetKey.undo.repeats
                && !SheetKey.character("s").repeats && SheetKey.right.repeats, "only navigation keys repeat")

        let fm = FileManager.default
        let source = root.appendingPathComponent("photos")
        let folder = root.appendingPathComponent("Keyboard")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, name) in ["01-sharp.jpg", "03-blurred.jpg", "04-moved.jpg", "05-unrelated.jpg"].enumerated() {
            for n in 0..<2 {
                try fm.copyItem(at: source.appendingPathComponent(name), to: folder.appendingPathComponent("\(i)-\(n).jpg"))
            }
        }
        let w = Workspace(journalURL: root.appendingPathComponent("keyboard.json"))
        await w.open(folder)
        w.rateSelection(.three)
        w.startReview(.folder, kind: .duplicates)
        w.handleReviewKey(.confirm)
        check(w.count(.pending) == 8 && !w.canUndo, "loading review cannot confirm or undo earlier edits")
        await w.analyseForReview { _ in }
        check(w.currentGroups.count == 4 && w.currentGroupIndex == 0, "keyboard fixture with four duplicate groups")
        let first = w.currentGroup!
        let second = w.currentGroups[1]
        w.handleReviewKey(.pending(1))
        check(w.currentGroupIndex == 1,"jump to next undecided review group")
        w.handleReviewKey(.pending(-1))
        w.handleReviewKey(.character("]"))
        check(!w.currentGroups.isEmpty && w.count(.pending) == 8,"cycle review categories without marking")
        w.handleReviewKey(.character("["))
        check(w.currentKind == .duplicates && w.currentGroupIndex == 0,"return to duplicate category")

        w.handleReviewKey(.up)
        w.handleReviewKey(.character("r"))
        check(
            w.decision(first, kind: .duplicates) == "待复核" && w.currentGroupIndex == 0,
            "R flags without advancing past the first boundary")
        w.handleReviewKey(.character("r"))
        w.handleReviewKey(.character("s"))
        check(
            w.decision(first, kind: .duplicates) == "跳过" && w.currentGroupIndex == 1 && w.count(.pending) == 8,
            "S skips without marking")
        w.handleReviewKey(.up)
        w.handleReviewKey(.down)
        let original = w.currentCandidate!
        w.handleReviewKey(.right)
        let chosen = w.currentCandidate!
        w.handleReviewKey(.left)
        check(chosen.id != original.id && w.currentCandidate?.id == original.id, "candidate arrows in duplicate groups")
        w.handleReviewKey(.right)
        w.handleReviewKey(.space)
        check(w.currentKeeper?.id == chosen.id && w.count(.pending) == 8, "Space stages only")
        w.handleReviewKey(.character("p"))
        check(w.currentKeeper?.id == second.referencePhoto.id && w.currentCandidate?.id == chosen.id,
              "P restores duplicate recommendation without moving candidate")
        w.handleReviewKey(.space)
        w.handleReviewKey(.confirm)
        check(
            w.status(chosen) == .keep && w.status(original) == .reject && w.currentGroupIndex == 2,
            "Enter confirms and advances")
        w.handleReviewKey(.confirm)
        w.handleReviewKey(.down)
        check(w.currentGroupIndex == 3 && w.count(.keep) == 2, "advance twice and stop at final boundary")
        w.handleReviewKey(.rating(.five))
        check(
            w.rating(w.currentCandidate!) == .five
                && SheetKey.decode(code: 23, text: "5", modifiers: .option) == .rating(.five),
            "Option-number rates the current candidate")
        w.handleReviewKey(.undo)
        w.handleReviewKey(.undo)
        w.handleReviewKey(.undo)
        check(
            w.count(.pending) == 8 && w.currentGroup?.id == second.id && w.currentKeeper?.id == chosen.id
                && w.pendingRatingCount == 2,
            "review undo returns to chosen frame and cannot consume ratings or pre-review edits")

        check(!w.handleReviewKey(.character("1")) && !w.handleReviewKey(.character("2")) && w.count(.pending) == 8,
            "numeric comparison decisions are inactive in duplicate single preview")
        check(!w.handleReviewKey(.shifted("x")) && w.reviewCursor.pairChoice == nil,
            "single-pane duplicate review ignores pair shortcuts")
        let scene = w.reviewResult!.similar.first!
        w.chooseReviewGroup(scene, kind: .similar)
        let before = w.currentCandidate!
        w.handleReviewKey(.right)
        check(
            w.currentCandidate?.id != before.id && w.currentCandidate?.id != scene.referencePhoto.id,
            "comparison arrows leave recommendation fixed")
        w.handleReviewKey(.space)
        w.handleReviewKey(.character("p"))
        check(w.currentKeeper?.id == scene.referencePhoto.id, "P restores recommendation")
        let right = w.currentCandidate!
        let left = scene.referencePhoto
        check(SheetKey.decode(code: 40, text: "K", modifiers: .shift) == .shifted("k")
              && SheetKey.decode(code: 7, text: "X", modifiers: .shift) == .shifted("x")
              && SheetKey.decode(code: 7, text: "X", modifiers: [.shift, .command]) == nil
              && !SheetKey.shifted("x").repeats, "pair keys require Shift alone and ignore repeats")
        w.handleReviewKey(.shifted("k"))
        check(w.reviewCursor.pairChoice == .keep && w.currentKeeper == nil && w.count(.pending) == 8,
            "pair keep is staged only")
        w.handleReviewKey(.right)
        check(w.reviewCursor.pairChoice == nil && w.currentCandidate?.id != right.id,
            "pair choice cannot follow another candidate")
        w.handleReviewKey(.left)
        w.handleReviewKey(.shifted("k"))
        w.handleReviewKey(.shifted("x"))
        check(w.reviewCursor.pairChoice == .reject && w.count(.pending) == 8,
            "pair reject replaces staged keep without writing marks")
        w.handleReviewKey(.confirm)
        check(w.status(left) == .reject && w.status(right) == .reject && w.count(.pending) == 6
              && w.decision(scene, kind: .similar) == nil,
            "reject only the two panes in a larger group, leaving it unfinished")
        w.handleReviewKey(.undo)
        check(w.count(.pending) == 8 && w.reviewCursor.pairChoice == .reject && w.currentCandidate?.id == right.id,
            "one review undo restores both photos and the exact comparison")
        w.stageReviewPair(.keep)
        w.confirmReview(advance: false)
        check(w.status(left) == .keep && w.status(right) == .keep && w.count(.pending) == 6
              && w.reviewCursor.pairChoice == nil && w.currentGroup?.id == scene.id,
            "mouse keep both respects disabled auto-advance and leaves other candidates unmarked")
        let next = w.reviewStep!
        check(next.continuing && next.pairOnly && next.pendingCount == scene.photos.count - 2
              && w.status(next.reference!) == .pending && w.status(next.candidate) == .pending,
            "stay in the same group and replace both panes with pending photos")
        w.focusCandidate(right)
        check(w.currentCandidate?.id == next.candidate.id && w.reviewPairMarks(.reject).count == 2,
            "processed thumbnails cannot become the next candidate")
        w.handleReviewKey(.right)
        let chosenRight = w.currentCandidate!
        w.handleReviewKey(.space)
        let proposal = w.reviewProposal(for: w.reviewStep!)
        check(proposal == [next.reference!.id: .reject],
            "only the loser gets a mark before the final pair")
        w.handleReviewKey(.confirm)
        check(w.count(.pending) == 5 && w.status(chosenRight) == .pending && w.status(left) == .keep && w.status(right) == .keep
              && w.reviewStep?.reference?.id == chosenRight.id,
            "subsequent winner stays pending on the left without replacing earlier explicit keeps")
        w.undo()
        check(w.currentKeeper?.id == chosenRight.id && w.currentCandidate?.id == chosenRight.id
              && w.reviewStep?.reference?.id == next.reference?.id && w.count(.pending) == 6,
            "undo restores the later pair and selected keeper")
        w.undo()
        w.handleReviewKey(.space)
        check(w.reviewCursor.pairChoice == nil && w.currentKeeper?.id == right.id, "space restores single-keeper review")
        w.handleReviewKey(.character("p"))
        w.handleReviewKey(.rating(.four))
        check(
            w.rating(w.currentCandidate!) == .four && w.rating(scene.referencePhoto) != .four,
            "scoped rating never changes the other pane")
        w.handleReviewKey(.character("m"))
        check(
            w.surveying && w.surveyFromReview && !w.handleReviewKey(.character("1"))
                && !w.handleReviewKey(.character("2")) && !w.handleReviewKey(.confirm) && !w.handleReviewKey(.escape)
                && w.reviewPresented,
            "nested survey shields parent review")
        var round = SurveyRound(order: w.survey, focused: w.survey[0].id)
        round.moveFocus(1, capacity: 2)
        round.movePage(1, capacity: 2)
        check(round.page == 1 && round.focused == w.survey[2].id, "survey focus follows page navigation")
        w.surveying = false
        w.chooseReviewGroup(w.reviewResult!.blur.first, kind: .blur)
        let single = w.currentCandidate!
        check(!w.handleReviewKey(.character("1")) && !w.handleReviewKey(.character("2")) && w.status(single) == .pending,
            "single-photo blur review ignores direct pair picks")
        w.handleReviewKey(.confirm)
        check(w.status(single) == .pending, "single-image Return requires an explicit choice")
        w.handleReviewKey(.character("x"))
        w.handleReviewKey(.confirm)
        check(w.status(single) == .reject, "X then Return rejects one image")
        w.handleReviewKey(.undo)
        w.handleReviewKey(.space)
        w.handleReviewKey(.confirm)
        check(w.status(single) == .keep, "Space then Return keeps one image")
        w.handleReviewKey(.undo)
        w.chooseReviewGroup(scene, kind: .similar)
        w.stageReviewPair(.reject)
        try Data("modified".utf8).write(to: w.currentCandidate!.url)
        w.handleReviewKey(.character("2"))
        check(w.reviewWarning != nil && w.count(.pending) == 8 && w.currentGroup?.id == scene.id,
            "direct pick validates both files before confirming and advancing")
        w.reviewWarning = nil
        w.stageReviewPair(.reject)
        w.handleReviewKey(.confirm)
        check(w.reviewWarning != nil && w.count(.pending) == 8, "stale candidate blocks both pair edits")
        w.reviewWarning = nil
        w.chooseReviewGroup(first, kind: .duplicates)
        try Data("modified".utf8).write(to: first.photos[0].url)
        w.handleReviewKey(.confirm)
        check(
            w.reviewWarning != nil && w.currentGroupIndex == 0 && w.count(.pending) == 8,
            "changed file blocks confirmation and advance")
        w.reviewWarning = nil
        w.handleReviewKey(.escape)
        check(!w.reviewPresented && !w.handleReviewKey(.confirm), "Escape exits and disables review shortcuts")
        w.flushJournal()
    }
}
