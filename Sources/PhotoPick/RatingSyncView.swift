import SwiftUI

@MainActor
struct RatingSyncView: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [RatingSyncEntry] = []
    @State private var choices: [Photo.ID: RatingSyncChoice] = [:]
    @State private var preparing = true
    @State private var error: String?
    @State private var result: RatingSyncResult?

    @State private var cursor = 0

    private func handle(_ key: SheetKey) -> Bool {
        guard !preparing, !workspace.writingRatings, result == nil, error == nil,
            entries.indices.contains(cursor)
        else { return false }
        let entry = entries[cursor]
        switch key {
        case .up: cursor = max(0, cursor - 1)
        case .down: cursor = min(entries.count - 1, cursor + 1)
        case .character("["), .character("]"):
            let direction = key == .character("[") ? -1 : 1
            for step in 1...entries.count {
                let next = (cursor + step * direction + entries.count) % entries.count
                if entries[next].conflict {
                    cursor = next
                    break
                }
            }
        case .character("w"), .character("f"), .character("s"):
            if entry.issue == nil {
                choices[entry.id] = key == .character("w") ? .write : (key == .character("f") ? .useFile : .skip)
            }
        case .confirm: break
        default: return false
        }
        return true
    }
    private var conflicts: Int { entries.filter(\.conflict).count }
    private var writes: Int {
        entries.filter { choices[$0.id] == .write && $0.diskRating != $0.edit.rating }.count
    }
    private var adopts: Int {
        entries.filter { choices[$0.id] == .useFile || ($0.diskRating == $0.edit.rating && choices[$0.id] == .write) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(workspace.ratingSyncScope.buttonTitle)
                    .font(.system(size: 19, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(workspace.ratingSyncScope.description) · \(workspace.locationTitle)")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(18)
            Rule()
            if preparing {
                message { ProgressView("正在读取文件评分…") }
            } else if let result {
                outcome(result)
            } else if let error {
                message { Text(error).foregroundStyle(Palette.reject) }
            } else if entries.isEmpty {
                message { Text("\(workspace.ratingSyncScope.description)中没有可回写的本机评分") }
            } else {
                Text("↑ ↓ 移动    [ ] 跳转冲突    W 写入本机评分    F 采用文件评分    S 跳过    ·    仅调整预选，点击确认才执行")
                    .font(.caption).foregroundStyle(Palette.secondary).padding(.horizontal, 17).padding(.vertical, 8)
                list
            }
            Rule()
            footer
        }
        .frame(width: 840, height: 535)
        .foregroundStyle(Palette.primary)
        .background(Palette.panel)
        .interactiveDismissDisabled(workspace.writingRatings)
        .background { SheetKeyboard(handle: handle).frame(width: 1, height: 1) }
        .task { await refresh() }
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                Text("照片与写入位置")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("文件评分").frame(width: 80, alignment: .leading)
                Text("选片评分").frame(width: 80, alignment: .leading)
                Text("操作").frame(width: 155, alignment: .leading)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Palette.secondary)
            .padding(.horizontal, 17)
            .padding(.vertical, 10)
            .background(Palette.window)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(entries.indices, id: \.self) { index in
                            row(entries[index])
                                .background(index == cursor ? Palette.accent.opacity(0.16) : Color.clear)
                                .contentShape(Rectangle())
                                .simultaneousGesture(TapGesture().onEnded { cursor = index })
                                .id(index)
                            Rule()
                        }
                    }
                }.onChange(of: cursor) { _, index in proxy.scrollTo(index) }
            }
        }
        .disabled(workspace.writingRatings)
    }

    private func row(_ entry: RatingSyncEntry) -> some View {
        HStack(spacing: 8) {
            Thumbnail(photo: entry.photo, height: 36).frame(width: 52)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.photo.relativePath)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if entry.conflict {
                        Label("评分冲突", systemImage: "exclamationmark.circle")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.rating)
                            .fixedSize()
                    }
                }
                Text(entry.issue ?? (entry.target == entry.photo.url ? "照片内嵌 XMP" : entry.target.lastPathComponent))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(entry.target.path)
            Text(entry.issue == nil ? (entry.fileRating.map { $0 == .unrated ? "零分" : $0.title } ?? "无字段") : "—").frame(
                width: 80, alignment: .leading)
            Text(entry.edit.rating.title).frame(width: 80, alignment: .leading)
            Picker(
                "操作，\(entry.photo.name)",
                selection: Binding(
                    get: { choices[entry.id] ?? entry.defaultChoice },
                    set: { choice in
                        choices[entry.id] = choice
                        if let index = entries.firstIndex(where: { $0.id == entry.id }) { cursor = index }
                    }
                )
            ) {
                ForEach(RatingSyncChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .disabled(entry.issue != nil)
            .labelsHidden()
            .frame(width: 155, alignment: .leading)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 17)
        .frame(height: 54)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            let blocked = entries.filter { $0.issue != nil }.count
            if blocked > 0 && result == nil { Text("\(blocked) 张无法处理").foregroundStyle(Palette.reject) }
            if workspace.writingRatings {
                ProgressView().controlSize(.small)
                Text("正在更新评分…")
            } else if result == nil && !preparing && !entries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("写入 \(writes) 张 · 使用文件评分 \(adopts) 张")
                        .font(.system(size: 12, weight: .semibold))
                    if conflicts > 0 {
                        Text("\(conflicts) 张有评分冲突，默认跳过")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.rating)
                    }
                }
            }
            Spacer()
            Button(result == nil ? "取消" : "关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(workspace.writingRatings)
            if result != nil || error != nil || (!entries.isEmpty && blocked == entries.count) {
                Button("重新预览") { Task { await refresh() } }.keyboardShortcut("r")
                    .disabled(preparing)
            } else {
                Button {
                    let selection = choices
                    Task { result = await workspace.applyRatingSync(entries, choices: selection) }
                } label: {
                    Text(writes > 0 ? "确认回写 \(writes) 张" : "采用文件评分").padding(.horizontal, 12)
                }
                .buttonStyle(ControlStyle(height: 34, kind: .primary))
                .disabled(preparing || workspace.writingRatings || writes + adopts == 0)
            }
        }
        .padding(.horizontal, 17)
        .frame(height: 59)
    }

    private func outcome(_ result: RatingSyncResult) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                let written = result.applied.filter(\.wroteFile).count
                Text("已写入 \(written) 张，已采用文件评分 \(result.applied.count - written) 张")
                    .font(.system(size: 16, weight: .semibold))
                if written > 0 {
                    Text("已保留回写前的备份。可在「评分 → 恢复回写备份」中恢复。")
                    Text("回到 Lightroom Classic 后，选中这些照片并执行「元数据 → 从文件读取元数据」。")
                        .foregroundStyle(Palette.secondary)
                }
                if !result.failed.isEmpty {
                    Text("\(result.failed.count) 张未更新")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.reject)
                    ForEach(Array(result.failed.enumerated()), id: \.offset) { _, failure in
                        Text(failure).font(.system(size: 11))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
    }

    private func message<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func refresh() async {
        preparing = true
        cursor = 0
        entries = []
        result = nil
        error = nil
        defer { preparing = false }
        do {
            entries = try await workspace.prepareRatingSync()
            choices = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.defaultChoice) })
        } catch {
            self.error = error.localizedDescription
        }
    }
}
