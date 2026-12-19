import CoreGraphics
import Foundation

enum VisualFixtures {
    // Keep the subject and horizon in place, but change the palette, outline
    // and fine details. The second pair shares colors and proportions only.
    static func image(_ style: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func fill(_ rgb: Int, _ rect: CGRect, circle: Bool = false) {
            ctx.setFillColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                             blue: CGFloat(rgb & 255) / 255, alpha: 1)
            if circle { ctx.fillEllipse(in: rect) } else { ctx.fill(rect) }
        }
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 480)
        switch style {
        case 0, 1:
            fill(style == 0 ? 0x94d8ff : 0xffd687, bounds)
            fill(style == 0 ? 0x205947 : 0x581235, CGRect(x: 0, y: 0, width: 640, height: 145))
            fill(style == 0 ? 0x072754 : 0x8d183b, CGRect(x: 352, y: 130, width: 176, height: 252), circle: style == 0)
            if style == 1 {
                for i in 0..<5 {
                    fill(0xe96a47, CGRect(x: 365 + 32 * i, y: 166, width: 10, height: 193))
                }
            }
        case 2, 3, 4, 5, 6:
            fill(style == 3 ? 0x11afb2 : 0x10b0b1, bounds)
            if style == 2 {
                fill(0xd13145, CGRect(x: 0, y: 0, width: 320, height: 480))
                fill(0x302149, CGRect(x: 480, y: 0, width: 160, height: 480))
            } else if style != 4 {
                let height = style == 3 ? 240 : (style == 5 ? 180 : 144)
                fill(0xd23245, CGRect(x: 0, y: 120, width: 640, height: height))
                fill(0x302149, CGRect(x: 0, y: 0, width: 640, height: 120))
            } else {
                fill(0xd13145, CGRect(x: 0, y: 0, width: 120, height: 120))
                fill(0x302149, CGRect(x: 450, y: 310, width: 135, height: 120), circle: true)
            }
        case 7:
            fill(0xf0d27d, bounds)
            fill(0x214683, CGRect(x: 0, y: 0, width: 320, height: 480))
            fill(0x3b6935, CGRect(x: 480, y: 0, width: 160, height: 480))
        default:
            fill(0x6391aa + style, bounds)
        }
        return ctx.makeImage()!
    }
}

extension Regression {
    @MainActor static func visualSimilarityTests(_ root: URL) async throws {
        let directory = root.appendingPathComponent("Visual")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Put more than eight unrelated entries between the matches.
        let styles = [0, 2] + Array(10...20) + [1, 3, 4]
        for (number, style) in styles.enumerated() {
            let url = directory.appendingPathComponent(String(format: "%02d.png", number))
            try ReviewCheck.image(VisualFixtures.image(style), to: url, type: .png)
        }
        let photos = try PhotoLibrary.scan(directory).photos
        let cache = root.appendingPathComponent("visual.plist")
        let result = try await PhotoAnalysis.scan(photos, cacheURL: cache)
        let groups = result.composition + result.palette
        print("Visual groups", groups.map { ($0.similarity?.rawValue ?? "", $0.photos.map(\.name)) })
        check(groups.contains { $0.similarity == .composition && $0.photos.map(\.name) == ["00.png", "13.png"] },
              "similar layout across different colors, shapes and distant filenames")
        check(groups.contains { $0.similarity == .palette && $0.photos.map(\.name) == ["01.png", "14.png"] },
              "similar color proportions despite different spatial arrangement")
        check(result.similarityCount == 2 && result.duplicates.isEmpty && result.burst.isEmpty,
              "solid colors and very different color proportions stay separate")
        check(groups.allSatisfy { $0.recommendedID != nil && result.ranked($0, style: .landscape).similarity == $0.similarity },
              "recommendations preserve visual match reasons")
        try await similaritySettingsTests(root, directory: directory, photos: photos, cache: cache)
        let timed = root.appendingPathComponent("ColorSequence")
        try FileManager.default.createDirectory(at: timed, withIntermediateDirectories: true)
        for (i, name) in ["01.png", "14.png"].enumerated() {
            try BurstCheck.writeJPEG("shot-\(i).jpg", from: name, time: "2025:08:09 10:00:03", fraction: "\(100 + 100 * i)",
                                     model: "PaletteTest", into: timed, scenes: directory)
        }
        let workspace = Workspace(journalURL: root.appendingPathComponent("palette-review.json"))
        await workspace.open(timed)
        workspace.startReview(.folder, kind: .palette)
        await workspace.analyseForReview { _ in }
        check(workspace.currentGroup?.similarity == .palette && workspace.reviewResult?.burst.isEmpty == true &&
              workspace.count(.pending) == 2, "palette-only JPEGs remain separate from bursts and leave marks pending")
        workspace.handleReviewKey(.character("1"))
        check(workspace.count(.keep) == 1 && workspace.count(.reject) == 1, "visual groups use the existing comparison workflow")
        workspace.undo()
        check(workspace.count(.pending) == 2, "undo visual group confirmation")
        workspace.reviewPresented = false
        workspace.flushJournal()
        let warm = try await PhotoAnalysis.scan(photos, cacheURL: cache)
        check(warm.reused == photos.count && (warm.composition + warm.palette).map(\.similarity) == groups.map(\.similarity),
              "cached analysis preserves both visual signals")
        var entries = try PropertyListSerialization.propertyList(from: Data(contentsOf: cache), format: nil) as! [String: [String: Any]]
        var old = entries["01.png"]!["features"] as! [String: Any]
        old.removeValue(forKey: "palette")
        entries["01.png"]!["features"] = old
        try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0).write(to: cache)
        let upgraded = try await PhotoAnalysis.scan(photos, cacheURL: cache)
        check(upgraded.reused == photos.count - 1 && (upgraded.composition + upgraded.palette).map(\.similarity) == groups.map(\.similarity),
              "legacy cache refreshes only entries without palette data")
    }
}

extension Regression {
    @MainActor static func similaritySettingsTests(_ root: URL, directory: URL, photos: [Photo], cache: URL) async throws {
        let paletteOnly = SimilaritySettings(composition: false)
        let layoutOnly = SimilaritySettings(palette: false)
        let scenesOnly = SimilaritySettings(composition: false, palette: false)
        let colors = try await PhotoAnalysis.scan(photos, cacheURL: cache, similarity: paletteOnly)
        check(colors.reused == photos.count && colors.composition.isEmpty && colors.palette.map(\.similarity) == [.palette],
              "disabled composition cannot match cached layouts, including nearby candidates")
        let layout = try await PhotoAnalysis.scan(photos, cacheURL: cache, similarity: layoutOnly)
        check(layout.palette.isEmpty && layout.composition.map(\.similarity) == [.composition], "disabled palette excludes color-only groups")
        let strict = SimilaritySettings(palette: false, compositionThreshold: 100)
        let strictLayout = try await PhotoAnalysis.scan(photos, cacheURL: cache, similarity: strict)
        check(strictLayout.similarityCount == 0, "strict layout excludes a borderline composition")
        let plain = try await PhotoAnalysis.scan(photos, cacheURL: cache, similarity: scenesOnly)
        check(plain.similarityCount == 0, "both extra signals can be turned off")
        let baseline = try await PhotoAnalysis.scan(PhotoLibrary.scan(root.appendingPathComponent("photos")).photos, similarity: scenesOnly)
        check(baseline.similar.first?.photos.count == 4 && baseline.duplicates.count == 1 && baseline.blur.count == 1,
              "scene-only matching still finds close shots, duplicates and blur")

        let samples = root.appendingPathComponent("Sensitivity")
        try FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
        for style in [2, 5, 6] {
            try ReviewCheck.image(VisualFixtures.image(style), to: samples.appendingPathComponent("\(style).png"), type: .png)
        }
        let frames = try PhotoLibrary.scan(samples).photos
        for (i, expected) in [(1, [0, 1, 1]), (2, [0, 0, 1])] {
            var counts = [Int]()
            for threshold in [100, 50, 0] {
                let settings = SimilaritySettings(composition: false, paletteThreshold: threshold)
                let result = try await PhotoAnalysis.scan([frames[0], frames[i]], similarity: settings)
                counts.append(result.palette.count)
            }
            check(counts == expected, "thresholds distinguish color proportions for sample \(i) · \(counts)")
        }

        // Both visual pairs are evaluated together, with a fixed scene level.
        let independent = [photos[0], photos[13], frames[0], frames[1]]
        let tightLayout = SimilaritySettings(compositionThreshold: 100, paletteThreshold: 20)
        let tightColors = SimilaritySettings(compositionThreshold: 20, paletteThreshold: 100)
        let colorMatch = try await PhotoAnalysis.scan(independent, similarity: tightLayout)
        let layoutMatch = try await PhotoAnalysis.scan(independent, similarity: tightColors)
        check(colorMatch.composition.isEmpty && colorMatch.palette.map(\.similarity) == [.palette] && layoutMatch.palette.isEmpty && layoutMatch.composition.map(\.similarity) == [.composition],
              "opposite slider positions independently select color or composition matches")
        try checkSimilaritySliders()
        try await checkSimilarityTabs(root)
        let journal = root.appendingPathComponent("sensitivity.json")
        let w = Workspace(journalURL: journal)
        await w.open(directory)
        w.setSimilaritySettings(layoutOnly)
        check(w.analysisPhase == .idle && w.reviewIDs.isEmpty, "changing preferences before analysis keeps it idle")
        w.select(photos[0].id)
        w.rateSelection(.four)
        for index in [1, 13, 14] { w.selectInGrid(photos[index].id, extending: false, toggling: true) }
        w.beginAnalysis(.selection)
        let scope = w.reviewIDs
        w.clearGridSelection()
        w.setSimilaritySettings(scenesOnly)
        w.setSimilaritySettings(SimilaritySettings())
        await w.waitForAnalysis()
        check(scope.count == 4 && w.reviewIDs == scope && w.reviewResult?.similarityCount == 2,
              "rapid setting changes keep frozen selection and only publish latest results")
        w.showAnalysis(.composition)
        w.handleReviewKey(.character("1"))
        w.setSimilaritySettings(paletteOnly)
        await w.waitForAnalysis()
        check(w.currentGroups.isEmpty && w.currentKind == .composition, "disabled tab does not borrow unrelated groups")
        w.selectCategory(.palette)
        check(w.reviewResult?.reused == 4 && w.currentGroup?.similarity == .palette && w.reviewIDs == scope,
              "open review regroups cached scope in place")
        check(w.count(.keep) == 1 && w.count(.reject) == 1 && w.rating(photos[0]) == .four && !w.canUndo,
              "regroup preserves marks and stars, blocks a stale pair undo")
        w.setSimilaritySettings(scenesOnly)
        await w.waitForAnalysis()
        check(w.currentKind == .palette && w.currentGroups.isEmpty, "empty result remains on similar category")
        w.setSimilaritySettings(SimilaritySettings())
        await w.waitForAnalysis()
        check(w.canUndo, "restoring the same groups restores valid confirmation history")
        w.undo()
        check(w.count(.keep) == 0 && w.count(.reject) == 0, "restored group undo remains functional")
        w.reviewPresented = false
        w.beginPass("初筛")
        let custom = SimilaritySettings(level: .relaxed, palette: false, compositionThreshold: 73, paletteThreshold: 28)
        w.setSimilaritySettings(custom)
        w.flushJournal()
        let reopened = Workspace(journalURL: journal)
        await reopened.restore()
        check(reopened.similaritySettings == custom, "similarity options persist across launch")
        reopened.clearFilters()
        check(reopened.similaritySettings == custom, "all passes share folder preferences")
        reopened.beginAnalysis(.folder)
        reopened.pauseAnalysis()
        reopened.setSimilaritySettings(scenesOnly)
        check(reopened.analysisPhase == .paused, "settings preserve paused scans")
        reopened.resumeAnalysis()
        await reopened.waitForAnalysis()
        check(reopened.reviewResult?.similarityCount == 0, "resume uses latest options")
        await reopened.open(samples)
        check(reopened.similaritySettings == SimilaritySettings(), "other folders keep defaults")
    }

    private static func checkSimilaritySliders() throws {
        for (level, threshold) in [(SimilaritySettings.Level.relaxed, 0), (.standard, 50), (.strict, 100)] {
            let legacy = #"{"level":"\#(level.rawValue)","composition":false,"palette":true}"#
            var settings = try JSONDecoder().decode(SimilaritySettings.self, from: Data(legacy.utf8))
            check(!settings.composition && settings.palette && settings.level == level &&
                  settings.compositionThreshold == threshold && settings.paletteThreshold == threshold,
                  "migrating legacy \(level.rawValue) keeps thresholds and switches")
            settings.level = .relaxed
            check(settings.compositionThreshold == threshold && settings.paletteThreshold == threshold,
                  "content level does not change visual sliders")
        }
        var layout = SimilaritySettings()
        var colors = SimilaritySettings()
        let defaults = SimilaritySettings.Limits(SimilaritySettings())
        var previous = SimilaritySettings.Limits(SimilaritySettings(compositionThreshold: 0, paletteThreshold: 0))
        for i in 1...100 {
            layout.compositionThreshold = i
            colors.paletteThreshold = i
            let a = SimilaritySettings.Limits(layout)
            let b = SimilaritySettings.Limits(colors)
            guard a.edge > previous.edge, a.edgeWithLight > previous.edgeWithLight, a.light > previous.light,
                  a.overlap == defaults.overlap, a.variation == defaults.variation,
                  b.overlap > previous.overlap, b.variation < previous.variation,
                  b.edge == defaults.edge, b.edgeWithLight == defaults.edgeWithLight, b.light == defaults.light
            else { fatalError("FAIL: crossing slider thresholds at \(i)") }
            previous = SimilaritySettings.Limits(SimilaritySettings(compositionThreshold: i, paletteThreshold: i))
        }
        check(defaults.edge == 0.94 && defaults.overlap == 0.975, "all 101 slider values vary independently with unchanged midpoints")
    }
}

extension Regression {
    @MainActor private static func checkSimilarityTabs(_ root: URL) async throws {
        let directory = root.appendingPathComponent("TabMatches")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Same first photo, two different partners. No mixed three-member group.
        for (index, style) in [2, 7, 3, 0, 1].enumerated() {
            try ReviewCheck.image(VisualFixtures.image(style), to: directory.appendingPathComponent("\(index).png"), type: .png)
        }
        let journal = root.appendingPathComponent("review-tabs.json")
        let w = Workspace(journalURL: journal)
        await w.open(directory)
        w.startReview(.folder, kind: .composition)
        await w.analyseForReview { _ in }
        let photos = w.visiblePhotos
        let layout = w.currentGroups
        let colors = w.reviewResult![.palette]
        print("Tab matches", layout.map { $0.photos.map(\.name) }, colors.map { $0.photos.map(\.name) })
        check(layout.count == 2 && layout[0].photos.map(\.name) == ["0.png", "1.png"] &&
              colors.count == 1 && colors[0].photos.map(\.name) == ["0.png", "2.png"],
              "overlapping composition and palette groups keep separate partners")
        w.flagReview()
        w.handleReviewKey(.character("]"))
        check(w.currentKind == .palette && w.decision(colors[0], kind: .palette) == nil, "tab shortcut and separate review flags")
        w.handleReviewKey(.character("["))
        check(w.currentKind == .composition && w.decision(layout[0], kind: .composition) == "待复核", "shortcut restores composition flag")
        w.moveReviewGroup(1)
        w.selectCategory(.palette)
        w.selectCategory(.composition)
        check(w.currentGroupIndex == 1, "tab remembers last visited group")
        w.handleReviewKey(.character("m"))
        check(w.switchSurveyGroup(kind: .palette, index: 0) && w.survey.map(\.id) == colors[0].photos.map(\.id),
              "multi-image tab updates its active group")
        check(!w.switchSurveyGroup(kind: .burst, index: 0) && !w.switchSurveyGroup(kind: .palette, index: 1) &&
              !w.commitSurvey([photos[1].id: .reject]), "survey rejects stale selections and invalid tabs")
        check(w.commitSurvey([photos[0].id: .keep, photos[2].id: .reject]), "confirm just the current tab group")
        w.surveying = false
        w.chooseReviewGroup(layout[0], kind: .composition)
        check(w.reviewStep?.pendingCount == 1 && w.currentCandidate?.id == photos[1].id && w.status(photos[0]) == .keep,
              "confirmed marks shared across tabs without double review")
        w.undo()
        check(w.currentKind == .palette && w.count(.pending) == 5 && w.currentGroup?.id == colors[0].id,
              "undo returns to originating tab even with matching anchor IDs")
        w.reviewPresented = false
        w.flushJournal()
        let restored = Workspace(journalURL: journal)
        await restored.restore()
        restored.presentReview()
        await restored.analyseForReview { _ in }
        check(restored.currentKind == .palette, "last similarity tab resumes after reopening")
    }
}
