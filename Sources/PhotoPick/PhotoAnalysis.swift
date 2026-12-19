import CoreGraphics
import CryptoKit
import Foundation
import Vision

enum ReviewKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case duplicates, similar, composition, palette, burst, blur, portrait, exposure

    static let similarityTabs: [Self] = [.similar, .composition, .palette]
    static let categories: [Self] = [.duplicates, .similar, .burst, .blur, .portrait, .exposure]
    var isSimilarity: Bool { Self.similarityTabs.contains(self) }

    var id: Self { self }

    var title: String {
        switch self {
        case .duplicates: "重复"
        case .similar: "画面相似"
        case .composition: "构图相似"
        case .palette: "配色相似"
        case .burst: "连拍"
        case .blur: "疑似模糊"
        case .portrait: "人像"
        case .exposure: "曝光"
        }
    }

    var symbol: String {
        switch self {
        case .duplicates: "square.on.square"
        case .similar: "square.stack"
        case .composition: "viewfinder"
        case .palette: "paintpalette"
        case .burst: "bolt"
        case .blur: "camera.filters"
        case .portrait: "person.crop.square"
        case .exposure: "plusminus.circle"
        }
    }

    var usesComparison: Bool { isSimilarity || self == .burst }
}

struct ReviewGroup: Identifiable, Sendable {
    let photos: [Photo]
    let recommendedID: Photo.ID?
    var similarity: SimilarityBasis?

    var id: Photo.ID { photos[0].id }

    func proposedMarks(keeping keeper: Photo.ID, status: (Photo) -> PickStatus) -> [Photo.ID: PickStatus] {
        guard let chosen = photos.first(where: { $0.id == keeper }), status(chosen) != .reject else { return [:] }
        var proposals: [Photo.ID: PickStatus] = [:]
        for photo in photos where status(photo) == .pending {
            proposals[photo.id] = photo.id == keeper ? .keep : .reject
        }
        return proposals
    }
}

struct PortraitInfo: Codable, Sendable {
    let faces: Int
    let closed: Int
    let soft: Int
    let assessed: Int
    let sharpness: Double?
    var regions: [CGRect] = []
    var needsReview: Bool { closed > 0 || soft > 0 }
    var summary: String {
        var parts = ["\(faces) 张人脸"]
        if closed > 0 { parts.append("疑似闭眼 \(closed)") }
        if soft > 0 { parts.append("疑似脸部模糊 \(soft)") }
        parts.append("眼部已判读 \(assessed)/\(faces)")
        if assessed < faces { parts.append("其余不确定") }
        if let sharpness { parts.append("清晰度 \(Int((sharpness * 100).rounded()))") }
        return parts.joined(separator: " · ")
    }
}

struct ReviewResult: Sendable {
    let duplicates: [ReviewGroup]
    let similar: [ReviewGroup]
    let composition: [ReviewGroup]
    let palette: [ReviewGroup]
    var similarityCount: Int { similar.count + composition.count + palette.count }
    var firstSimilarity: ReviewKind { ReviewKind.similarityTabs.first { !self[$0].isEmpty } ?? .similar }
    let burst: [ReviewGroup]
    let blur: [ReviewGroup]
    let unanalysedCount: Int
    var portrait: [ReviewGroup] = []
    var faces: [Photo.ID: PortraitInfo] = [:]
    var reused = 0
    var exposure: [ReviewGroup] = []
    var quality: [Photo.ID: FrameQuality] = [:]

    subscript(kind: ReviewKind) -> [ReviewGroup] {
        switch kind {
        case .duplicates: duplicates
        case .similar: similar
        case .composition: composition
        case .palette: palette
        case .burst: burst
        case .blur: blur
        case .portrait: portrait
        case .exposure: exposure
        }
    }

    var firstKind: ReviewKind {
        [firstSimilarity, .burst, .duplicates, .blur, .portrait, .exposure].first { !self[$0].isEmpty } ?? .similar
    }
}

struct AnalysisProgress: Sendable {
    enum Stage: String, Sendable {
        case duplicates = "查找重复文件"
        case photos = "分析相似度和清晰度"
        case visual = "比对构图和颜色分布"
    }

    let stage: Stage
    let completed: Int
    let total: Int
}

enum PhotoAnalysis {
    private struct ImageFeatures: Codable, Sendable {
        let hash: UInt64?
        let composition: [UInt8]?
        let palette: Data?
        let archivedPrint: Data?
        let portrait: PortraitInfo?
        let focus: Focus?
        let aspect: Double
        let area: Int
        var clipping: Clipping?
    }

    private struct Focus: Codable, Sendable {
        let score: Double
        let looksBlurred: Bool
    }

    private struct Family {
        var photos: [Photo]
        var features: ImageFeatures?
        var capture: Capture?
        var print: VNFeaturePrintObservation?
    }

    private struct Capture: Codable, Sendable {
        let moment: Date
        let camera: String?
    }

    private struct Cached: Codable, Sendable {
        let key: String
        var digest: String?
        var features: ImageFeatures?
        var capture: Capture?
    }

    private static func calculate(_ photo: Photo, digest: String?) -> Cached {
        let features = inspect(photo)
        var capture: Capture?
        if features != nil, let info = photo.info ?? PhotoInformation.read(photo.url), let time = info.captureTime {
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.timeZone = TimeZone(secondsFromGMT: 0)
            parser.dateFormat = "yyyy-MM-dd HH:mm:ss"
            if let moment = parser.date(from: time) {
                capture = Capture(moment: moment.addingTimeInterval(info.captureSubseconds), camera: info.camera)
            }
        }
        return Cached(key: photo.previewKey, digest: digest, features: features, capture: capture)
    }

    private struct BurstSource: Hashable {
        let folder: String
        let camera: String?
    }

    private struct ProgressTicker {
        var nextUpdate = ContinuousClock.now

        mutating func report(
            _ stage: AnalysisProgress.Stage,
            _ completed: Int,
            _ total: Int,
            to update: @Sendable (AnalysisProgress) async -> Void
        ) async {
            let now = ContinuousClock.now
            guard completed == 0 || completed == total || now >= nextUpdate else { return }
            nextUpdate = now.advanced(by: .milliseconds(120))
            await update(AnalysisProgress(stage: stage, completed: completed, total: total))
        }
    }

    private static let bands = [(0, 11), (11, 11), (22, 11), (33, 11), (44, 10), (54, 10)]
    private static let frequencyBasis: [[Double]] = (0..<8).map { frequency in
        (0..<32).map { sample in
            let phase = (Double(sample) + 0.5) * Double(frequency)
            return cos(phase * Double.pi / 32.0)
        }
    }

    static func scan(
        _ photos: [Photo], cacheURL: URL? = nil, catalog: Set<Photo.ID>? = nil, concurrency: Int = 3,
        similarity: SimilaritySettings = SimilaritySettings(),
        progress: @Sendable (AnalysisProgress) async -> Void = { _ in }
    ) async throws -> ReviewResult {
        var ticker = ProgressTicker()
        let sizeCounts = photos.compactMap(\.byteCount).reduce(into: [Int64: Int]()) { $0[$1, default: 0] += 1 }
        let old: [String: Cached] = DiskCache.read(cacheURL)
        var cache: [String: Cached] = catalog.map { ids in old.filter { ids.contains($0.key) } } ?? [:]
        defer { if Task.isCancelled && !cache.isEmpty { DiskCache.save(cache, to: cacheURL) } }
        var indexByDigest: [String: Int] = [:]
        var portraits: [Photo.ID: PortraitInfo] = [:]
        var quality: [Photo.ID: FrameQuality] = [:]
        var exposure: [ReviewGroup] = []
        var reused = 0
        var families: [Family] = []

        await ticker.report(.duplicates, 0, photos.count, to: progress)
        for (index, photo) in photos.enumerated() {
            try Task.checkCancellation()
            var item = old[photo.id].flatMap { $0.key == photo.previewKey ? $0 : nil }
                ?? Cached(key: photo.previewKey)
            if let bytes = photo.byteCount, bytes > 0, sizeCounts[bytes, default: 0] > 1 {
                if item.digest == nil { item.digest = (try? fileDigest(photo.url)).map { Data($0).base64EncodedString() } }
            }
            cache[photo.id] = item
            if let digest = item.digest {
                if let existing = indexByDigest[digest] {
                    families[existing].photos.append(photo)
                } else {
                    indexByDigest[digest] = families.count
                    families.append(Family(photos: [photo]))
                }
            } else {
                families.append(Family(photos: [photo]))
            }
            await ticker.report(.duplicates, index + 1, photos.count, to: progress)
        }

        var anchorBuckets: [Int: [Int]] = [:]
        var groupMembers: [Int: [Int]] = [:]
        var duplicateResults: [ReviewGroup] = []
        var blurResults: [ReviewGroup] = []
        var unanalysed = 0
        // Older caches have no palette. Refresh them once, retaining file digests.
        let pending = families.map { $0.photos[0] }.filter { cache[$0.id]?.features?.palette == nil }
        reused = families.count - pending.count
        let total = pending.count + families.count
        await ticker.report(.photos, 0, total, to: progress)
        #if PHOTO_PICK_TESTING && PHOTO_PICK_CPU_ONLY
        let limit = 1
        #else
        let limit = max(1, concurrency)
        #endif
        // Limit Vision and decoder memory regardless of collection size.
        try await withThrowingTaskGroup(of: (String, Cached).self) { group in
            var scheduled = 0
            var completed = 0
            while completed < pending.count {
                try Task.checkCancellation()
                while scheduled < min(pending.count, completed + limit) {
                    let photo = pending[scheduled]
                    let digest = cache[photo.id]?.digest
                    group.addTask {
                        try Task.checkCancellation()
                        return (photo.id, autoreleasepool { calculate(photo, digest: digest) })
                    }
                    scheduled += 1
                }
                if let (id, item) = try await group.next() { cache[id] = item }
                completed += 1
                if completed % 512 == 0 { DiskCache.save(cache, to: cacheURL) }
                await ticker.report(.photos, completed, total, to: progress)
            }
        }
        if !pending.isEmpty || old.count != cache.count { DiskCache.save(cache, to: cacheURL) }
        for index in families.indices {
            try Task.checkCancellation()
            let copies = families[index].photos
            let item = cache[copies[0].id]
            let features = item?.features
            families[index].features = features
            families[index].capture = item?.capture
            if let data = features?.archivedPrint {
                families[index].print = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data)
            }
            if let portrait = features?.portrait {
                for photo in copies { portraits[photo.id] = portrait }
            }
            if copies.count > 1 {
                duplicateResults.append(ReviewGroup(photos: copies, recommendedID: copies[0].id))
            }
            if let features {
                let measure = FrameQuality(focus: features.focus?.score, clipping: features.clipping, portrait: features.portrait)
                for photo in copies {
                    quality[photo.id] = measure
                    if features.clipping?.warning != nil { exposure.append(ReviewGroup(photos: [photo], recommendedID: nil)) }
                }
                if features.focus?.looksBlurred == true {
                    blurResults.append(contentsOf: copies.map { ReviewGroup(photos: [$0], recommendedID: nil) })
                }
                if let hash = features.hash {
                    var candidates = matchingAnchors(hash, in: anchorBuckets)
                    // Nearby filenames allow slightly more movement between shots.
                    for nearby in max(0, index - 8)..<index where groupMembers[nearby] != nil {
                        if copies[0].subfolder == families[nearby].photos[0].subfolder {
                            candidates.insert(nearby)
                        }
                    }
                    var match: (index: Int, distance: Float)?
                    for candidate in candidates.sorted() {
                        try Task.checkCancellation()
                        guard let reference = families[candidate].features,
                              let distance = similarDistance(
                                features, reference, families[index].print, families[candidate].print,
                                nearby: index - candidate <= 8 && copies[0].subfolder == families[candidate].photos[0].subfolder,
                                level: similarity.level
                              ) else { continue }
                        if distance < (match?.distance ?? .infinity) {
                            match = (candidate, distance)
                        }
                    }
                    if let match {
                        groupMembers[match.index, default: []].append(index)
                    } else {
                        groupMembers[index] = [index]
                        for key in bandKeys(hash) {
                            anchorBuckets[key, default: []].append(index)
                        }
                    }
                } else {
                    // Equal-luminance colors can carry useful information without a scene hash.
                    groupMembers[index] = [index]
                }
            } else {
                unanalysed += copies.count
            }
            await ticker.report(.photos, pending.count + index + 1, total, to: progress)
        }

        try Task.checkCancellation()
        let scenes = try reviewGroups(groupMembers, in: families, basis: .scene)
        let visual = try await visualGroups(in: families, settings: similarity, progress: progress)
        let portraitPhotos = photos.filter { portraits[$0.id] != nil }
        let ordered = [true, false].flatMap { flag in portraitPhotos.filter { portraits[$0.id]?.needsReview == flag } }
        return ReviewResult(
            duplicates: duplicateResults, similar: scenes, composition: visual.composition, palette: visual.palette,
            burst: try burstGroups(in: families),
            blur: blurResults, unanalysedCount: unanalysed,
            portrait: ordered.map { ReviewGroup(photos: [$0], recommendedID: nil) }, faces: portraits, reused: reused, exposure: exposure, quality: quality
        )
    }

    // Separate anchor indexes let the same photo match one group by layout
    // and another by palette. Never pull in a whole scene on one member's match.
    private struct VisualIndex {
        var groups: [Int: [Int]] = [:]
        private var anchors: [Int: VisualSimilarity] = [:]
        private var buckets: [Int: [Int]] = [:]

        mutating func add(_ index: Int, _ visual: VisualSimilarity, key: UInt64?,
                          score: (Int, VisualSimilarity) -> Float?) throws {
            guard let key else { return }
            var candidates = matchingAnchors(key, in: buckets)
            for nearby in max(0, index - 8)..<index where anchors[nearby] != nil { candidates.insert(nearby) }
            var best: (index: Int, score: Float)?
            for candidate in candidates.sorted() {
                try Task.checkCancellation()
                guard let anchor = anchors[candidate], let value = score(candidate, anchor) else { continue }
                if value > (best?.score ?? 0) { best = (candidate, value) }
            }
            if let best {
                groups[best.index, default: []].append(index)
            } else {
                groups[index] = [index]
                anchors[index] = visual
                for band in bandKeys(key) { buckets[band, default: []].append(index) }
            }
        }
    }

    private static func visualGroups(
        in families: [Family], settings: SimilaritySettings,
        progress: @Sendable (AnalysisProgress) async -> Void
    ) async throws -> (composition: [ReviewGroup], palette: [ReviewGroup]) {
        guard settings.composition || settings.palette else { return ([], []) }
        var ticker = ProgressTicker()
        await ticker.report(.visual, 0, families.count, to: progress)
        let limits = SimilaritySettings.Limits(settings)
        var composition = VisualIndex()
        var palette = VisualIndex()
        for index in families.indices {
            try Task.checkCancellation()
            if let features = families[index].features {
                let visual = VisualSimilarity(
                    thumbnail: settings.composition ? features.composition : nil,
                    palette: settings.palette ? features.palette : nil
                )
                try composition.add(index, visual, key: visual.edgeKey) { candidate, anchor in
                    guard let reference = families[candidate].features,
                          abs(log(features.aspect / reference.aspect)) <= 0.30 else { return nil }
                    return visual.layoutScore(anchor, limits: limits)
                }
                try palette.add(index, visual, key: visual.colorKey) { _, anchor in
                    visual.colorScore(anchor, limits: limits)
                }
            }
            await ticker.report(.visual, index + 1, families.count, to: progress)
        }
        return (try reviewGroups(composition.groups, in: families, basis: .composition),
                try reviewGroups(palette.groups, in: families, basis: .palette))
    }

    private static func reviewGroups(_ groups: [Int: [Int]], in families: [Family], basis: SimilarityBasis) throws -> [ReviewGroup] {
        try groups.keys.sorted().compactMap { index in
            try Task.checkCancellation()
            guard let members = groups[index], members.count > 1 else { return nil }
            return reviewGroup(members, in: families, similarity: basis)
        }
    }

    private static func burstGroups(in unique: [Family]) throws -> [ReviewGroup] {
        // Reuse the analysis, but never expand a burst into another directory.
        let families: [Family] = unique.flatMap { family in
            Dictionary(grouping: family.photos, by: \.subfolder).values.map { copies in
                var local = family
                local.photos = copies
                return local
            }
        }
        let streams = Dictionary(grouping: families.indices.filter { families[$0].capture != nil }) {
            BurstSource(folder: families[$0].photos[0].subfolder, camera: families[$0].capture?.camera)
        }
        var matches: [(first: Int, group: ReviewGroup)] = []
        for stream in streams.values {
            let ordered = stream.sorted {
                let left = families[$0].capture!.moment
                let right = families[$1].capture!.moment
                return left == right ? $0 < $1 : left < right
            }
            var sequence: [Int] = []
            for index in ordered {
                try Task.checkCancellation()
                if let anchor = sequence.first, let previous = sequence.last {
                    let gap = families[index].capture!.moment.timeIntervalSince(families[previous].capture!.moment)
                    if gap > 2 || !visuallyMatches(index, anchor, in: families) || !visuallyMatches(index, previous, in: families) {
                        if sequence.count > 1 { matches.append((anchor, reviewGroup(sequence, in: families))) }
                        sequence.removeAll(keepingCapacity: true)
                    }
                }
                sequence.append(index)
            }
            if let anchor = sequence.first, sequence.count > 1 {
                matches.append((anchor, reviewGroup(sequence, in: families)))
            }
        }
        return matches.sorted {
            let left = families[$0.first].capture!.moment
            let right = families[$1.first].capture!.moment
            return left == right ? $0.first < $1.first : left < right
        }.map(\.group)
    }

    private static func visuallyMatches(_ first: Int, _ second: Int, in families: [Family]) -> Bool {
        guard let left = families[first].features, let right = families[second].features else { return false }
        // Burst membership is independent of the user's similarity settings.
        return similarDistance(left, right, families[first].print, families[second].print, nearby: true, level: .standard) != nil
    }

    private static func reviewGroup(_ members: [Int], in families: [Family], similarity: SimilarityBasis? = nil) -> ReviewGroup {
        let best = members.dropFirst().reduce(members[0]) { preferred($1, over: $0, in: families) ? $1 : $0 }
        return ReviewGroup(photos: members.flatMap { families[$0].photos }, recommendedID: families[best].photos[0].id, similarity: similarity)
    }

    private static func fileDigest(_ url: URL) throws -> SHA256.Digest {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize()
    }

    private static func inspect(_ photo: Photo) -> ImageFeatures? {
        let raw = PhotoLibrary.isRaw(photo.url)
        var preview = PhotoPreview.decode(photo.url, maximumPixelSize: 512, preferEmbedded: raw)
        if raw && preview.rasterPixels < 480 {
            let decoded = PhotoPreview.decode(photo.url, maximumPixelSize: 512, preferEmbedded: false)
            if decoded.rasterPixels > preview.rasterPixels { preview = decoded }
        }
        guard let image = preview.image else { return nil }
        let width = preview.width ?? image.width
        let height = preview.height ?? image.height
        let focus = focusMeasure(image)
        let hash = perceptualHash(image)
        var featurePrint: VNFeaturePrintObservation?
        if hash != nil {
            let request = VNGenerateImageFeaturePrintRequest()
            request.revision = VNGenerateImageFeaturePrintRequestRevision2
            request.imageCropAndScaleOption = .scaleFit
            #if PHOTO_PICK_TESTING && PHOTO_PICK_CPU_ONLY
            useTestCPU(request)
            #endif
            if (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil {
                featurePrint = request.results?.first
            }
        }
        let (area, overflow) = width.multipliedReportingOverflow(by: height)
        let archived = featurePrint.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        return ImageFeatures(
            hash: hash, composition: rgbThumbnail(image, edge: 16),
            palette: rgbThumbnail(image, edge: 64).map(VisualSimilarity.palette) ?? Data(),
            archivedPrint: archived, portrait: detailedPortrait(image, photo: photo), focus: focus,
            aspect: Double(width) / Double(max(1, height)),
            area: overflow ? Int.max : area, clipping: grayscale(image, width: 128, height: 128).map(Clipping.init)
        )
    }

    // Eye contour aspect ratio in pixels, projected on the eye's own long axis.
    static func eyeRatio(_ points: [CGPoint]) -> Double? {
        guard points.count >= 5 else { return nil }
        var axis = CGPoint.zero, longest: CGFloat = 0
        for a in points {
            for b in points {
                let x = b.x - a.x, y = b.y - a.y
                let distance = hypot(x, y)
                if distance > longest { longest = distance; axis = CGPoint(x: x, y: y) }
            }
        }
        guard longest >= 10 else { return nil }
        let heights = points.map { $0.y * axis.x - $0.x * axis.y }
        return ((heights.max() ?? 0) - (heights.min() ?? 0)) / (longest * longest)
    }

    private static func detailedPortrait(_ image: CGImage, photo: Photo) -> PortraitInfo? {
        guard let first = portraitInfo(image) else { return nil }
        // Spend a second decode only when a group shot has unresolved small faces.
        guard first.assessed < first.faces || first.sharpness == nil,
              !Task.isCancelled,
              let detail = PhotoPreview.decode(photo.url, maximumPixelSize: 1440, preferEmbedded: true).image,
              max(detail.width, detail.height) > max(image.width, image.height),
              let refined = portraitInfo(detail), refined.faces >= first.faces,
              refined.assessed >= first.assessed else { return first }
        return refined
    }

    private static func portraitInfo(_ image: CGImage) -> PortraitInfo? {
        let request = VNDetectFaceLandmarksRequest()
        #if PHOTO_PICK_TESTING && PHOTO_PICK_CPU_ONLY
        useTestCPU(request)
        #endif
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let faces = request.results, !faces.isEmpty else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        var closed = 0, soft = 0, assessed = 0
        var scores: [Double] = []
        for face in faces {
            var box = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
            box.origin.y = size.height - box.maxY
            if box.width >= 48, let crop = image.cropping(to: box.integral), let focus = focusMeasure(crop) {
                scores.append(min(1, focus.score))
                if focus.looksBlurred { soft += 1 }
            }
            guard abs(face.yaw?.doubleValue ?? 0) < 0.6,
                  let left = face.landmarks?.leftEye, let right = face.landmarks?.rightEye,
                  let l = eyeRatio(left.pointsInImage(imageSize: size)), let r = eyeRatio(right.pointsInImage(imageSize: size)) else { continue }
            assessed += 1
            if max(l, r) < 0.17 { closed += 1 }
        }
        return PortraitInfo(faces: faces.count, closed: closed, soft: soft, assessed: assessed, sharpness: scores.min(),
                            regions: faces.map(\.boundingBox).sorted { $0.midX < $1.midX })
    }

    private static func preferred(_ candidate: Int, over current: Int, in families: [Family]) -> Bool {
        let left = families[candidate].features
        let right = families[current].features
        if let a = left?.portrait, let b = right?.portrait {
            if (a.closed > 0) != (b.closed > 0), a.assessed > 0, b.assessed > 0 { return a.closed == 0 }
            if let x = a.sharpness, let y = b.sharpness, abs(x - y) > 0.08 { return x > y }
        }
        let leftFocus = left?.focus?.score ?? -1
        let rightFocus = right?.focus?.score ?? -1
        if leftFocus != rightFocus { return leftFocus > rightFocus }
        return (left?.area ?? 0) > (right?.area ?? 0)
    }

    private static func similarDistance(
        _ lhs: ImageFeatures, _ rhs: ImageFeatures,
        _ leftPrint: VNFeaturePrintObservation?, _ rightPrint: VNFeaturePrintObservation?,
        nearby: Bool, level: SimilaritySettings.Level
    ) -> Float? {
        guard let leftHash = lhs.hash, let rightHash = rhs.hash,
              abs(log(lhs.aspect / rhs.aspect)) <= 0.20 else { return nil }
        let difference = (leftHash ^ rightHash).nonzeroBitCount
        let limits = level.scene
        guard difference <= (nearby ? limits.nearbyBits : 11) else { return nil }
        if let left = leftPrint, let right = rightPrint {
            var distance: Float = 0
            let limit: Float = difference <= 11 ? limits.close : limits.moved
            if (try? left.computeDistance(&distance, to: right)) != nil, distance <= limit {
                return distance
            }
        }
        // Strong composition matches can survive blur that changes Vision's feature print.
        guard difference <= 11, let first = lhs.composition, let second = rhs.composition,
              first.count == 16 * 16 * 4, second.count == first.count else { return nil }
        var error = 0
        for i in stride(from: 0, to: first.count, by: 4) {
            for channel in 0..<3 {
                error += abs(Int(first[i + channel]) - Int(second[i + channel]))
            }
        }
        let meanError = Float(error) / Float(first.count / 4 * 3)
        return meanError <= limits.pixelError ? meanError / 30 : nil
    }

    private static func bandKeys(_ hash: UInt64) -> [Int] {
        bands.enumerated().map { index, band in
            (index << 11) | Int((hash >> band.0) & ((1 << band.1) - 1))
        }
    }

    private static func matchingAnchors(_ hash: UInt64, in buckets: [Int: [Int]]) -> Set<Int> {
        var candidates: Set<Int> = []
        // With at most 11 differing bits, one of the six bands differs in at most one bit.
        for (index, key) in bandKeys(hash).enumerated() {
            if let exact = buckets[key] { candidates.formUnion(exact) }
            for bit in 0..<bands[index].1 {
                if let neighbour = buckets[key ^ (1 << bit)] { candidates.formUnion(neighbour) }
            }
        }
        return candidates
    }

    private static func perceptualHash(_ image: CGImage) -> UInt64? {
        guard let pixels = grayscale(image, width: 32, height: 32),
              let minimum = pixels.min(), let maximum = pixels.max(), Int(maximum) - Int(minimum) >= 16 else {
            return nil
        }
        var horizontal = [Double](repeating: 0, count: 32 * 8)
        for y in 0..<32 {
            for u in 0..<8 {
                let basis = frequencyBasis[u]
                var value = 0.0
                for x in 0..<32 { value += Double(pixels[y * 32 + x]) * basis[x] }
                horizontal[y * 8 + u] = value
            }
        }
        var coefficients: [Double] = []
        for v in 0..<8 {
            let basis = frequencyBasis[v]
            for u in 0..<8 where u != 0 || v != 0 {
                var value = 0.0
                for y in 0..<32 { value += horizontal[y * 8 + u] * basis[y] }
                coefficients.append(value)
            }
        }
        let median = coefficients.sorted()[coefficients.count / 2]
        return coefficients.enumerated().reduce(into: UInt64(0)) { hash, coefficient in
            if coefficient.element > median { hash |= 1 << coefficient.offset }
        }
    }

    static func clarity(_ image: CGImage) -> Int? {
        focusMeasure(image).map { Int((min(1, max(0, $0.score)) * 100).rounded()) }
    }

    private static func focusMeasure(_ image: CGImage) -> Focus? {
        let scale = min(1, 384 / Double(max(image.width, image.height)))
        let width = Int(Double(image.width) * scale)
        let height = Int(Double(image.height) * scale)
        guard width >= 40, height >= 40, let pixels = grayscale(image, width: width, height: height) else { return nil }

        var fineEnergy = 0.0
        var edgeEnergy = 0.0
        // Ignore the thumbnail's border and use two scales to account for scene contrast.
        let inset = max(3, min(width, height) / 30)
        for y in inset..<(height - inset) {
            for x in inset..<(width - inset) {
                let i = y * width + x
                let left = Int(pixels[i - 1]), right = Int(pixels[i + 1])
                let top = Int(pixels[i - width]), bottom = Int(pixels[i + width])
                let laplacian = 4 * Int(pixels[i]) - left - right - top - bottom
                let dx = Int(pixels[i + 2]) - Int(pixels[i - 2])
                let dy = Int(pixels[i + 2 * width]) - Int(pixels[i - 2 * width])
                fineEnergy += Double(laplacian * laplacian)
                edgeEnergy += Double(dx * dx + dy * dy)
            }
        }
        let sampleCount = Double((width - 2 * inset) * (height - 2 * inset))
        let contrast = sqrt(edgeEnergy / sampleCount)
        guard contrast >= 2.5 else { return nil }
        // Subtract a small floor for quantization in the eight-bit luminance samples.
        let detail = sqrt(max(0, fineEnergy / sampleCount - 0.5))
        let score = detail / contrast
        return Focus(score: score, looksBlurred: score < 0.25 && detail < 5)
    }

    private static func rgbThumbnail(_ image: CGImage, edge: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: edge * edge * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: edge, height: edge, bitsPerComponent: 8,
                bytesPerRow: edge * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            let bounds = CGRect(x: 0, y: 0, width: edge, height: edge)
            context.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
            context.fill(bounds)
            context.interpolationQuality = .high
            context.draw(image, in: bounds)
            return true
        }
        return drawn ? pixels : nil
    }

    private static func grayscale(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            context.setFillColor(gray: 0.5, alpha: 1)
            context.fill(bounds)
            context.interpolationQuality = .high
            context.draw(image, in: bounds)
            return true
        }
        return drawn ? pixels : nil
    }
}
