import Foundation
import CryptoKit

struct BackupBatch: Identifiable, Sendable {
    let directory: URL
    let date: Date
    let records: [BackupRecord]
    var id: URL { directory }
}

struct BackupRecord: Codable, Sendable {
    let id: UUID
    let folder: String
    let photo: String
    let target: String
    let source: FileStamp
    let before: String?
    let after: String
    var committed: FileStamp?
    var priorTarget: FileStamp?

    private func manifest(_ directory: URL) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }
    private func original(_ directory: URL) -> URL { directory.appendingPathComponent(id.uuidString + ".original") }

    private static func digest(_ url: URL) throws -> String {
        let stream = try FileHandle(forReadingFrom: url)
        defer { try? stream.close() }
        var hash = SHA256()
        while let data = try stream.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return Data(hash.finalize()).base64EncodedString()
    }

    static func stage(_ entry: RatingSyncEntry, folder: URL, staged: URL, directory: URL, exists: Bool) throws -> Self {
        let fm = FileManager.default
        guard let stamp = entry.photo.stamp else { throw CocoaError(.fileReadUnknown) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let record = Self(id: UUID(), folder: folder.path, photo: entry.id, target: entry.target.lastPathComponent,
                          source: stamp, before: exists ? try digest(entry.target) : nil, after: try digest(staged), priorTarget: FileStamp(entry.target))
        if exists {
            let copy = record.original(directory)
            try fm.copyItem(at: entry.target, to: copy)
            guard try digest(copy) == record.before else { throw CocoaError(.fileWriteUnknown) }
        }
        try record.save(directory)
        return record
    }

    func save(_ directory: URL) throws {
        try JSONEncoder().encode(self).write(to: manifest(directory), options: .atomic)
    }

    static func batches(in root: URL, for folder: URL) -> [BackupBatch] {
        let fm = FileManager.default
        let directories = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return directories.compactMap { dir -> BackupBatch? in
            guard UUID(uuidString: dir.lastPathComponent) != nil,
                  let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
            let records = files.filter { $0.pathExtension == "json" }.compactMap { url -> Self? in
                guard let data = try? Data(contentsOf: url),
                      let item = try? JSONDecoder().decode(Self.self, from: data),
                      item.folder == folder.path, item.manifest(dir).path == url.path else { return nil }
                return item
            }
            guard !records.isEmpty else { return nil }
            let date = (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return BackupBatch(directory: dir, date: date, records: records.sorted { $0.photo < $1.photo })
        }.sorted { $0.date > $1.date }
    }

    // Continue a chain only when the previous commit is exactly this write's input.
    func reconnect(in previous: [BackupBatch], output: URL) {
        guard let prior = priorTarget ?? (target == (photo as NSString).lastPathComponent ? source : nil),
              let before, let restored = FileStamp(output),
              (try? Self.digest(output)) == before, restored == FileStamp(output) else { return }
        for batch in previous {
            if var older = batch.records.first(where: {
                $0.id != id && $0.photo == photo && $0.target == target &&
                $0.folder == folder && $0.after == before && $0.committed == prior
            }) {
                older.committed = restored
                try? older.save(batch.directory)
                return
            }
        }
    }

    // Restore only the exact bytes written by this batch. Never remove pre-existing sidecars.
    func restore(in directory: URL, folder root: URL, current: Photo) throws -> Photo {
        let fm = FileManager.default
        let image = current.url
        let parent = image.deletingLastPathComponent()
        let output = parent.appendingPathComponent(target)
        let full = image.appendingPathExtension("xmp")
        let short = image.deletingPathExtension().appendingPathExtension("xmp")
        let embedded = output.path == image.path
        guard folder == root.path, photo == current.id, target == output.lastPathComponent,
              image.resolvingSymlinksInPath().standardizedFileURL.path == image.standardizedFileURL.path,
              (embedded && before != nil) || ([full, short].contains { $0.path.lowercased() == output.path.lowercased() }
                  && FileStamp(image) == source),
              let stamp = FileStamp(output), committed == nil || stamp == committed,
              try Self.digest(output) == after else { throw CocoaError(.fileReadUnknown) }
        if let before {
            let copy = original(directory)
            let staged = parent.appendingPathComponent(".\(UUID().uuidString)")
            defer { try? fm.removeItem(at: staged) }
            guard FileStamp(copy) != nil else { throw CocoaError(.fileReadCorruptFile) }
            try fm.copyItem(at: copy, to: staged)
            guard try Self.digest(staged) == before, FileStamp(output) == stamp else { throw CocoaError(.fileReadCorruptFile) }
            _ = try fm.replaceItemAt(output, withItemAt: staged)
        } else {
            guard output.pathExtension.lowercased() == "xmp", FileStamp(output) == stamp else { throw CocoaError(.fileWriteUnknown) }
            try fm.removeItem(at: output)
        }
        try? fm.moveItem(at: manifest(directory), to: manifest(directory).appendingPathExtension("restored"))
        guard let updated = current.refreshed() else { throw CocoaError(.fileReadUnknown) }
        return updated
    }
}
