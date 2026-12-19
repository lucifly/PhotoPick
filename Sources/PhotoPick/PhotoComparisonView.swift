import AppKit
import SwiftUI

struct ComparisonLayout {
    let pane: CGSize
    let fitted: CGSize

    init(pane: CGSize, image: CGSize) {
        self.pane = CGSize(width: max(1, pane.width), height: max(1, pane.height))
        // A placeholder may carry an aspect ratio such as 2/3 by 1, not pixel dimensions.
        let width = image.width.isFinite && image.width > 0 ? image.width : 1
        let height = image.height.isFinite && image.height > 0 ? image.height : 1
        let scale = min(self.pane.width / width, self.pane.height / height)
        fitted = CGSize(width: width * scale, height: height * scale)
    }

    func imageRect(for view: ComparisonViewport) -> CGRect {
        let size = CGSize(width: fitted.width * view.zoom, height: fitted.height * view.zoom)
        return CGRect(
            x: pane.width / 2 - size.width * view.center.x,
            y: pane.height / 2 - size.height * view.center.y,
            width: size.width, height: size.height
        )
    }
}

struct ComparisonViewport: Equatable {
    static let maximumZoom: CGFloat = 8

    var zoom: CGFloat = 1
    var center = CGPoint(x: 0.5, y: 0.5)

    func bounded(to layouts: [ComparisonLayout]) -> Self {
        let xInset = layouts.reduce(CGFloat(0.5)) { min($0, $1.pane.width / (2 * $1.fitted.width * zoom)) }
        let yInset = layouts.reduce(CGFloat(0.5)) { min($0, $1.pane.height / (2 * $1.fitted.height * zoom)) }
        return Self(
            zoom: zoom,
            center: CGPoint(x: min(1 - xInset, max(xInset, center.x)), y: min(1 - yInset, max(yInset, center.y)))
        )
    }

    func panned(by translation: CGSize, from source: ComparisonLayout, in layouts: [ComparisonLayout]) -> Self {
        let current = bounded(to: layouts)
        return Self(
            zoom: zoom,
            center: CGPoint(
                x: current.center.x - translation.width / (source.fitted.width * zoom),
                y: current.center.y - translation.height / (source.fitted.height * zoom)
            )
        ).bounded(to: layouts)
    }

    func magnified(
        to amount: CGFloat, around anchor: UnitPoint, from source: ComparisonLayout, in layouts: [ComparisonLayout],
        range: ClosedRange<CGFloat> = 1...Self.maximumZoom
    ) -> Self {
        let target = min(range.upperBound, max(range.lowerBound, amount))
        let oldCenter = bounded(to: layouts).center
        let difference = 1 / zoom - 1 / target
        return Self(
            zoom: target,
            center: CGPoint(
                x: oldCenter.x + (anchor.x - 0.5) * source.pane.width / source.fitted.width * difference,
                y: oldCenter.y + (anchor.y - 0.5) * source.pane.height / source.fitted.height * difference
            )
        ).bounded(to: layouts)
    }
}

struct ComparisonResolution {
    let layout: ComparisonLayout
    let displayScale: CGFloat
    let original: CGSize?

    private var fittedPixels: CGFloat { max(layout.fitted.width, layout.fitted.height) * max(1, displayScale) }

    var detailLimit: Int { PhotoPreview.detailPixelLimit(for: original) }

    var originalPixelZoom: CGFloat? {
        guard let original else { return nil }
        let pixels = max(original.width, original.height)
        return pixels <= CGFloat(detailLimit) ? pixels / fittedPixels : nil
    }

    func requestedPixels(at zoom: CGFloat) -> Int {
        let needed = (fittedPixels * zoom).rounded(.up)
        let tier = [1600, 2400, 3600, 5000, 6500, 8192, 10_240, 12_000].first { CGFloat($0) >= needed }
        return min(detailLimit, tier ?? detailLimit)
    }
}

@MainActor
struct PhotoComparisonView: View {
    let reference: Photo
    let candidate: Photo
    let workspace: Workspace
    let reviewing: Bool
    private var keys: CanvasKeys { reviewing ? workspace.keys.review : workspace.keys.main }

    private struct LoadedPreview {
        let key: String
        let requestedPixels: Int
        let data: PreviewData

        var size: CGSize? {
            guard let image = data.image else { return nil }
            return CGSize(width: data.width ?? image.width, height: data.height ?? image.height)
        }
    }

    private let toolbarHeight: CGFloat = 35
    @Environment(\.displayScale) private var displayScale
    @State private var left: LoadedPreview?
    @State private var right: LoadedPreview?
    @State private var viewport = ComparisonViewport()
    @State private var faceIndex: Int?

    private var sharedFaces: Int {
        let faces = workspace.reviewResult?.faces
        return min(faces?[reference.id]?.regions.count ?? 0, faces?[candidate.id]?.regions.count ?? 0)
    }

    private func region(_ photo: Photo, at index: Int) -> CGRect? {
        guard let regions = workspace.reviewResult?.faces[photo.id]?.regions,
              regions.indices.contains(index) else { return nil }
        return regions[index]
    }

    private func focusFace() {
        let count = sharedFaces
        guard count > 0 else { return }
        let index = ((faceIndex ?? -1) + 1) % count
        guard let a = region(reference, at: index), let b = region(candidate, at: index) else { return }
        faceIndex = index
        interactionViewport = nil
        viewport = ComparisonViewport(zoom: min(8, max(2, 0.68 / max(a.width, b.width))),
                                      center: CGPoint(x: a.midX, y: 1 - a.midY))
    }

    private func aligned(_ position: ComparisonViewport, layout: ComparisonLayout) -> ComparisonViewport {
        guard position.zoom > 1, let i = faceIndex,
              let a = region(reference, at: i), let b = region(candidate, at: i) else { return position }
        var right = position
        right.center.x += b.midX - a.midX
        right.center.y += a.midY - b.midY
        return right.bounded(to: [layout])
    }
    @State private var interactionViewport: ComparisonViewport?
    @FocusState private var canvasesFocused: Bool

    private var activeViewport: ComparisonViewport { interactionViewport ?? viewport }

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: (geometry.size.width - 1) / 2, height: geometry.size.height - toolbarHeight)
            let leftImage = left?.key == reference.previewKey ? left : nil
            let rightImage = right?.key == candidate.previewKey ? right : nil
            let leftLayout = ComparisonLayout(pane: size, image: leftImage?.size ?? rightImage?.size ?? size)
            let rightLayout = ComparisonLayout(pane: size, image: rightImage?.size ?? leftImage?.size ?? size)
            let layouts = [leftLayout, rightLayout]
            let position = activeViewport.bounded(to: layouts)
            let leftResolution = ComparisonResolution(layout: leftLayout, displayScale: displayScale, original: leftImage?.data.originalSize)
            let rightResolution = ComparisonResolution(layout: rightLayout, displayScale: displayScale, original: rightImage?.data.originalSize)
            let leftPixels = leftResolution.requestedPixels(at: viewport.zoom)
            let rightPixels = rightResolution.requestedPixels(at: viewport.zoom)
            let originalZoom = reference.offlineCache == nil ? leftResolution.originalPixelZoom : nil
            let zoomRange = min(1, originalZoom ?? 1)...max(ComparisonViewport.maximumZoom, originalZoom ?? 1)
            let isUpgrading = (leftImage.map { $0.requestedPixels < leftPixels } ?? false)
                || (rightImage.map { $0.requestedPixels < rightPixels } ?? false)
            let originalAvailable = leftImage.map {
                $0.data.image != nil && ($0.requestedPixels < leftResolution.detailLimit || $0.data.rasterPixels == leftResolution.detailLimit)
            } ?? false

            let ready = leftImage?.data.image != nil && rightImage?.data.image != nil
            let rendered = ready ? [reference.previewKey, candidate.previewKey] : []
            let swapped = reviewing && workspace.swappingPreview
            let rightPosition = aligned(position, layout: rightLayout)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    pane(swapped ? candidate : reference, preview: swapped ? rightImage : leftImage,
                         geometry: swapped ? rightLayout : leftLayout, layouts: layouts,
                         position: swapped ? rightPosition : position, zoomRange: zoomRange)
                    Rule(vertical: true)
                    pane(swapped ? reference : candidate, preview: swapped ? leftImage : rightImage,
                         geometry: swapped ? leftLayout : rightLayout, layouts: layouts,
                         position: swapped ? position : rightPosition, zoomRange: zoomRange)
                }
                .overlay(alignment: .top) {
                    if swapped {
                        Text("临时互换 · 松开复原").padding(7).background(.ultraThinMaterial, in: Capsule()).padding(6)
                    } else if !ready && reviewing {
                        Text("等待两侧预览 · 直选暂停").font(.caption).padding(6)
                            .background(.ultraThinMaterial, in: Capsule()).padding(5)
                    }
                }
                .onChange(of: rendered, initial: true) { _, keys in
                    if reviewing { workspace.renderedPair = keys }
                }
                .frame(height: max(1, size.height))
                .focusable()
                .focused($canvasesFocused)
                .onKeyPress { key in
                    handleKey(key, in: layouts, range: zoomRange)
                }
                zoomBar(
                    width: geometry.size.width, position: position, layouts: layouts, range: zoomRange,
                    originalZoom: originalAvailable ? originalZoom : nil, isUpgrading: isUpgrading
                )
            }
            .onReceive(keys.focusFace) { focusFace() }
            .onReceive(keys.zoom) { key in
                if key == .fit || key == .toggle { faceIndex = nil }
                interactionViewport = nil
                viewport = key.apply(to:viewport,layouts:layouts,actual:originalAvailable ? originalZoom : nil)
            }
            .task(id: "\(reference.previewKey)|\(leftPixels)") {
                await load(reference, into: $left, pixels: leftPixels)
            }
            .task(id: "\(candidate.previewKey)|\(rightPixels)") {
                await load(candidate, into: $right, pixels: rightPixels)
            }
        }
    }

    private func pane(
        _ photo: Photo, preview: LoadedPreview?, geometry: ComparisonLayout,
        layouts: [ComparisonLayout], position: ComparisonViewport, zoomRange: ClosedRange<CGFloat>
    ) -> some View {
        ZStack {
            Palette.canvas
            if preview == nil {
                ProgressView().controlSize(.small)
            } else if preview?.data.image == nil {
                Label("无法预览", systemImage: "photo.badge.exclamationmark")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
            }
        }
        .frame(width: geometry.pane.width, height: geometry.pane.height)
        .clipped()
        .overlay {
            ComparisonPointerSurface(
                image: preview?.data.image,
                imageRect: geometry.imageRect(for: position),
                canPan: position.zoom > 1,
                focus: {
                    interactionViewport = nil
                    canvasesFocused = true
                },
                pan: { translation, finished in
                    updateInteraction(
                        viewport.panned(by: translation, from: geometry, in: layouts),
                        finished: finished
                    )
                },
                magnify: { factor, anchor, phase in
                    if phase.contains(.cancelled) {
                        interactionViewport = nil
                    } else {
                        updateInteraction(
                            viewport.magnified(
                                to: viewport.zoom * factor, around: anchor, from: geometry, in: layouts, range: zoomRange
                            ),
                            finished: phase.isEmpty || phase.contains(.ended)
                        )
                    }
                }
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.name)
    }

    private func pairButton(_ choice: PairChoice) -> some View {
        let bothMarked = workspace.status(reference) == choice.mark && workspace.status(candidate) == choice.mark
        let selected = reviewing ? workspace.reviewCursor.pairChoice == choice : bothMarked
        let blocked = reviewing && workspace.reviewPairMarks(choice).isEmpty
        let hint = reviewing ? "回车确认，仅处理当前两张" : "仅标记当前两张，⌘Z 一起撤销"
        return Button {
            if reviewing { workspace.stageReviewPair(choice) }
            else { workspace.markBothCompared(choice) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: choice.mark.symbol)
                    .foregroundStyle(choice == .keep ? Color.green : Palette.reject)
                Text(choice.title)
                Text(choice.shortcut).font(.caption).foregroundStyle(Palette.secondary)
            }.padding(.horizontal, 8)
        }
        .buttonStyle(ControlStyle(height: 26, kind: selected ? .selected : .muted))
        .fixedSize()
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(reviewing ? blocked : bothMarked)
        .help(blocked ? "自动审阅不会覆盖已有标记" : "\(choice.title)  \(choice.shortcut) · \(hint)")
    }

    private func zoomBar(
        width: CGFloat, position: ComparisonViewport, layouts: [ComparisonLayout], range: ClosedRange<CGFloat>,
        originalZoom: CGFloat?, isUpgrading: Bool
    ) -> some View {
        let zoom = Double(position.zoom)
        let multiplier = zoom.formatted(.number.precision(.fractionLength(0...1))) + "×"
        let percentage = zoom.formatted(.percent.precision(.fractionLength(0)))
        return HStack(spacing: 4) {
            zoomButton("同步缩小", symbol: "minus", factor: 1 / 1.5, layouts: layouts, range: range)
                .disabled(position.zoom <= range.lowerBound)
            Button {
                reset()
            } label: {
                Text(multiplier)
                    .monospacedDigit()
                    .frame(minWidth: 36)
            }
            .buttonStyle(ControlStyle(height: 26, kind: .muted))
            .accessibilityLabel("适合窗口")
            .accessibilityValue("当前缩放 " + percentage)
            .help("恢复适合窗口（0）")
            zoomButton("同步放大", symbol: "plus", factor: 1.5, layouts: layouts, range: range)
                .disabled(position.zoom >= range.upperBound)
            if let originalZoom {
                Button {
                    setZoom(to: originalZoom, in: layouts, range: range)
                } label: {
                    Text("1:1").monospacedDigit().padding(.horizontal, 7)
                }
                .buttonStyle(ControlStyle(height: 26, kind: abs(position.zoom - originalZoom) < 0.001 ? .selected : .muted))
                .accessibilityLabel("原始像素")
                .help("左图按原始像素显示，右图跟随相同的画面范围")
            }
            if sharedFaces > 0 {
                Button { focusFace() } label: {
                    Image(systemName: "viewfinder.circle").frame(width: 25)
                }.buttonStyle(ControlStyle(height: 26, kind: faceIndex == nil ? .muted : .selected))
                    .help("同步放大人脸，按从左到右的顺序循环，人物需人工核对 · F")
                    .accessibilityLabel("同步定位人脸")
            }
            Spacer(minLength: 8)
            if width >= 590, let a = left?.data.image, let b = right?.data.image,
               left?.key == reference.previewKey, right?.key == candidate.previewKey {
                Text("\(a.width)×\(a.height)  /  \(b.width)×\(b.height)")
                    .font(.caption2).foregroundStyle(Palette.secondary).lineLimit(1)
                    .help("左、右当前解码像素")
            }
            if isUpgrading {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    if width >= 760 { Text("正在加载细节") }
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondary)
            } else if width >= 810 {
                Label(reviewing ? "按住反引号互换" : "同步平移", systemImage: "hand.draw")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .help("放大后拖动任一照片，也可按 ⌥⇧方向键平移。")
            }
            Spacer(minLength: 4)
            pairButton(.keep)
            pairButton(.reject)
        }
        .padding(.horizontal, 10)
        .frame(height: toolbarHeight)
        .background(Palette.panel)
        .overlay(alignment: .top) { Rule() }
    }

    private func zoomButton(
        _ label: String, symbol: String, factor: CGFloat,
        layouts: [ComparisonLayout], range: ClosedRange<CGFloat>
    ) -> some View {
        Button {
            setZoom(to: viewport.zoom * factor, in: layouts, range: range)
        } label: {
            Image(systemName: symbol).frame(width: 27)
        }
        .buttonStyle(ControlStyle(height: 26, kind: .plain))
        .accessibilityLabel(label)
        .help(label)
    }

    private func reset() {
        faceIndex = nil
        viewport = ComparisonViewport()
        interactionViewport = nil
        canvasesFocused = true
    }

    private func setZoom(to amount: CGFloat, in layouts: [ComparisonLayout], range: ClosedRange<CGFloat>) {
        viewport = viewport.magnified(to: amount, around: .center, from: layouts[0], in: layouts, range: range)
        interactionViewport = nil
        canvasesFocused = true
    }

    private func updateInteraction(_ next: ComparisonViewport, finished: Bool) {
        if finished { viewport = next }
        interactionViewport = finished ? nil : next
    }

    private func handleKey(_ key: KeyPress, in layouts: [ComparisonLayout], range: ClosedRange<CGFloat>) -> KeyPress.Result {
        guard key.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
        switch key.characters {
        case "+", "=":
            setZoom(to: viewport.zoom * 1.5, in: layouts, range: range)
            return .handled
        case "-", "−":
            setZoom(to: viewport.zoom / 1.5, in: layouts, range: range)
            return .handled
        case "0":
            reset()
            return .handled
        default: break
        }
        guard viewport.zoom > 1 else { return .ignored }
        let step: CGFloat = 32
        let movement: CGSize
        switch key.key {
        case .leftArrow: movement = CGSize(width: step, height: 0)
        case .rightArrow: movement = CGSize(width: -step, height: 0)
        case .upArrow: movement = CGSize(width: 0, height: step)
        case .downArrow: movement = CGSize(width: 0, height: -step)
        default: return .ignored
        }
        viewport = viewport.panned(by: movement, from: layouts[0], in: layouts)
        return .handled
    }

    private func load(_ photo: Photo, into slot: Binding<LoadedPreview?>, pixels: Int) async {
        if slot.wrappedValue?.key != photo.previewKey { slot.wrappedValue = nil }
        if let existing = slot.wrappedValue, existing.requestedPixels >= pixels { return }
        if slot.wrappedValue == nil, let quick = await PhotoPreview.load(photo, maximumPixelSize: 1600), quick.image != nil, !Task.isCancelled {
            slot.wrappedValue = LoadedPreview(key: photo.previewKey, requestedPixels: 0, data: quick)
        }
        guard let data = await PhotoPreview.load(photo, maximumPixelSize: pixels, preferEmbedded: false),
              !Task.isCancelled else { return }
        let previous = slot.wrappedValue
        if let previous, previous.key != photo.previewKey || previous.requestedPixels >= pixels { return }
        let best = previous.map { $0.data.rasterPixels > data.rasterPixels ? $0.data : data } ?? data
        slot.wrappedValue = LoadedPreview(key: photo.previewKey, requestedPixels: pixels, data: best)
    }
}

struct ComparisonPointerSurface: NSViewRepresentable {
    let image: CGImage?
    let imageRect: CGRect
    let canPan: Bool
    let focus: () -> Void
    let pan: (CGSize, Bool) -> Void
    let magnify: (CGFloat, UnitPoint, NSEvent.Phase) -> Void

    var doubleClick: (() -> Void)? = nil
    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.setImage(image, in: imageRect)
        view.canPan = canPan
        view.focus = focus
        view.doubleClick = doubleClick
        view.pan = pan
        view.zoom = magnify
    }

    final class Surface: NSView {
        var doubleClick: (() -> Void)?
        var focus: (() -> Void)?
        var pan: ((CGSize, Bool) -> Void)?
        var zoom: ((CGFloat, UnitPoint, NSEvent.Phase) -> Void)?
        var canPan = false {
            didSet {
                if canPan != oldValue { window?.invalidateCursorRects(for: self) }
            }
        }

        private var dragOrigin: CGPoint?
        private var pinchAnchor: UnitPoint?
        private var pinchScale: CGFloat = 1
        private var image: CGImage?
        private var imageRect: CGRect = .zero

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            if canPan { addCursorRect(bounds, cursor: .openHand) }
        }

        func setImage(_ next: CGImage?, in rect: CGRect) {
            guard image !== next || imageRect != rect else { return }
            image = next
            imageRect = rect
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
            let backing = convertToBacking(imageRect)
            let exact = abs(backing.width - CGFloat(image.width)) < 0.5
                && abs(backing.height - CGFloat(image.height)) < 0.5
            let rect = exact ? convertFromBacking(CGRect(
                x: backing.minX.rounded(), y: backing.minY.rounded(), width: CGFloat(image.width), height: CGFloat(image.height)
            )) : imageRect
            context.saveGState()
            context.clip(to: bounds)
            context.interpolationQuality = exact ? .none : .high
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            context.restoreGState()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            needsDisplay = true
        }

        override func mouseDown(with event: NSEvent) {
            focus?()
            if event.clickCount == 2 {
                if let doubleClick { doubleClick(); return }
                let p = point(for: event)
                zoom?(canPan ? 0.001 : 2, UnitPoint(x: p.x / max(1, bounds.width), y: p.y / max(1, bounds.height)), [])
                return
            }
            dragOrigin = canPan ? point(for: event) : nil
            if dragOrigin != nil { NSCursor.closedHand.set() }
        }

        override func mouseDragged(with event: NSEvent) {
            if let dragOrigin {
                pan?(movement(from: dragOrigin, to: point(for: event)), false)
            }
        }

        override func mouseUp(with event: NSEvent) {
            if let dragOrigin {
                pan?(movement(from: dragOrigin, to: point(for: event)), true)
                self.dragOrigin = nil
                NSCursor.openHand.set()
            }
        }

        override func scrollWheel(with event: NSEvent) {
            let location = point(for: event)
            let anchor = UnitPoint(x: location.x / max(1, bounds.width), y: location.y / max(1, bounds.height))
            let speed = event.hasPreciseScrollingDeltas ? 0.005 : 0.10
            zoom?(exp(event.scrollingDeltaY * speed), anchor, [])
        }

        override func magnify(with event: NSEvent) {
            let phase = event.phase
            if pinchAnchor == nil || phase.contains(.began) {
                let location = point(for: event)
                pinchAnchor = UnitPoint(x: location.x / max(1, bounds.width), y: location.y / max(1, bounds.height))
                pinchScale = 1
            }
            pinchScale += event.magnification
            zoom?(pinchScale, pinchAnchor ?? .center, phase)
            if phase.isEmpty || phase.contains(.ended) || phase.contains(.cancelled) { pinchAnchor = nil }
        }

        private func point(for event: NSEvent) -> CGPoint {
            convert(event.locationInWindow, from: nil)
        }

        private func movement(from start: CGPoint, to end: CGPoint) -> CGSize {
            CGSize(width: end.x - start.x, height: end.y - start.y)
        }
    }
}
