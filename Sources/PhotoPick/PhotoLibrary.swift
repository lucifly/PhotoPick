import AppKit
import ImageIO
import UniformTypeIdentifiers

enum PickStatus: String, Codable, CaseIterable, Identifiable {
    case pending, keep, reject

    var id: Self { self }

    var title: String {
        switch self {
        case .pending: "未筛选"
        case .keep: "保留"
        case .reject: "淘汰"
        }
    }

    var symbol: String {
        switch self {
        case .pending: "circle.dashed"
        case .keep: "checkmark"
        case .reject: "xmark"
        }
    }
}

enum PhotoFilter: String, Codable, CaseIterable, Identifiable {
    case all, pending, keep, reject

    var id: Self { self }
    var status: PickStatus? { PickStatus(rawValue: rawValue) }
    var title: String { status?.title ?? "全部照片" }
    var symbol: String { status?.symbol ?? "photo.stack" }
}

enum PhotoRating: Int, Codable, CaseIterable, Sendable {
    case rejected = -1
    case unrated = 0, one, two, three, four, five

    static let stars = allCases.filter { $0.rawValue > 0 }
    var title: String { self == .rejected ? "文件拒绝（−1）" : self == .unrated ? "未评分" : "\(rawValue) 星" }
}

enum RatingFilter: Hashable, Codable {
    case all, unrated, exact(PhotoRating), atLeast(PhotoRating)

    var title: String {
        switch self {
        case .all: "全部评分"
        case .unrated: "未评分"
        case .exact(let rating): rating.title
        case .atLeast(let rating): "\(rating.title)及以上"
        }
    }

    func includes(_ rating: PhotoRating) -> Bool {
        switch self {
        case .all: true
        case .unrated: rating == .unrated
        case .exact(let value): rating == value
        case .atLeast(let minimum): rating.rawValue >= minimum.rawValue
        }
    }
}

struct Photo: Identifiable, Sendable, Codable {
    let url: URL
    var relativePath: String
    let byteCount: Int64?
    let modified: Date?

    var info: PhotoInformation?
    var offlineCache: URL?
    // Only assigned after a verified, app-owned metadata change. Pixel caches always use the actual stamp.
    var reviewIdentity: String?
    var camera: String?
    var aspect: Double = 1.5
    var stamp: FileStamp?
    var id: String { relativePath }

    func refreshed() -> Photo? {
        guard let current = FileStamp(url) else { return nil }
        let time = Date(timeIntervalSince1970: Double(current.modified) + Double(current.modifiedNS) / 1e9)
        return Photo(url: url, relativePath: id, byteCount: current.bytes, modified: time, info: info, camera: camera, aspect: aspect, stamp: current)
    }
    var name: String { url.lastPathComponent }
    var format: String { url.pathExtension.uppercased() }
    var previewKey: String { (offlineCache == nil ? "" : "offline|") + cacheKey }
    var cacheKey: String { "\(stamp?.key ?? "")|\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)|\(byteCount ?? 0)" }
    var subfolder: String {
        (relativePath as NSString).deletingLastPathComponent
    }
}

struct ScanResult: Sendable, Codable {
    let photos: [Photo]
    let unreadableCount: Int
    let ratings: [Photo.ID: PhotoRating]
    let sidecars: [URL]
    let folders: [String: Int]
    var initialCount: Int? = nil
}

struct ExportResult: Sendable {
    var folder: URL
    var manifest: URL?
    var verified = Set<String>()
    var copiedCount = 0
    var failures: [String] = []
    var ratedCount = 0
    var sidecarRatingCount = 0
    var sidecarCount = 0
    var ratingFailures: [String] = []
}

enum PhotoLibrary {
    private static let resourceKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey
    ]
    private static let imageExtensions = Set([
        "jpg", "jpeg", "jpe", "heic", "heif", "png", "tif", "tiff", "webp", "gif", "bmp",
        "avif"
    ])
    private static let rawExtensions = Set([
        "dng", "cr2", "cr3", "nef", "nrw", "arw", "raf", "orf", "rw2", "pef", "srw",
        "3fr", "iiq", "rwl", "raw"
    ])

    static func isRaw(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return false }
        return rawExtensions.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .rawImage) == true
    }

    static func isPhoto(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased()) || isRaw(url)
    }

    static func scan(_ folder: URL, excluding exportedFolders: Set<String> = [], cacheURL: URL? = nil, progressive: Bool = false) throws -> ScanResult {
        let manager = FileManager.default
        // Surface permissions and missing-folder errors before traversing descendants.
        _ = try manager.contentsOfDirectory(atPath: folder.path)
        var unreadableCount = 0
        let enumerator = manager.enumerator(
            at: folder,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in
                unreadableCount += 1
                return true
            }
        )
        let baseParts = folder.standardizedFileURL.pathComponents.count
        var photos: [Photo] = []
        var sidecars: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            try Task.checkCancellation()
            if !exportedFolders.isEmpty, url.hasDirectoryPath,
               exportedFolders.contains(url.resolvingSymlinksInPath().standardizedFileURL.path) {
                enumerator?.skipDescendants()
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard ext == "xmp" || imageExtensions.contains(ext) || isRaw(url) else {
                continue
            }
            guard let values = try? url.resourceValues(forKeys: resourceKeys) else {
                unreadableCount += 1
                continue
            }
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            if ext == "xmp" {
                sidecars.append(url)
                continue
            }
            let path = url.standardizedFileURL.pathComponents.dropFirst(baseParts).joined(separator: "/")
            photos.append(Photo(
                url: url,
                relativePath: path,
                byteCount: values.fileSize.map(Int64.init),
                modified: values.contentModificationDate, stamp: FileStamp(url)
            ))
        }
        photos.sort {
            let firstInRoot = $0.subfolder.isEmpty
            let secondInRoot = $1.subfolder.isEmpty
            if firstInRoot != secondInRoot { return firstInRoot }
            let comparison = $0.relativePath.localizedStandardCompare($1.relativePath)
            if comparison == .orderedSame { return $0.relativePath < $1.relativePath }
            return comparison == .orderedAscending
        }
        // RAW metadata is substantially slower. Make one screen usable before filling the catalog.
        let limit = progressive && photos.count > 400
            ? (photos.prefix(96).contains { isRaw($0.url) } ? 32 : 96) : nil
        let ratings = PhotoRatingMetadata.readRatings(for: &photos, sidecars: sidecars, cacheURL: cacheURL,limit: limit)
        try Task.checkCancellation()
        return ScanResult(photos: photos, unreadableCount: unreadableCount, ratings: ratings, sidecars: sidecars, folders: Dictionary(grouping: photos, by: \.subfolder).mapValues(\.count),initialCount:limit)
    }

    static func export(
        _ photos: [Photo], from source: URL, to destination: URL, folderLabel: String,
        ratings: [Photo.ID: PhotoRating] = [:], sourceSidecars: [Photo.ID: URL]? = nil, edited: Set<Photo.ID>? = nil, versions: [Photo.ID: FileStamp] = [:],
        embedJPEG: Bool = false
    ) throws -> ExportResult {
        let manager = FileManager.default
        var suffix = 1
        for photo in photos { try DeliveryManifest.validate(photo.relativePath) }
        let basename = source.path == "/" ? folderLabel : "\(source.lastPathComponent) - \(folderLabel)"
        guard !basename.contains("/"), basename != ".", basename != "..", !basename.isEmpty else {
            throw StudioError("交付目录名称无效。")
        }
        let staging = destination.appendingPathComponent(".photopick-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        let output = staging.appendingPathComponent("work", isDirectory: true)
        let ready = staging.appendingPathComponent("ready", isDirectory: true)
        try manager.createDirectory(at: output, withIntermediateDirectories: false)
        try manager.createDirectory(at: ready, withIntermediateDirectories: false)

        let entries = photos.map {
            (photo: $0, target: output.appendingPathComponent($0.relativePath, isDirectory: false), raw: isRaw($0.url))
        }
        let fullNames = Set(entries.map { $0.target.appendingPathExtension("xmp").path.lowercased() })
        let stemCounts = Dictionary(grouping: entries) {
            $0.target.deletingPathExtension().appendingPathExtension("xmp").path.lowercased()
        }
        let rawSidecarNames = Set(entries.filter(\.raw).map {
            $0.target.deletingPathExtension().appendingPathExtension("xmp").path.lowercased()
        })
        var photoDirectories: Set<String> = []
        for entry in entries {
            var directory = entry.target.deletingLastPathComponent()
            while directory.path != output.path, photoDirectories.insert(directory.path.lowercased()).inserted {
                directory.deleteLastPathComponent()
            }
        }
        var result = ExportResult(folder: output)
        var written = [String:URL]()
        var embedded = Set<String>()
        for (photo, target, raw) in entries {
            let rating = ratings[photo.id]
            let original = sourceSidecars == nil ? PhotoRatingMetadata.sidecar(for: photo.url, isRaw: raw) : sourceSidecars?[photo.id]
            let preserve = edited?.contains(photo.id) == false || rating == nil
            do {
                if let expected = photo.stamp, FileStamp(photo.url) != expected { throw CocoaError(.fileReadUnknown) }
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !preserve, original == nil, !raw, let rating, PhotoRatingMetadata.writeEmbedded(rating, from: photo.url, to: target) {
                    embedded.insert(photo.id)
                    continue
                }
                if embedJPEG, original != nil, ["jpg", "jpeg", "jpe"].contains(photo.url.pathExtension.lowercased()), let rating {
                    // Preserve the XMP (including edits) as well as adding a rating to the JPEG copy.
                    guard PhotoRatingMetadata.writeEmbedded(rating, from: photo.url, to: target) else {
                        throw StudioError("JPEG 副本内嵌评分未通过校验")
                    }
                    embedded.insert(photo.id)
                } else {
                    try manager.copyItem(at: photo.url, to: target)
                }
            } catch {
                result.failures.append(photo.relativePath)
                continue
            }

            guard original != nil || (!preserve && rating != nil) else { continue }
            let sidecar = target.deletingPathExtension().appendingPathExtension("xmp")
            let shortPath = sidecar.path.lowercased()
            let siblings = stemCounts[shortPath] ?? []
            let shortNameAvailable = (raw ? siblings.filter(\.raw).count == 1 : siblings.count == 1 && !rawSidecarNames.contains(shortPath))
                && !fullNames.contains(shortPath)
                && !photoDirectories.contains(shortPath)
                && !manager.fileExists(atPath: sidecar.path)
            let destination = shortNameAvailable ? sidecar : target.appendingPathExtension("xmp")
            do {
                if let original, let expected = versions[photo.id], FileStamp(original) != expected {
                    throw CocoaError(.fileReadUnknown)
                }
                guard !photoDirectories.contains(destination.path.lowercased()),
                      !manager.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
                if preserve, let original {
                    try manager.copyItem(at: original, to: destination)
                } else if let rating {
                    try PhotoRatingMetadata.writeSidecar(rating, merging: original, to: destination)
                }
                written[photo.id] = destination
            } catch {
                result.ratingFailures.append(photo.relativePath)
            }
        }
        var receipt = DeliveryManifest()
        let copyFailures = Set(result.failures)
        let metadataFailures = Set(result.ratingFailures)
        for (photo,target,_) in entries {
            if copyFailures.contains(photo.id) { receipt.failures.append(.copy); continue }
            if metadataFailures.contains(photo.id) { receipt.failures.append(.metadata); continue }
            do {
                let digest = try FileProof.digest(target)
                if !embedded.contains(photo.id), try FileProof.digest(photo.url) != digest { throw StudioError("原片摘要不一致") }
                if let version = photo.stamp, FileStamp(photo.url) != version { throw StudioError("原片已经变化") }
                let expected = ratings[photo.id]
                if embedded.contains(photo.id), let expected {
                    guard PhotoRatingMetadata.readEmbedded(target) == expected else {
                        throw StudioError("导出副本内嵌评分不一致")
                    }
                }
                var sideDigest: String?
                if let side = written[photo.id] {
                    let sourceURL = sourceSidecars?[photo.id]
                    if let sourceURL, let version = versions[photo.id], FileStamp(sourceURL) != version { throw StudioError("XMP 已变化") }
                    let sideHash = try FileProof.digest(side)
                    if let sourceURL, edited?.contains(photo.id) == false, try FileProof.digest(sourceURL) != sideHash { throw StudioError("XMP 校验失败") }
                    if let expected, edited?.contains(photo.id) != false, PhotoRatingMetadata.readSidecar(side) != expected { throw StudioError("评分校验失败") }
                    sideDigest = sideHash
                }
                try receipt.record(target, in: output, digest: digest,
                                   kind: embedded.contains(photo.id) ? .embeddedRating : .original, rating: expected)
                if let side = written[photo.id], let sideDigest {
                    try receipt.record(side, in: output, digest: sideDigest, kind: .xmp)
                    result.sidecarCount += 1
                    if expected != nil { result.sidecarRatingCount += 1 }
                }
                result.verified.insert(photo.id)
                result.copiedCount += 1
                if expected != nil { result.ratedCount += 1 }
            } catch {
                result.failures.append(photo.id)
                receipt.failures.append(.verification)
            }
        }
        // Only manifest entries reach the deliverable. A move or manifest failure
        // leaves the entire unpublished batch in our temporary directory.
        for entry in receipt.entries {
            let target = ready.appendingPathComponent(entry.path)
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: output.appendingPathComponent(entry.path), to: target)
        }
        try receipt.save(to: ready.appendingPathComponent("交付清单.json"))
        while true {
            let name = suffix == 1 ? basename : "\(basename) \(suffix)"
            let candidate = destination.appendingPathComponent(name, isDirectory: true)
            do {
                try manager.moveItem(at: ready, to: candidate)
                result.folder = candidate
                result.manifest = candidate.appendingPathComponent("交付清单.json")
                break
            } catch CocoaError.fileWriteFileExists {
                suffix += 1
            }
        }
        return result
    }
}

struct FolderRecord: Codable {
    var marks: [String: PickStatus] = [:]
    var selectedID: String?
    var ratings: [Photo.ID: Int]?
    var identities: [Photo.ID: FileStamp]?
    var labels: [Photo.ID: ColorLabel]?
    var ratingBaselines: [Photo.ID: Int]?
    var absentRatings: Set<String>?
    var workflow: Workflow?
    var review: ReviewSession?
    var recovery: [Photo.ID: ProgressRecovery]?
}

struct PhotoJournal: Codable {
    var lastFolderPath: String?
    var folders: [String: FolderRecord] = [:]
    var exportedFolderPaths: Set<String>?
    var autoLocal: Bool?
    var autoSources: Set<String>?
    var recent: [String]?
    var projects: [String: Project]?
    var format: Int?

    static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("PhotoPick", isDirectory: true)
            .appendingPathComponent("Library.json")
    }

    static func read(from url: URL) throws -> PhotoJournal {
        do {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return Self()
        }
    }

    func write(to url: URL) throws {
        let data = try JSONEncoder().encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

struct PreviewData: Sendable {
    let image: CGImage?
    let width: Int?
    let height: Int?

    var originalSize: CGSize? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    var rasterPixels: Int { image.map { max($0.width, $0.height) } ?? 0 }
}

enum PhotoPreview {
    static func detailPixelLimit(for size: CGSize?) -> Int {
        // Bound the decoded bitmap even for very large or wide sources.
        let budget: CGFloat = 56_000_000
        guard let size else { return Int(sqrt(budget)) }
        let scale = min(1, sqrt(budget / (size.width * size.height)))
        return max(1, min(12_000, Int((max(size.width, size.height) * scale).rounded(.down))))
    }

    private final class Loader: @unchecked Sendable {
        private struct Job {
            let operation: BlockOperation
            var clients: [UUID: CheckedContinuation<PreviewData?, Never>]
        }
        private let lock = NSLock()
        private var active: [String: Job] = [:]

        func request(key: String, photo: Photo, pixels: Int, embedded: Bool, prefetch: Bool) async -> PreviewData? {
            let id = UUID()
            let priority: Operation.QueuePriority = prefetch ? .low : pixels > 1280 ? .high : .normal
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    lock.withLock {
                        guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                        if let job = active[key] {
                            active[key]?.clients[id] = continuation
                            if priority.rawValue > job.operation.queuePriority.rawValue { job.operation.queuePriority = priority }
                            return
                        }
                        let operation = BlockOperation { [self] in
                            let value = autoreleasepool { fetch(key, photo: photo, pixels: pixels, embedded: embedded) }
                            let job = lock.withLock { active.removeValue(forKey: key) }
                            job?.clients.values.forEach { $0.resume(returning: value) }
                        }
                        operation.queuePriority = priority
                        active[key] = Job(operation: operation, clients: [id: continuation])
                        queue.addOperation(operation)
                    }
                }
            } onCancel: { [self] in
                let client = lock.withLock { active[key]?.clients.removeValue(forKey: id) }
                client?.resume(returning: nil)
            }
        }

        private func fetch(_ key: String, photo: Photo, pixels: Int, embedded: Bool) -> PreviewData? {
            guard lock.withLock({ active[key]?.clients.isEmpty == false }) else { return nil }
            if let cached = cache.object(forKey: key as NSString) { return cached.data }
            let disk = embedded && pixels <= 1280 && photo.stamp != nil
            let hit = disk ? ThumbnailStore.shared.read(key) : nil
            var result = hit ?? decode(photo.url, maximumPixelSize: pixels, preferEmbedded: embedded)
            if disk && hit == nil && result.rasterPixels < min(pixels, 500),
               let size = result.originalSize, max(size.width, size.height) > CGFloat(result.rasterPixels) {
                let upgrade = decode(photo.url, maximumPixelSize: pixels, preferEmbedded: false)
                if upgrade.rasterPixels > result.rasterPixels { result = upgrade }
            }
            if let image = result.image {
                cache.setObject(CachedPreview(result), forKey: key as NSString, cost: image.bytesPerRow * image.height)
                if disk && hit == nil { ThumbnailStore.shared.put(result, for: key) }
            }
            return result
        }
    }
    private static let loader = Loader()

    private final class CachedPreview {
        let data: PreviewData
        init(_ data: PreviewData) { self.data = data }
    }

    private static let cache: NSCache<NSString, CachedPreview> = {
        let cache = NSCache<NSString, CachedPreview>()
        cache.totalCostLimit = 128 * 1024 * 1024
        cache.countLimit = 600
        return cache
    }()

    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "PhotoPick.preview"
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func load(_ photo: Photo, maximumPixelSize: Int, preferEmbedded: Bool = true, prefetch: Bool = false) async -> PreviewData? {
        if let directory = photo.offlineCache {
            return await Task.detached(priority: .utility) {
                ThumbnailStore(directory: directory).read(photo.cacheKey) ?? PreviewData(image:nil,width:nil,height:nil)
            }.value
        }
        let key = "\(photo.previewKey)|\(maximumPixelSize)|\(preferEmbedded)"
        if let cached = cache.object(forKey: key as NSString) { return cached.data }
        return await loader.request(key: key, photo: photo, pixels: maximumPixelSize, embedded: preferEmbedded, prefetch: prefetch)
    }

    static func decode(_ url: URL, maximumPixelSize: Int, preferEmbedded: Bool = true) -> PreviewData {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary) else {
            return PreviewData(image: nil, width: nil, height: nil)
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let (width, height) = PhotoInformation.dimensions(in: properties)
        var options: [CFString: Any] = [
            (preferEmbedded ? kCGImageSourceCreateThumbnailFromImageIfAbsent : kCGImageSourceCreateThumbnailFromImageAlways): true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        var image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        if image == nil && !preferEmbedded {
            options[kCGImageSourceCreateThumbnailFromImageAlways] = nil
            options[kCGImageSourceCreateThumbnailFromImageIfAbsent] = true
            image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        }
        return PreviewData(image: image, width: width, height: height)
    }
}
