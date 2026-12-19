import Foundation

enum ShootingStyle: String, CaseIterable, Codable {
    case general = "通用", portrait = "人像", landscape = "风光", event = "活动", wedding = "婚礼"
    var weights: (face: Double, eyes: Double, exposure: Double) {
        switch self {
        case .general: (0.50, 0.15, 0.12)
        case .portrait: (0.85, 0.22, 0.08)
        case .landscape: (0, 0, 0.28)
        case .event: (0.55, 0.18, 0.07)
        case .wedding: (0.72, 0.30, 0.20)
        }
    }
    var explanation: String {
        switch self {
        case .general: "兼顾全图、人脸和曝光"
        case .portrait: "优先脸部清晰度和睁眼"
        case .landscape: "重视全图细节和曝光，忽略人物"
        case .event: "兼顾动作清晰度和人物，降低曝光权重"
        case .wedding: "重视合影睁眼、脸部细节和高光"
        }
    }
}

struct Clipping: Codable, Sendable {
    let dark: Double
    let bright: Double

    init(_ samples: [UInt8]) {
        let total = Double(max(samples.count, 1))
        dark = Double(samples.filter { $0 <= 4 }.count) / total
        bright = Double(samples.filter { $0 >= 251 }.count) / total
    }
    var warning: String? {
        if bright >= 0.25 && dark >= 0.4 { return "明暗两端细节不足" }
        if bright >= 0.25 { return "疑似过曝" }
        if dark >= 0.40 { return "疑似欠曝" }
        return nil
    }
    var summary: String {
        "\(warning ?? "曝光") · 高光 \(Int(bright * 100))% · 暗部 \(Int(dark * 100))%（预览估算）"
    }
}

struct FrameQuality: Sendable {
    let focus: Double?
    let clipping: Clipping?
    let portrait: PortraitInfo?

    func score(_ style: ShootingStyle) -> Double? {
        guard let base = focus else { return nil }
        let weights = style.weights
        let detail = min(1, max(0, base))
        var value = detail
        if let face = portrait {
            if let sharpness = face.sharpness {
                value += weights.face * (sharpness - detail)
            }
            if face.assessed > 0 && face.closed > 0 {
                value -= weights.eyes * (0.65 + 0.35 * Double(face.closed) / Double(face.assessed))
            }
        }
        if let clipping {
            let loss = max(clipping.bright / 0.25, clipping.dark / 0.40)
            value -= weights.exposure * min(1, max(0, loss - 0.3))
        }
        return value
    }
}

extension ReviewResult {
    func ranked(_ group: ReviewGroup, style: ShootingStyle) -> ReviewGroup {
        var winner = group.recommendedID
        var best = winner.flatMap { quality[$0]?.score(style) } ?? -Double.infinity
        for photo in group.photos {
            if let score = quality[photo.id]?.score(style), score > best {
                best = score
                winner = photo.id
            }
        }
        return ReviewGroup(photos: group.photos, recommendedID: winner, similarity: group.similarity)
    }
    func comparisonHint(_ left: Photo, _ right: Photo, style: ShootingStyle) -> String {
        guard let a = quality[left.id]?.score(style), let b = quality[right.id]?.score(style) else { return "依据不足 · 请核对" }
        if abs(a - b) < 0.05 { return "评分接近 · 请核对" }
        return (a > b ? "左图" : "右图") + (abs(a - b) < 0.15 ? "略优" : "优势明显")
    }
}
