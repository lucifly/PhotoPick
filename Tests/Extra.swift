import Foundation
import ImageIO

@MainActor func auditBurst(_ root: URL) async throws {
    let fm = FileManager.default
    let folder = root.appendingPathComponent("Bursts", isDirectory: true)
    let backup = folder.appendingPathComponent("backup", isDirectory: true)
    try fm.createDirectory(at: backup, withIntermediateDirectories: true)
    try fm.copyItem(at: folder.appendingPathComponent("z-first.jpg"), to: backup.appendingPathComponent("z-first.jpg"))
    let w = Workspace(journalURL: root.appendingPathComponent("Audited.json"))
    await w.open(folder)
    w.mode = .grid
    w.select("z-first.jpg")
    w.rateSelection(.five)
    w.chooseRatingFilter(.exact(.five))
    w.presentReview()
    await w.analyseForReview { _ in }
    Regression.check(
        w.reviewResult?.burst.isEmpty == true && w.reviewResult?.duplicates.isEmpty == true, "review limited to visible")
    w.reviewPresented = false
    w.startReview(.folder)
    await w.analyseForReview { _ in }
    guard let group = w.reviewResult?.burst.first, let id = group.recommendedID else { fatalError("missing burst") }
    let proposed = group.proposedMarks(keeping: id, status: w.status)
    Regression.check(
        proposed.count == 2 && proposed["backup/z-first.jpg"] == nil && w.reviewResult?.duplicates.count == 1,
        "burst stays in folder, duplicates global")
    w.reviewPresented = false
    w.chooseRatingFilter(.all)
    func write(_ r: PhotoRating) async throws {
        w.select("z-first.jpg")
        w.rateSelection(r)
        w.presentRatingSync(in: w.defaultRatingSyncScope)
        let entries = try await w.prepareRatingSync()
        let result = await w.applyRatingSync(entries, choices: ["z-first.jpg": .write])
        Regression.check(result.applied.count == 1, "write chained JPEG")
        w.ratingSyncPresented = false
    }
    try await write(.four)
    try await Task.sleep(for: .milliseconds(100))
    try await write(.three)
    w.backupPresented = true
    let batches = await w.backups()
    Regression.check(batches.count == 2, "two backups")
    for batch in batches {
        let skipped = await w.restoreBackup(batch)
        Regression.check(skipped.isEmpty, "restore chained JPEG")
    }
    let original = try Data(contentsOf: backup.appendingPathComponent("z-first.jpg"))
    Regression.check(
        try Data(contentsOf: folder.appendingPathComponent("z-first.jpg")) == original, "two restores return exact original"
    )
    w.flushJournal()
}
