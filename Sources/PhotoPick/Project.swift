import CryptoKit
import Foundation

struct StudioError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct CatalogFilter: Codable, Equatable {
    var date = ""
    var camera = ""
    var lens = ""
    var focal = ""
    var iso = ""
    var delivery = "全部"
    var disk = "全部"

    func accepts(_ photo: Photo, pending: Bool, delivered: Bool, fileRating: PhotoRating?) -> Bool {
        func matches(_ term: String, _ value: String?) -> Bool {
            term.isEmpty || value?.localizedStandardContains(term) == true
        }
        guard matches(date, photo.info?.captureTime), matches(camera, photo.camera), matches(lens, photo.info?.lens),
            iso.isEmpty || (Int(iso) != nil && photo.info?.iso == Int(iso)),
            focal.isEmpty || (Double(focal) != nil && photo.info?.focalLength == Double(focal))
        else { return false }
        switch delivery {
        case "尚未导出": if delivered { return false }
        case "已交付": if !delivered { return false }
        case "待回写": if !pending { return false }
        default: break
        }
        switch disk {
        case "没有评分字段": return fileRating == nil
        case "显式零分": return fileRating == .unrated
        case "文件拒绝": return fileRating == .rejected
        default: return true
        }
    }
}

struct Album: Codable, Identifiable {
    var id = UUID()
    var name: String
    var rules: CatalogFilter
    var query: String
    var status: PhotoFilter
    var stars: RatingFilter
    var color: ColorLabel?
    var directory: String?
}

struct PassProgress: Codable {
    let stage: String
    let generation: UUID?
    let completed: Set<String>
    let skipped: Set<String>
}

struct SelectionPass: Codable {
    var generation: UUID? = UUID()
    var ids: Set<String>
    var reversed: Bool
    var reference: String?
    var focus: String?
    var skipped = Set<String>()
    var completed = Set<String>()
    var outdated = false
    // Missing marks identify a legacy pass that used the library's shared flags.
    var marks: [String: PickStatus]?
    var review: ReviewSession?
    var sourceStage: String?

    var keptIDs: Set<String> {
        Set(ids.filter { marks?[$0] == .keep && !skipped.contains($0) })
    }
}

struct Workflow: Codable {
    var albums: [Album] = []
    var passes: [String: SelectionPass] = [:]
    var stage: String?
    var delivered: [String: FileStamp] = [:]
    var failures: [String] = []
    var lastManifest: URL?
    static let stages = ["初筛", "复选", "精修", "交付"]

    var active: SelectionPass? { stage.flatMap { passes[$0] } }

    func predecessor(of stage: String) -> String? {
        guard let index = Self.stages.firstIndex(of: stage), index > 0 else { return nil }
        let previous = Self.stages[index - 1]
        return passes[previous] == nil ? nil : previous
    }

    // Keep dormant decisions while a photo is excluded so undoing an upstream edit
    // can restore downstream work. Only ids are in scope for display and export.
    mutating func updateDescendants(of stage: String, changed: Set<String>? = nil) {
        guard let index = Self.stages.firstIndex(of: stage) else { return }
        for next in Self.stages.dropFirst(index + 1) {
            guard let source = passes[next]?.sourceStage, let parent = passes[source] else {
                passes[next]?.outdated = true
                continue
            }
            var scopeChanged = false
            if let changed {
                for id in changed {
                    let eligible = parent.ids.contains(id) && parent.marks?[id] == .keep && !parent.skipped.contains(id)
                    guard eligible != (passes[next]?.ids.contains(id) == true) else { continue }
                    scopeChanged = true
                    if eligible { passes[next]?.ids.insert(id) }
                    else { passes[next]?.ids.remove(id) }
                }
            } else {
                let ids = parent.keptIDs
                scopeChanged = passes[next]?.ids != ids
                passes[next]?.ids = ids
            }
            if scopeChanged {
                // A paused scan has a frozen membership. Rebuild it on next use.
                passes[next]?.review?.ids = []
                passes[next]?.review?.unfinished = false
            }
        }
    }

    mutating func migratePasses(marks: [String: PickStatus], review: ReviewSession) {
        for key in Array(passes.keys) {
            guard var pass = passes[key], pass.marks == nil else { continue }
            // A global flag alone is not evidence that this round reviewed the file.
            pass.marks = marks.filter { pass.ids.contains($0.key) && pass.completed.contains($0.key) }
            var own = ReviewSession()
            own.actions = review.actions?.filter { $0.pass?.stage == key && $0.pass?.generation == pass.generation }
            pass.review = own
            passes[key] = pass
        }
        if let stage, passes[stage] == nil { self.stage = nil }
    }
}

struct Project: Codable {
    var name: String
    var sources: [URL]
    var volumes: [String]
    var budgetMB = 512
    var prefixes: [String]
    var created = Date()
    var shootDate: String?
    init(name: String, roots: [URL]) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !roots.isEmpty else { throw StudioError("请填写项目名称，至少选择一个目录。") }
        self.name = clean
        sources = roots.map { $0.resolvingSymlinksInPath().standardizedFileURL }
        for (i, root) in sources.enumerated() {
            guard !sources.prefix(i).contains(where: { FileProof.overlap($0, root) }) else {
                throw StudioError("来源目录重复或互相包含。")
            }
        }
        volumes = sources.map(Self.volume)
        prefixes = sources.enumerated().map { "\($0.offset + 1)_\($0.element.lastPathComponent)" }
    }

    static func volume(_ url: URL) -> String {
        let info = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeURLForRemountingKey])
        if let uuid = info?.volumeUUIDString { return uuid }
        return info?.volumeURLForRemounting?.host ?? ""
    }
    static func remote(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRemovableKey])
        return v?.volumeIsLocal != true || v?.volumeIsInternal != true || v?.volumeIsRemovable == true
    }

    func scan(cache: URL, excluding: Set<String>, progressive: Bool = false) throws -> ScanResult {
        var photos: [Photo] = []
        var scores: [String: PhotoRating] = [:]
        var sidecars: [URL] = []
        var unreadable = 0
        var initialCount: Int?
        for (i, root) in sources.enumerated() {
            try Task.checkCancellation()
            guard volumes.indices.contains(i), prefixes.indices.contains(i),
                volumes[i] == Self.volume(root), root.resolvingSymlinksInPath().path == root.path
            else {
                throw StudioError("来源卷身份变化，请核对并重新定位。")
            }
            let result = try PhotoLibrary.scan(
                root, excluding: excluding, cacheURL: DiskCache.file(cache, folder: root, kind: "ratings4"),
                progressive: progressive)
            if let first = result.initialCount, initialCount == nil { initialCount = photos.count + first }
            for var photo in result.photos {
                let old = photo.id
                photo.relativePath = prefixes[i] + "/" + old
                scores[photo.id] = result.ratings[old]
                photos.append(photo)
            }
            sidecars += result.sidecars
            unreadable += result.unreadableCount
        }
        return ScanResult(
            photos: photos, unreadableCount: unreadable, ratings: scores, sidecars: sidecars,
            folders: Dictionary(grouping: photos, by: \.subfolder).mapValues(\.count), initialCount: initialCount)
    }
}

enum FileProof {
    static func overlap(_ a: URL, _ b: URL) -> Bool {
        let x = a.resolvingSymlinksInPath().standardizedFileURL.pathComponents.map { $0.lowercased() }
        let y = b.resolvingSymlinksInPath().standardizedFileURL.pathComponents.map { $0.lowercased() }
        return x.starts(with: y) || y.starts(with: x)
    }

    static func digest(_ url: URL) throws -> String {
        guard let stamp = FileStamp(url),
            url.resolvingSymlinksInPath().standardizedFileURL.path == url.standardizedFileURL.path
        else {
            throw StudioError("文件不是可读取的普通文件或路径已变更。")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard FileStamp(url) == stamp else { throw StudioError("校验时文件已变化。") }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct OfflineIndex: Codable {
    var result: ScanResult
    var proofs: [String: String]
    var count: Int
    static func build(_ result: ScanResult, directory: URL, limit: Int, progress: @Sendable (Int) async -> Void)
        async throws -> Self
    {
        let store = ThumbnailStore(directory: directory, limit: limit)
        store.enforceLimit()
        var proofs: [String: String] = [:]
        for (i, photo) in result.photos.enumerated() {
            try Task.checkCancellation()
            guard let stamp = photo.stamp, FileStamp(photo.url) == stamp else { throw StudioError("文件有变化，请重新扫描后再准备离线预览。") }
            proofs[photo.id] = try FileProof.digest(photo.url)
            if !store.contains(photo.previewKey) {
                autoreleasepool { store.put(PhotoPreview.decode(photo.url, maximumPixelSize: 1280), for: photo.previewKey) }
            }
            if i % 10 == 0 { await progress(i + 1) }
        }
        let n = result.photos.filter { store.contains($0.previewKey) }.count
        let index = Self(result: result, proofs: proofs, count: n)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(index).write(
            to: directory.appendingPathComponent("catalog.plist"), options: .atomic)
        return index
    }

    static func load(_ directory: URL) throws -> Self {
        try PropertyListDecoder().decode(
            Self.self, from: Data(contentsOf: directory.appendingPathComponent("catalog.plist")))
    }
    func offline(at directory: URL) -> ScanResult {
        var photos = result.photos
        for i in photos.indices { photos[i].offlineCache = directory }
        return ScanResult(
            photos: photos, unreadableCount: result.unreadableCount, ratings: result.ratings, sidecars: [],
            folders: result.folders)
    }
    func verify(_ fresh: ScanResult) throws {
        let map = Dictionary(uniqueKeysWithValues: fresh.photos.map { ($0.id, $0) })
        for (id, digest) in proofs {
            guard let photo = map[id], try FileProof.digest(photo.url) == digest else {
                throw StudioError("重新定位失败，\(id) 缺失或内容不相同。")
            }
        }
    }
}
