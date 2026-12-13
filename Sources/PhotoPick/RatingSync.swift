import Foundation

struct RatingEdit: Sendable {
    let rating: PhotoRating
    let baseline: PhotoRating?
    var wasAbsent = false
}

enum RatingSyncChoice: String, CaseIterable, Identifiable, Sendable {
    case write, useFile, skip

    var id: Self { self }
    var title: String {
        switch self {
        case .write: "写入选片评分"
        case .useFile: "使用文件评分"
        case .skip: "跳过"
        }
    }
}

struct RatingSyncEntry: Identifiable, Sendable {
    let photo: Photo
    let fileRating: PhotoRating?
    let edit: RatingEdit
    let target: URL
    let watches: [RatingFileWatch]
    var issue: String?
    var relatedNames: Set<String> = []

    var id: Photo.ID { photo.id }
    var diskRating: PhotoRating? { fileRating }
    var conflict: Bool { issue == nil && edit.rating != diskRating && (edit.wasAbsent ? diskRating != nil : edit.baseline == nil || edit.baseline != diskRating) }
    var defaultChoice: RatingSyncChoice {
        if issue != nil { return .skip }
        if edit.rating == diskRating { return .useFile }
        return conflict ? .skip : .write
    }
}

struct RatingFileWatch: Sendable {
    struct Version: Equatable, Sendable {
        let fileNumber: UInt64?
        let fileSize: UInt64?
        let date: Date?
        let type: String?
    }

    let url: URL
    let version: Version?
    var isCurrent: Bool { Self.version(at: url) == version }

    init(_ url: URL) {
        self.url = url
        version = Self.version(at: url)
    }

    private static func version(at url: URL) -> Version? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return Version(
            fileNumber: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
            fileSize: (attributes[.size] as? NSNumber)?.uint64Value,
            date: attributes[.modificationDate] as? Date,
            type: (attributes[.type] as? FileAttributeType)?.rawValue
        )
    }
}

struct RatingSyncResult: Sendable {
    struct Applied: Sendable {
        let id: Photo.ID
        let rating: PhotoRating?
        let wroteFile: Bool
        let photo: Photo
    }
    var applied: [Applied] = []
    var failed: [String] = []
}

enum RatingSync {
    private static func inventory(_ directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == "xmp" || PhotoLibrary.isPhoto($0) }
    }

    private struct Directory {
        let companions: [String: PhotoRatingMetadata.Companions]
        let related: [String: Set<String>]

        init(_ urls: [URL]) {
            let siblings = urls.filter { $0.pathExtension.lowercased() != "xmp" }.map {
                Photo(url: $0, relativePath: $0.lastPathComponent, byteCount: nil, modified: nil)
            }
            companions = PhotoRatingMetadata.companions(for: siblings, sidecars: urls.filter { $0.pathExtension.lowercased() == "xmp" })
            var index: [String: Set<String>] = [:]
            for url in urls {
                let base = url.pathExtension.lowercased() == "xmp" ? url.deletingPathExtension() : url
                for key in [base.lastPathComponent, base.deletingPathExtension().lastPathComponent] {
                    index[key.lowercased(), default: []].insert(url.lastPathComponent)
                }
            }
            related = index
        }

        func names(_ photo: Photo) -> Set<String> {
            let stem = photo.url.deletingPathExtension().lastPathComponent.lowercased()
            return (related[stem] ?? []).union(related[photo.name.lowercased()] ?? [])
        }
    }

    static func companionIndex(_ directory: URL) throws -> [String: PhotoRatingMetadata.Companions] {
        try Directory(inventory(directory)).companions
    }

    // Enumerate sibling names once for each affected directory. Read metadata only for pending edits.
    static func prepare(photos: [Photo], edits: [Photo.ID: RatingEdit]) throws -> [RatingSyncEntry] {
        var result: [RatingSyncEntry] = []
        let grouped = Dictionary(grouping: photos.filter { edits[$0.id] != nil }) { $0.url.deletingLastPathComponent() }
        for (directory, batch) in grouped {
            try Task.checkCancellation()
            let urls = (try? inventory(directory)) ?? []
            let index = Directory(urls)
            for photo in batch {
                try Task.checkCancellation()
                guard let edit = edits[photo.id] else { continue }
                func blocked(_ issue: String) -> RatingSyncEntry {
                    RatingSyncEntry(photo: photo, fileRating: nil, edit: edit, target: photo.url, watches: [], issue: issue)
                }
                guard let files = index.companions[photo.name], let current = FileStamp(photo.url),
                      photo.url.resolvingSymlinksInPath().standardizedFileURL.path == photo.url.standardizedFileURL.path else {
                    result.append(blocked("照片已移动、缺失或不可读"))
                    continue
                }
                guard current == photo.stamp else {
                    result.append(blocked("照片已变化，请重新扫描"))
                    continue
                }
                guard !files.ambiguous, files.full == nil || files.short == nil, [files.full, files.short].compactMap({ $0 }).allSatisfy({ FileStamp($0) != nil }) else {
                    result.append(blocked("XMP 归属不明或不是普通文件"))
                    continue
                }
                let base = photo.url.deletingPathExtension()
                let target: URL
                if let existing = files.first {
                    target = existing
                } else if PhotoRatingMetadata.supportsEmbedding(photo.url) {
                    target = photo.url
                } else {
                    target = (files.acceptsShortName ? base : photo.url).appendingPathExtension("xmp")
                }
                let potentialCompanions = (files.acceptsShortName ? [photo.url, base] : [photo.url]).flatMap {
                    [$0.appendingPathExtension("xmp"), $0.appendingPathExtension("XMP")]
                }
                let candidates = Set([photo.url, target] + [files.full, files.short].compactMap { $0 } + potentialCompanions)
                let watches = candidates.map(RatingFileWatch.init)
                let fileRating = PhotoRatingMetadata.readRating(for: photo, companions: files)
                result.append(RatingSyncEntry(photo: photo, fileRating: fileRating, edit: edit,
                                              target: target, watches: watches, relatedNames: index.names(photo)))
            }
        }
        return result.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    static func apply(_ entries: [RatingSyncEntry], choices: [Photo.ID: RatingSyncChoice], folder: URL, backups: URL) -> RatingSyncResult {
        var result = RatingSyncResult()
        let backup = backups.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var checked: [URL: Directory] = [:]
        for entry in entries {
            if let issue = entry.issue {
                result.failed.append("\(entry.id)：\(issue)")
                continue
            }
            guard let choice = choices[entry.id], choice != .skip else { continue }
            do {
                let directory = entry.photo.url.deletingLastPathComponent()
                if checked[directory] == nil {
                    checked[directory] = try Directory(inventory(directory))
                }
                guard checked[directory]?.names(entry.photo) == entry.relatedNames else { throw changed }
                try checkVersions(entry)
                if choice == .write, entry.edit.rating != entry.diskRating {
                    try write(entry, folder: folder, backup: backup)
                    result.applied.append(.init(id: entry.id, rating: entry.edit.rating, wroteFile: true, photo: entry.photo.refreshed() ?? entry.photo))
                } else {
                    result.applied.append(.init(id: entry.id, rating: entry.fileRating, wroteFile: false, photo: entry.photo))
                }
            } catch {
                result.failed.append("\(entry.photo.relativePath)：\(error.localizedDescription)")
            }
        }
        return result
    }

    private static var changed: CocoaError {
        CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "文件已更新，请重新预览"])
    }

    private static func checkVersions(_ entry: RatingSyncEntry) throws {
        guard entry.photo.url.resolvingSymlinksInPath().standardizedFileURL.path == entry.photo.url.standardizedFileURL.path,
              FileStamp(entry.photo.url) == entry.photo.stamp, entry.watches.allSatisfy(\.isCurrent) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "文件已更新，请重新预览"])
        }
    }

    private static func write(_ entry: RatingSyncEntry, folder: URL, backup: URL) throws {
        let manager = FileManager.default
        let existing = entry.watches.first { $0.url == entry.target }?.version
        if let existing, existing.type != FileAttributeType.typeRegular.rawValue {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let staged = entry.target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        defer { try? manager.removeItem(at: staged) }
        if entry.target == entry.photo.url {
            guard PhotoRatingMetadata.writeEmbedded(entry.edit.rating, from: entry.photo.url, to: staged) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "此照片无法无损写入评分"])
            }
        } else {
            try PhotoRatingMetadata.writeSidecar(entry.edit.rating, merging: existing == nil ? nil : entry.target, to: staged)
            guard PhotoRatingMetadata.readSidecar(staged) == entry.edit.rating else { throw CocoaError(.fileWriteUnknown) }
        }
        var record = try BackupRecord.stage(entry, folder: folder, staged: staged, directory: backup, exists: existing != nil)
        try checkVersions(entry)
        if existing == nil {
            try manager.moveItem(at: staged, to: entry.target)
        } else {
            _ = try manager.replaceItemAt(entry.target, withItemAt: staged)
        }
        record.committed = FileStamp(entry.target)
        try? record.save(backup)
    }
}
