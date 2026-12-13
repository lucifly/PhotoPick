import SwiftUI
import Vision

struct FaceDetail: Sendable {
    let face: CGImage
    let eyes: CGImage?
    let scores: [Int?]
    let closed: Bool?
    let location: CGPoint

    // Vision uses a lower-left origin. Cropping uses upper-left coordinates
    // on the image after Image I/O has applied the EXIF orientation.
    static func bounds(_ normalized: CGRect, width: Int, height: Int) -> CGRect {
        let size = CGRect(x: 0, y: 0, width: width, height: height)
        return CGRect(x: normalized.minX * size.width, y: (1 - normalized.maxY) * size.height,
                      width: normalized.width * size.width, height: normalized.height * size.height)
            .integral.intersection(size)
    }

    static func inspect(_ image: CGImage, fallback: [CGRect]) -> [Self] {
        let detector = VNDetectFaceLandmarksRequest()
        #if PHOTO_PICK_TESTING && PHOTO_PICK_CPU_ONLY
        useTestCPU(detector)
        #endif
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([detector])
        let faces = detector.results ?? []
        let boxes = faces.isEmpty ? fallback : faces.map(\.boundingBox)
        let size = CGSize(width: image.width, height: image.height)
        let canvas = CGRect(origin: .zero, size: size)
        return boxes.enumerated().compactMap { index, box -> Self? in
            let rect = bounds(box, width: image.width, height: image.height)
            guard !rect.isEmpty, let face = image.cropping(to: rect) else { return nil }
            let obs = faces.indices.contains(index) ? faces[index] : nil
            let landmarks = obs?.landmarks
            let regions = [landmarks?.leftEye, landmarks?.rightEye]
            let points = regions.map { $0?.pointsInImage(imageSize: size) ?? [] }
            var strip = CGRect.null
            var scores: [Int?] = []
            for eye in points {
                guard PhotoAnalysis.eyeRatio(eye) != nil else { scores.append(nil); continue }
                let extent = eye.reduce(CGRect.null) {
                    $0.union(CGRect(x: $1.x, y: size.height - $1.y, width: 1, height: 1))
                }
                let area = extent.insetBy(dx: -extent.width * 0.35, dy: -extent.width * 0.42).integral.intersection(canvas)
                strip = strip.union(area)
                scores.append(image.cropping(to: area).flatMap(PhotoAnalysis.clarity))
            }
            let ratios = points.compactMap(PhotoAnalysis.eyeRatio)
            let confident = ratios.count == 2 && abs(obs?.yaw?.doubleValue ?? 0) < 0.6
            return Self(face: face, eyes: confident ? image.cropping(to: strip) : nil, scores: scores,
                        closed: confident ? ratios.allSatisfy { $0 < 0.17 } : nil,
                        location: CGPoint(x: box.midX, y: box.midY))
        }.sorted { $0.location.x < $1.location.x }
    }
}

struct PortraitDetail: View {
    let photo: Photo
    let fallback: [CGRect]
    @Binding var index: Int
    @State private var details: [FaceDetail] = []
    @State private var loaded: String?
    @State private var offset = 0

    var body: some View {
        HStack(spacing: 8) {
            if loaded != photo.previewKey {
                ProgressView().controlSize(.small)
                Text("正在核对眼部细节…")
            } else if details.isEmpty {
                Text("未检测到可复核的人脸")
            } else {
                let i = ((index + offset) % details.count + details.count) % details.count
                let entry = details[i]
                crop(entry.face).frame(width: 78)
                if let strip = entry.eyes { crop(strip).frame(maxWidth: 182) }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("人脸 \(i + 1)/\(details.count)")
                        if details.count > 1 {
                            Button { offset += 1 } label: { Image(systemName: "arrow.right.circle") }.buttonStyle(.plain)
                                .help("仅切换这一侧的人脸，按画面从左到右排列")
                        }
                    }
                    if let closed = entry.closed {
                        Text(closed ? "疑似闭眼" : "未见明显闭眼").foregroundStyle(closed ? Palette.rating : Palette.secondary)
                        Text("眼部清晰度 " + entry.scores.map { $0.map(String.init) ?? "—" }.joined(separator: " / "))
                            .help("局部纹理估计，满分 100。像素或纹理不足时显示横线。")
                    } else { Text("眼部不确定").foregroundStyle(Palette.secondary) }
                }.fixedSize(horizontal: true, vertical: false)
            }
        }.font(.system(size: 11)).frame(maxWidth: .infinity, minHeight: 78, maxHeight: 78)
            .padding(.vertical, 5).background(Palette.window)
            .task(id: photo.previewKey) {
                let key = photo.previewKey
                offset = 0
                let data = await PhotoPreview.load(photo, maximumPixelSize: 3200, preferEmbedded: false)
                guard !Task.isCancelled else { return }
                let result = await Task.detached(priority: .userInitiated) {
                    data?.image.map { FaceDetail.inspect($0, fallback: fallback) } ?? []
                }.value
                guard !Task.isCancelled else { return }
                details = result
                loaded = key
            }
    }

    private func crop(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit().frame(height: 76)
    }
}

struct FaceStrip: View {
    let photos: [Photo]
    let workspace: Workspace
    @State private var index = 0
    var keys:CanvasKeys? = nil
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("眼部复核 · 按画面从左到右排列，请核对是否为同一人")
                Spacer()
                Button("上一人") { index = max(0, index - 1) }.disabled(index == 0)
                Button("下一人") { index += 1 }
            }.font(.caption).controlSize(.small).padding(.horizontal, 10).frame(height: 27)
            HStack(spacing: 1) {
                ForEach(photos) { item in
                    PortraitDetail(photo: item, fallback: workspace.reviewResult?.faces[item.id]?.regions ?? [], index: $index)
                }
            }
        }.background(Palette.panel)
        .onReceive((keys ?? workspace.keys.main).face) { index = max(0,index + $0) }
    }
}
