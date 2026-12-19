import Foundation

extension Regression {
    static func surveyLayoutTests() {
        let size = CGSize(width: 1036, height: 629)
        let portrait: CGFloat = 2.0 / 3.0
        let tall = SurveyLayout(aspects: Array(repeating: portrait, count: 4), capacity: 4)
        let wide = SurveyLayout(aspects: Array(repeating: 1.5, count: 4), capacity: 4)
        let strip = tall.frames(in: size)
        check(strip.count == 4 && strip.allSatisfy { $0.height == size.height && $0.width > 250 }
              && Set(strip.map(\.width)).count == 1, "four portraits share a wide window equally")
        let grid = wide.frames(in: size)
        check(grid[0].minY == grid[1].minY && grid[2].minY > grid[0].maxY && grid[0].width > 500,
              "four landscapes retain two generous rows")
        var clean = wide
        clean.captionHeight = 0
        let expanded = clean.frames(in: size)
        check(expanded.allSatisfy { abs($0.height - 312) < 0.001 && $0.width >= $0.height * 1.5 },
              "full screen reclaims the caption height for each photo")
        let photos = (0..<16).map { i in
            Photo(url: URL(fileURLWithPath: "/fixture/\(i)"), relativePath: String(i), byteCount: nil, modified: nil)
        }
        var round = SurveyRound(order: photos, marks: ["8": .keep], page: 2, pinned: "0", focused: "8", omitted: ["1"])
        round.fitPage(to: 9)
        check(round.pageItems(9).contains { $0.id == "8" } && round.pageItems(9).first?.id == "0",
              "widening survey keeps focus and reference visible")
        round.focused = "9"
        round.fitPage(to: 4)
        check(round.pageItems(4).contains { $0.id == "9" } && round.marks["8"] == .keep && round.omitted == ["1"],
              "leaving full screen preserves focus, pending decisions and removals")
        let pair = SurveyLayout(aspects: [portrait, 16.0 / 9.0], capacity: 2).frames(in: size)
        check(pair[0].width < pair[1].width && pair[1].width > 600,
              "mixed pair gives excess portrait space to the landscape")
        check(SurveyLayout(aspects: [portrait], capacity: 9).frames(in: size) == [CGRect(origin: .zero, size: size)]
              && SurveyLayout(aspects: [], capacity: 4).frames(in: size).isEmpty,
              "last candidate uses the whole page and an empty selection has no panes")

        let mixed: [CGFloat] = [portrait, 1.78, 1, portrait, 0.43, 2.35, 0.75, 1.33, 0.4]
        func valid(_ aspects: [CGFloat], _ capacity: Int, _ size: CGSize) -> Bool {
            let frames = SurveyLayout(aspects: aspects, capacity: capacity).frames(in: size)
            guard frames.count == aspects.count, frames.first?.origin == .zero else { return false }
            let cols = capacity > 4 ? 3 : 2
            let rows = (aspects.count + cols - 1) / cols
            let w = (size.width + 5) / CGFloat(cols) - 5
            let h = (size.height + 5) / CGFloat(rows) - 5 - SurveyLayout.caption
            for (i, frame) in frames.enumerated() {
                let visible = min(frame.height - SurveyLayout.caption, frame.width / aspects[i])
                guard frame.minX >= 0, frame.minY >= 0, frame.width >= 179.99, frame.height >= 84.99,
                      frame.maxX <= size.width + 0.001, frame.maxY <= size.height + 0.001,
                      visible + 0.001 >= min(h, w / aspects[i]),
                      !frames.prefix(i).contains(where: { $0.intersects(frame) }) else { return false }
            }
            return true
        }
        for capacity in [2, 4, 6, 9] {
            let sizes = [size, CGSize(width: 940, height: 282), CGSize(width: 1500, height: 874)]
            check(sizes.allSatisfy { bounds in
                (2...capacity).allSatisfy { count in
                    valid(Array(mixed.prefix(count)), capacity, bounds)
                        && valid(Array(mixed.suffix(count)), capacity, bounds)
                }
            }, "adaptive survey fits full and partial pages without overlap or shrinking photos at capacity \(capacity)")
        }
    }
}
