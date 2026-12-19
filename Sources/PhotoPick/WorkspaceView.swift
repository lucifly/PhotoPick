import AppKit
import SwiftUI

enum Palette {
    static let window = Color(white: 0.10)
    static let panel = Color(white: 0.174)
    static let canvas = Color(white: 0.115)
    static let surface = Color(white: 0.25)
    static let line = Color(white: 0.088)
    static let primary = Color(white: 0.91)
    static let secondary = Color(white: 0.70)
    static let accent = Color(white: 0.91)
    static let rating = Color(red: 0.99, green: 0.79, blue: 0.46)
    static let ink = Color(white: 0.11)
    static let reject = Color(red: 1, green: 0.64, blue: 0.60)
}

extension PickStatus {
    var tint: Color {
        switch self {
        case .pending: Palette.secondary
        case .keep: Palette.accent
        case .reject: Palette.reject
        }
    }
}

@MainActor
struct WorkspaceView: View {
    @Bindable var workspace: Workspace
    @State private var dropTargeted = false
    @State private var sidebar = true
    @State private var detailsOnly = false
    @State private var zoom = ComparisonViewport()
    @State private var eyes = false
    @State private var lockZoom = false
    @State private var search = ""
    @FocusState private var searching: Bool
    @AppStorage("wallHeight") private var target = 186.0

    var body: some View {
        GeometryReader { geometry in
            let left = sidebar && !workspace.hidePanels && !workspace.immersive
            let right = !workspace.hidePanels && workspace.showInspector && !workspace.immersive && (!left || geometry.size.width >= 1010)
            VStack(spacing: 0) {
                if !workspace.immersive {
                    if !workspace.hidePanels {
                        toolbar(width: geometry.size.width)
                        Rule()
                        if workspace.folder != nil && !workspace.offline && !workspace.loading && (!workspace.hideHint || workspace.analysisPhase != .idle) {
                            AnalysisBar(workspace: workspace)
                            Rule()
                        }
                    }
                }
                HStack(spacing: 0) {
                    if left {
                        LibrarySidebar(workspace: workspace).frame(width: min(238, max(200, geometry.size.width * 0.16)))
                        Rule(vertical: true)
                    }
                    center
                        .simultaneousGesture(TapGesture().onEnded { searching = false })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Palette.canvas)
                    if right, let photo = workspace.selectedPhoto {
                        Rule(vertical: true)
                        Inspector(workspace: workspace, photo: photo, detailsOnly: detailsOnly)
                            .frame(width: min(284, max(237, geometry.size.width * 0.174)))
                    }
                    if !workspace.immersive && !workspace.hidePanels {
                        Rule(vertical: true)
                        rail(right: right, narrow: geometry.size.width < 1010)
                    }
                }
                if let issue = workspace.persistenceProblem {
                    Text(issue).font(.caption).foregroundStyle(Palette.reject).padding(5)
                }
            }
            .onReceive(workspace.keys.panel) { command in
                let narrow = geometry.size.width < 1010
                switch command {
                case .search:
                    workspace.hidePanels = false
                    Task { @MainActor in await Task.yield(); searching = true }
                case .sidebar:
                    if workspace.hidePanels { workspace.hidePanels = false; sidebar = true }
                    else { sidebar.toggle() }
                case .inspector,.details:
                    let details = command == .details
                    workspace.hidePanels = false
                    if narrow { sidebar = false }
                    workspace.showInspector = !right || detailsOnly != details
                    detailsOnly = details
                case .eyes:
                    eyes = !eyes || workspace.mode == .grid
                    if eyes { workspace.mode = .preview }
                case .lock:
                    workspace.mode = .preview
                    lockZoom.toggle()
                }
            }
            .onReceive(workspace.keys.main.zoom) { key in
                guard workspace.mode == .grid else { return }
                switch key {
                case .increase: target = min(315,target+20)
                case .decrease: target = max(105,target-20)
                case .fit: target = 186
                default: break
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Palette.window)
        .foregroundStyle(Palette.primary)
        .tint(Palette.accent)
        .background { KeyboardMonitor(workspace: workspace).frame(width: 0, height: 0) }
        .dropDestination(for: URL.self) { urls, _ in
            workspace.acceptDrop(urls)
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Palette.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in workspace.flushJournal() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in workspace.immersive = false }
        .onDisappear { workspace.flushJournal() }
        .sheet(isPresented: $workspace.similarityPresented) { SimilaritySettingsView(workspace: workspace) }
        .sheet(item: $workspace.studioPanel) { StudioView(workspace:workspace, panel:$0) }
        .sheet(isPresented: $workspace.shortcutsPresented) { ShortcutView(map:workspace.shortcuts, showGuide:workspace.shortcutGuide) }
        .sheet(isPresented: $workspace.backupPresented) { BackupView(workspace: workspace) }
        .task { await workspace.restore() }
        .sheet(isPresented: $workspace.quickLook) {
            if let photo = workspace.selectedPhoto {
                QuickPreview(workspace:workspace,photo:photo)
            }
        }
        .sheet(isPresented: Binding(get: { workspace.surveying && !workspace.surveyFromReview }, set: { workspace.surveying = $0 })) {
            SurveyView(workspace: workspace)
        }
        .sheet(isPresented: $workspace.recoveryPresented) { RecoveryView(workspace: workspace) }
        .onAppear { searching = false }
        .onChange(of: workspace.mode) { _, mode in
            sidebar = mode == .grid
            searching = false
            if mode == .grid { zoom = ComparisonViewport() }
        }
        .onChange(of: workspace.selectedID) { _, _ in
            if !lockZoom { zoom = ComparisonViewport() }
        }
        .onChange(of: workspace.folder) { _, _ in search = ""; zoom = ComparisonViewport() }
        .onChange(of: workspace.query) { _, value in if search != value { search = value } }
        .task(id: search) {
            let value = search
            if !value.isEmpty { try? await Task.sleep(for: .milliseconds(140)) }
            guard !Task.isCancelled, value != workspace.query else { return }
            workspace.search(value)
        }
        .sheet(isPresented: $workspace.reviewPresented) {
            AutoReviewView(workspace: workspace)
        }
        .sheet(isPresented: $workspace.ratingSyncPresented) {
            RatingSyncView(workspace: workspace)
        }
        .alert(item: $workspace.notice) { notice in
            if let folder = notice.folder {
                Alert(
                    title: Text(notice.title),
                    message: Text(notice.message),
                    primaryButton: .default(Text("在 Finder 中显示")) {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
                    },
                    secondaryButton: .cancel(Text("关闭"))
                )
            } else {
                Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .default(Text("好")))
            }
        }
    }

    private func toolbar(width: CGFloat) -> some View {
        HStack(spacing: 5) {
            tool("图库侧栏  " + workspace.shortcuts.key(.sidebar).uppercased(), "sidebar.left", sidebar) { sidebar.toggle() }
            tool(workspace.undoTitle + "  ⌘Z", "arrow.uturn.backward") { workspace.undo() }.disabled(!workspace.canUndo)
            tool("重做  ⇧⌘Z", "arrow.uturn.forward") { workspace.redo() }.disabled(!workspace.canRedo)
            tool("打开照片文件夹 ⌘O", "folder.badge.plus", false, workspace.chooseFolder).disabled(workspace.hydrating)
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                TextField("搜索照片、文件夹或相机", text: $search)
                    .focused($searching).textFieldStyle(.plain).help("搜索照片  ⌘F")
                    .onSubmit { workspace.search(search); searching = false }
                    .onExitCommand { search = ""; searching = false }
                if !search.isEmpty {
                    Button { search = ""; searching = false } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.font(.system(size: 12)).foregroundStyle(Palette.secondary)
                .padding(.horizontal, 10).frame(maxWidth: width * 0.37, minHeight: 27)
                .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 5))
            Menu { FilterMenu(workspace: workspace) } label: { Image(systemName: "line.3.horizontal.decrease") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("评分、颜色与配对筛选")
            Spacer(minLength: 6)
            Menu {
                ForEach(ReviewScope.allCases, id: \.self) { scope in
                    Button("\(workspace.scopeTitle(scope)) · \(workspace.scopeCount(scope)) 张") { workspace.beginAnalysis(scope) }
                        .disabled(workspace.scopeCount(scope) == 0)
                }
                Divider()
                Button("相似设置…") { workspace.similarityPresented = true }
            } label: { Label("自动筛选", systemImage: "sparkle.magnifyingglass") }
                .menuStyle(.borderlessButton).fixedSize().disabled(!workspace.canReview)
            let scope = workspace.defaultRatingSyncScope
            tool(scope.buttonTitle + "  ⌘S", "star.square") { workspace.presentRatingSync(in: scope) }
                .disabled(!workspace.canSyncRatings(in: scope))
            Menu {
                ForEach([Workspace.ExportScope.filtered, .four, .five, .jpeg, .kept], id: \.self) { value in
                    Button("\(workspace.exportTitle(value)) · \(workspace.exportCount(value)) 张…") { workspace.chooseExportDestination(value) }
                        .disabled(!workspace.canExport(value))
                }
            } label: { Label("导出", systemImage: "square.and.arrow.up") }
                .menuStyle(.borderlessButton).fixedSize().disabled(workspace.loading || workspace.exporting || workspace.folder == nil)
            tool("照片信息  ⌘I", "sidebar.right", workspace.showInspector) {
                if width < 1010 && sidebar { sidebar = false; workspace.showInspector = true }
                else { workspace.showInspector.toggle() }
            }
        }.labelStyle(.titleAndIcon).padding(.leading, 80).padding(.trailing, 10).frame(height: 42).background(Palette.panel)
    }

    private func rail(right: Bool, narrow: Bool) -> some View {
        VStack(spacing: 10) {
            tool("选片面板", "slider.horizontal.3", right && !detailsOnly) {
                if narrow { sidebar = false }
                workspace.showInspector = !right || detailsOnly
                detailsOnly = false
            }
            tool("左右对比", "rectangle.split.2x1", workspace.reference != nil, toggleCompare)
                .disabled(workspace.visiblePhotos.count < 2)
            tool("审阅当前筛选中的人像", "viewfinder.circle") { workspace.startReview(.filtered, kind: .portrait) }
                .disabled(!workspace.canReview || workspace.visiblePhotos.isEmpty)
            tool("眼部复核  " + workspace.shortcuts.key(.eyes).uppercased(), "eye", eyes) {
                eyes.toggle()
                if eyes { workspace.mode = .preview }
            }.disabled(workspace.selectedPhoto == nil)
            tool(workspace.bulkCount == 1 ? "请再选一张照片进入多图选优" : "多图选优 ⇧⌘M", "square.grid.3x3") { workspace.presentSurvey() }
                .disabled(!workspace.canPresentSurvey)
            tool("快捷键速查与自定义  ?", "keyboard") { workspace.shortcutGuide = true; workspace.shortcutsPresented = true }
            Spacer()
            tool("文件与拍摄参数", "info.circle", right && detailsOnly) {
                if narrow { sidebar = false }
                workspace.showInspector = !right || !detailsOnly
                detailsOnly = true
            }
        }.padding(.vertical, 10).frame(width: 43).background(Palette.panel)
    }

    private func toggleCompare() {
        workspace.switchCompare()
        sidebar = false
    }

    private func tool(_ title: String, _ icon: String, _ selected: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14)).frame(width: 29)
        }.buttonStyle(ControlStyle(height: 28, kind: selected ? .muted : .plain)).help(title).accessibilityLabel(title)
    }

    private var filterTitle: String {
        var names: [String] = []
        if let pass = workspace.workflow.stage { names.append(pass) }
        if workspace.rules != CatalogFilter() { names.append("智能筛选") }
        if workspace.filter != .all { names.append(workspace.filterTitle(workspace.filter)) }
        if let path = workspace.subfolder { names.append(path.isEmpty ? "根目录" : path) }
        if workspace.ratingFilter != .all { names.append(workspace.ratingFilter.title) }
        if let label = workspace.labelFilter { names.append(label.title) }
        if !workspace.query.isEmpty { names.append("搜索结果") }
        return names.joined(separator: " · ")
    }

    private var header: some View {
        HStack(spacing: 8) {
            if workspace.mode == .preview, let photo = workspace.selectedPhoto {
                Text(workspace.reference == nil ? photo.name : "同步对比").fontWeight(.semibold).truncationMode(.middle)
            } else if filterTitle.isEmpty { Text("全部照片").font(.system(size: 15, weight: .semibold)) }
            if !filterTitle.isEmpty {
                let exitPass = workspace.workflow.stage == filterTitle
                Button {
                    search = ""
                    if exitPass { workspace.clearFilters() } else { workspace.showAllPhotos() }
                } label: {
                    HStack { Text(filterTitle); Image(systemName: "xmark.circle") }
                }.buttonStyle(.plain).help(exitPass ? "退出分轮选片" : "清除筛选")
            }
            Spacer(minLength: 3)
            if workspace.hydrating { Text("首批可选 · 正在补齐元数据"); Button("停止"){workspace.stopReading()} }
            if workspace.interrupted, let folder = workspace.folder {
                Button("仅显示首批 · 重新加载"){ Task { await workspace.open(folder) } }
            }
            if workspace.offline { Text("离线 ≤1280 px · 待同步 \(workspace.pendingRatingCount)").foregroundStyle(Palette.rating) }
            else if workspace.readOnly { Text("只读").foregroundStyle(Palette.rating) }
            if workspace.workflow.stage != nil {
                Button(workspace.selectedPhoto.map(workspace.isReviewed) == true ? "已审阅" : "完成") {
                    workspace.advancePass(skip: false)
                }.help(workspace.workflow.stage == "复选" ? "D 完成并继续，单张评星也会自动完成" : "D 完成并继续")
                Button("跳过") { workspace.advancePass(skip:true) }
                if let next = workspace.nextStage {
                    Button(action: workspace.enterNextStage) {
                        Label("进入" + next, systemImage: "arrow.right")
                    }
                    .disabled(!workspace.canEnterNextStage)
                    .help("用本轮保留照片开始下一轮，已有进度则继续  ⌘↩")
                }
            }
            if workspace.linkPairs { Label("配对联动", systemImage: "link").foregroundStyle(Palette.rating).help("评分、标记、标签会联动筛选外的配对照片") }
            if workspace.unreadableCount > 0 { Text("\(workspace.unreadableCount) 项不可读").foregroundStyle(Palette.rating) }
            if workspace.exporting { ProgressView().controlSize(.small); Text("导出中") }
            if workspace.bulkCount > 0 { Text("已选 \(workspace.bulkCount) 张") }
            if workspace.mode == .preview, let index = workspace.selectionIndex {
                Text("\(index + 1) / \(workspace.visiblePhotos.count)").foregroundStyle(Palette.secondary)
            } else { Text("\(workspace.visiblePhotos.count) 张照片").foregroundStyle(Palette.secondary) }
        }.lineLimit(1).monospacedDigit().font(.system(size: 12)).padding(.horizontal, 15).frame(height: 42)
    }

    private var center: some View {
        VStack(spacing: 0) {
            if !workspace.immersive { header }
            if workspace.loading {
                VStack { ProgressView("正在读取照片和评分…"); Button("取消"){workspace.stopReading()} }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if workspace.visiblePhotos.isEmpty {
                emptyCanvas
            } else if workspace.mode == .grid {
                PhotoWall(workspace: workspace, target: target)
            } else if let photo = workspace.selectedPhoto {
                if let ref = workspace.reference, !workspace.immersive {
                    PhotoComparisonView(reference: ref, candidate: photo, workspace: workspace, reviewing: false).id(ref.id)
                    HStack {
                        caption(ref, "参考")
                        caption(photo, "候选")
                    }.padding(.horizontal, 12).frame(height: 35)
                } else {
                    Loupe(photo: photo, workspace: workspace, zoom: $zoom, keys:workspace.keys.main)
                        .padding(workspace.immersive ? 0 : 12)
                }
                if eyes && !workspace.immersive {
                    FaceStrip(photos: [workspace.reference, photo].compactMap { $0 }, workspace: workspace)
                }
                if !workspace.immersive && !workspace.hidePanels { Rule(); Filmstrip(workspace: workspace) }
            }
            Rule()
            actionBar
        }
    }

    private func caption(_ photo: Photo, _ title: String) -> some View {
        HStack {
            Text("\(title) · \(photo.name)").lineLimit(1).truncationMode(.middle).help(photo.relativePath)
            Spacer()
            PhotoDetailsButton(photo: photo, workspace: workspace, showsLabel: false)
            if workspace.status(photo) == .reject {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.reject)
                    .accessibilityLabel("已淘汰").help("已淘汰")
            }
            Button(workspace.status(photo) == .keep ? "已保留" : "选为保留") { workspace.keepCompared(photo) }
                .disabled(workspace.status(photo) == .keep)
        }.font(.caption).frame(maxWidth: .infinity)
    }

    private var actionBar: some View {
        HStack(spacing: 2) {
            if !workspace.immersive {
                tool("网格", "square.grid.2x2.fill", workspace.mode == .grid) { workspace.mode = .grid }
                tool("单张", "rectangle.fill", workspace.mode == .preview && workspace.reference == nil) {
                    workspace.referenceID = nil; workspace.mode = .preview
                }
                tool("同步对比", "rectangle.split.2x1", workspace.reference != nil, toggleCompare)
                    .disabled(workspace.visiblePhotos.count < 2)
                tool("反转顺序  " + workspace.shortcuts.key(.reverse).uppercased(), "arrow.up.arrow.down", workspace.reversed, workspace.flipOrder)
            } else { tool("退出全屏", "arrow.down.right.and.arrow.up.left", false, workspace.toggleImmersive) }
            Spacer(minLength: 2)
            if let photo = workspace.selectedPhoto {
                ratings(photo)
                Spacer(minLength: 2)
            }
            if workspace.mode == .grid {
                Slider(value: $target, in: 105...315, step: 5).frame(minWidth: 55, idealWidth: 107, maxWidth: 115)
                    .controlSize(.small).help("缩略图大小")
            } else if workspace.reference == nil || workspace.immersive {
                tool("切图时锁定缩放位置  " + workspace.shortcuts.key(.lock).uppercased(), lockZoom ? "lock.fill" : "lock.open", lockZoom) { lockZoom.toggle() }
                Button(zoom.zoom == 1 ? "放大" : "适合窗口") {
                    zoom = ComparisonViewport(zoom: zoom.zoom == 1 ? 2 : 1)
                }.buttonStyle(.plain).font(.caption)
                if !workspace.immersive { tool("沉浸全屏", "arrow.up.left.and.arrow.down.right", false, workspace.toggleImmersive) }
            }
        }.padding(.horizontal, 10).frame(height: 45).background(Palette.panel)
            .disabled(workspace.loading)
    }

    private func ratings(_ photo: Photo) -> some View {
        let value = workspace.bulkRating
        let status = workspace.status(photo)
        return HStack(spacing: 1) {
            ForEach(PhotoRating.stars, id: \.self) { star in
                Button { workspace.rateSelection(star) } label: {
                    Image(systemName: (value?.rawValue ?? 0) >= star.rawValue ? "star.fill" : "star")
                        .font(.system(size: 12)).frame(width: 21, height: 26)
                }.help("评为\(star.title) ⌥\(star.rawValue)")
            }
            tool("清除评分 ⌥0", "xmark.circle") { workspace.rateSelection(.unrated) }
            Divider().frame(height: 15)
            tool("保留  " + workspace.shortcuts.key(.keep).uppercased(), status == .keep ? "flag.fill" : "flag") { workspace.mark(.keep) }
            tool("淘汰  " + workspace.shortcuts.key(.reject).uppercased(), status == .reject ? "flag.slash.fill" : "flag.slash") { workspace.mark(.reject) }
            tool("重置标记  " + workspace.shortcuts.key(.reset).uppercased(), "circle.dashed") { workspace.mark(.pending) }
        }.buttonStyle(.plain).padding(.horizontal, 8).background(Palette.window, in: Capsule())
    }
    private var emptyCanvas: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(dropTargeted ? Palette.accent : Palette.line, style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
                    .frame(width: 96, height: 82)
                Image(systemName: workspace.folder == nil ? "photo.on.rectangle" : workspace.filter.symbol)
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
            }
            Text(workspace.folder == nil ? "打开照片文件夹" : "这里还没有照片")
                .font(.system(size: 23, weight: .semibold))
                .padding(.top, 22)
            Text(emptyDescription)
                .font(.system(size: 13))
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            if workspace.folder == nil || workspace.allPhotos.isEmpty {
                Button(action: workspace.chooseFolder) {
                    Label("选择文件夹", systemImage: "folder.badge.plus")
                        .padding(.horizontal, 15)
                }
                .buttonStyle(ControlStyle(height: 40, kind: .primary))
                .disabled(workspace.exporting)
                .padding(.top, 22)
            } else {
                HStack(spacing: 16) {
                    if workspace.workflow.active?.ids.isEmpty == true {
                        Button("退出分轮选片") { search = ""; workspace.clearFilters() }
                    } else {
                        Button("清除筛选") { search = ""; workspace.showAllPhotos() }
                    }
                    if workspace.ratingFilter != .all {
                        Button("清除评分筛选") { workspace.chooseRatingFilter(.all) }
                    }
                    if workspace.filter != .all {
                        Button("查看全部状态") { workspace.chooseFilter(.all) }
                    }
                    if workspace.canUndo {
                        Button(workspace.undoTitle, action: workspace.undo)
                    }
                }
                .buttonStyle(.link)
                .padding(.top, 19)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
    }

    private var emptyDescription: String {
        if workspace.folder == nil { return "从 Finder 拖入文件夹，或选择一个文件夹开始。" }
        if workspace.workflow.active?.ids.isEmpty == true { return "上一轮还没有保留照片。按 ⇧⌘D 返回上一轮选片。" }
        if workspace.allPhotos.isEmpty { return "在这个文件夹及其子文件夹中未找到可识别的照片。" }
        if !filterTitle.isEmpty { return "当前筛选条件下没有照片。" }
        return "当前没有「\(workspace.filter.title)」的照片。"
    }
}
struct Thumbnail: View {
    let photo: Photo
    let height: CGFloat
    var pixels = 360
    @State private var data: PreviewData?
    @State private var loadedKey: String?

    var body: some View {
        Color.clear
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background(Palette.canvas)
            .overlay {
                if loadedKey == photo.previewKey, let image = data?.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: loadedKey == photo.previewKey ? "photo.badge.exclamationmark" : "photo")
                        .foregroundStyle(Palette.secondary)
                }
            }
            .clipped()
            .accessibilityHidden(true)
            .task(id: "\(photo.previewKey)-\(pixels)") {
                let value = await PhotoPreview.load(photo, maximumPixelSize: pixels)
                guard !Task.isCancelled else { return }
                data = value
                loadedKey = photo.previewKey
            }
    }
}

struct Rule: View {
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
    }
}

struct ControlStyle: ButtonStyle {
    enum Kind { case plain, muted, selected, primary }
    let height: CGFloat?
    let kind: Kind

    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: kind == .primary || kind == .selected ? .semibold : .medium))
            .foregroundStyle(kind == .primary && enabled ? Palette.ink : Palette.primary)
            .frame(height: height)
            .background(background(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if kind == .selected {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.accent.opacity(0.68), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.47)
            .onHover { hovered = $0 }
    }

    private func background(pressed: Bool) -> Color {
        if !enabled { return kind == .plain ? .clear : Palette.surface }
        switch kind {
        case .primary: return Palette.accent.opacity(pressed ? 0.78 : hovered ? 0.91 : 1)
        case .selected: return Palette.accent.opacity(pressed ? 0.21 : hovered ? 0.17 : 0.12)
        case .muted: return pressed || hovered ? Palette.line : Palette.surface
        case .plain: return pressed || hovered ? Palette.surface : .clear
        }
    }
}
