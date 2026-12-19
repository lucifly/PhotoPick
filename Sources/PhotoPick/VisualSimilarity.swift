import Accelerate
import Foundation

struct SimilaritySettings: Codable, Equatable, Sendable {
    enum Level: String, Codable, CaseIterable, Sendable {
        case strict, standard, relaxed

        var title: String {
            switch self {
            case .strict: "严格"
            case .standard: "标准"
            case .relaxed: "宽松"
            }
        }

        var scene: (nearbyBits: Int, close: Float, moved: Float, pixelError: Float) {
            switch self {
            case .strict: (14, 0.35, 0.20, 5)
            case .standard: (19, 0.48, 0.28, 9)
            case .relaxed: (23, 0.57, 0.36, 14)
            }
        }

        var legacyThreshold: Int {
            switch self {
            case .relaxed: 0
            case .standard: 50
            case .strict: 100
            }
        }
    }

    var level: Level = .standard
    var composition = true
    var palette = true
    var compositionThreshold = 50
    var paletteThreshold = 50

    var summary: String {
        guard composition, palette, compositionThreshold == level.legacyThreshold,
              paletteThreshold == level.legacyThreshold else { return "自定义" }
        return level.title
    }

    // Compute the limits once per scan. Each scale passes through the three
    // original presets so an upgrade doesn't change the user's match criteria.
    struct Limits {
        let edge, edgeWithLight, light: Float
        let overlap, variation: Float

        init(_ settings: SimilaritySettings) {
            func interpolate(_ value: Int, _ loose: Float, _ normal: Float, _ strict: Float) -> Float {
                let position = Float(min(100, max(0, value)) - 50) / 50
                if position == -1 { return loose }
                if position == 1 { return strict }
                return normal + abs(position) * ((position < 0 ? loose : strict) - normal)
            }
            let layout = settings.compositionThreshold
            edge = interpolate(layout, 0.88, 0.94, 0.975)
            edgeWithLight = interpolate(layout, 0.66, 0.76, 0.90)
            light = interpolate(layout, 0.86, 0.93, 0.97)
            let color = settings.paletteThreshold
            overlap = interpolate(color, 0.945, 0.975, 0.992)
            variation = interpolate(color, 0.24, 0.16, 0.08)
        }
    }
}

extension SimilaritySettings {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        level = try fields.decode(Level.self, forKey: .level)
        composition = try fields.decode(Bool.self, forKey: .composition)
        palette = try fields.decode(Bool.self, forKey: .palette)
        let fallback = level.legacyThreshold
        func threshold(_ key: CodingKeys) throws -> Int {
            let value = try fields.decodeIfPresent(Int.self, forKey: key) ?? fallback
            return min(100, max(0, value))
        }
        compositionThreshold = try threshold(.compositionThreshold)
        paletteThreshold = try threshold(.paletteThreshold)
    }
}

enum SimilarityBasis: String, Sendable {
    case scene = "画面相似"
    case composition = "构图相似"
    case palette = "配色相似"
}

// These two signals are deliberately independent of Vision and the scene hash.
// The index only proposes candidates. Matching always uses the original vectors.
struct VisualSimilarity {
    private static let levels = 6
    private static let colorCount = levels * levels * levels

    // Soft assignment to neighboring RGB bins avoids a hard boundary when a
    // slight white balance adjustment moves a dominant color into another bin.
    static func palette(_ rgba: [UInt8]) -> Data {
        guard !rgba.isEmpty, rgba.count.isMultiple(of: 4) else { return Data() }
        var bins = [Float](repeating: 0, count: colorCount)
        var sum = SIMD3<Float>.zero
        var squared = SIMD3<Float>.zero
        var chroma: Float = 0
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let rgb = SIMD3<Float>(Float(rgba[i]), Float(rgba[i + 1]), Float(rgba[i + 2]))
            sum += rgb
            squared += rgb * rgb
            chroma += rgb.max() - rgb.min()
            let position = rgb * (Float(levels - 1) / 255)
            let base = SIMD3<Int>(position.rounded(.down)).clamped(lowerBound: .zero, upperBound: .init(repeating: levels - 2))
            let part = position - SIMD3<Float>(base)
            let start = (base.x * levels + base.y) * levels + base.z
            for r in 0...1 {
                for g in 0...1 {
                    let weight = (r == 0 ? 1 - part.x : part.x) * (g == 0 ? 1 - part.y : part.y)
                    let offset = start + r * levels * levels + g * levels
                    bins[offset] += weight * (1 - part.z)
                    bins[offset + 1] += weight * part.z
                }
            }
        }
        let count = Float(rgba.count / 4)
        let mean = sum / count
        // Flat backdrops and nearly neutral frames need structural evidence.
        guard chroma / count >= 22, (squared / count - mean * mean).sum() >= 40 * 40 else { return Data() }
        return Data(bins.map { UInt8(clamping: Int((sqrt(max(0, $0 / count)) * 255).rounded())) })
    }

    private let edges: [Float]
    private let tones: [Float]
    private let colors: [Float]
    let edgeKey: UInt64?
    let colorKey: UInt64?

    init(thumbnail: [UInt8]?, palette: Data?) {
        var contrast = [Float](repeating: 0, count: 64)
        var light = [Float](repeating: 0, count: 64)
        if let pixels = thumbnail, pixels.count == 16 * 16 * 4 {
            // Pool strong boundaries and relative light/dark masses into 8x8
            // cells. RGB gradients survive changes in hue and contrast polarity.
            func rgb(_ x: Int, _ y: Int) -> SIMD3<Float> {
                let i = (16 * y + x) * 4
                return SIMD3(Float(pixels[i]), Float(pixels[i + 1]), Float(pixels[i + 2]))
            }
            for y in 0..<16 {
                for x in 0..<16 {
                    let cell = y / 2 * 8 + x / 2
                    let dx = rgb(min(x + 1, 15), y) - rgb(max(x - 1, 0), y)
                    let dy = rgb(x, min(y + 1, 15)) - rgb(x, max(y - 1, 0))
                    contrast[cell] += sqrt((dx * dx + dy * dy).sum()) / 4
                    light[cell] += (rgb(x, y) * SIMD3<Float>(0.213, 0.715, 0.072)).sum() / 4
                }
            }
        }
        edges = Self.normalized(contrast, centered: true, minimumNorm: 8 * 12)
        tones = Self.normalized(light, centered: true, minimumNorm: 8 * 10)
        if let palette, palette.count == Self.colorCount {
            colors = Self.normalized(palette.map { Float($0) }, centered: false, minimumNorm: 1)
        } else { colors = [] }
        edgeKey = Self.key(edges)
        colorKey = Self.key(colors)
    }

    private static func normalized(_ input: [Float], centered: Bool, minimumNorm: Float) -> [Float] {
        let mean = centered ? vDSP.mean(input) : 0
        let values = input.map { $0 - mean }
        let norm = sqrt(vDSP.dot(values, values))
        return norm >= minimumNorm ? values.map { $0 / norm } : []
    }

    // Fixed random hyperplanes give nearby vectors similar 64-bit keys, so
    // distant filenames can reuse the same multi-band lookup as scene hashes.
    private static let planes: [[Float]] = {
        var seed: UInt64 = 0x6a09e667f3bcc909
        return (0..<64).map { _ in
            (0..<colorCount).map { _ in
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Float(Int32(truncatingIfNeeded: seed >> 32)) / Float(Int32.max)
            }
        }
    }()

    private static func key(_ values: [Float]) -> UInt64? {
        guard !values.isEmpty else { return nil }
        var hash: UInt64 = 0
        for (bit, plane) in planes.enumerated() {
            if vDSP.dot(values, plane.prefix(values.count)) > 0 { hash |= 1 << bit }
        }
        return hash
    }

    func layoutScore(_ other: Self, limits: SimilaritySettings.Limits) -> Float? {
        guard !edges.isEmpty, !other.edges.isEmpty else { return nil }
        let structure = vDSP.dot(edges, other.edges)
        let light = tones.isEmpty || other.tones.isEmpty ? 0 : abs(vDSP.dot(tones, other.tones))
        guard structure >= limits.edge || (structure >= limits.edgeWithLight && light >= limits.light) else { return nil }
        return max(structure, (structure + light) / 2)
    }

    func colorScore(_ other: Self, limits: SimilaritySettings.Limits) -> Float? {
        guard !colors.isEmpty, !other.colors.isEmpty else { return nil }
        // Dot product of square-root histograms is the Bhattacharyya coefficient.
        let overlap = vDSP.dot(colors, other.colors)
        guard overlap >= limits.overlap else { return nil }
        var difference: Float = 0
        for i in colors.indices {
            difference += abs(colors[i] * colors[i] - other.colors[i] * other.colors[i])
        }
        guard difference / 2 <= limits.variation else { return nil }
        return overlap
    }
}
