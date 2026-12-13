import SwiftUI

struct SurveyRound {
    var order: [Photo]
    var marks = [String: PickStatus]()
    var page = 0
    var pinned: String?
    var focused: String?
    var omitted = Set<String>()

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

struct SurveyView: View {
    @Bindable var workspace: Workspace
    @Environment(\.dismiss) var dismiss
    @State private var round: SurveyRound
    @State private var history: [SurveyRound] = []
    @State private var layout = 4
    @State private var linked = true
    @State private var zoom = ComparisonViewport()
    @State private var solo: String?
    @State private var evidence = false
    @State private var eyes = false
    @State private var confirming = false
    @State private var help = false
    @State private var error = ""
    init(workspace: Workspace) {
        self.workspace = workspace
        _round = State(initialValue: SurveyRound(order: workspace.survey, focused: workspace.survey.first?.id))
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
        guard !confirming, workspace.surveying else { return false }
        if help {
            if key == .help || key == .escape { help = false }
            return true
        }
        let items = round.pageItems(capacity)
        let current = items.first { $0.id == (solo ?? round.focused) } ?? items.first
        switch key {
        case .endSwap: return false
        case .help: help = true
        case .undo: undoRound()
        case .escape: if solo != nil { solo = nil } else { dismiss() }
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
        case .shifted("e"): eyes.toggle()
        case .shifted("b"): evidence.toggle()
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
            guard let action = workspace.shortcuts.action(text), [.keep, .reject, .reset].contains(action) else {
                return false
            }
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
            let cols = n == 1 ? 1 : n > 4 ? 3 : 2
            let items = solo.map { id in round.order.filter { $0.id == id } } ?? round.pageItems(n)
            VStack(spacing: 5) {
                topBar(n)
                GeometryReader { area in
                    let rows = max(1, (items.count + cols - 1) / cols)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: cols), spacing: 5) {
                        ForEach(items) { photo in
                            VStack(spacing: 0) {
                                SurveyPane(
                                    photo: photo, keys: workspace.keys.survey, linked: linked,
                                    active: round.focused == photo.id || solo != nil,
                                    full: n <= 2, zoom: $zoom, activate: { round.focused = photo.id },
                                    toggleSolo: { solo = solo == nil ? photo.id : nil })
                                caption(photo)
                            }
                            .frame(height: max(85, (area.size.height + 5) / CGFloat(rows) - 5))
                            .background(Palette.canvas)
                            .overlay {
                                Rectangle().strokeBorder(round.focused == photo.id ? Palette.accent : .clear, lineWidth: 1)
                                    .allowsHitTesting(false)
                            }

                        }
                    }
                }
                if evidence { EvidenceView(photos: items, workspace: workspace) }
                if eyes { FaceStrip(photos: Array(items.prefix(2)), workspace: workspace, keys: workspace.keys.survey) }
                footer
            }.padding(10)
                .background { SheetKeyboard { handle($0, capacity: capacity) }.frame(width: 1, height: 1) }
                .onChange(of: items.map(\.id), initial: true) { _, ids in
                    if round.page >= round.pageCount(capacity) { round.page = round.pageCount(capacity) - 1 }
                    if !ids.contains(round.focused ?? "") { round.focused = ids.first }
                }
        }
        .frame(
            width: min(1520, max(850, (NSApp.mainWindow?.frame.width ?? 1180) - 44)),
            height: min(980, max(530, (NSApp.mainWindow?.frame.height ?? 800) - 80))
        )
        .background(Palette.window).foregroundStyle(Palette.primary)
        .alert("确认本轮标记？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("确认标记") {
                if workspace.commitSurvey(round.marks) { dismiss() } else { error = "原片、范围或标记有变化，未提交。请重新核对。" }
            }
        } message: {
            Text(summary + "。已有标记保持不变，不移动原片。")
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
            Toggle("同步", isOn: $linked)
            Toggle("推荐依据", isOn: $evidence).toggleStyle(.button)
            Toggle("前两图眼部", isOn: $eyes).toggleStyle(.button)
            Button {
                help.toggle()
            } label: {
                Image(systemName: "keyboard")
            }
            .help("多图选优快捷键  ?")
            .popover(isPresented: $help) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("多图选优快捷键").font(.headline)
                    Text("← → 切换焦点    ↑ ↓ 翻页    空格 单看或返回")
                    Text("\(markKey(.keep)) 待保留    \(markKey(.reject)) 待淘汰    \(markKey(.reset)) 清除本轮选择")
                    Text("⇧2 / 4 / 6 / 9 布局    ⇧P 固定    Delete 仅移出候选")
                    Text("⇧L 同步缩放    ⇧B 推荐依据    ⇧E 眼部复核    + / − 缩放")
                    Text("⌥0–5 直接评分，取消本轮标记仍保留评分")
                    Text("⌘Z 撤销本轮操作    ⌘↩ 打开确认清单")
                }.padding()
            }
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        }.controlSize(.small).frame(height: 29)
            .onChange(of: layout) { _, _ in
                round.page = 0
                solo = nil
            }
    }
    private func caption(_ photo: Photo) -> some View {
        HStack(spacing: 7) {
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
        }.buttonStyle(.plain).padding(.horizontal, 9).frame(height: 30).background(Palette.panel)
    }
    private var summary: String {
        let keep = round.marks.values.filter { $0 == .keep }.count
        let hidden = round.marks.keys.filter { !workspace.isVisible($0) }.count
        let pending = round.order.filter { workspace.status($0) == .pending }.count - round.marks.count
        return "保留 \(keep) · 淘汰 \(round.marks.count - keep) · 未决定 \(pending) · 筛选外 \(hidden)"
    }
    private var footer: some View {
        HStack {
            Text(error.isEmpty ? summary : error).font(.callout)
            Spacer()
            Button("适合窗口") {
                zoom = ComparisonViewport()
                linked = true
            }
            Button("撤销本轮操作", action: undoRound).disabled(history.isEmpty).help("撤销本轮操作  ⌘Z")
            Button("检查并确认…") { confirming = true }.disabled(round.marks.isEmpty)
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
            let layout = ComparisonLayout(pane: g.size, image: CGSize(width: photo.aspect, height: 1))
            let viewport = linked ? zoom : local
            let pos = viewport.bounded(to: [layout])
            if key == photo.previewKey, let image {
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
                    Text("\(image.width)×\(image.height)").font(.caption2).padding(3).background(.black.opacity(0.6))
                        .allowsHitTesting(false)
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
