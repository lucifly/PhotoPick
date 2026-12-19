import SwiftUI

struct ShortcutView: View {
    let map: KeyMap
    @State private var guide: Bool
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    init(map: KeyMap, showGuide: Bool) {
        self.map = map
        _guide = State(initialValue: showGuide)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("键盘快捷键", systemImage: "keyboard").font(.title3.bold())
                Spacer()
                Picker("", selection: $guide) {
                    Text("速查").tag(true)
                    Text("自定义").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 174)
            }
            if guide {
                TextField("搜索操作或按键，例如 评分、导出、⌘S", text: $query)
                    .textFieldStyle(.roundedBorder)
            } else {
                Text("主窗口单键 · 选择已占用的按键会交换绑定。审阅窗口使用独立快捷键。")
                    .foregroundStyle(Palette.secondary)
            }
            Rule()
            ScrollView {
                if guide {
                    let sections = matches
                    if sections.isEmpty { Text("没有匹配的快捷键").padding() }
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(sections.indices, id: \.self) { i in
                            let group = sections[i]
                            Text(group.title).font(.headline).foregroundStyle(Palette.secondary).padding(.top, 10)
                            ForEach(group.rows.indices, id: \.self) { j in
                                HStack {
                                    Text(group.rows[j].1)
                                    Spacer()
                                    Text(group.rows[j].0).font(.system(.body, design: .monospaced).weight(.medium))
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                                }.frame(minHeight: 23)
                            }
                        }
                    }.padding(.trailing, 12).id(query)
                } else {
                    VStack(spacing: 10) {
                        ForEach(Hotkey.allCases) { action in
                            HStack {
                                Text(action.title)
                                Spacer()
                                Picker(
                                    action.title,
                                    selection: Binding(get: { map.key(action) }, set: { map.bind(action, to: $0) })
                                ) {
                                    ForEach(Hotkey.allowed, id: \.self) { key in Text(key.uppercased()).tag(key) }
                                }.labelsHidden().frame(width: 88)
                            }
                        }
                    }.padding(.trailing, 12)
                }
            }
            Rule()
            HStack {
                if !guide { Button("恢复默认", action: map.reset) }
                Text("? 速查    ⌘, 自定义").foregroundStyle(Palette.secondary).font(.caption)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 632, height: 512).background(Palette.panel)
            .onExitCommand { dismiss() }
    }
    private struct GroupInfo {
        let title: String
        let rows: [(String, String)]
        init(_ title: String, _ rows: [(String, String)]) {
            self.title = title
            self.rows = rows
        }
    }
    private var matches: [GroupInfo] {
        let groups: [GroupInfo] = [
            .init("主窗口 · 可自定义", Hotkey.allCases.map { (map.key($0).uppercased(), $0.title) }),
            .init(
                "选片与网格",
                [
                    ("⌘O / ⌘R", "打开文件夹 / 重新扫描"), ("↩ / 空格", "网格与预览切换 / 快览"),
                    ("← → / ↑ ↓", "上一张、下一张 / 网格跨行"), ("⇧方向键 / ⌘A", "网格扩选 / 全选"),
                    ("⌘← → / ⌥← →", "首尾照片 / 上一张、下一张未筛选"),
                    ("⌥0–5 / ⇧0–5", "评分 / 色标，0 清除"),
                    ("⌥⇧0–5 / ⌃⇧0–5", "筛选指定星级 / 指定色标，0 表示未设置"),
                    ("⌘.", "停止读取照片或暂停后台分析"), ("⌘Z / ⇧⌘Z", "撤销 / 重做"),
                    ("Tab / Esc", "隐藏面板 / 退出沉浸、对比或清除多选"),
                    ("⇧K / ⇧X", "手动双图对比 · 两张都保留 / 两张都淘汰"),
                    ("⇧⌘A / ⇧⌘C / ⇧⌘M", "自动筛选 / 双图对比 / 多图选优"),
                    ("[ / ] / \\", "双图保留左图 / 右图 / 交换左右"),
                ]),
            .init(
                "放大与快览",
                [
                    ("+ / −", "缩放照片或网格缩略图"), ("⌘0 / ⌘1", "适合窗口 / 单图或双图原始像素"),
                    ("⌥⇧方向键", "放大后平移"), (", / .", "眼部复核切换人物"),
                    ("← → / Z / 空格", "快览切换照片 / 放大还原 / 关闭"),
                ]),
            .init("浏览与筛选 · 再按同一筛选键取消该条件", LibraryKey.browse.map { ($0.label, $0.title) }),
            .init(
                "自动筛选审阅",
                [
                    ("1 / 2", "双图直接选左图 / 右图，自动确认并继续"),
                    ("⇧K / ⇧X", "两张都保留 / 都淘汰，回车后组内继续"),
                    ("P / 空格 / ↩", "暂选左图 / 暂选右图 / 确认，胜出图固定在左侧"),
                    ("⇧↩", "切换整组确认预览，再按回车提交"),
                    ("← → / ↑ ↓", "切换候选 / 切换组"), ("[ / ] / ⌥← →", "切换类别 / 跳转未审组"),
                    ("X / S / R", "单张待淘汰 / 跳过 / 待复核"), ("空格或 X，再按 ↩", "组内最后一张保留或淘汰"), ("⌘Z / ⌥0–5", "撤销确认 / 当前候选评分"),
                    ("M / I / Z", "多图选优 / 信息 / 放大还原"), ("E / B / ?", "眼部复核 / 推荐依据 / 速查"),
                ]),
            .init(
                "多图选优",
                [
                    ("← → / ↑ ↓ / 空格", "切换焦点 / 翻页 / 单看"),
                    ("⇧2 / ⇧4 / ⇧6 / ⇧9", "切换布局，受窗口大小限制"), ("⇧P / Delete", "固定参考 / 仅移出候选"),
                    ("⇧L / ⇧B / ⇧E", "同步缩放 / 推荐依据 / 眼部复核"),
                    (
                        [Hotkey.keep, .reject, .reset].map { map.key($0).uppercased() }.joined(separator: " / "),
                        "本轮待保留 / 待淘汰 / 清除"
                    ),
                    ("⌘Z / ⌘↩", "撤销本轮操作 / 打开确认清单"), ("⌥0–5", "直接评分，取消本轮标记仍保留"),
                ]),
            .init(
                "导出与交付",
                [
                    ("⌘E / ⇧⌘E", "导出筛选结果 / 保留照片"), ("⌥⌘E / ⌥⇧⌘E", "导出四星及以上 / 五星"),
                    ("⇧⌘J / ⇧⌘O / ⌥⇧⌘M", "JPEG 交付 / 外部打开 / 最近交付清单"),
                ]),
            .init(
                "配对与评分同步",
                LibraryKey.tools.map { ($0.label, $0.title) } + [
                    ("↑ ↓ / [ ]", "预览中移动 / 跳转冲突"), ("W / F / S", "预选写入本机评分 / 采用文件评分 / 跳过"),
                    ("⇧⌘R", "核对旧进度"),
                ]),
            .init(
                "项目与工具",
                LibraryKey.projects.map { ($0.label, $0.title) } + [
                    ("⌘O / ⌘P", "项目中添加来源 / 准备离线预览"), ("⌘↩", "创建项目、应用相册条件或预检导入"),
                    ("⌘↩", "分轮选片中进入下一轮，已有进度则继续"),
                    ("⌘1–3 / ⌘1–4", "导入时选择目录 / 继续已开始的选片轮次"), ("⌘T", "淘汰片复核中核对清单"),
                    ("⌘R / ⌘.", "重置相册条件 / 暂停离线准备或停止导入"),
                ]),
        ]
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return groups }
        return groups.compactMap { group in
            let items = group.rows.filter { (group.title + " " + $0.0 + " " + $0.1).localizedCaseInsensitiveContains(term) }
            return items.isEmpty ? nil : GroupInfo(group.title, items)
        }
    }
}

struct BackupView: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var batches: [BackupBatch] = []
    @State private var selected: URL?
    @State private var confirming = false
    @State private var loading = true
    @State private var message = ""

    private var batch: BackupBatch? { batches.first { $0.id == selected } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("恢复回写备份", systemImage: "clock.arrow.circlepath").font(.title3.bold())
            Text("仅恢复当前文件夹。文件在回写后有变动时会跳过，本机尚未同步的评分会保留。")
                .foregroundStyle(Palette.secondary).font(.callout)
            if loading {
                ProgressView()
            } else if batches.isEmpty {
                Text("当前文件夹没有可恢复的备份。")
            } else {
                Picker("回写批次", selection: $selected) {
                    ForEach(batches) { group in
                        Text("\(group.date.formatted(date: .abbreviated, time: .standard)) · \(group.records.count) 张")
                            .tag(Optional(group.id))
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(batch?.records ?? [], id: \.id) { item in
                            HStack {
                                Text(item.photo).lineLimit(1).truncationMode(.middle).help(item.photo)
                                Spacer()
                                Text(item.before == nil ? "移除新建的 \(item.target)" : "还原 \(item.target)")
                                    .foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                    }
                }.padding(12).background(Palette.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
            Spacer(minLength: 0)
            if !message.isEmpty { Text(message).lineLimit(3).help(message).foregroundStyle(Palette.rating) }
            Rule()
            HStack {
                if workspace.writingRatings { ProgressView().controlSize(.small) }
                if let batch { Button("在 Finder 中查看备份") { NSWorkspace.shared.open(batch.directory) } }
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("恢复本批…") { confirming = true }.disabled(batch == nil)
            }
        }
        .disabled(workspace.writingRatings)
        .padding(22).frame(width: 620, height: 440).background(Palette.panel)
        .interactiveDismissDisabled(workspace.writingRatings)
        .task { await refresh() }
        .alert("确认还原这批文件？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("恢复", role: .destructive) {
                guard let batch else { return }
                Task {
                    let failed = await workspace.restoreBackup(batch)
                    message =
                        "已恢复 \(batch.records.count - failed.count) 张。"
                        + (failed.isEmpty ? "" : "文件有变化或无法恢复，已跳过 \(failed.count) 张。\(failed.joined(separator: "、"))")
                    await refresh()
                }
            }
        } message: {
            Text("将用备份替换对应文件，移除本批新建且未更改的 XMP。请先在其他软件中保存改动。")
        }
    }

    private func refresh() async {
        batches = await workspace.backups()
        selected = batches.first?.id
        loading = false
    }
}

struct LabelControls: View {
    let workspace: Workspace
    var body: some View {
        HStack(spacing: 3) {
            ForEach(ColorLabel.allCases) { value in
                let selected =
                    workspace.selectedPhoto.map { workspace.label($0) == value } == true && workspace.bulkCount < 2
                Button {
                    workspace.setLabel(value)
                } label: {
                    Image(systemName: value == .none ? "circle.slash" : selected ? "checkmark.circle.fill" : "circle.fill")
                        .font(.system(size: 15)).foregroundStyle(value.tint).frame(width: 25)
                }
                .buttonStyle(ControlStyle(height: 26, kind: selected ? .selected : .plain))
                .accessibilityLabel(value.title).help(value.title)
            }
        }
        .disabled(workspace.selectedPhoto == nil)
    }
}

struct RecoveryView: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<String>()
    @State private var failed = false
    @State private var scope = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("核对旧进度").font(.title2.bold())
            Picker("恢复范围", selection: $scope) {
                Text("全部原位置").tag("")
                Text("图库及共享评分、标签").tag("图库")
                ForEach(Workflow.stages, id: \.self) { Text($0).tag($0) }
            }.onChange(of: scope) { _, _ in selected = []; failed = false }
            Text("请核对照片和原轮次。不会覆盖新进度或写入已重建的轮次。存在分轮时，旧版未分轮标记需手动核对。")
                .foregroundStyle(Palette.secondary)
            ScrollView {
                LazyVStack {
                    ForEach(workspace.recoveryPhotos) { photo in
                        if let old = workspace.recoverable[photo.id], !old.description(scope: scope).isEmpty {
                            HStack {
                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { selected.contains(photo.id) },
                                        set: { on in
                                            if on { selected.insert(photo.id) } else { selected.remove(photo.id) }
                                        })
                                ).labelsHidden().toggleStyle(.checkbox)
                                Thumbnail(photo: photo, height: 82).frame(width: 126)
                                VStack(alignment: .leading) {
                                    Text(photo.relativePath).lineLimit(2).truncationMode(.middle)
                                    Text(old.description(scope: scope))
                                        .foregroundStyle(Palette.secondary)
                                }
                                Spacer()
                            }
                        }
                    }
                }
            }
            HStack {
                if failed { Text("部分记录已变化，未覆盖现有进度。").foregroundStyle(Palette.rating) }
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("恢复所选 \(selected.count) 张") {
                    failed = !workspace.recoverProgress(selected, scope: scope)
                    selected = []
                    if !failed { dismiss() }
                }.disabled(selected.isEmpty)
            }
        }.padding(22).frame(width: 630, height: 470).background(Palette.panel)
    }
}
