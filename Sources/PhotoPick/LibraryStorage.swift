import Foundation
import CryptoKit

// Use nanoseconds and creation time as well as inode. Paths can be reused by cameras.
struct FileStamp: Codable, Hashable, Sendable {
    let device: Int32
    let inode: UInt64
    let birth, birthNS, modified, modifiedNS: Int
    let bytes: Int64

    init?(_ url: URL) {
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
        device = s.st_dev
        inode = s.st_ino
        birth = s.st_birthtimespec.tv_sec
        birthNS = s.st_birthtimespec.tv_nsec
        modified = s.st_mtimespec.tv_sec
        modifiedNS = s.st_mtimespec.tv_nsec
        bytes = s.st_size
    }

    var key: String { "\(device):\(inode):\(birth):\(birthNS):\(modified):\(modifiedNS):\(bytes)" }
}

enum DiskCache {
    static func file(_ root: URL, folder: URL, kind: String) -> URL {
        let key = SHA256.hash(data: Data(folder.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("\(kind)-\(key).plist")
    }

    static func read<T: Decodable>(_ url: URL?) -> [String: T] {
        guard let url, let data = try? Data(contentsOf: url),
              let result = try? PropertyListDecoder().decode([String: T].self, from: data) else { return [:] }
        return result
    }

    static func save<T: Encodable>(_ values: [String: T], to url: URL?) {
        guard let url, let data = try? PropertyListEncoder().encode(values) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

struct RatingCacheItem: Codable {
    let source: FileStamp
    let companions: [String: FileStamp]
    let rating: Int?
    let aspect: Double
    let camera: String?
    let info: PhotoInformation?
}

final class JournalWriter: @unchecked Sendable {
    private let queue = DispatchQueue(label: "PhotoPick.journal", qos: .utility)
    private let url: URL
    private var pending: PhotoJournal?
    private var scheduled = false
    private var completion: (@MainActor @Sendable (Bool) -> Void)?

    init(_ url: URL) { self.url = url }

    func schedule(_ snapshot: PhotoJournal, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async {
            self.pending = snapshot
            self.completion = completion
            guard !self.scheduled else { return }
            self.scheduled = true
            self.queue.asyncAfter(deadline: .now() + .milliseconds(250)) {
                self.scheduled = false
                self.commit()
            }
        }
    }

    private func commit() {
        guard let pending else { return }
        let success: Bool
        do {
            try pending.write(to: url)
            self.pending = nil
            success = true
        } catch { success = false }
        if let completion { DispatchQueue.main.async { completion(success) } }
    }

    func flush() { queue.sync { commit() } }
}
