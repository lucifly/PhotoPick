import Foundation
import ImageIO
import UniformTypeIdentifiers

enum PhotoRatingMetadata {
    struct Companions {
        let full: URL?
        let short: URL?
        let acceptsShortName: Bool
        let ambiguous: Bool
        var first: URL? { full ?? short }
    }

    private static let namespace = "http://ns.adobe.com/xap/1.0/" as CFString
    private static let ratingPath = "xmp:Rating" as CFString
    private static let embeddedTypes = Set([
        UTType.jpeg.identifier, UTType.tiff.identifier, UTType.png.identifier,
        UTType.heic.identifier, UTType.heif.identifier
    ])

    static func readRatings(for photos: inout [Photo], sidecars: [URL], cacheURL: URL? = nil,
                            limit: Int? = nil, initialCount: Int = 0, initialRatings: [String: PhotoRating] = [:]) -> [Photo.ID: PhotoRating] {
        let old: [String: RatingCacheItem] = DiskCache.read(cacheURL)
        var next: [String: RatingCacheItem] = [:]
        var ratings: [Photo.ID: PhotoRating] = [:]
        let associations = sidecars.isEmpty ? [:] : companions(for: photos, sidecars: sidecars)
        var misses = 0
        var seen: [FileStamp: RatingCacheItem] = [:]
        for index in photos.indices.prefix(limit ?? photos.count) {
            if Task.isCancelled { return ratings }
            let photo = photos[index]
            let files = associations[photo.id]
            let urls = [files?.full, files?.short].compactMap { $0 }
            var versions: [String: FileStamp] = [:]
            for url in urls { versions[url.path] = FileStamp(url) }
            if index < initialCount, urls.isEmpty, let stamp = photo.stamp, let info = photo.info,
               FileStamp(photo.url) == stamp {
                // Reuse the fully decoded first page without trusting stale sidecars.
                ratings[photo.id] = initialRatings[photo.id]
                let item = RatingCacheItem(source: stamp, companions: [:], rating: initialRatings[photo.id]?.rawValue,
                                           aspect: photo.aspect, camera: photo.camera, info: info)
                next[photo.id] = item
                seen[stamp] = item
                if old[photo.id]?.source != stamp || old[photo.id]?.companions.isEmpty != true { misses += 1 }
            } else if let item = old[photo.id] ?? photo.stamp.flatMap({ seen[$0] }), item.source == photo.stamp,
               item.companions == versions, versions.count == urls.count {
                ratings[photo.id] = item.rating.flatMap(PhotoRating.init(rawValue:))
                photos[index].info = item.info
                photos[index].camera = item.camera
                photos[index].aspect = item.aspect
                next[photo.id] = item
            } else {
                misses += 1
                let (value, info) = autoreleasepool { () -> (PhotoRating?, PhotoInformation?) in
                    let source = CGImageSourceCreateWithURL(photo.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
                    let rating = files?.full.flatMap(readSidecar) ?? files?.short.flatMap(readSidecar) ?? source.flatMap(embeddedRating)
                    return (rating, source.flatMap(PhotoInformation.read))
                }
                photos[index].info = info
                photos[index].camera = info?.camera
                if let w = info?.width, let h = info?.height, w > 0, h > 0 { photos[index].aspect = Double(w) / Double(h) }
                ratings[photo.id] = value
                if let stamp = photo.stamp, versions.count == urls.count {
                    next[photo.id] = RatingCacheItem(source: stamp, companions: versions, rating: value?.rawValue,
                        aspect: photos[index].aspect, camera: info?.camera, info: info)
                    if urls.isEmpty { seen[stamp] = next[photo.id] }
                }
            }
        }
        if limit == nil && !Task.isCancelled && (misses > 0 || old.count != next.count) { DiskCache.save(next, to: cacheURL) }
        return ratings
    }

    static func readRating(for photo: Photo, companions: Companions?) -> PhotoRating? {
        companions?.full.flatMap(readSidecar) ?? companions?.short.flatMap(readSidecar) ?? readEmbedded(photo.url)
    }

    static func companions(for photos: [Photo], sidecars: [URL]) -> [Photo.ID: Companions] {
        let xmpFiles = Dictionary(grouping: sidecars, by: siblingKey)
        let sameStems = Dictionary(grouping: photos) { siblingKey($0.url.deletingPathExtension()) }
        let fullNames = Dictionary(grouping: photos, by: { siblingKey($0.url) })
        var result: [Photo.ID: Companions] = [:]
        for (stem, group) in sameStems {
            let raws = group.filter { PhotoLibrary.isRaw($0.url) }
            let candidates = raws.isEmpty ? group : raws
            let unmatched = candidates.filter { matchingSidecar($0.url, in: xmpFiles) == nil }
            let owner = candidates.count == 1 ? candidates.first : unmatched.count == 1 ? unmatched.first : nil
            for photo in group {
                let name = siblingKey(photo.url)
                let base = photo.url.deletingPathExtension()
                let full = matchingSidecar(photo.url, in: xmpFiles)
                let short = matchingSidecar(base, in: xmpFiles)
                // Reserve every full filename, even if its sidecar has not been created yet.
                let accepts = photo.id == owner?.id && fullNames[stem] == nil
                let contested = fullNames[name]?.count != 1 || (xmpFiles[name + ".xmp"]?.count ?? 0) > 1
                let ambiguous = contested || (sameStems[name] != nil && full != nil)
                    || (full == nil && candidates.contains { $0.id == photo.id }
                        && xmpFiles[stem + ".xmp"] != nil
                        && (!accepts || (xmpFiles[stem + ".xmp"]?.count ?? 0) > 1))
                result[photo.id] = Companions(
                    full: contested ? nil : full,
                    short: accepts && xmpFiles[stem + ".xmp"]?.count == 1 ? short : nil,
                    acceptsShortName: accepts, ambiguous: ambiguous
                )
            }
        }
        return result
    }

    static func supportsEmbedding(_ url: URL) -> Bool {
        guard !PhotoLibrary.isRaw(url), let image = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(image) else { return false }
        return embeddedTypes.contains(type as String)
    }

    private static func siblingKey(_ url: URL) -> String {
        let name = url.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
        return url.deletingLastPathComponent().path + "/" + name
    }

    private static func matchingSidecar(_ base: URL, in sidecars: [String: [URL]]) -> URL? {
        let expected = base.appendingPathExtension("xmp")
        guard let candidates = sidecars[siblingKey(expected)] else { return nil }
        return candidates.first { $0.path == expected.path } ?? (candidates.count == 1 ? candidates.first : nil)
    }

    static func readEmbedded(_ url: URL) -> PhotoRating? {
        guard let image = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return embeddedRating(image)
    }

    private static func embeddedRating(_ image: CGImageSource) -> PhotoRating? {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(image, CGImageSourceGetPrimaryImageIndex(image), nil) else {
            return nil
        }
        return readRating(metadata)
    }

    static func readSidecar(_ url: URL) -> PhotoRating? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let metadata = CGImageMetadataCreateFromXMPData(data as CFData) else { return nil }
        return readRating(metadata)
    }

    private static func readRating(_ metadata: CGImageMetadata) -> PhotoRating? {
        let text = CGImageMetadataCopyStringValueWithPath(metadata, nil, ratingPath) as String?
        guard let text, let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let stars = Int(exactly: value) else { return nil }
        return PhotoRating(rawValue: stars)
    }

    static func writeEmbedded(_ rating: PhotoRating, from source: URL, to target: URL) -> Bool {
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil),
              let type = CGImageSourceGetType(image), embeddedTypes.contains(type as String) else { return false }
        let frameCount = CGImageSourceGetCount(image)
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }

        let metadata = CGImageMetadataCreateMutable()
        guard set(rating, on: metadata), frameCount > 0,
              let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type, frameCount, nil) else {
            return false
        }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: true
        ]
        guard CGImageDestinationCopyImageSource(destination, image, options as CFDictionary, nil),
              let written = CGImageSourceCreateWithURL(temporary as CFURL, nil),
              CGImageSourceGetCount(written) == frameCount,
              let result = CGImageSourceCopyMetadataAtIndex(written, CGImageSourceGetPrimaryImageIndex(written), nil),
              let value = CGImageMetadataCopyStringValueWithPath(result, nil, ratingPath),
              Int(value as String) == rating.rawValue else { return false }

        do {
            try FileManager.default.moveItem(at: temporary, to: target)
            return true
        } catch {
            return false
        }
    }

    static func sidecar(for source: URL, isRaw: Bool) -> URL? {
        let bases = isRaw ? [source, source.deletingPathExtension()] : [source]
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        for base in bases {
            for suffix in ["xmp", "XMP"] {
                let candidate = base.appendingPathExtension(suffix)
                if let values = try? candidate.resourceValues(forKeys: keys),
                   values.isRegularFile == true, values.isSymbolicLink != true {
                    return candidate
                }
            }
        }
        return nil
    }

    static func writeSidecar(_ rating: PhotoRating, merging source: URL?, to target: URL) throws {
        let metadata: CGMutableImageMetadata
        if let source {
            let data = try Data(contentsOf: source)
            guard let existing = CGImageMetadataCreateFromXMPData(data as CFData),
                  let editable = CGImageMetadataCreateMutableCopy(existing) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            metadata = editable
        } else {
            metadata = CGImageMetadataCreateMutable()
        }
        guard set(rating, on: metadata), let packets = CGImageMetadataCreateXMPData(metadata, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try (packets as Data).write(to: target, options: .atomic)
    }

    private static func set(_ rating: PhotoRating, on metadata: CGMutableImageMetadata) -> Bool {
        _ = CGImageMetadataRegisterNamespaceForPrefix(metadata, namespace, "xmp" as CFString, nil)
        return CGImageMetadataSetValueWithPath(metadata, nil, ratingPath, String(rating.rawValue) as CFString)
    }
}
