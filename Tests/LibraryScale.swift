import Foundation

enum LibraryScale {
    @MainActor
    static func run(_ root: URL) async throws {
        let folder = root.appendingPathComponent("Scale", isDirectory: true)
        let fm = FileManager.default
        let sample = root.appendingPathComponent("photos/01-sharp.jpg")
        let count = 10_000
        for index in 0..<count {
            let bucket = folder.appendingPathComponent("Folder-\(index / 500)", isDirectory: true)
            if index % 500 == 0 { try fm.createDirectory(at: bucket, withIntermediateDirectories: true) }
            try fm.linkItem(at: sample, to: bucket.appendingPathComponent("\(index).jpg"))
        }
        let workspace = Workspace(journalURL: root.appendingPathComponent("scale.json"))
        let start = ContinuousClock.now
        await workspace.open(folder)
        let cold = start.duration(to: .now)
        let next = ContinuousClock.now
        await workspace.open(folder)
        let warm = next.duration(to: .now)
        Regression.check(workspace.visiblePhotos.count == count, "10,000 directory entries")
        workspace.mode = .grid
        let begin = ContinuousClock.now
        for _ in 0..<250 { workspace.mark(.keep) }
        let elapsed = begin.duration(to: .now)
        Regression.check(workspace.count(.keep) == 250, "250 sequential decisions")
        workspace.chooseFilter(.pending)
        let startFiltered = ContinuousClock.now
        for _ in 0..<250 { workspace.mark(.keep) }
        print("AUDIT pending-filter 250 marks",startFiltered.duration(to:.now))
        Regression.check(workspace.count(.keep) == 500 && workspace.visiblePhotos.count == 9500 && workspace.selectionIndex == 0, "pending removal and next selection")
        workspace.undo()
        Regression.check(workspace.count(.keep) == 499 && workspace.visiblePhotos.count == 9501, "pending undo")
        workspace.redo()
        Regression.check(workspace.count(.keep) == 500 && workspace.visiblePhotos.count == 9500, "pending redo")
        workspace.chooseFilter(.all)
        workspace.rateSelection(.four)
        workspace.presentRatingSync(in: workspace.defaultRatingSyncScope)
        let preview = ContinuousClock.now
        let entries = try await workspace.prepareRatingSync()
        let sync = preview.duration(to: .now)
        Regression.check(entries.count == 1 && entries.first?.issue == nil, "single-selection preview at scale")
        workspace.flushJournal()
        print("10K synthetic JPEG entries · cold \(cold) · warm \(warm) · 250 marks \(elapsed) · one preview \(sync)")
    }
}
