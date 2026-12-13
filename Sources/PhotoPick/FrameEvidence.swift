import SwiftUI

enum Preference: String, CaseIterable {
    case neutral = "通用"
    case action = "运动"
    case people = "人像"
}

struct FrameEvidence: Sendable {
    let id: String
    let focus: Int?
    let subject: Int?
    let dark: Int
    let bright: Int
    let judged: Int
    let closed: Int

    static func read(_ photo: Photo, region: CGRect, portrait: PortraitInfo?) async -> Self? {
        guard let image = await PhotoPreview.load(photo, maximumPixelSize: 1600, preferEmbedded: false)?.image,
            !Task.isCancelled
        else { return nil }
        let crop = FaceDetail.bounds(region, width: image.width, height: image.height)
        let subject = image.cropping(to: crop).flatMap(PhotoAnalysis.clarity)
        var samples = [UInt8](repeating: 0, count: 128 * 128)
        guard
            samples.withUnsafeMutableBytes({ raw in
                guard
                    let context = CGContext(
                        data: raw.baseAddress, width: 128, height: 128, bitsPerComponent: 8,
                        bytesPerRow: 128, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: 128, height: 128))
                return true
            })
        else { return nil }
        return Self(
            id: photo.id, focus: PhotoAnalysis.clarity(image), subject: subject,
            dark: samples.filter { $0 <= 4 }.count * 100 / samples.count,
            bright: samples.filter { $0 >= 251 }.count * 100 / samples.count,
            judged: portrait?.assessed ?? 0, closed: portrait?.closed ?? 0)
    }

    func rank(_ preference: Preference) -> Double? {
        guard let subject else { return nil }
        let weight = preference == .neutral ? 0.6 : 0.9
        let penalty = preference == .people && judged > 0 && closed > 0 ? 18.0 : 0
        return weight * Double(subject) + (1 - weight) * Double(focus ?? subject) - penalty
    }
    var caption: String {
        let values = [subject, focus].map { $0.map(String.init) ?? "—" }.joined(separator: " / ")
        return "局部 / 全图 \(values)    高光 \(bright)% · 暗部 \(dark)%"
    }
}

struct EvidenceView: View {
    let photos: [Photo]
    let workspace: Workspace
    @State private var style: Preference = .neutral
    @State private var area = 0
    @State private var results: [FrameEvidence] = []
    @State private var done = false
    private var faceCount: Int { photos.compactMap { workspace.reviewResult?.faces[$0.id]?.regions.count }.max() ?? 0 }
    private var suggestion: String {
        let ranked = results.compactMap { e in e.rank(style).map { (e, $0) } }.sorted { $0.1 > $1.1 }
        guard done else { return "正在比较本页预览…" }
        guard ranked.count > 1 else { return "可比较的主体细节不足，请放大核对" }
        let (a, best) = ranked[0]
        let (b, next) = ranked[1]
        let title = best - next < 4 ? "接近 · \(a.id) 与 \(b.id)" : "建议核对 \(a.id)"
        var reasons = [String]()
        if let x = a.subject, let y = b.subject { reasons.append("局部清晰度 \(x) 对 \(y)") }
        if let x = a.focus, let y = b.focus { reasons.append("全图 \(x) 对 \(y)") }
        if style == .people { reasons.append("可判读 \(a.judged) 人，疑似闭眼 \(a.closed) 人") }
        return title + "　" + reasons.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("局部推荐 · 实验").font(.headline)
                Picker("偏好", selection: $style) {
                    ForEach(Preference.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(width: 210)
                Picker("主体", selection: $area) {
                    Text("中心").tag(0)
                    ForEach(1..<10, id: \.self) { i in Text("九宫格 \(i)").tag(i) }
                    ForEach(0..<faceCount, id: \.self) { i in Text("左起第 \(i+1) 人").tag(i + 10) }
                }.frame(width: 170)
                Spacer()
                Text("预览估计 · 曝光仅提示").foregroundStyle(Palette.secondary)
            }
            Text(suggestion).lineLimit(1).truncationMode(.middle).help(suggestion)
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(results, id: \.id) { item in
                        Text((item.id as NSString).lastPathComponent + "  " + item.caption)
                            .foregroundStyle(item.bright >= 5 || item.dark >= 10 ? Palette.rating : Palette.secondary)
                    }
                }
            }.frame(height: 22)
        }.font(.caption).padding(10).background(Palette.panel)
            .task(id: photos.map(\.previewKey) + [String(area)]) {
                results = []
                done = false
                for photo in photos {
                    guard !Task.isCancelled else { return }
                    let portrait = workspace.reviewResult?.faces[photo.id]
                    let region: CGRect
                    if area >= 10 {
                        guard let list = portrait?.regions, list.indices.contains(area - 10) else { continue }
                        region = list[area - 10]
                    } else if area == 0 {
                        region = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
                    } else {
                        region = CGRect(
                            x: Double((area - 1) % 3) / 3, y: Double(2 - (area - 1) / 3) / 3, width: 1.0 / 3,
                            height: 1.0 / 3)
                    }
                    if let item = await FrameEvidence.read(photo, region: region, portrait: portrait), !Task.isCancelled {
                        results.append(item)
                    }
                }
                if !Task.isCancelled { done = true }
            }
    }
}
