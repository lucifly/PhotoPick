import Foundation

extension Regression {
    @MainActor static func ratingPassTests(_ root: URL) async throws {
        let journal = root.appendingPathComponent("ratingPass.json")
        let w = Workspace(journalURL: journal)
        let directory = root.appendingPathComponent("RatingPass")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for i in 1...4 {
            try FileManager.default.copyItem(at: root.appendingPathComponent("photos/01-sharp.jpg"),
                                             to: directory.appendingPathComponent("star-\(i).jpg"))
        }
        await w.open(directory)
        let photos = w.visiblePhotos
        let a = photos[0], b = photos[1], c = photos[2], d = photos[3]
        w.beginPass("初筛")
        w.select(a.id)
        w.rateSelection(.four)
        check(w.selectedID == a.id && w.count(.pending) == 4, "first-pass stars do not finish a review")
        w.select(c.id)
        w.rateSelection(.two)
        for photo in [a, b, c] { w.select(photo.id); w.mark(.keep) }
        w.select(d.id)
        w.mark(.reject)
        w.enterNextStage()
        w.select(a.id)
        w.handleLibraryKey(code: 21, text: "4", flags: .option)
        check(w.isReviewed(a) && w.selectedID == b.id && w.count(.pending) == 2 && w.count(.keep) == 0,
              "confirming existing stars completes only the current second-pass photo")
        w.undo()
        check(!w.isReviewed(a) && w.rating(a) == .four && w.selectedID == a.id, "undo same-star confirmation")
        w.redo()
        w.select(b.id)
        w.advancePass(skip: true)
        w.select(b.id)
        let previous = w.rating(b)
        w.handleLibraryKey(code: 23, text: "5", flags: .option)
        w.handleLibraryKey(code: 23, text: "5", flags: .option, repeated: true)
        check(w.isReviewed(a) && w.isReviewed(b) && !w.isReviewed(c) && w.rating(b) == .five &&
              w.workflow.active?.skipped.isEmpty == true && w.selectedID == c.id, "rating replaces skip and advances once")
        w.undo()
        check(w.rating(b) == previous && w.workflow.active?.skipped.contains(b.id) == true &&
              !w.isReviewed(b) && w.selectedID == b.id, "undo restores stars, skip and focus together")
        w.redo()
        check(w.isReviewed(b) && w.rating(b) == .five, "redo restores rating and review together")
        w.select(c.id)
        w.rateSelection(.unrated)
        check(w.rating(c) == .unrated && !w.isReviewed(c) && w.selectedID == c.id, "clearing stars does not finish second pass")
        w.chooseFilter(.pending)
        check(w.visiblePhotos.map(\.id) == [c.id], "reviewed photos leave pending filter without being marked keep")
        w.rate(.three, for: c)
        check(w.visiblePhotos.isEmpty && w.count(.pending) == 0, "inspector rating finishes final pending photo")
        w.undo()
        check(w.visiblePhotos.map(\.id) == [c.id] && w.selectedID == c.id && w.rating(c) == .unrated,
              "undo final rating brings the photo back under the pending filter")
        w.redo()
        check(w.visiblePhotos.isEmpty && w.count(.pending) == 0, "redo final rating removes the pending photo")
        w.showAllPhotos()
        check(w.workflow.stage == "复选" && w.visiblePhotos.map(\.id) == [a.id, b.id, c.id] &&
              w.workflow.active?.completed.count == 3, "all photos restores pass scope and retains progress")
        w.flushJournal()
        let resumed = Workspace(journalURL: journal)
        await resumed.restore()
        check(resumed.workflow.stage == "复选" && resumed.count(.pending) == 0 && resumed.rating(c) == .three,
              "rated progress persists after reopening")
        resumed.beginPass("复选")
        resumed.selectAllInGrid()
        resumed.rateSelection(.four)
        check(resumed.count(.pending) == 3 && resumed.starCounts[.four] == 3, "bulk stars leave review progress unchanged")
        resumed.flipOrder()
        resumed.chooseRatingFilter(.atLeast(.three))
        resumed.select(b.id)
        resumed.rateSelection(.one)
        check(resumed.selectedID == a.id && resumed.isReviewed(b), "reverse filtered navigation keeps the original anchor")
        resumed.showAllPhotos()
        resumed.select(a.id)
        resumed.quickLook = true
        resumed.rateViewer(.five, photo: a)
        check(resumed.isReviewed(a) && resumed.selectedID == c.id, "single viewer advances past already reviewed photos")
        resumed.quickLook = false
        resumed.undo()
        resumed.showAllPhotos()
        resumed.mode = .preview
        resumed.referenceID = c.id
        resumed.select(a.id)
        resumed.rateSelection(.five)
        check(resumed.selectedID == a.id && resumed.referenceID == c.id, "rating the last candidate keeps the reference pinned")
        resumed.clearFilters()
        check(resumed.workflow.stage == nil && resumed.count(.all) == 4, "explicit exit still shows entire library")
    }
}
