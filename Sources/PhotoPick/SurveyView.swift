import SwiftUI

struct SurveyRound {
    var order: [Photo]
    var marks = [String: PickStatus]()
    var page = 0
    var pinned: String?
    var focused: String?
    var omitted = Set<String>()

    enum Exit: Equatable { case leaveFullScreen, leaveSolo, confirm, close }
    func exitAction(fullScreen: Bool, solo: Bool, escape: Bool) -> Exit {
        if escape && fullScreen { return .leaveFullScreen }
        if escape && solo { return .leaveSolo }
        return marks.isEmpty ? .close : .confirm
    }

    func pageItems(_ capacity: Int) -> [Photo] {
        let valid = order.filter { !omitted.contains($0.id) }
        let first = valid.first { $0.id == pinned }
        let others = valid.filter { $0.id != pinned }
        let slots = max(1, capacity - (first == nil ? 0 : 1))
        let start = min(max(0, others.count - slots), page * slots)
        return [first].compactMap { $0 } + Array(others.dropFirst(start).prefix(slots))
    }

    func pageCount(_ capacity: Int) -> Int {
        let fixed = pinned == nil ? 0 : 1
        let slots = max(1, capacity - fixed)
        return max(1, (order.count - omitted.count - fixed + slots - 1) / slots)
    }
    mutating func fitPage(to capacity: Int) {
        page = min(page, pageCount(capacity) - 1)
        guard let focused, !pageItems(capacity).contains(where: { $0.id == focused }) else { return }
        let others = order.filter { $0.id != pinned && !omitted.contains($0.id) }
        if let index = others.firstIndex(where: { $0.id == focused }) {
            page = index / max(1, capacity - (pinned == nil ? 0 : 1))
        }
    }

    mutating func movePage(_ offset: Int, capacity: Int) {
        let next = min(max(0, page + offset), pageCount(capacity) - 1)
        guard next != page else { return }
        page = next
        focused = pageItems(capacity).first { $0.id != pinned }?.id ?? pinned
    }
    mutating func moveFocus(_ offset: Int, capacity: Int) {
        let items = pageItems(capacity)
        guard let index = items.firstIndex(where: { $0.id == focused }) else {
            focused = items.first?.id
            return
        }
        focused = items[(index + offset + items.count) % items.count].id
    }
    mutating func remove(_ id: String) {
        omitted.insert(id)
        if pinned == id { pinned = nil }
        marks[id] = nil
    }
}

struct SurveyContent: View {
    @Bindable var workspace: Workspace
    let presentation: SurveyPresentation
    private var fullScreen: Bool { presentation.fullScreen }
    @State private var toolsVisible = false
    @State private var atTop = false
    @State private var showHint = false
    private var clean: Bool { fullScreen && !toolsVisible }

    private func requestClose(escape: Bool = false) {
        switch round.exitAction(fullScreen: fullScreen, solo: solo != nil, escape: escape) {
        case .leaveFullScreen: presentation.exit()
        case .leaveSolo: solo = nil
        case .close: dismiss()
        case .confirm: closing = true
        }
    }

    private func submit() {
        if workspace.commitSurvey(round.marks) { dismiss() }
        else {
            toolsVisible = true
            error = "原片、范围或标记有变化，未提交。请重新核对。"
        }
    }

    private func dismiss() {
        presentation.exit()
        workspace.surveying = false
    }
    @State private var round: SurveyRound
    @State private var history: [SurveyRound] = []
    @State private var layout = 4
    @State private var linked = true
    @State private var zoom = ComparisonViewport()
    @State private var solo: String?
    @State private var evidence = false
    @State private var eyes = false
    @State private var confirming = false
    @State private var closing = false
    private struct Destination {
        let kind: ReviewKind
        let index: Int
    }
    @State private var requested: Destination?
    @State private var help = false
    @State private var error = ""
    init(workspace: Workspace, presentation: SurveyPresentation) {
        self.presentation = presentation
        self.workspace = workspace
        let focus = workspace.surveyFromReview ? nil : workspace.selectedID
        var initial = SurveyRound(order: workspace.survey, focused: focus ?? workspace.survey.first?.id)
        initial.fitPage(to: 4)
        _round = State(initialValue: initial)
    }
    private var showsSimilarityTabs: Bool {
        workspace.surveyFromReview && workspace.currentKind.isSimilarity
    }

    private func requestSwitch(_ kind: ReviewKind, index: Int? = nil) {
        guard showsSimilarityTabs, let groups = workspace.reviewResult?[kind], !groups.isEmpty else { return }
        let target: Int
        if let index { target = index }
        else {
            let previous = workspace.preferredGroup(for: kind)?.id
            target = groups.firstIndex(where: { $0.id == previous }) ?? 0
        }
        guard groups.indices.contains(target),
              kind != workspace.currentKind || target != workspace.currentGroupIndex else { return }
        let destination = Destination(kind: kind, index: target)
        if round.marks.isEmpty { switchGroup(destination) }
        else { requested = destination }
    }

    private func switchGroup(_ destination: Destination) {
        guard workspace.switchSurveyGroup(kind: destination.kind, index: destination.index) else { return }
        round = SurveyRound(order: workspace.survey, focused: workspace.survey.first?.id)
        history.removeAll()
        solo = nil
        zoom = ComparisonViewport()
        error = ""
    }

    private func moveTab(_ offset: Int) {
        let tabs = ReviewKind.similarityTabs.filter { workspace.reviewResult?[$0].isEmpty == false }
        guard tabs.count > 1, let start = tabs.firstIndex(of: workspace.currentKind) else { return }
        requestSwitch(tabs[(start + offset + tabs.count) % tabs.count])
    }

    private func record(_ edit: (inout SurveyRound) -> Void) {
        history.append(round)
        edit(&round)
    }
    private func undoRound() {
        if let previous = history.popLast() {
            round = previous
            solo = nil
        }
    }
    private func markKey(_ action: Hotkey) -> String { workspace.shortcuts.key(action).uppercased() }

    private func pin(_ id: String) {
        record {
            $0.pinned = $0.pinned == id ? nil : id
            $0.page = 0
            $0.focused = $0.pageItems(layout).first?.id
        }
    }
    private func handle(_ key: SheetKey, capacity: Int) -> Bool {
        guard !confirming, !closing, requested == nil, workspace.surveying else { return false }
        if help {
            if key == .help || key == .escape { help = false }
            return true
        }
        let items = round.pageItems(capacity)
        let current = items.first { $0.id == (solo ?? round.focused) } ?? items.first
        switch key {
        case .endSwap: return false
        case .help: help = true
        case .fullScreen: presentation.toggle()
        case .toggleTools:
            guard fullScreen else { return false }
            atTop = false
            toolsVisible.toggle()
        case .confirmSurvey:
            if !round.marks.isEmpty { confirming = true }
        case .undo: undoRound()
        case .escape: requestClose(escape: true)
        case .closeSurvey: requestClose()
        case .space: solo = solo == nil ? current?.id : nil
        case .left, .right:
            round.moveFocus(key == .right ? 1 : -1, capacity: capacity)
            if solo != nil { solo = round.focused }
        case .up, .down:
            round.movePage(key == .down ? 1 : -1, capacity: capacity)
            if solo != nil { solo = round.focused }
        case .rating(let stars): if let current { workspace.rateViewer(stars, photo: current) }
        case .layout(let count):
            layout = count
            solo = nil
        case .shifted("p"):
            if let current {
                pin(current.id)
                solo = nil
            }
        case .shifted("l"): linked.toggle()
        case .shifted("e"):
            eyes = clean || !eyes
            if fullScreen { toolsVisible = true }
        case .shifted("b"):
            evidence = clean || !evidence
            if fullScreen { toolsVisible = true }
        case .removeCandidate:
            if let current, round.order.count - round.omitted.count > 1 {
                record { $0.remove(current.id) }
                solo = nil
            }
        case .zoom(let cmd): workspace.keys.survey.zoom.send(cmd)
        case .character(","), .character("."): workspace.keys.survey.face.send(key == .character(",") ? -1 : 1)
        case .shifted, .pending: return false
        case .confirm: break  // Only ⌘↩ opens the separate confirmation alert here.
        case .character(let text):
            if showsSimilarityTabs && (text == "[" || text == "]") {
                moveTab(text == "[" ? -1 : 1)
                return true
            }
            guard let action = workspace.shortcuts.action(text) else { return false }
            if action == .immersive { presentation.toggle(); return true }
            guard [.keep, .reject, .reset].contains(action) else { return false }
            guard let current, workspace.status(current) == .pending else { return true }
            let next: PickStatus? = action == .reset ? nil : (action == .keep ? .keep : .reject)
            if next != round.marks[current.id] { record { $0.marks[current.id] = next } }
        }
        return true
    }

    var body: some View {
        GeometryReader { geo in
            let capacity = min(layout, geo.size.width < 960 || geo.size.height < 620 ? 4 : 9)
            let n = solo == nil ? capacity : 1
            let items = solo.map { id in round.order.filter { $0.id == id } } ?? round.pageItems(n)
            let current = items.first { $0.id == (solo ?? round.focused) } ?? items.first
            let canMark = current.map { workspace.status($0) == .pending } ?? false
            VStack(spacing: 5) {
                if !clean { header(n) }
                GeometryReader { area in
                    SurveyLayout(aspects: items.map { CGFloat($0.aspect) }, capacity: n, captionHeight: clean ? 0 : SurveyLayout.caption) {
                        ForEach(items) { photo in
                            tile(photo, full: n <= 2)
                        }
                    }
                    .frame(width: area.size.width, height: area.size.height)
                }
                if !clean && evidence { EvidenceView(photos: items, workspace: workspace) }
                if !clean && eyes { FaceStrip(photos: Array(items.prefix(2)), workspace: workspace, keys: workspace.keys.survey) }
                if !clean { footer(canMark: canMark) }
            }
                .padding(clean ? 0 : 10)
                .overlay(alignment: .top) {
                    if clean && (atTop || help) {
                        header(n).padding(10).background(Palette.window.opacity(0.97))
                    }
                }
                .overlay(alignment: .bottom) {
                    if clean && (showHint || atTop) {
                        HStack(spacing: 16) {
                            shortcutHints(canMark: canMark)
                            shortcut("⌘↩", "检查")
                            shortcut("Tab", "控件")
                            shortcut("Esc", "退出全屏")
                            Text("移到顶部显示工具栏").font(.caption).foregroundStyle(Palette.secondary)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(.black.opacity(0.84), in: Capsule()).padding(.bottom, 18)
                        .allowsHitTesting(false)
                    }
                }
                .onContinuousHover { phase in
                    guard clean else { return }
                    if case .active(let point) = phase {
                        let limit: CGFloat = atTop ? (showsSimilarityTabs ? 100 : 60) : 18
                        if atTop != (point.y < limit) { atTop.toggle() }
                    } else {
                        atTop = false
                    }
                }
                .onReceive(workspace.keys.toggleSurveyFullScreen) {
                    _ = handle(.fullScreen, capacity: capacity)
                }
                .background { SheetKeyboard(survey: true) { handle($0, capacity: capacity) }.frame(width: 1, height: 1) }
                .onChange(of: capacity) { _, new in round.fitPage(to: new) }
                .onChange(of: items.map(\.id), initial: true) { _, ids in
                    if round.page >= round.pageCount(capacity) { round.page = round.pageCount(capacity) - 1 }
                    if !ids.contains(round.focused ?? "") && !round.pageItems(capacity).contains(where: { $0.id == round.focused }) {
                        round.focused = ids.first
                    }
                }
        }
        .background(Palette.window).foregroundStyle(Palette.primary)
        .onChange(of: layout) { _, _ in
            round.page = 0
            solo = nil
        }
        .onChange(of: fullScreen) { _, _ in
            atTop = false
            toolsVisible = false
        }
        .task(id: fullScreen) {
            showHint = fullScreen
            guard fullScreen else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { showHint = false }
        }
        .alert("放弃本组暂选并切换？", isPresented: Binding(
            get: { requested != nil }, set: { if !$0 { requested = nil } }
        ), presenting: requested) { destination in
            Button("继续审阅", role: .cancel) {}.keyboardShortcut(.cancelAction)
            Button("放弃暂选并切换", role: .destructive) { switchGroup(destination) }
        } message: { _ in
            Text("本组有 \(round.marks.count) 张尚未确认。已确认的标记和评分会保留。")
        }
        .alert("尚有 \(round.marks.count) 张暂选未确认", isPresented: $closing) {
            Button("继续审阅", role: .cancel) {}.keyboardShortcut(.cancelAction)
            Button("确认标记并关闭", action: submit)
            Button("放弃暂选并关闭", role: .destructive) { dismiss() }
        } message: {
            Text(summary + "。已打的星级会保留。")
        }
        .alert("确认本轮标记？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("确认标记", action: submit)
        } message: {
            Text(summary + "。已有标记保持不变，不移动原片。")
        }
    }
    private func header(_ n: Int) -> some View {
        VStack(spacing: 5) {
            topBar(n)
            if showsSimilarityTabs {
                HStack(spacing: 10) {
                    SimilarityTabs(workspace: workspace, allowEmpty: false) { requestSwitch($0) }
                    Spacer()
                    let index = workspace.currentGroupIndex
                    let count = workspace.currentGroups.count
                    Button("上一组") { requestSwitch(workspace.currentKind, index: index - 1) }
                        .disabled(index == 0)
                    Text("\(index + 1) / \(count) 组").monospacedDigit()
                    Button("下一组") { requestSwitch(workspace.currentKind, index: index + 1) }
                        .disabled(index + 1 >= count)
                }
                .controlSize(.small).font(.callout).padding(.horizontal, 6).frame(height: 36)
                .background(Palette.panel)
            }
        }
    }

    private func topBar(_ n: Int) -> some View {
        HStack {
            Text("多图选优").font(.headline)
            Picker("", selection: $layout) {
                ForEach([2, 4, 6, 9], id: \.self) { Text("\($0) 图").tag($0) }
            }.labelsHidden().pickerStyle(.segmented).frame(width: 190)
            if solo != nil {
                Button("返回") { solo = nil }
            } else {
                Button("上一页") { round.movePage(-1, capacity: n) }.disabled(round.page == 0)
                Button("下一页") { round.movePage(1, capacity: n) }.disabled(round.page + 1 >= round.pageCount(n))
            }
            Spacer()
            if fullScreen {
                Button(toolsVisible ? "隐藏控件" : "显示控件") {
                    atTop = false
                    toolsVisible.toggle()
                }.help("显示或隐藏全部控件  Tab")
            }
            Toggle("同步", isOn: $linked)
            Toggle("推荐依据", isOn: $evidence).toggleStyle(.button)
            Toggle("前两图眼部", isOn: $eyes).toggleStyle(.button)
            Button {
                help.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "keyboard")
                    Text("?")
                }
            }
            .help("多图选优快捷键  ?")
            .popover(isPresented: $help) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("多图选优快捷键").font(.headline)
                    Text("\(markKey(.immersive)) / ⌃⌘F 全屏    Tab 显示或隐藏控件    Esc 退出全屏")
                    if showsSimilarityTabs { Text("[ / ] 切换相似类别，跳过空标签页") }
                    Text("← → 切换焦点    ↑ ↓ 翻页    空格 单看或返回")
                    Text("\(markKey(.keep)) 待保留    \(markKey(.reject)) 待淘汰    \(markKey(.reset)) 清除本轮选择")
                    Text("⇧2 / 4 / 6 / 9 布局    ⇧P 固定    Delete 仅移出候选")
                    Text("⇧L 同步缩放    ⇧B 推荐依据    ⇧E 眼部复核    + / − 缩放")
                    Text("⌥0–5 直接评分，取消本轮标记仍保留评分")
                    Text("⌘Z 撤销本轮操作    ⌘↩ 打开确认清单    ⌘W 关闭")
                }.padding()
            }
            Button { presentation.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    Text(fullScreen ? "Esc" : markKey(.immersive))
                }
            }
            .accessibilityLabel(fullScreen ? "退出全屏" : "全屏选优")
            .help("\(fullScreen ? "退出全屏" : "全屏选优")  \(markKey(.immersive))")
            Button("关闭") { requestClose() }.help("关闭多图选优  ⌘W")
        }.controlSize(.small).frame(height: 29)
    }
    private func tile(_ photo: Photo, full: Bool) -> some View {
        VStack(spacing: 0) {
            SurveyPane(
                photo: photo, keys: workspace.keys.survey, linked: linked,
                active: round.focused == photo.id || solo != nil,
                full: full || fullScreen, showResolution: !clean, zoom: $zoom, activate: { round.focused = photo.id },
                toggleSolo: { solo = solo == nil ? photo.id : nil })
            if !clean { caption(photo) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .overlay(alignment: .topLeading) {
            if clean {
                HStack(spacing: 4) {
                    if round.pinned == photo.id { Image(systemName: "pin.fill") }
                    if let mark = round.marks[photo.id] {
                        Image(systemName: mark == .keep ? "flag.fill" : "flag.slash.fill")
                            .foregroundStyle(mark == .keep ? Color.green : .red)
                    } else if workspace.status(photo) != .pending {
                        Text(workspace.status(photo).title)
                    }
                    RatingBadge(value: workspace.rating(photo))
                }
                .font(.caption).padding(.horizontal, 6).background(.black.opacity(0.7), in: Capsule())
                .padding(7).allowsHitTesting(false)
            }
        }
        .overlay {
            Rectangle().strokeBorder(round.focused == photo.id ? Palette.accent : .clear, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func caption(_ photo: Photo) -> some View {
        HStack(spacing: 5) {
            Button {
                pin(photo.id)
            } label: {
                Image(systemName: round.pinned == photo.id ? "pin.fill" : "pin")
            }.help("固定或取消固定参考图")
            Text(photo.name).font(.caption).lineLimit(1).truncationMode(.middle).help(photo.relativePath)
            RatingBadge(value: workspace.rating(photo))
            Spacer(minLength: 0)
            if workspace.status(photo) == .pending {
                ForEach([PickStatus.keep, .reject]) { mark in
                    Button {
                        round.focused = photo.id
                        record { $0.marks[photo.id] = $0.marks[photo.id] == mark ? nil : mark }
                    } label: {
                        Image(systemName: mark == .keep ? "flag.fill" : "flag.slash.fill")
                            .foregroundStyle(
                                round.marks[photo.id] == mark
                                    ? (mark == .keep ? Color.green : Color.red) : Palette.secondary)
                    }.help("待\(mark.title)")
                }
            } else {
                Text(workspace.status(photo).title).font(.caption)
            }
            Button {
                record { $0.remove(photo.id) }
                solo = nil
            } label: {
                Image(systemName: "minus.circle")
            }
            .help("只移出候选并清除本轮选择").disabled(round.order.count - round.omitted.count <= 1)
        }.buttonStyle(.plain).padding(.horizontal, 7).frame(height: SurveyLayout.caption).background(Palette.panel)
    }
    private var summary: String {
        let keep = round.marks.values.filter { $0 == .keep }.count
        let hidden = round.marks.keys.filter { !workspace.isVisible($0) }.count
        let pending = round.order.filter { workspace.status($0) == .pending }.count - round.marks.count
        return "保留 \(keep) · 淘汰 \(round.marks.count - keep) · 未决定 \(pending) · 筛选外 \(hidden)"
    }
    private func shortcut(_ key: String, _ action: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 11, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 4))
            Text(action).font(.callout).foregroundStyle(Palette.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func shortcutHints(canMark: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                if canMark { markHints }
                shortcut("← →", "切换")
                shortcut("空格", solo == nil ? "单看" : "返回")
                shortcut("⌥0–5", "评分")
            }
            HStack(spacing: 12) {
                if canMark { markHints }
                shortcut("空格", solo == nil ? "单看" : "返回")
            }
            HStack(spacing: 10) {
                if canMark { markHints }
                else { shortcut("空格", solo == nil ? "单看" : "返回") }
            }
            Color.clear.frame(width: 0, height: 0)
        }
    }

    @ViewBuilder private var markHints: some View {
        shortcut(markKey(.keep), "待保留")
        shortcut(markKey(.reject), "待淘汰")
        shortcut(markKey(.reset), "清除")
    }

    private func footer(canMark: Bool) -> some View {
        HStack {
            Text(error.isEmpty ? summary : error).font(.callout).fixedSize()
            Spacer()
            if error.isEmpty { shortcutHints(canMark: canMark) }
            Spacer()
            Button("适合窗口") {
                zoom = ComparisonViewport()
                linked = true
            }
            Button("撤销 ⌘Z", action: undoRound).disabled(history.isEmpty).help("撤销本轮操作  ⌘Z")
            Button("检查并确认… ⌘↩") { confirming = true }.disabled(round.marks.isEmpty)
                .keyboardShortcut(.return, modifiers: .command).help("打开确认清单  ⌘↩")
        }.frame(height: 32)
    }
}

private struct SurveyPane: View {
    let photo: Photo
    let keys: CanvasKeys
    let linked: Bool
    let active: Bool
    let full: Bool
    let showResolution: Bool
    @Binding var zoom: ComparisonViewport
    let activate: () -> Void
    let toggleSolo: () -> Void
    @State private var local = ComparisonViewport()
    @State private var movement: ComparisonViewport?
    @State private var image: CGImage?
    @State private var key = ""
    private var pixels: Int { active ? 3200 : full ? 2400 : 960 }
    var body: some View {
        GeometryReader { g in
            if key == photo.previewKey, let image {
                let layout = ComparisonLayout(pane: g.size, image: CGSize(width: image.width, height: image.height))
                let viewport = linked ? zoom : local
                let pos = viewport.bounded(to: [layout])
                ComparisonPointerSurface(
                    image: image, imageRect: layout.imageRect(for: pos), canPan: pos.zoom > 1,
                    focus: activate,
                    pan: { delta, finished in
                        let start = movement ?? viewport
                        if movement == nil { movement = start }
                        update(start.panned(by: delta, from: layout, in: [layout]), finished)
                    },
                    magnify: { factor, anchor, phase in
                        let start = movement ?? viewport
                        if movement == nil { movement = start }
                        update(
                            start.magnified(to: start.zoom * factor, around: anchor, from: layout, in: [layout]),
                            phase.isEmpty || phase.contains(.ended) || phase.contains(.cancelled))
                    }, doubleClick: toggleSolo
                )
                .onReceive(keys.zoom) { command in
                    if active { update(command.apply(to: viewport, layouts: [layout]), true) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if showResolution {
                        Text("\(image.width)×\(image.height)").font(.caption2).padding(3).background(.black.opacity(0.6))
                            .allowsHitTesting(false)
                    }
                }
            } else if key == photo.previewKey {
                Text("无法预览")
            } else {
                ProgressView().controlSize(.small)
            }
        }.clipped()
            .task(id: photo.previewKey + String(pixels)) {
                let result = await PhotoPreview.load(photo, maximumPixelSize: pixels, preferEmbedded: pixels < 1200)
                guard !Task.isCancelled else { return }
                image = result?.image
                key = photo.previewKey
            }
            .onChange(of: linked) { _, on in if !on { local = zoom } }
    }
    private func update(_ next: ComparisonViewport, _ finished: Bool) {
        if linked { zoom = next } else { local = next }
        if finished { movement = nil }
    }
}
