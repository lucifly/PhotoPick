import Foundation

struct TransferEntry: Codable, Identifiable {
    let source: URL
    let destination: URL
    var digest: String
    var result: String
    var id: String { destination.path }
}
struct TransferReceipt: Codable {
    var date = Date()
    var entries = [TransferEntry]()
    var failures = [String]()
    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

struct DirectoryProof: Sendable, Equatable {
    let device: Int32
    let inode: UInt64
    let birth: Int
    init(_ url: URL) throws {
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR else { throw StudioError("目标目录不可用。") }
        device = s.st_dev
        inode = s.st_ino
        birth = s.st_birthtimespec.tv_sec
    }
}

struct TransferPlan: Sendable {
    struct File: Identifiable, Sendable {
        let source: URL
        let name: String
        let stamp: FileStamp
        let digest: String
        var id: String { source.path }
    }
    let source: URL
    let roots: [URL]
    let destinations: [DirectoryProof]
    let files: [File]
    let duplicates: [String]
    let conflicts: [String]
    let capacity: [Int64?]
    var bytes: Int64 { files.reduce(0) { $0 + $1.stamp.bytes } }

    static func plan(source: URL, main: URL, backup: URL?, prefix: String) throws -> Self {
        let root = source.resolvingSymlinksInPath().standardizedFileURL
        let outputs = ([main] + [backup].compactMap { $0 }).map { $0.resolvingSymlinksInPath().standardizedFileURL }
        guard !prefix.contains("/"), !prefix.contains(":"), prefix.count < 100 else {
            throw StudioError("前缀不能包含路径分隔符且须少于 100 字。")
        }
        guard outputs.allSatisfy({ !FileProof.overlap($0, root) }),
            outputs.count == 1 || !FileProof.overlap(outputs[0], outputs[1])
        else { throw StudioError("来源、主目录、备份目录不能相同或互相包含。") }
        let destinations = try outputs.map(DirectoryProof.init)
        let scan = try PhotoLibrary.scan(root)
        guard scan.unreadableCount == 0, !scan.photos.isEmpty else { throw StudioError("没有找到照片或部分目录不可读，请检查权限。") }
        let base = root.pathComponents.count
        let groups = Dictionary(grouping: scan.photos) { $0.url.deletingPathExtension().path.lowercased() }
        var files = [File]()
        var duplicate = [String]()
        var conflicts = [String]()
        var known = Set<String>()
        var targets = Set<String>()
        var assigned = Set<URL>()
        let companions = PhotoRatingMetadata.companions(for: scan.photos, sidecars: scan.sidecars)
        for key in groups.keys.sorted() {
            try Task.checkCancellation()
            let group = groups[key]!
            var candidates = [File]()
            for photo in group {
                let side = companions[photo.id]
                if side?.ambiguous == true { conflicts.append("XMP 归属不明 · " + photo.id) }
                let related = [side?.full, side?.short].compactMap { $0 }.filter { assigned.insert($0).inserted }
                for url in [photo.url] + related {
                    let pieces = url.pathComponents.dropFirst(base).dropLast()
                    let name = (Array(pieces) + [prefix + url.lastPathComponent]).joined(separator: "/")
                    guard let stamp = FileStamp(url) else { throw StudioError("文件已变动。") }
                    candidates.append(File(source: url, name: name, stamp: stamp, digest: try FileProof.digest(url)))
                }
            }
            let signature = candidates.map {
                String($0.source.lastPathComponent.dropFirst(group[0].url.deletingPathExtension().lastPathComponent.count))
                    .lowercased() + ":" + $0.digest
            }.sorted().joined(separator: "|")
            if !known.insert(signature).inserted {
                duplicate += candidates.map(\.name)
                continue
            }
            for file in candidates {
                if !targets.insert(file.name.lowercased()).inserted { conflicts.append("命名冲突 · " + file.name) }
                for output in outputs {
                    let dest = output.appendingPathComponent(file.name)
                    if dest.resolvingSymlinksInPath().standardizedFileURL.path != dest.standardizedFileURL.path
                        || (FileManager.default.fileExists(atPath: dest.path)
                            && (try? FileProof.digest(dest)) != file.digest)
                    {
                        conflicts.append("同名不同内容或路径异常 · " + dest.path)
                    }
                }
            }
            files += candidates
        }
        for url in scan.sidecars where !assigned.contains(url) { conflicts.append("未匹配的 XMP · " + url.lastPathComponent) }
        let capacity = outputs.map {
            (try? $0.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity).map(Int64.init)
        }
        return Self(
            source: root, roots: outputs, destinations: destinations, files: files, duplicates: duplicate,
            conflicts: conflicts, capacity: capacity)
    }

    func run(
        log: URL, copy: @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
        progress: @Sendable (Int) async -> Void = { _ in }
    ) async throws -> TransferReceipt {
        guard conflicts.isEmpty else { throw StudioError("请先处理冲突。") }
        var receipt = TransferReceipt()
        try receipt.save(to: log)
        let manager = FileManager.default
        for file in files {
            for (index, root) in roots.enumerated() {
                if Task.isCancelled {
                    receipt.failures.append("已暂停，可按原计划重试")
                    try receipt.save(to: log)
                    return receipt
                }
                let target = root.appendingPathComponent(file.name)
                var entry = TransferEntry(source: file.source, destination: target, digest: file.digest, result: "")
                do {
                    guard FileStamp(file.source) == file.stamp, (try? DirectoryProof(root)) == destinations[index],
                        root.resolvingSymlinksInPath().path == root.path,
                        manager.fileExists(atPath: root.path),
                        target.resolvingSymlinksInPath().standardizedFileURL.path == target.standardizedFileURL.path
                    else {
                        throw StudioError("源文件变化、目标未连接或路径不安全")
                    }
                    if manager.fileExists(atPath: target.path) {
                        guard try FileProof.digest(target) == file.digest else { throw StudioError("同名文件内容不同，未覆盖") }
                        entry.result = "已存在且校验一致"
                    } else {
                        let directory = target.deletingLastPathComponent()
                        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                        let stage = directory.appendingPathComponent(".photopick-\(UUID())")
                        defer { try? manager.removeItem(at: stage) }
                        try copy(file.source, stage)
                        guard FileStamp(file.source) == file.stamp, try FileProof.digest(stage) == file.digest,
                            (try? DirectoryProof(root)) == destinations[index],
                            directory.resolvingSymlinksInPath().standardizedFileURL.path
                                == directory.standardizedFileURL.path
                        else {
                            throw StudioError("复制校验失败")
                        }
                        try manager.moveItem(at: stage, to: target)
                        entry.result = "复制并校验"
                    }
                } catch {
                    entry.result = "失败 · \(error.localizedDescription)"
                    receipt.failures.append(target.path + " · " + entry.result)
                }
                receipt.entries.append(entry)
                if receipt.entries.count % 40 == 0 { try receipt.save(to: log) }
                await progress(receipt.entries.count)
            }
        }
        try receipt.save(to: log)
        return receipt
    }
}

struct RecyclePlan: Sendable {
    struct Entry: Sendable {
        let url: URL
        let stamp: FileStamp
    }
    let entries: [Entry]
    let related: [String]
    let sources: [Photo]
    static func make(_ photos: [Photo]) throws -> Self {
        let fm = FileManager.default
        var list: [Entry] = []
        var related = Set<String>()
        let chosen = Set(photos.map(\.url))
        for (directory, group) in Dictionary(grouping: photos, by: { $0.url.deletingLastPathComponent() }) {
            let index = try RatingSync.companionIndex(directory)
            let volume = try directory.resourceValues(forKeys: [
                .volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeIsInternalKey, .volumeUUIDStringKey,
            ])
            guard volume.volumeIsLocal == true, volume.volumeIsReadOnly == false, volume.volumeIsInternal == true,
                let uuid = volume.volumeUUIDString,
                let trash = try? fm.url(
                    for: .trashDirectory, in: .userDomainMask, appropriateFor: directory, create: false),
                try trash.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString == uuid,
                fm.isWritableFile(atPath: trash.path)
            else { throw StudioError("所在卷无法安全移至废纸篓。") }
            let siblings = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter(
                PhotoLibrary.isPhoto)
            for photo in group {
                let peers = siblings.filter {
                    $0.deletingPathExtension().path.lowercased() == photo.url.deletingPathExtension().path.lowercased()
                        && !chosen.contains($0)
                }
                related.formUnion(peers.map(\.path))
                guard let side = index[photo.name], !side.ambiguous, photo.stamp == FileStamp(photo.url) else {
                    throw StudioError("照片或 XMP 有变化，请重新扫描。")
                }
                if !peers.isEmpty, side.short != nil { throw StudioError("存在同名配对与短名 XMP，单独移走原片会改变评分归属。请先在 Finder 核对。") }
                for file in [photo.url] + [side.full, peers.isEmpty ? side.short : nil].compactMap({ $0 }) {
                    guard let stamp = FileStamp(file),
                        file.resolvingSymlinksInPath().standardizedFileURL.path == file.standardizedFileURL.path
                    else { throw StudioError("不支持此文件路径。") }
                    list.append(Entry(url: file, stamp: stamp))
                }
            }
        }
        return Self(entries: list.sorted { $0.url.path < $1.url.path }, related: related.sorted(), sources: photos)
    }

    func recycle(receipt: URL) throws -> TransferReceipt {
        let fresh = try Self.make(sources)
        guard fresh.entries.map(\.url) == entries.map(\.url), fresh.entries.map(\.stamp) == entries.map(\.stamp),
            related == fresh.related
        else { throw StudioError("文件清单已变化，请重新核对。") }
        var log = TransferReceipt()
        try log.save(to: receipt)
        for item in entries {
            do {
                let digest = try FileProof.digest(item.url)
                guard FileStamp(item.url) == item.stamp else { throw StudioError("文件已变动") }
                log.entries.append(TransferEntry(source: item.url, destination: item.url, digest: digest, result: "待移入废纸篓"))
                try log.save(to: receipt)
                var result: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &result)
                guard let destination = result as URL? else { throw StudioError("请在 Finder 的废纸篓中还原。") }
                log.entries[log.entries.count - 1] = TransferEntry(
                    source: item.url, destination: destination, digest: digest, result: "已移入废纸篓")
                try log.save(to: receipt)
            } catch {
                log.failures.append(item.url.path + " · " + error.localizedDescription)
                break
            }
        }
        try log.save(to: receipt)
        return log
    }
}
