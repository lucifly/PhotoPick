import SwiftUI

struct PreviewMetrics: Sendable {
    let channels: [[Double]]
    let clarity: Int?

    init?(_ image: CGImage) {
        let width = 256, height = 160
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        var bins = Array(repeating: Array(repeating: 0.0, count: 128), count: 3)
        let ok = rgba.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        for i in stride(from: 0, to: rgba.count, by: 4) {
            for channel in 0..<3 { bins[channel][Int(rgba[i + channel]) / 2] += 1 }
        }
        let peak = max(1, bins.compactMap { $0.max() }.max() ?? 1)
        channels = bins.map { values in values.map { sqrt($0 / peak) } }
        clarity = PhotoAnalysis.clarity(image)
    }
}

struct Inspector: View {
    let workspace: Workspace
    let photo: Photo
    let detailsOnly: Bool
    @State private var stats: PreviewMetrics?
    @State private var info: PhotoInformation?
    @State private var loaded: String?

    private var current: PreviewMetrics? { loaded == photo.previewKey ? stats : nil }
    private var histogram: some View {
        Canvas { context, size in
            guard let current else { return }
            context.blendMode = .screen
            for (index, series) in current.channels.enumerated() {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (x, value) in series.enumerated() {
                    path.addLine(to: CGPoint(x: CGFloat(x) * size.width / 127, y: (1 - value) * size.height))
                }
                let color: Color = [.red, .green, .blue][index]
                context.stroke(path, with: .color(color.opacity(0.82)), lineWidth: 1)
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                context.fill(path, with: .color(color.opacity(0.13)))
            }
        }.frame(height: 94).background(Color(white: 0.135))
            .help("当前照片的 sRGB 预览直方图")
    }

    private var exposure: some View {
        HStack {
            if let info, loaded == photo.previewKey {
                if let iso = info.iso { Text("ISO \(iso)"); Spacer() }
                if let mm = info.focalLength { Text(mm.formatted() + " mm"); Spacer() }
                if let f = info.aperture { Text("ƒ/" + f.formatted()); Spacer() }
                if let s = info.exposure {
                    Text(s < 0.5 ? "1/" + (1 / s).rounded().formatted(.number.grouping(.never)) : s.formatted() + " s")
                }
                if info.exposure == nil && info.iso == nil { Text(photo.format + "  ·  预览直方图") }
            }
        }.font(.system(size: 11)).lineLimit(1).padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 25).background(Color(white: 0.14))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                histogram
                exposure
                panel("照片信息") {
                    Text(photo.name).lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(photo.relativePath)
                    Text(photo.subfolder.isEmpty ? workspace.folder?.lastPathComponent ?? "" : photo.subfolder)
                        .font(.caption).foregroundStyle(Palette.secondary).lineLimit(2)
                    if let mate = workspace.pairs[photo.id] {
                        Label(mate, systemImage: "link").font(.caption).lineLimit(1).truncationMode(.middle)
                    }
                }
                if !detailsOnly {
                    panel(workspace.effectiveCount > 1 ? "选片 · 作用于 \(workspace.effectiveCount) 张" : "选片") {
                        if let value = current?.clarity {
                            HStack { Text("预览清晰度"); Spacer(); Text("\(value) / 100") }.font(.caption)
                            ProgressView(value: Double(value), total: 100).tint(Palette.accent)
                                .help("按当前照片的预览估算，低纹理场景请放大确认。")
                        }
                        if let face = workspace.reviewResult?.faces[photo.id] {
                            Text(face.summary).font(.caption).foregroundStyle(Palette.secondary)
                        }
                        HStack { Text("评分"); Spacer(); Text(workspace.effectiveCount > 1 ? workspace.bulkRating?.title ?? "混合评分" : workspace.ratingDescription(photo)) }.font(.caption)
                        LabelControls(workspace: workspace)
                        HStack {
                            decision(.keep)
                            decision(.reject)
                        }
                        Button("重置标记") { workspace.mark(.pending) }
                            .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.secondary)
                    }
                }
                panel("文件与拍摄参数") { PhotoInformationRows(photo: photo) }
                Rule()
                Button("在 Finder 中显示", systemImage: "arrow.up.forward.app") {
                    NSWorkspace.shared.activateFileViewerSelecting([photo.url])
                }.buttonStyle(.plain).font(.caption).padding(16).disabled(workspace.offline)
            }
        }.background(Palette.panel)
        .task(id: photo.previewKey) {
            let key = photo.previewKey
            guard let image = await PhotoPreview.load(photo, maximumPixelSize: 768)?.image, !Task.isCancelled else { return }
            let result = await Task.detached(priority: .utility) { (PreviewMetrics(image), photo.info) }.value
            guard !Task.isCancelled else { return }
            stats = result.0
            info = result.1
            loaded = key
        }
    }

    private func panel<V: View>(_ title: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rule()
            VStack(alignment: .leading, spacing: 11) {
                Text(title).font(.system(size: 13, weight: .semibold))
                content()
            }.padding(.horizontal, 16).padding(.vertical, 6)
        }.padding(.bottom, 9)
    }

    private func decision(_ status: PickStatus) -> some View {
        Button { workspace.mark(status) } label: {
            Label(status.title, systemImage: status == .keep ? "flag" : "flag.slash").frame(maxWidth: .infinity)
        }.buttonStyle(ControlStyle(height: 28, kind: workspace.effectiveCount == 1 && workspace.status(photo) == status ? .primary : .muted))
    }
}
