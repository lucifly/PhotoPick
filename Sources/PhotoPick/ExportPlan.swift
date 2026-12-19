import SwiftUI

struct ExportPlan {
    struct Item: Identifiable {
        let photo: Photo
        let rating: PhotoRating
        let pending: Bool
        var id: String { photo.id }
    }
    let scope: Workspace.ExportScope
    let items: [Item]
    let filters: String
    let distribution: String
    let bytes: Int64
    let pendingCount: Int
    let rawCount: Int

    @MainActor init(_ model: Workspace, scope: Workspace.ExportScope, pending: Set<String>) {
        self.scope = scope
        let photos = model.photosToExport(scope)
        items = photos.map { Item(photo: $0, rating: model.rating($0), pending: pending.contains($0.id)) }
        pendingCount = items.filter(\.pending).count
        rawCount = photos.filter { PhotoLibrary.isRaw($0.url) }.count
        bytes = photos.reduce(0) { $0 + ($1.byteCount ?? 0) }
        let counts = Dictionary(grouping: items, by: \.rating)
        distribution = PhotoRating.allCases.reversed().compactMap { rating in
            guard let count = counts[rating]?.count else { return nil }
            let name = rating.rawValue > 0 ? "\(rating.rawValue)★" : rating.title
            return "\(name) × \(count)"
        }.joined(separator: "    ")
        let rules = model.rules
        let metadata = [("日期", rules.date), ("相机", rules.camera), ("镜头", rules.lens),
                        ("焦距", rules.focal), ("ISO", rules.iso), ("搜索", model.query)]
            .filter { !$0.1.isEmpty }.map { $0.0 + " " + $0.1 }
        let conditions: [String?] = [
            scope.title, model.workflow.stage, model.filter.title, model.ratingFilter.title, model.labelFilter?.title,
            model.subfolder, rules.delivery == "全部" ? nil : rules.delivery, rules.disk == "全部" ? nil : rules.disk
        ]
        filters = scope == .kept ? (model.workflow.stage.map { $0 + " · 本轮全部保留（包括筛选外）" } ?? "全部保留 · 包括当前筛选以外的保留照片") :
            (conditions.compactMap { $0 } + metadata).joined(separator: " · ")
    }

    @MainActor func matches(_ model: Workspace, pending: Set<String>) -> Bool {
        let latest = model.photosToExport(scope)
        guard latest.count == items.count else { return false }
        return zip(latest, items).allSatisfy { photo, item in
            photo.id == item.id && photo.stamp == item.photo.stamp && photo.url == item.photo.url
                && model.rating(photo) == item.rating && pending.contains(photo.id) == item.pending
        }
    }
}

@MainActor
final class ExportOptions: NSObject, ObservableObject, NSOpenSavePanelDelegate {
    @Published var directory: URL?
    @Published var embedJPEG = true
    func panelSelectionDidChange(_ sender: Any?) {
        guard let panel = sender as? NSOpenPanel else { return }
        directory = panel.urls.first ?? panel.directoryURL
    }
    func panel(_ sender: Any, didChangeToDirectoryURL url: URL?) { directory = url }
}

struct ExportAccessory: View {
    let plan: ExportPlan
    @ObservedObject var options: ExportOptions
    @State private var showingFiles = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(plan.items.count) 张 · RAW \(plan.rawCount) · 待回写 \(plan.pendingCount)").fontWeight(.semibold)
                Spacer()
                Text("原片约 " + ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file))
                Button("查看清单") { showingFiles = true }.controlSize(.small)
                    .popover(isPresented: $showingFiles) {
                        List(plan.items) { item in
                            HStack {
                                Text(item.id).truncationMode(.middle).lineLimit(1).help(item.id)
                                Spacer()
                                if item.pending { Text("待回写").foregroundStyle(.orange) }
                                Text(item.rating.title).monospacedDigit()
                            }
                        }.frame(width: 450, height: 280)
                    }
            }
            Text(plan.filters).lineLimit(1).help(plan.filters)
            Text(plan.distribution).font(.caption.monospacedDigit())
            if let url = options.directory {
                Text("目标目录  " + url.path).lineLimit(1).truncationMode(.middle).help(url.path)
            }
            Toggle("将旁车评分也嵌入 JPEG 导出副本，保留 XMP", isOn: $options.embedJPEG)
                .toggleStyle(.checkbox).controlSize(.small)
            Text("新建目录，不改原片。清单使用相对路径，分享前请检查文件名及照片和 XMP 中的定位等信息。")
                .font(.caption).foregroundStyle(.secondary)
        }.font(.system(size: 12)).padding(10).frame(width: 540, height: 154)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
