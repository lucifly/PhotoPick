import Foundation

extension Regression {
    @MainActor static func adversarialTests(_ temp: URL) async throws {
        let fm = FileManager.default
        let root = temp.resolvingSymlinksInPath().appendingPathComponent("adversarial")
        let sample = temp.appendingPathComponent("photos/01-sharp.jpg")
        func folder(_ path: String) throws -> URL {
            let url = root.appendingPathComponent(path, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        @MainActor func catalog(_ name: String, _ count: Int) async throws -> (Workspace, URL, [Photo]) {
            let dir = try folder(name + "/photos")
            for i in 1...count {
                try fm.copyItem(at: sample, to: dir.appendingPathComponent("\(i).jpg"))
            }
            let w = Workspace(journalURL: root.appendingPathComponent(name + "/Library.json"))
            await w.open(dir)
            return (w, dir, w.allPhotos)
        }
        func touch(_ p: Photo) throws {
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000)], ofItemAtPath: p.url.path)
        }

        do {
            let (w, dir, p) = try await catalog("dormant", 4)
            w.beginPass("初筛")
            w.selectAllInGrid()
            w.mark(.keep)
            w.enterNextStage()
            w.select(p[0].id)
            w.mark(.reject)
            w.select(p[1].id)
            w.advancePass(skip: true)
            w.select(p[2].id)
            w.advancePass(skip: false)
            w.clearFilters()
            w.flushJournal()
            for photo in p.prefix(3) { try touch(photo) }
            await w.open(dir)
            w.flushJournal()
            let backups = try fm.contentsOfDirectory(atPath: root.appendingPathComponent("dormant/Backups").path)
            check(w.recoverable.count == 3 && w.notice != nil && backups.count == 1, "archive dormant pass progress once")
            let previous = try PhotoJournal.read(from: root.appendingPathComponent("dormant/Backups/" + backups[0]))
            check(previous.folders.values.first?.workflow?.passes["复选"]?.marks?[p[0].id] == .reject, "archive holds original downstream mark")
            let restart = Workspace(journalURL: root.appendingPathComponent("dormant/Library.json"))
            await restart.restore()
            let ids = Set(p.prefix(3).map(\.id))
            check(restart.recoverProgress(ids, scope: "初筛") && restart.recoverable.count == 3 &&
                  restart.workflow.passes["复选"]?.ids.count == 4, "restore just the upstream pass after restart")
            check(restart.recoverProgress(ids) && restart.recoverable.isEmpty && restart.rejectsForReview.isEmpty,
                  "round rejects never leak into the library trash list")
            restart.resumePass("复选")
            check(restart.status(p[0]) == .reject && restart.workflow.active?.skipped == [p[1].id] &&
                  restart.isReviewed(p[2]) && restart.status(p[2]) == .pending, "restore skip and completed-only progress")
            restart.flushJournal()
        }
        do {
            let (w, dir, p) = try await catalog("reset", 2)
            w.beginPass("初筛")
            w.advancePass(skip: false)
            w.clearFilters()
            try touch(p[0])
            await w.open(dir)
            check(w.recoverable.count == 1, "completed-only dormant progress triggers recovery")
            w.beginPass("初筛")
            check(!w.recoverProgress([p[0].id]) && !w.isReviewed(p[0]), "never recover a mark into a new pass generation")
        }
        do {
            let card = try folder("card"), main = try folder("main"), backup = try folder("backup")
            let jpeg = main.appendingPathComponent("001.jpg")
            try fm.copyItem(at: sample, to: jpeg)
            try PhotoRatingMetadata.writeSidecar(.five, merging: nil, to: main.appendingPathComponent("001.xmp"))
            let raw = card.appendingPathComponent("001.NEF")
            if let path = ProcessInfo.processInfo.environment["PHOTOPICK_FIXTURES"] {
                try fm.copyItem(at: URL(fileURLWithPath: path).appendingPathComponent("nikon.NEF"), to: raw)
            } else { try Data("sensor".utf8).write(to: raw) }
            let conflict = try TransferPlan.plan(source: card, main: main, backup: nil, prefix: "")
            check(!conflict.conflicts.isEmpty, "block RAW stealing existing JPEG XMP")
            check(try !TransferPlan.plan(source: main, main: backup, backup: card, prefix: "").conflicts.isEmpty,
                  "block incoming JPEG sidecar reassigned to backup RAW")
            check(try TransferPlan.plan(source: card, main: main, backup: nil, prefix: "B-").conflicts.isEmpty,
                  "renaming the group resolves ownership")
            let delayed = try TransferPlan.plan(source: card, main: backup, backup: nil, prefix: "")
            let late = try await delayed.run(log: root.appendingPathComponent("transfer.json"), copy: { from, stage in
                try FileManager.default.copyItem(at: from, to: stage)
                try FileManager.default.copyItem(at: sample, to: backup.appendingPathComponent("001.jpg"))
                try PhotoRatingMetadata.writeSidecar(.five, merging: nil, to: backup.appendingPathComponent("001.xmp"))
            })
            let ratings = try PhotoLibrary.scan(backup).ratings
            check(!late.failures.isEmpty && ratings == ["001.jpg": .five] &&
                  !fm.fileExists(atPath: backup.appendingPathComponent("001.NEF").path), "late ownership conflict stops staged import")
        }
        do {
            let (w, _, p) = try await catalog("survey", 4)
            w.select(p[0].id)
            w.selectInGrid(p[1].id, extending: false, toggling: true)
            w.selectInGrid(p[0].id, extending: false, toggling: true)
            w.presentSurvey()
            check(!w.surveying && !w.canPresentSurvey && w.scopeSelection.map(\.id) == [p[1].id],
                  "one explicit grid selection cannot expand into a survey")
            w.selectInGrid(p[2].id, extending: false, toggling: true)
            w.presentSurvey()
            w.rateViewer(.five, photo: p[0])
            check(w.survey.map(\.id) == [p[1].id, p[2].id] && !w.commitSurvey([p[0].id: .reject]) && w.rating(p[0]) != .five,
                  "survey rating and marks remain inside selected photos")
        }
        do {
            let (w, dir, p) = try await catalog("missing", 2)
            w.beginPass("初筛")
            w.mark(.reject)
            let outside = root.appendingPathComponent("outside.jpg")
            try fm.moveItem(at: p[0].url, to: outside)
            await w.open(dir)
            w.chooseFilter(.pending)
            check(w.count(.all) == 1 && w.count(.pending) == 1 && w.visiblePhotos.map(\.id) == [p[1].id],
                  "missing reviewed image does not inflate progress")
            try fm.moveItem(at: outside, to: p[0].url)
            await w.open(dir)
            check(w.count(.all) == 2 && w.count(.pending) == 1 && w.isReviewed(p[0]), "progress returns with original image")
        }
        do {
            let (w, _, p) = try await catalog("undo", 3)
            w.beginPass("初筛")
            w.selectAllInGrid()
            w.mark(.keep)
            w.selectAllInGrid()
            w.rateSelection(.four)
            w.enterNextStage()
            w.select(p[0].id)
            w.rateSelection(.five)
            w.resumePass("初筛")
            w.undo()
            check(w.count(.keep) == 3 && w.workflow.passes["复选"]?.ids.count == 3 &&
                  p.map { w.rating($0) } == [.five, .unrated, .unrated], "partial rating undo preserves newer rating and all keepers")
            w.redo()
            check(p.map { w.rating($0) } == [.five, .four, .four], "partial rating redo preserves newer rating")
            w.selectAllInGrid()
            w.setLabel(.red)
            w.resumePass("复选")
            w.select(p[0].id)
            w.setLabel(.blue)
            w.resumePass("初筛")
            w.undo()
            check(p.map { w.label($0) } == [.blue, .none, .none], "partial label undo retains cross-pass edit")
        }
        do {
            let (w, dir, _) = try await catalog("delivery", 2)
            try Data("bad XMP".utf8).write(to: dir.appendingPathComponent("1.xmp"))
            await w.open(dir)
            w.selectAllInGrid()
            w.rateSelection(.five)
            let destination = try folder("delivery/output")
            for embed in [true, false] {
                await w.export(w.photosToExport(.five), from: w.folder!, to: destination, scope: .five, embedJPEG: embed)
                guard let url = w.workflow.lastManifest else { throw StudioError("missing manifest") }
                let receipt = try JSONDecoder().decode(DeliveryManifest.self, from: Data(contentsOf: url))
                let names = try fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
                check(Set(names) == Set(receipt.entries.map(\.path) + ["交付清单.json"]) &&
                      receipt.failures == [.metadata] && names.contains("2.jpg") && !names.contains("1.jpg") &&
                      w.deliveredCount == 1, "publish only verified files on corrupt XMP · embed \(embed)")
            }
            check(try fm.contentsOfDirectory(atPath: destination.path).count == 2, "staging removed and repeated delivery kept separate")
        }
        do {
            let (w, dir, p) = try await catalog("recheck", 2)
            w.beginPass("初筛")
            w.mark(.reject)
            try touch(p[0])
            await w.open(dir)
            w.clearFilters()
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_500)], ofItemAtPath: p[0].url.path)
            await w.open(dir)
            check(w.recoverProgress([p[0].id]) && w.status(p[0]) == .pending &&
                  w.workflow.passes["初筛"]?.marks?[p[0].id] == .reject, "second timestamp change keeps quarantined pass owner")
            w.select(p[0].id)
            w.mark(.keep)
            w.resumePass("初筛")
            check(w.rejectsForReview.map(\.id) == [p[0].id] &&
                  w.recycleWarnings(for: p[0]).contains("图库保留") &&
                  !w.canRecycle(w.rejectsForReview, acknowledged: false) &&
                  w.canRecycle(w.rejectsForReview, acknowledged: true), "library keep needs explicit acknowledgment before recycling")
            let stale = w.rejectsForReview
            w.select(p[0].id)
            w.rateSelection(.five)
            w.workflow.delivered[p[0].id] = p[0].stamp
            check(Set(w.recycleWarnings(for: p[0])) == ["图库保留", "五星", "已交付"] &&
                  !w.canRecycle(stale, acknowledged: true), "warnings include rating and delivery, pending rating still blocks recycle")
            w.clearFilters()
            check(!w.canRecycle(stale, acknowledged: true), "reject stale recycle list after pass change")
        }
        do {
            let (w, _, p) = try await catalog("close", 2)
            var round = SurveyRound(order: p)
            check(round.exitAction(fullScreen: false, solo: false, escape: true) == .close, "clean survey closes immediately")
            round.marks[p[0].id] = .keep
            check(round.exitAction(fullScreen: true, solo: true, escape: true) == .leaveFullScreen &&
                  round.exitAction(fullScreen: false, solo: true, escape: true) == .leaveSolo &&
                  round.exitAction(fullScreen: false, solo: false, escape: true) == .confirm &&
                  round.exitAction(fullScreen: true, solo: true, escape: false) == .confirm,
                  "escape unwinds full screen and solo before protecting unconfirmed marks")
            check(SheetKey.decode(code: 13, text: "w", modifiers: .command, survey: true) == .closeSurvey &&
                  SheetKey.decode(code: 13, text: "w", modifiers: .command) == nil, "Command W is scoped to survey")
            w.presentSurvey()
            w.rateViewer(.five, photo: p[0])
            w.surveying = false
            check(w.rating(p[0]) == .five && w.status(p[0]) == .pending, "discard only provisional marks")
        }
        do {
            let card = try folder("merge/card")
            let out = try folder("merge/out")
            for dir in [card, out] { try fm.copyItem(at: sample, to: dir.appendingPathComponent("shot.jpg")) }
            try PhotoRatingMetadata.writeSidecar(.five, merging: nil, to: card.appendingPathComponent("shot.xmp"))
            try PhotoRatingMetadata.writeSidecar(.two, merging: nil, to: out.appendingPathComponent("shot.jpg.xmp"))
            check(try !TransferPlan.plan(source: card, main: out, backup: nil, prefix: "").conflicts.isEmpty,
                  "reject adding a second XMP even when both point at the same photo")
            let clean = try folder("merge/clean")
            let plan = try TransferPlan.plan(source: card, main: clean, backup: nil, prefix: "event-")
            let failed = try await plan.run(log: root.appendingPathComponent("merge/log.json"), copy: { from, to in
                if from.pathExtension == "jpg" { throw CocoaError(.fileWriteOutOfSpace) }
                try FileManager.default.copyItem(at: from, to: to)
            })
            let leftovers = try fm.contentsOfDirectory(atPath: clean.path)
            check(failed.failures.count == 2 && leftovers.isEmpty, "failed primary photo leaves no orphan XMP")
            let retry = try await plan.run(log: root.appendingPathComponent("merge/retry.json"))
            let retryScan = try PhotoLibrary.scan(clean)
            check(retry.failures.isEmpty && retryScan.ratings == ["event-shot.jpg": .five], "retry restores complete prefixed pair")
        }
        do {
            let (w, _, p) = try await catalog("shrink", 3)
            w.beginPass("初筛")
            w.selectAllInGrid()
            w.mark(.keep)
            w.enterNextStage()
            w.selectAllInGrid()
            w.rateSelection(.four)
            w.resumePass("初筛")
            w.select(p[0].id)
            w.mark(.reject)
            w.resumePass("复选")
            w.undo()
            check(p.map { w.rating($0) } == [.four, .unrated, .unrated], "shrunken pass retains in-scope rating undo")
        }
    }
}
