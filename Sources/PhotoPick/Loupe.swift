import SwiftUI

struct Loupe: View {
    let photo: Photo
    let workspace: Workspace
    @Binding var zoom: ComparisonViewport
    let keys:CanvasKeys
    @Environment(\.displayScale) private var scale
    @State private var interaction: ComparisonViewport?
    @State private var loaded: String?
    @State private var data: PreviewData?
    @State private var ready = 0

    var body: some View {
        GeometryReader { geo in
            let current = loaded == photo.previewKey ? data : nil
            let size = current?.originalSize ?? CGSize(width: photo.aspect, height: 1)
            let layout = ComparisonLayout(pane: geo.size, image: size)
            let detail = ComparisonResolution(layout: layout, displayScale: scale, original: current?.originalSize)
            let pixels = detail.requestedPixels(at: zoom.zoom)
            let position = (interaction ?? zoom).bounded(to: [layout])
            let range = min(1, detail.originalPixelZoom ?? 1)...max(8, detail.originalPixelZoom ?? 1)
            ZStack {
                Palette.canvas
                if let image = current?.image {
                    ComparisonPointerSurface(image: image, imageRect: layout.imageRect(for: position), canPan: position.zoom > 1,
                        focus: { interaction = nil },
                        pan: { delta, finished in
                            update(zoom.panned(by: delta, from: layout, in: [layout]), finished)
                        },
                        magnify: { amount, anchor, phase in
                            if phase.contains(.cancelled) { interaction = nil; return }
                            update(zoom.magnified(to: zoom.zoom * amount, around: anchor, from: layout, in: [layout], range: range),
                                   phase.isEmpty || phase.contains(.ended))
                        })
                } else if current == nil { ProgressView().controlSize(.small) }
                else { Label(workspace.offline ? "此照片没有离线预览" : "无法解码照片", systemImage: "photo.badge.exclamationmark") }
            }
            .onReceive(keys.zoom) { key in
                interaction = nil
                zoom = key.apply(to:zoom,layouts:[layout],actual:workspace.offline ? nil : detail.originalPixelZoom)
            }
            .overlay(alignment: .bottomTrailing) {
                if let current, let image = current.image {
                    HStack(spacing: 7) {
                        if workspace.offline { Text("离线预览 · \(image.width) × \(image.height)") }
                        else if ready < pixels { Text("预览 · 正在载入细节") }
                        else if current.rasterPixels < min(pixels, Int(max(size.width, size.height))) - 1 { Text("低分辨率预览") }
                        else if position.zoom != 1 { Text("\(image.width) × \(image.height)") }
                        if !workspace.offline, let actual = detail.originalPixelZoom, actual.isFinite, actual > 0 {
                            Button(abs(position.zoom - actual) < 0.001 ? "适合窗口" : "1:1") {
                                zoom = abs(position.zoom - actual) < 0.001 ? ComparisonViewport() :
                                    zoom.magnified(to: actual, around: .center, from: layout, in: [layout], range: range)
                            }.buttonStyle(.plain).help("按原始像素查看")
                        } else { Text("受限预览") }
                    }.font(.caption).padding(6).background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 4)).padding(5)
                }
            }
            .task(id: "\(photo.previewKey)#\(pixels)") {
                let key = photo.previewKey
                if loaded != key {
                    interaction = nil
                    let quick = await PhotoPreview.load(photo, maximumPixelSize: 1600)
                    guard !Task.isCancelled else { return }
                    if let quick, quick.image != nil { loaded = key; data = quick; ready = 0 }
                }
                guard loaded != key || ready < pixels else { return }
                let result = await PhotoPreview.load(photo, maximumPixelSize: pixels, preferEmbedded: false)
                guard !Task.isCancelled, let result else { return }
                if loaded != key || result.rasterPixels >= (data?.rasterPixels ?? 0) { data = result }
                loaded = key
                ready = pixels
            }
            .task(id: photo.previewKey) {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let index = workspace.selectionIndex else { return }
                let neighbors = [index + 1, index - 1].compactMap { i in
                    workspace.visiblePhotos.indices.contains(i) ? workspace.visiblePhotos[i] : nil
                }
                for neighbor in neighbors {
                    guard !Task.isCancelled else { return }
                    _ = await PhotoPreview.load(neighbor, maximumPixelSize: 1600, prefetch: true)
                }
            }
        }
    }

    private func update(_ value: ComparisonViewport, _ finished: Bool) {
        if finished { zoom = value; interaction = nil }
        else { interaction = value }
    }
}
