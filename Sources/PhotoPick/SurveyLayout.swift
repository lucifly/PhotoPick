import SwiftUI

/// Fit the current page without changing its order, selection or zoom.
struct SurveyLayout: Layout, Equatable {
    static let caption: CGFloat = 30
    private let gap: CGFloat = 5
    let aspects: [CGFloat]
    let capacity: Int
    var captionHeight: CGFloat = Self.caption

    struct Cache {
        var layout: SurveyLayout?
        var size = CGSize.zero
        var frames: [CGRect] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        if cache.layout != self || cache.size != bounds.size {
            cache = Cache(layout: self, size: bounds.size, frames: frames(in: bounds.size))
        }
        for (view, frame) in zip(subviews, cache.frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    func frames(in size: CGSize) -> [CGRect] {
        let count = aspects.count
        guard count > 1 else { return count == 0 ? [] : [CGRect(origin: .zero, size: size)] }
        let ratios = aspects.map { $0.isFinite && $0 > 0 ? $0 : 1 }
        let columns = min(count, capacity > 4 ? 3 : 2)
        let rows = (count + columns - 1) / columns
        let width = max(0, (size.width + gap) / CGFloat(columns) - gap)
        let height = max(0, (size.height + gap) / CGFloat(rows) - gap)
        var best = ratios.indices.map { i in
            CGRect(x: CGFloat(i % columns) * (width + gap), y: CGFloat(i / columns) * (height + gap),
                   width: width, height: height)
        }
        guard count <= 9, height > captionHeight, width > 0 else { return best }

        // Every image must fit at least as large as it did in the uniform grid.
        let original = ratios.map { min(height - captionHeight, width / $0) }
        let minimum = zip(ratios, original).map { ratio, h in
            return CGSize(width: max(min(180, width), h * ratio),
                          height: max(min(55, height - captionHeight), h))
        }
        func score(_ frames: [CGRect]) -> CGFloat {
            // The fraction of each displayed area gained over the old grid. Capping each
            // contribution at one favors enlarging several portraits together.
            frames.indices.reduce(0) { sum, i in
                let fitted = min(frames[i].height - captionHeight, frames[i].width / ratios[i])
                let scale = original[i] / fitted
                return sum + (1 - scale * scale)
            }
        }
        var bestScore: CGFloat = 0
        // At most eight gaps between photos. Each gap may start a new row or column.
        for mask in 0..<(1 << (count - 1)) {
            var bands = [[0]]
            for i in 1..<count {
                if mask & (1 << (i - 1)) != 0 { bands.append([]) }
                bands[bands.count - 1].append(i)
            }
            for vertical in [false, true] {
                if vertical {
                    // Assign column slots in reading order, keeping the reference at top left.
                    var next = 0
                    for row in 0..<(bands.map(\.count).max() ?? 0) {
                        for col in bands.indices where row < bands[col].count {
                            bands[col][row] = next
                            next += 1
                        }
                    }
                }
                guard let candidate = arrange(bands, vertical: vertical, size: size, ratios: ratios, minimum: minimum)
                else { continue }
                let value = score(candidate)
                if value > bestScore + 0.0001 {
                    best = candidate
                    bestScore = value
                }
            }
        }
        return best
    }

    private func arrange(_ bands: [[Int]], vertical: Bool, size: CGSize, ratios: [CGFloat],
                         minimum: [CGSize]) -> [CGRect]? {
        // Work along a row or down a column, reserving one caption per photo.
        let along = vertical ? size.height : size.width
        let across = vertical ? size.width : size.height
        let alongCaption = vertical ? captionHeight : 0
        let acrossCaption = vertical ? 0 : captionHeight
        func ratio(_ i: Int) -> CGFloat { vertical ? 1 / ratios[i] : ratios[i] }
        func room(_ span: CGFloat, _ count: Int, _ caption: CGFloat) -> CGFloat {
            span - CGFloat(count - 1) * gap - CGFloat(count) * caption
        }
        let available = room(across, bands.count, acrossCaption)
        var required = [CGFloat]()
        var ideal = [CGFloat]()
        for band in bands {
            let thickness = band.map { vertical ? minimum[$0].width : minimum[$0].height }.max()!
            required.append(thickness)
            if required.reduce(0, +) > available + 0.001 { return nil }
            ideal.append(room(along, band.count, alongCaption) / band.reduce(0) { $0 + ratio($1) })
        }
        let thicknesses = Self.share(available, minimum: required, ideal: ideal)
        var frames = Array(repeating: CGRect.zero, count: ratios.count)
        var offset: CGFloat = 0
        for (band, thickness) in zip(bands, thicknesses) {
            let lengths = band.map { vertical ? minimum[$0].height : minimum[$0].width }
            let space = room(along, band.count, alongCaption)
            guard lengths.reduce(0, +) <= space + 0.001 else { return nil }
            let spans = Self.share(space, minimum: lengths, ideal: band.map { thickness * ratio($0) })
            var start: CGFloat = 0
            for (i, span) in zip(band, spans) {
                frames[i] = vertical
                    ? CGRect(x: offset, y: start, width: thickness, height: span + captionHeight)
                    : CGRect(x: start, y: offset, width: span, height: thickness + captionHeight)
                start += span + alongCaption + gap
            }
            offset += thickness + acrossCaption + gap
        }
        return frames
    }

    /// Fund the minimums first, then distribute space in proportion to unmet demand.
    private static func share(_ total: CGFloat, minimum: [CGFloat], ideal: [CGFloat]) -> [CGFloat] {
        let spare = max(0, total - minimum.reduce(0, +))
        let demand = zip(ideal, minimum).map { max(0, $0 - $1) }
        let needed = demand.reduce(0, +)
        let fraction = needed > 0 ? min(1, spare / needed) : 0
        let extra = max(0, spare - needed) / CGFloat(minimum.count)
        return zip(minimum, demand).map { $0 + $1 * fraction + extra }
    }
}
