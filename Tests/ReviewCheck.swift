import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ReviewCheck {
    @MainActor
    static func run(_ root: URL) async throws {
        let fm = FileManager.default
        let input = root.appendingPathComponent("photos")
        try fm.createDirectory(at: input, withIntermediateDirectories: true)
        func url(_ name: String) -> URL { input.appendingPathComponent(name) }

        log("making fixtures")
        let sharp = scene()
        let width = sharp.width
        let height = sharp.height
        let render = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        render.draw(sharp, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = Array(Data(bytes: render.data!, count: width * height * 4))
        var smoothed = bytes
        for _ in 0..<3 {
            smoothed = boxBlur(smoothed, columns: width, rows: height, columnStep: 4, rowStep: width * 4)
            smoothed = boxBlur(smoothed, columns: height, rows: width, columnStep: width * 4, rowStep: 4)
        }
        let blurry = makeImage(smoothed, width: width, height: height)
        var shifted = bytes
        for y in 0..<height {
            for x in 0..<width {
                let source = (max(0, y - 7) * width + max(0, x - 12)) * 4
                let target = (y * width + x) * 4
                for channel in 0..<4 { shifted[target + channel] = bytes[source + channel] }
            }
        }
        let moved = makeImage(shifted, width: width, height: height)
        log("writing fixtures")
        try image(sharp, to: url("01-sharp.jpg"), type: .jpeg)
        try fm.copyItem(at: url("01-sharp.jpg"), to: url("02-identical.jpg"))
        try image(blurry, to: url("03-blurred.jpg"), type: .jpeg)
        try image(moved, to: url("04-moved.jpg"), type: .jpeg)
        try image(scene(unrelated: true), to: url("05-unrelated.jpg"), type: .jpeg)
        try image(scene(flat: true), to: url("06-flat.png"), type: .png)
        try Data("broken".utf8).write(to: url("07-damaged.jpg"))

        let photos = try PhotoLibrary.scan(input).photos
        log("running analysis")
        let result = try await PhotoAnalysis.scan(photos) { update in
            if update.completed == 0 { log("stage " + update.stage.rawValue) }
        }
        log("duplicates " + result.duplicates.map { $0.photos.map(\.id).joined(separator: ",") }.joined(separator: "/"))
        log("similar " + result.similar.map { $0.photos.map(\.id).joined(separator: ",") + " => " + ($0.recommendedID ?? "-") }.joined(separator: "/"))
        log("blur " + result.blur.map(\.id).joined(separator: ","))
        log("unanalysed " + String(result.unanalysedCount))
        expect(result.duplicates.count == 1 && result.duplicates[0].photos.count == 2, "exact byte copy detection")
        expect(result.similar.count == 1, "one same-scene group")
        let group = result.similar[0]
        expect(Set(group.photos.map(\.id)) == ["01-sharp.jpg", "02-identical.jpg", "03-blurred.jpg", "04-moved.jpg"], "scene groups include both duplicates, blur, and shifted input")
        expect(group.recommendedID == "01-sharp.jpg" || group.recommendedID == "04-moved.jpg", "sharp photo recommended")
        expect(result.blur.map(\.id) == ["03-blurred.jpg"], "blur flagged while crisp and low-texture samples remain unflagged")
        expect(result.unanalysedCount == 1, "bad file counted separately")

        let storage = root.appendingPathComponent("Library.json")
        let workspace = Workspace(journalURL: storage)
        await workspace.open(input)
        workspace.select("02-identical.jpg")
        workspace.mark(.keep)
        workspace.presentReview()
        await workspace.analyseForReview { _ in }
        expect(workspace.reviewResult?.similar.count == 1, "analysis available through workspace")
        expect(workspace.count(.keep) == 1 && workspace.count(.reject) == 0, "scanner never writes marks")
        let proposed = group.proposedMarks(keeping: "04-moved.jpg", status: workspace.status)
        expect(proposed["04-moved.jpg"] == .keep && proposed["01-sharp.jpg"] == .reject, "choose a different photo than recommendation")
        expect(proposed["02-identical.jpg"] == nil, "previous keep excluded from group plan")
        let applied = workspace.applyReviewMarks(proposed.merging(["02-identical.jpg": .reject, "bogus": .keep]) { a, _ in a }, focusedID: "04-moved.jpg")
        expect(applied == 3 && workspace.count(.keep) == 2 && workspace.count(.reject) == 2, "transaction validates every target")
        expect(workspace.applyReviewMarks(proposed, focusedID: "04-moved.jpg") == 0, "repeated confirm is idempotent")
        workspace.flushJournal()
        let reload = Workspace(journalURL: storage)
        await reload.restore()
        expect(reload.count(.keep) == 2 && reload.count(.reject) == 2, "confirmation persists")
        workspace.undo()
        expect(workspace.count(.keep) == 1 && workspace.count(.reject) == 0, "entire group is undone without changing previous manual decision")
        workspace.reviewPresented = false
        expect(workspace.applyReviewMarks(proposed, focusedID: "04-moved.jpg") == 0, "closed review does not apply marks")
        await workspace.open(input)
        expect(workspace.reviewResult == nil, "refresh invalidates stale suggestions")
        workspace.presentReview()
        await workspace.analyseForReview { _ in }
        expect(workspace.reviewResult?.reused == 5, "second analysis reuses five valid unique samples")
        expect(workspace.reviewResult?.similar.count == 1, "cached grouping")
        workspace.reviewPresented = false
        workspace.flushJournal()
        let cancelled = Task.detached { try await PhotoAnalysis.scan(photos) }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            fatalError("FAIL: cancelled analysis returned results")
        } catch is CancellationError {}
        log("PASS duplicate, similarity, sharpness, blur, corrupt input, manual confirmation, preserved marks, persistence, batch undo, refresh and cancellation")
    }

    static private func log(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
    static private func expect(_ ok: Bool, _ message: String) {
        guard ok else { fatalError("FAIL: " + message) }
    }
    static func scene(unrelated: Bool = false, flat: Bool = false) -> CGImage {
        let width = 960
        let height = 640
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        ctx.setFillColor(red: 0.37, green: 0.60, blue: 0.77, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if flat { return ctx.makeImage()! }
        if unrelated {
            ctx.setFillColor(red: 0.87, green: 0.34, blue: 0.18, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.setFillColor(red: 0.14, green: 0.16, blue: 0.31, alpha: 1)
            for i in 0..<12 {
                ctx.fillEllipse(in: CGRect(x: 20 + (i * 323) % 850, y: 5 + (i * 197) % 480, width: 73 + i * 7, height: 80 + i * 13))
            }
            return ctx.makeImage()!
        }
        ctx.setFillColor(red: 0.94, green: 0.81, blue: 0.23, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: 708, y: 449, width: 104, height: 104))
        for layer in 0..<3 {
            let offset = layer * 37
            ctx.setFillColor(red: 0.16 + Double(layer) * 0.14, green: 0.47 + Double(layer) * 0.045, blue: 0.31 - Double(layer) * 0.09, alpha: 1)
            ctx.move(to: CGPoint(x: 0, y: 0))
            for x in stride(from: 0, through: width, by: 24) {
                let y = 255 - offset + Int(60 * sin(Double(x + layer * 145) / 133)) + (x * 131 + layer * 149) % 36
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addLine(to: CGPoint(x: width, y: 0))
            ctx.closePath()
            ctx.fillPath()
        }
        for i in 0..<42 {
            let x = (i * 137 + 11) % 930
            let y = 55 + (i * 23) % 94
            let size = 6 + (i * 31) % 12
            ctx.setFillColor(red: 0.60 + Double(i % 3) * 0.08, green: 0.52, blue: 0.10 + Double(i % 4) * 0.08, alpha: 1)
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: size, height: size * 2))
        }
        return ctx.makeImage()!
    }

    static private func makeImage(_ bytes: [UInt8], width: Int, height: Int) -> CGImage {
        CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )!
    }
    static private func boxBlur(_ bytes: [UInt8], columns: Int, rows: Int, columnStep: Int, rowStep: Int) -> [UInt8] {
        let radius = 8
        var result = bytes
        for row in 0..<rows {
            for channel in 0..<3 {
                let start = row * rowStep + channel
                var sum = 0
                for x in -radius...radius { sum += Int(bytes[start + max(0, x) * columnStep]) }
                for x in 0..<columns {
                    result[start + x * columnStep] = UInt8(sum / (2 * radius + 1))
                    let add = start + min(columns - 1, x + radius + 1) * columnStep
                    let remove = start + max(0, x - radius) * columnStep
                    sum += Int(bytes[add]) - Int(bytes[remove])
                }
            }
        }
        return result
    }
    static func image(_ image: CGImage, to url: URL, type: UTType) throws {
        let encoder = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(encoder, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        expect(CGImageDestinationFinalize(encoder), "fixture write")
    }
}
