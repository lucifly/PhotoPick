import Foundation
import ImageIO
import CryptoKit
import UniformTypeIdentifiers

// Keep only derived, orientation-corrected thumbnails. No source paths or EXIF in the disk entries.
final class ThumbnailStore: @unchecked Sendable {
    static let shared = ThumbnailStore(directory: URL.cachesDirectory.appendingPathComponent("PhotoPick/Thumbnails-v1"))
    let directory: URL
    private let limit: Int
    private let lock = NSLock()
    private var size: Int?
    private struct Entry: Codable {
        let width: Int?
        let height: Int?
        let jpeg: Data
    }

    init(directory: URL, limit: Int = 512 * 1024 * 1024) {
        self.directory = directory
        self.limit = limit
    }

    private func address(_ key: String) -> URL {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + ".thumb")
    }

    func enforceLimit() { lock.withLock { trim(reserving:0) } }

    func contains(_ key: String) -> Bool { FileStamp(address(key)) != nil }

    func read(_ key: String) -> PreviewData? {
        let file = address(key)
        guard let data = try? Data(contentsOf: file), data.count < 12_000_000,
              let entry = try? PropertyListDecoder().decode(Entry.self, from: data),
              let source = CGImageSourceCreateWithData(entry.jpeg as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280, kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return PreviewData(image: image, width: entry.width, height: entry.height)
    }

    func put(_ value: PreviewData, for key: String) {
        guard let image = value.image, value.rasterPixels <= 1280 else { return }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.91] as CFDictionary)
        guard CGImageDestinationFinalize(dest),
              let bytes = try? PropertyListEncoder().encode(Entry(width: value.width, height: value.height, jpeg: data as Data)),
              bytes.count < limit else { return }
        lock.withLock {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if size == nil || (size ?? 0) + bytes.count > limit { trim(reserving: bytes.count) }
                guard let used = size, used + bytes.count <= limit else { return }
                try bytes.write(to: address(key), options: .atomic)
                size = used + bytes.count
            } catch { size = nil }
        }
    }

    private func trim(reserving extra: Int) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        let list = files.compactMap { url -> (URL, Int, Date)? in
            guard url.pathExtension == "thumb", let info = try? url.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
            return (url, info.fileSize ?? 0, info.contentModificationDate ?? .distantPast)
        }
        var used = list.reduce(0) { $0 + $1.1 }
        if used + extra > limit {
            for (file, bytes, _) in list.sorted(by: { $0.2 < $1.2 }) {
                if used + extra <= limit * 9 / 10 { break }
                do { try fm.removeItem(at: file); used -= bytes } catch { continue }
            }
        }
        size = used
    }
}
