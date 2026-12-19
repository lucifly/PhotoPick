import SwiftUI
import UniformTypeIdentifiers

enum StudioPanel: String, Identifiable {
    case projects = "项目与离线"
    case filters = "智能相册"
    case passes = "分轮选片"
    case transfer = "导入与备份"
    case recycle = "淘汰片复核"
    var id: String { rawValue }
}

@MainActor
private func directories(_ title: String, multiple: Bool = false) -> [URL] {
    let panel = NSOpenPanel()
    panel.title = title
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = multiple
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.urls : []
}

struct StudioActions: View {
    let workspace: Workspace
    var body: some View {
        Group {
            ForEach(LibraryKey.projects) { binding in
                Button(binding.title + "…") { workspace.runLibraryAction(binding.action) }
                    .keyboardShortcut(KeyEquivalent(binding.key), modifiers:binding.flags)
                    .disabled(!workspace.canRun(binding.action))
            }
            Divider()
            Button("用其他应用打开所选照片…") {
                let picker = NSOpenPanel()
                picker.directoryURL = URL(fileURLWithPath: "/Applications")
                picker.title = "选择 Lightroom Classic、Photoshop 或其他应用"
                picker.allowedContentTypes = [.application]
                guard picker.runModal() == .OK, let app = picker.url else { return }
                NSWorkspace.shared.open(workspace.scopeSelection.map(\.url), withApplicationAt: app, configuration: .init())
                { _, error in
                    if let error {
                        Task { @MainActor in workspace.notice = .init(title: "无法打开", message: error.localizedDescription) }
                    }
                }
            }.keyboardShortcut("o",modifiers:[.command,.shift]).disabled(workspace.offline || workspace.selectedPhoto == nil)
            if let url = workspace.workflow.lastManifest {
                Button("显示最近交付清单") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.keyboardShortcut("m",modifiers:[.command,.option,.shift])
            }
        }.disabled(
            workspace.loading || workspace.incomplete || workspace.exporting || workspace.reviewPresented
                || workspace.ratingSyncPresented || workspace.utilityPresented)
    }
}

struct StudioView: View {
    let workspace: Workspace
    let panel: StudioPanel
    @State private var name = ""
    @State private var roots = [URL]()
    @State private var rules = CatalogFilter()
    @State private var budget = 512
    @State private var usage = 0
    @State private var error = ""
    @State private var running = false
    @State private var confirmDelete = false
    @State private var forget: String?
    @State private var replacePass: String?
    @State private var reload = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(panel.rawValue).font(.title2.bold())
                Text(workspace.locationTitle).foregroundStyle(.secondary)
                Spacer()
                Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.6") 本地测试版").foregroundStyle(.secondary)
                Button("关闭") {
                    workspace.studioPanel = nil
                    if reload, let folder = workspace.folder { Task { await workspace.open(folder) } }
                }.keyboardShortcut(.cancelAction).disabled(running || workspace.preparing)
            }
            Divider()
            if !error.isEmpty { Text(error).foregroundStyle(Palette.reject).textSelection(.enabled) }
            switch panel {
            case .projects: projects
            case .filters: filters
            case .passes: passes
            case .transfer: ImportView(workspace: workspace, running: $running, error: $error)
            case .recycle: RecycleView(workspace: workspace, running: $running, error: $error, reload: $reload)
            }
            Spacer(minLength: 0)
        }.padding(22).frame(width: 748, height: 548).background(Palette.canvas).preferredColorScheme(.dark)
            .interactiveDismissDisabled()
            .onAppear {
                rules = workspace.rules
                budget = workspace.currentProject?.budgetMB ?? 512
                if panel == .projects { measure() }
            }
            .onChange(of: workspace.preparing) { _, busy in if !busy { measure() } }
    }

    func measure() {
        guard let url = workspace.offlineLocation else { return }
        Task {
            usage = await Task.detached {
                let files =
                    (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey]))
                    ?? []
                return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            }.value
        }
    }
    func open(_ key: String, offline: Bool = false) {
        workspace.studioPanel = nil
        Task { await workspace.open(URL(fileURLWithPath: key), useOffline: offline) }
    }
    func perform(_ action: @escaping @MainActor () async throws -> Void) {
        running = true
        Task {
            defer { running = false }
            do { try await action() } catch { self.error = error.localizedDescription }
        }
    }
    @ViewBuilder private var projects: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TextField("新项目名称", text: $name)
                    Button("添加来源…") { roots += directories("选择一个或多个来源", multiple: true) }.keyboardShortcut("o")
                    Button("创建并打开") { perform { try await workspace.createProject(name: name, roots: roots) } }.keyboardShortcut(.return,modifiers:.command)
                        .disabled(roots.isEmpty || name.isEmpty)
                }
                ForEach(roots.indices, id: \.self) { i in
                    HStack {
                        Text(roots[i].path)
                        Spacer()
                        Button("移除") { roots.remove(at: i) }
                    }
                }
                ForEach(workspace.projects.keys.sorted(), id: \.self) { key in
                    if let project = workspace.projects[key] {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(project.name).fontWeight(.semibold)
                                Text("\(project.sources.count) 个目录 · " + workspace.projectStatus(key)).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if key == workspace.folder?.path {
                                Text("当前项目")
                            } else {
                                Button("打开") { open(key) }
                                Button("从列表移除") { forget = key }.help("保留原片及历史数据")
                            }
                        }
                    }
                }
                if let folder = workspace.folder {
                    Divider()
                    Text("当前来源").font(.headline)
                    ForEach(Array((workspace.currentProject?.sources ?? [folder]).enumerated()), id: \.offset) { i, url in
                        HStack {
                            Text(url.path).textSelection(.enabled)
                            Spacer()
                            if workspace.currentProject != nil {
                                Button("校验并重新定位…") {
                                    if let root = directories("选择同一批原片，将核对内容摘要").first {
                                        perform { try await workspace.reconnect(i, root: root) }
                                    }
                                }.disabled(usage == 0)
                            }
                        }
                    }
                    HStack {
                        Text("离线预览 · 最长边 1280 px").font(.headline)
                        Spacer()
                        Text("含索引 \(ByteCountFormatter.string(fromByteCount:Int64(usage),countStyle:.file))")
                        Stepper("预算 \(budget) MB", value: $budget, in: 128...65536, step: 128)
                    }
                    HStack {
                        Button("准备离线预览") { workspace.prepareOffline(limit: budget) }.keyboardShortcut("p").disabled(
                            workspace.offline || workspace.allPhotos.isEmpty)
                        Button(workspace.offline ? "重新连接原片" : "使用离线预览") { open(folder.path, offline: !workspace.offline) }
                            .disabled(!workspace.offline && usage == 0)
                        Button("清除离线缓存…") { confirmDelete = true }.disabled(usage == 0 || workspace.offline)
                    }
                    Text("准备完成后才能离线打开和重新定位。离线时可打星和标记，重连后手动核对再回写。").foregroundStyle(.secondary)
                }
            }.disabled(workspace.preparing || running)
        }.alert(
            "从列表移除项目？原片不会删除，重新创建的项目不会继承原评分。", isPresented: Binding(get: { forget != nil }, set: { if !$0 { forget = nil } })
        ) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { if let forget { workspace.forgetProject(forget) } }
        }.alert("清除预览和重新定位索引？原片与选片记录将保留。", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                do {
                    try workspace.deleteOffline()
                    measure()
                } catch { self.error = error.localizedDescription }
            }
        }
        if running { ProgressView("正在核对来源…") }
        if workspace.preparing {
            HStack {
                ProgressView(value: Double(workspace.prepared), total: Double(max(1, workspace.allPhotos.count)))
                Button("暂停") { workspace.preparation?.cancel() }.keyboardShortcut(".")
            }
        } else {
            Text(workspace.offlineReport)
        }
    }
    @ViewBuilder var filters: some View {
        Text("以下条件与当前搜索、目录、星级、标签、选片状态同时生效。留空表示不限。")
        HStack {
            TextField("拍摄日期片段", text: $rules.date)
            TextField("相机", text: $rules.camera)
            TextField("镜头", text: $rules.lens)
        }
        HStack {
            TextField("焦距 mm", text: $rules.focal)
            TextField("ISO", text: $rules.iso)
        }
        HStack {
            Picker("交付", selection: $rules.delivery) { ForEach(["全部", "尚未导出", "已交付", "待回写"], id: \.self) { Text($0) } }
            Picker("文件评分", selection: $rules.disk) { ForEach(["全部", "没有评分字段", "显式零分", "文件拒绝"], id: \.self) { Text($0) } }
        }
        HStack {
            TextField("填写名称可保存智能相册", text: $name)
            Button("重置条件") { rules = CatalogFilter() }.keyboardShortcut("r")
            Button(name.isEmpty ? "应用" : "保存并应用") {
                workspace.useRules(rules, name: name)
                workspace.studioPanel = nil
            }.keyboardShortcut(.return,modifiers:.command)
        }
        Divider()
        Text("智能相册 · 打开时退出当前轮次").font(.headline)
        List(workspace.workflow.albums) { album in
            HStack {
                Text(album.name)
                Spacer()
                Button("打开") {
                    workspace.useAlbum(album)
                    workspace.studioPanel = nil
                }
                Button("移除") { workspace.removeAlbum(album.id) }
            }
        }
    }
    @ViewBuilder var passes: some View {
        let flow = workspace.workflow
        HStack {
            Text("每轮独立标记和审阅，星级与颜色共享。")
            Spacer()
            Text("当前筛选 \(workspace.visiblePhotos.count) 张").monospacedDigit()
        }.foregroundStyle(Palette.secondary)
        VStack(spacing: 8) {
            ForEach(Workflow.stages, id: \.self) { stage in
                passRow(stage, flow: flow)
            }
        }
        .alert("重设\(replacePass ?? "")？", isPresented: Binding(
            get: { replacePass != nil }, set: { if !$0 { replacePass = nil } }
        )) {
            if let stage = replacePass {
                if let source = flow.predecessor(of: stage) {
                    Button("从\(source)保留开始", role: .destructive) { start(stage, filtered: false) }
                        .disabled(workspace.inheritedIDs(for: stage).isEmpty)
                }
                Button("从当前筛选开始", role: .destructive) { start(stage, filtered: true) }
                    .disabled(workspace.visiblePhotos.isEmpty)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("本轮的标记、进度和审阅记录将清空。关联的后续轮次会更新范围。评分、颜色和上轮结果保留。")
        }
        Text("从上轮保留开始，入选范围会随上轮调整。也可从当前筛选开始，固定本轮范围。")
            .foregroundStyle(Palette.secondary)
        HStack {
            Text("D 完成   S 跳过   J 回看跳过项   ⌘↩ 下一轮")
                .foregroundStyle(Palette.secondary)
            Spacer()
            if flow.stage != nil {
                Button("退出分轮选片") {
                    workspace.clearFilters()
                    workspace.studioPanel = nil
                }
            }
        }
    }

    private func start(_ stage: String, filtered: Bool) {
        if workspace.beginPass(stage, fromCurrentFilter: filtered) { workspace.studioPanel = nil }
    }

    private func passRow(_ stage: String, flow: Workflow) -> some View {
        let number = (Workflow.stages.firstIndex(of: stage) ?? 0) + 1
        let active = flow.stage == stage
        return HStack(spacing: 12) {
            Text("0\(number)").font(.callout.monospacedDigit()).foregroundStyle(active ? Palette.rating : Palette.secondary)
            Text(stage).font(.headline)
            if let pass = flow.passes[stage] {
                let available = workspace.availableIDs(in: pass)
                let done = pass.completed.intersection(available).count
                let skipped = pass.skipped.intersection(available).count
                VStack(alignment: .leading, spacing: 5) {
                    Text("完成 \(done)/\(available.count)  ·  保留 \(pass.keptIDs.intersection(available).count)  ·  跳过 \(skipped)")
                        .monospacedDigit()
                    if available.count < pass.ids.count { Text("当前不可用 \(pass.ids.count - available.count) 张").font(.caption) }
                    ProgressView(value: Double(done), total: Double(max(1, available.count)))
                        .tint(Palette.rating).controlSize(.small)
                    Text(pass.outdated ? "固定范围 · 上轮已修改，请复核" : (pass.sourceStage.map { "跟随\($0)保留" } ?? "固定范围"))
                        .font(.caption).foregroundStyle(pass.outdated ? Palette.rating : Palette.secondary)
                }.frame(width: 230, alignment: .leading)
                Spacer()
                Button("重设范围…") { replacePass = stage }
                Button("看跳过项") {
                    workspace.resumePass(stage)
                    workspace.showSkipped()
                    workspace.studioPanel = nil
                }.disabled(skipped == 0)
                Button(active ? "返回本轮" : "继续") {
                    workspace.resumePass(stage)
                    workspace.studioPanel = nil
                }.keyboardShortcut(KeyEquivalent(Character(String(number))))
            } else {
                Spacer()
                Button("从当前筛选开始") { start(stage, filtered: true) }
                    .disabled(workspace.visiblePhotos.isEmpty)
                if let source = flow.predecessor(of: stage) {
                    let count = workspace.inheritedIDs(for: stage).count
                    Button("从\(source)保留开始 · \(count) 张") { start(stage, filtered: false) }
                        .buttonStyle(.borderedProminent).disabled(count == 0)
                }
            }
        }
        .lineLimit(1).padding(.horizontal, 14).frame(height: 72)
        .background(active ? Palette.surface : Palette.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? Palette.rating.opacity(0.6) : .clear))
    }

}

private struct ImportView: View {
    let workspace: Workspace
    @Binding var running: Bool
    @Binding var error: String
    @State private var source: URL?
    @State private var main: URL?
    @State private var backup: URL?
    @State private var prefix = ""
    @State private var plan: TransferPlan?
    @State private var receipt: TransferReceipt?
    @State private var log: URL?
    @State private var task: Task<Void, Never>?
    @State private var done = 0

    func row(_ title: String, _ path: Binding<URL?>, _ key: KeyEquivalent) -> some View {
        HStack {
            Button(title) {
                if let url = directories(title).first {
                    path.wrappedValue = url
                    reset()
                }
            }.keyboardShortcut(key).frame(width: 116, alignment: .leading)
            Text(path.wrappedValue?.path ?? "未选择").lineLimit(1).truncationMode(.middle)
            Spacer()
            if path.wrappedValue != nil {
                Button("清除") {
                    path.wrappedValue = nil
                    reset()
                }
            }
        }
    }
    func reset() {
        plan = nil
        receipt = nil
        error = ""
        log = nil
        done = 0
    }
    var body: some View {
        Group {
            row("来源 / 存储卡…", $source, "1")
            row("主目录…", $main, "2")
            row("第二备份（可选）…", $backup, "3")
            HStack {
                TextField("文件名前缀（保留目录结构、配对与 XMP）", text: $prefix).onChange(of: prefix) { reset() }
                Button("预检与去重") { start(nil) }.keyboardShortcut(.return,modifiers:.command).disabled(source == nil || main == nil)
            }
        }.disabled(running)
        if let plan {
            Text(
                "每份 \(plan.files.count) 个文件 · \(size(plan.bytes)) · 重复跳过 \(plan.duplicates.count) · 冲突 \(plan.conflicts.count)"
            )
            ForEach(plan.roots.indices, id: \.self) { i in
                let root = plan.roots[i]
                let success =
                    receipt?.entries.filter { $0.destination.path.hasPrefix(root.path + "/") && !$0.result.hasPrefix("失败") }
                    .count ?? 0
                Text(
                    (i == 0 ? "主目录" : "备份") + " · 可用 " + (plan.capacity[i].map(size) ?? "未知")
                        + " · 已核实 \(success)/\(plan.files.count)")
            }
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(plan.conflicts + (receipt?.failures ?? []), id: \.self) {
                        Text($0).foregroundStyle(Palette.reject)
                    }
                    ForEach(plan.duplicates, id: \.self) { Text("重复 · " + $0).foregroundStyle(.secondary) }
                    ForEach(plan.files) { item in Text(item.source.lastPathComponent + " → " + item.name) }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            if !running {
                HStack {
                    if let log { Button("查看清单") { NSWorkspace.shared.activateFileViewerSelecting([log]) } }
                    Spacer()
                    if let main, let receipt, receipt.failures.isEmpty {
                        Button("打开主目录") {
                            workspace.studioPanel = nil
                            Task { await workspace.open(main) }
                        }
                    } else {
                        Button(receipt == nil ? "确认复制并校验" : "重试并跳过已校验文件") { start(plan) }.disabled(!plan.conflicts.isEmpty)
                    }
                }
            }
        } else {
            Text("按整组内容去重，同名内容不同会停止。建议第二份使用独立硬盘。不会清空存储卡。").foregroundStyle(.secondary)
        }
        if running {
            HStack {
                ProgressView().controlSize(.small)
                Text(
                    plan == nil ? "正在读取并计算 SHA-256…" : "已处理 \(done) / \((plan?.files.count ?? 0)*(plan?.roots.count ?? 0))")
                Spacer()
                Button("停止") { task?.cancel() }.keyboardShortcut(".")
            }
        }
    }
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    private func start(_ current: TransferPlan?) {
        guard let source, let main else { return }
        running = true
        error = ""
        done = 0
        receipt = nil
        let second = backup
        let rename = prefix
        task = Task {
            defer {
                running = false
                task = nil
            }
            do {
                if let current {
                    let url = workspace.storage.appendingPathComponent("Transfers/\(UUID()).json")
                    log = url
                    receipt = try await current.run(
                        log: url,
                        progress: { count in
                            if count % 8 == 0 { await update(count) }
                        })
                } else {
                    reset()
                    let work = Task.detached {
                        try TransferPlan.plan(source: source, main: main, backup: second, prefix: rename)
                    }
                    plan = try await withTaskCancellationHandler {
                        try await work.value
                    } onCancel: {
                        work.cancel()
                    }
                }
            } catch { self.error = Task.isCancelled ? "已停止" : error.localizedDescription }
        }
    }
    func update(_ count: Int) { done = count }
}

private struct RecycleView: View {
    let workspace: Workspace
    @Binding var running: Bool
    @Binding var error: String
    @Binding var reload: Bool
    @State private var plan: RecyclePlan?
    @State private var acknowledged = false
    @State private var confirm = false
    @State private var log: URL?
    var body: some View {
        let photos = workspace.rejectsForReview
        let warnings = (plan?.sources ?? photos).compactMap { photo -> String? in
            let reasons = workspace.recycleWarnings(for: photo)
            return reasons.isEmpty ? nil : photo.relativePath + " · " + reasons.joined(separator: "、")
        }
        if !warnings.isEmpty {
            Label("\(warnings.count) 张照片在其他位置保留、评为五星或有交付记录", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.rating)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(warnings, id: \.self) { Text($0).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 100)
            if plan != nil && log == nil {
                Toggle("我已核对以上照片，仍要移入废纸篓", isOn: $acknowledged)
                    .toggleStyle(.checkbox).disabled(running)
            }
        }
        Text("\(workspace.bulkCount > 0 ? "网格所选" : "当前筛选")内已标为淘汰的 \(photos.count) 张 · 仅支持可恢复的本机卷")
        if let plan {
            Text("将移至废纸篓的文件 \(plan.entries.count) 个，请逐项核对。").foregroundStyle(Palette.rating)
            List {
                ForEach(plan.entries, id: \.url) { Text($0.url.path).textSelection(.enabled) }
                ForEach(plan.related, id: \.self) { Text("保留关联文件 · " + $0).foregroundStyle(.secondary) }
            }
            if let log {
                Button("查看原位置清单") { NSWorkspace.shared.activateFileViewerSelecting([log]) }
            } else {
                Button("移至废纸篓…", role: .destructive) { confirm = true }
                    .disabled(running || !workspace.canRecycle(plan.sources, acknowledged: acknowledged))
            }
        } else {
            List(photos) { Text($0.url.path) }
            Button("核对原片、配对与 XMP") {
                running = true
                Task {
                    defer { running = false }
                    do { plan = try await Task.detached { try RecyclePlan.make(photos) }.value } catch {
                        self.error = error.localizedDescription
                    }
                }
            }.keyboardShortcut("t").disabled(running || photos.isEmpty || !workspace.unlocked || photos.contains { workspace.pending($0.id) })
            Text("离线、只读或存在待回写评分时不可移动。需要恢复时请在 Finder 的废纸篓中选择「放回」。")
        }
        if running { ProgressView() }
        Divider().alert("确认将清单中的 \(plan?.entries.count ?? 0) 个文件移至废纸篓？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("确认移入", role: .destructive) {
                guard let plan, workspace.canRecycle(plan.sources, acknowledged: acknowledged) else {
                    error = "淘汰范围或评分已变化，请重新核对。"
                    return
                }
                running = true
                let path = workspace.storage.appendingPathComponent("Transfers/Trash-\(UUID()).json")
                workspace.flushJournal()
                Task {
                    defer {
                        running = false
                        reload = true
                        log = path
                    }
                    do {
                        let result = try await Task.detached { try plan.recycle(receipt: path) }.value
                        error = result.failures.first ?? "已移动 \(result.entries.count) 个文件。关闭后刷新。"
                    } catch { self.error = error.localizedDescription }
                }
            }
        } message: {
            Text(warnings.isEmpty ? "可在 Finder 的废纸篓中放回。" : "含 \(warnings.count) 张需特别核对的照片。移入后，其他轮次也无法访问原片。")
        }
        .onChange(of: warnings) { _, _ in acknowledged = false }
    }
}
