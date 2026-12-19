import AppKit
import SwiftUI

struct RatingStars: View {
    let value: PhotoRating
    var showsShortcuts = true
    var mixed = false
    let rate: (PhotoRating) -> Void

    var body: some View {
        HStack(spacing: 3) {
            ForEach(PhotoRating.stars, id: \.self) { star in
                let filled = value.rawValue >= star.rawValue
                Button {
                    rate(star)
                } label: {
                    Image(systemName: filled ? "star.fill" : "star")
                        .foregroundStyle(filled ? Palette.rating : Palette.secondary)
                        .frame(width: 26)
                }
                .buttonStyle(ControlStyle(height: 29, kind: .plain))
                .accessibilityLabel("评为\(star.title)")
                .accessibilityAddTraits(value == star ? .isSelected : [])
                .help(showsShortcuts ? "评为\(star.title) ⌥\(star.rawValue)" : "评为\(star.title)")
            }
            Button {
                rate(.unrated)
            } label: {
                Image(systemName: "xmark.circle")
                    .foregroundStyle(Palette.secondary)
                    .frame(width: 24)
            }
            .buttonStyle(ControlStyle(height: 29, kind: .plain))
            .disabled(value == .unrated && !mixed)
            .accessibilityLabel("清除评分")
            .help(showsShortcuts ? "清除评分 ⌥0" : "清除评分")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("照片评分")
        .accessibilityValue(mixed ? "混合评分" : value.title)
    }
}

struct RatingBadge: View {
    let value: PhotoRating

    var body: some View {
        if value != .unrated {
            Label("\(value.rawValue)", systemImage: "star.fill")
                .font(.system(size: 9, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.rating)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Palette.canvas.opacity(0.90), in: Capsule())
                .padding(4)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

@MainActor
struct PhotoInformationContent: View {
    let photo: Photo
    let workspace: Workspace

    var body: some View {
        let rating = workspace.rating(photo)
        let status = workspace.status(photo)
        VStack(alignment: .leading, spacing: 12) {
            Text(photo.name)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(photo.relativePath)
            let reviewed = status == .pending && workspace.isReviewed(photo)
            Label(reviewed ? "已审阅" : status.title, systemImage: reviewed ? "checkmark.circle" : status.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(status.tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(status.tint.opacity(0.12), in: Capsule())

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("评分")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(workspace.ratingDescription(photo))
                        .font(.system(size: 11))
                        .foregroundStyle(rating == .unrated ? Palette.secondary : Palette.rating)
                }
                RatingStars(value: rating, showsShortcuts: !workspace.reviewPresented) { workspace.rate($0, for: photo) }
            }
            Rule()
            if !workspace.reviewPresented {
                LabelControls(workspace: workspace)
                if let partner = workspace.pairs[photo.id] {
                    Label((partner as NSString).lastPathComponent, systemImage: "link")
                        .lineLimit(1).font(.caption).foregroundStyle(Palette.secondary)
                }
            }
            if let portrait = workspace.reviewResult?.faces[photo.id] {
                Text(portrait.summary).font(.caption).foregroundStyle(Palette.rating)
            }
            PhotoInformationRows(photo: photo)
            Rule()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([photo.url])
            } label: {
                Label("在 Finder 中显示", systemImage: "arrow.up.forward.app")
                    .padding(.horizontal, 8)
            }
            .buttonStyle(ControlStyle(height: 32, kind: .muted))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@MainActor
struct PhotoDetailsButton: View {
    let photo: Photo
    let workspace: Workspace
    var showsLabel = true
    var reviewButton = false
    @State private var presented = false

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "info.circle")
                if showsLabel { Text("信息与评分") }
            }
            .padding(.horizontal, 7)
            .fixedSize()
        }
        .buttonStyle(ControlStyle(height: 27, kind: .muted))
        .accessibilityLabel("照片信息与评分，\(photo.name)")
        .help("照片信息与评分")
        .onReceive(workspace.keys.review.info) { id in
            if reviewButton && workspace.reviewPresented && workspace.currentCandidate?.id == id && id == photo.id && !workspace.surveying {
                presented.toggle()
            }
        }
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            ScrollView {
                PhotoInformationContent(photo: photo, workspace: workspace)
                    .padding(14)
            }
            .frame(width: 284, height: 372)
            .background(Palette.panel)
        }
    }
}

struct PhotoInformationRows: View {
    let photo: Photo
    @State private var information: PhotoInformation?
    @State private var loadedKey: String?

    private var current: PhotoInformation? {
        loadedKey == photo.previewKey ? information : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("格式", value: photo.format)
            row("尺寸", value: dimensions)
            if let bytes = photo.byteCount {
                row("文件大小", value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            }
            if let date = photo.modified {
                row("修改日期", value: date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)))
            }
            if !photo.subfolder.isEmpty {
                row("子文件夹", value: photo.subfolder)
            }
            if let current, hasCaptureInformation(current) {
                Rule()
                Text("拍摄信息")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                captureRows(for: current)
            }
        }
        .task(id: photo.previewKey) {
            let key = photo.previewKey
            let url = photo.url
            let data = await Task.detached(priority: .utility) { photo.info ?? (photo.offlineCache == nil ? PhotoInformation.read(url) : nil) }.value
            guard !Task.isCancelled else { return }
            information = data
            loadedKey = key
        }
    }

    private var dimensions: String {
        guard let width = current?.width, let height = current?.height else {
            return loadedKey == photo.previewKey ? "—" : "…"
        }
        return "\(width) × \(height)"
    }

    private func hasCaptureInformation(_ info: PhotoInformation) -> Bool {
        info.captureTime != nil || info.camera != nil || info.lens != nil || info.aperture != nil
            || info.exposure != nil || info.iso != nil || info.focalLength != nil
    }

    @ViewBuilder
    private func captureRows(for info: PhotoInformation) -> some View {
        if let value = info.captureTime { row("拍摄时间", value: value) }
        if let value = info.camera { row("相机", value: value) }
        if let value = info.lens { row("镜头", value: value) }
        if let value = info.aperture { row("光圈", value: "f/" + number(value)) }
        if let value = info.exposure { row("快门", value: exposure(value)) }
        if let value = info.iso { row("ISO", value: "\(value)") }
        if let value = info.focalLength { row("焦距", value: number(value) + " mm") }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func exposure(_ value: Double) -> String {
        let denominator = (1 / value).rounded()
        if value < 1, denominator >= 2, denominator <= 1_000_000,
           abs(1 / denominator - value) <= value * 0.01 {
            return "1/\(Int(denominator)) 秒"
        }
        return value.formatted(.number.precision(.fractionLength(0...6))) + " 秒"
    }

    private func row(_ title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(title)
                .foregroundStyle(Palette.secondary)
                .fixedSize()
            Spacer(minLength: 5)
            Text(value)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(value)
        }
        .font(.system(size: 11))
        .accessibilityElement(children: .combine)
    }
}
