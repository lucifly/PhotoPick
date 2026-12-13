import Foundation
import ImageIO

enum BurstCheck {
    static func burstCheck(root: URL, scenes: URL) async throws {
        let folder = root.appendingPathComponent("Bursts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeJPEG("z-first.jpg", from: "01-sharp.jpg", time: "2025:08:09 10:00:03", fraction: "100", model: "A", into: folder, scenes: scenes)
        try writeJPEG("a-second.jpg", from: "03-blurred.jpg", time: "2025:08:09 10:00:04", fraction: "200", model: "A", into: folder, scenes: scenes)
        try writeJPEG("different-scene.jpg", from: "05-unrelated.jpg", time: "2025:08:09 10:00:04", fraction: "300", model: "A", into: folder, scenes: scenes)
        try writeJPEG("different-camera.jpg", from: "04-moved.jpg", time: "2025:08:09 10:00:03", fraction: "300", model: "B", into: folder, scenes: scenes)
        try writeJPEG("later.jpg", from: "01-sharp.jpg", time: "2025:08:09 10:00:18", fraction: "000", model: "A", into: folder, scenes: scenes)
        try FileManager.default.copyItem(at: scenes.appendingPathComponent("04-moved.jpg"), to: folder.appendingPathComponent("no-capture.jpg"))
        let images = try PhotoLibrary.scan(folder).photos
        let review = try await PhotoAnalysis.scan(images)
        let groups = review[.burst]
        log("Burst groups: " + groups.map { $0.photos.map(\.id).joined(separator: ",") + " -> " + ($0.recommendedID ?? "") }.joined(separator: " / "))
        expect(groups.count == 1 && groups[0].photos.map(\.id) == ["z-first.jpg", "a-second.jpg"], "burst uses EXIF chronology and excludes distant, missing or different-scene captures")
        expect(groups[0].recommendedID == "z-first.jpg", "burst recommends the sharper frame")
        expect(review[.similar].count > 0, "existing similarity results are retained")
        log("PASS timed burst grouping, chronologic order, camera separation and clarity recommendation")
    }

    static func writeJPEG(_ target: String, from sample: String, time: String, fraction: String, model: String, into folder: URL, scenes: URL) throws {
        let source = CGImageSourceCreateWithURL(scenes.appendingPathComponent(sample) as CFURL, nil)!
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        let destination = CGImageDestinationCreateWithURL(folder.appendingPathComponent(target) as CFURL, "public.jpeg" as CFString, 1, nil)!
        let exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: time, kCGImagePropertyExifSubsecTimeOriginal: fraction]
        let tiff: [CFString: Any] = [kCGImagePropertyTIFFMake: "Test", kCGImagePropertyTIFFModel: model]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyExifDictionary: exif, kCGImagePropertyTIFFDictionary: tiff, kCGImageDestinationLossyCompressionQuality: 0.96] as CFDictionary)
        expect(CGImageDestinationFinalize(destination), "write captured JPEG")
    }

    static func expect(_ value: Bool, _ message: String) {
        if !value { fatalError("FAIL: " + message) }
    }

    static func log(_ value: String) {
        FileHandle.standardError.write(Data((value + "\n").utf8))
    }
}
