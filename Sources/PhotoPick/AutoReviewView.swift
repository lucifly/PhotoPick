import AppKit
import SwiftUI

@MainActor
struct AutoReviewView: View {
    @Bindable var workspace: Workspace

    @Environment(\.dismiss) private var dismiss
    private var progress: AnalysisProgress? { workspace.progress }
    @State private var evidence = false
    @State private var historyOpen = false
    @State private var editing: Photo?
    @State private var restart = false
    @State private var showingSimilarity = false
    @State private var showingKeys = false
    @State private var showEyes = false
    @AppStorage("advanceAfterReviewGroup") private var advanceAfterReviewGroup = true
    private var kind: ReviewKind { workspace.currentKind }
    private var single: Bool { workspace.reviewStep?.single ?? kind.singlePhoto }
    private var groups: [ReviewGroup] { workspace.currentGroups }
    private var groupIndex: Int { workspace.currentGroupIndex }
    private var group: ReviewGroup? { workspace.currentGroup }
    private var focusedPhoto: Photo? { workspace.currentCandidate }
    private var keeper: Photo? { workspace.currentKeeper }
    private var enlarged: Bool { workspace.reviewCursor.enlarged }

    private func handle(_ key: SheetKey) -> Bool {
        if key == .endSwap { workspace.swappingPreview = false; return false }
        if workspace.swappingPreview { workspace.swappingPreview = key != .escape; return true }
        guard !workspace.surveying, workspace.reviewWarning == nil else { return false }
        if historyOpen || editing != nil || restart {
            if key == .escape { historyOpen = false; editing = nil; restart = false }
            return true
        }
        if key == .character("h") { historyOpen = true; return true }
        if showingKeys {
            if key == .escape || key == .help { showingKeys = false }
            return true
        }
        if key == .help {
            showingKeys = true
            return true
        }
        if key == .character("b"), workspace.reviewStep?.reference != nil {
            evidence.toggle()
            return true
        }
        if key == .character("i"), let photo = focusedPhoto {
            workspace.keys.review.info.send(photo.id)
            return true
        }
        if key == .character("e"), group != nil {
            showEyes.toggle()
            return true
        }
        return workspace.handleReviewKey(key)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rule()
            if let result = workspace.reviewResult {
                categories(result)
                Rule()
                if kind.isSimilarity {
                    HStack(spacing: 14) {
                        SimilarityTabs(workspace: workspace, select: workspace.selectCategory)
                        Spacer()
                        similarityButton
                    }
                    .padding(.horizontal, 16).frame(height: 40).background(Palette.panel)
                    Rule()
                }
                if let step = workspace.reviewStep {
                    HStack(spacing: 0) {
                        groupList.id(kind)
                            .frame(width: kind.usesComparison ? 164 : 200)
                        Rule(vertical: true)
                        if let left = step.reference {
                            sideBySide(step, reference: left, candidate: step.candidate)
                        } else {
                            singlePreview(step.group, photo: step.candidate)
                        }
                    }
                    Rule()
                    confirmationBar(step)
                } else {
                    emptyCategory
                }
            } else {
                scanProgress
            }
        }
        .frame(
            width: min(1410, max(844, (NSApp.mainWindow?.frame.width ?? 1150) - 56)),
            height: min(960, max(554, (NSApp.mainWindow?.frame.height ?? 790) - 90))
        )
        .foregroundStyle(Palette.primary)
        .background(Palette.window)
        .tint(Palette.accent)
        .task {
            workspace.requireRenderedPair = true
            await workspace.analyseForReview { _ in }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            workspace.swappingPreview = false
        }
        .sheet(isPresented: $showingSimilarity) { SimilaritySettingsView(workspace: workspace) }
        .popover(item: $editing) { photo in ReviewEditView(photo: photo, workspace: workspace) }
        .alert("重新审阅当前组？", isPresented: $restart) {
            Button("取消", role: .cancel) {}
            Button("重新审阅") { workspace.restartGroup() }
        } message: {
            Text("将本组已处理的照片恢复为未筛选，保留评分。其他组如包含相同照片，也会看到新标记。")
        }
        .background { SheetKeyboard(handle: handle).frame(width: 1, height: 1) }
        .sheet(
            isPresented: Binding(
                get: { workspace.surveying && workspace.surveyFromReview }, set: { workspace.surveying = $0 })
        ) {
            SurveyView(workspace: workspace)
        }
        .alert(
            "未能标记",
            isPresented: Binding(get: { workspace.reviewWarning != nil }, set: { _ in workspace.reviewWarning = nil })
        ) {
            Button("关闭") { workspace.reviewWarning = nil }
        } message: {
            Text(workspace.reviewWarning ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(Palette.accent)
                .frame(width: 40, height: 40)
                .background(Palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("自动筛选 · \(workspace.scopeTitle(workspace.reviewScope)) \(workspace.reviewIDs.count) 张")
                    .font(.system(size: 18, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Text(workspace.locationTitle)
                    if workspace.partialReview { Text("分批结果 · 关闭后更新").foregroundStyle(Palette.rating) }
                    if let reused = workspace.reviewResult?.reused, reused > 0 {
                        Text("· 复用 \(reused) 份分析结果").fixedSize()
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            Spacer()
            if workspace.reviewResult != nil {
                if let group {
                    if group.photos.count > 1 {
                        Button("多图选优") { workspace.presentSurvey(group.photos) }.help("多图选优  M")
                        if workspace.reviewStep?.reference != nil { Toggle("推荐依据", isOn: $evidence).toggleStyle(.button) }
                    }
                    Button("跳过", action: workspace.skipReview).help("跳过并前进  S")
                    Button(workspace.decision(group, kind: kind) == "待复核" ? "取消复核" : "待复核", action: workspace.flagReview)
                        .help("切换待复核  R")
                }
                Toggle("眼部复核", isOn: $showEyes).toggleStyle(.button)
                    .help("眼部复核  E · 左右可分别切换人物")
            }
            Button(workspace.reviewResult == nil ? "转入后台" : "关闭审阅") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .controlSize(.small)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: 68)
        .background(Palette.panel)
    }

    private var scanProgress: some View {
        VStack(spacing: 12) {
            Text(progress?.stage.rawValue ?? "正在准备扫描")
                .font(.system(size: 17, weight: .semibold))
            if workspace.analysisPhase == .failed || workspace.analysisPhase == .paused {
                Button("继续分析") { workspace.resumeAnalysis() }
            } else if let progress {
                ProgressView(value: Double(progress.completed), total: Double(max(1, progress.total)))
                    .frame(width: 250)
                Text("\(progress.completed) / \(progress.total)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
    }

    private func categories(_ result: ReviewResult) -> some View {
        HStack(spacing: 7) {
            ForEach(ReviewKind.categories) { category in
                let similarity = category == .similar
                let active = similarity ? kind.isSimilarity : category == kind
                let count = similarity ? result.similarityCount : result[category].count
                Button {
                    if !active { workspace.selectCategory(similarity ? result.firstSimilarity : category) }
                } label: {
                    HStack(spacing: 4) {
                        Text(similarity ? "相似" : category.title)
                        Text("\(count) \(category.singlePhoto ? "张" : "组")")
                            .foregroundStyle(Palette.secondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 7)
                }
                .buttonStyle(ControlStyle(height: 34, kind: active ? .selected : .muted))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer()
            if kind.usesComparison {
                Picker("推荐偏好", selection: Binding(get: { workspace.shootingStyle }, set: { workspace.setShootingStyle($0) })) {
                    ForEach(ShootingStyle.allCases, id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }.labelsHidden().frame(width: 80).controlSize(.small)
                    .help(workspace.shootingStyle.explanation + " · 只影响建议，保留上轮胜出图")
            }
            if result.unanalysedCount > 0 {
                Label("\(result.unanalysedCount) 张无法分析", systemImage: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                    .help("这些文件无法解码，仍可在主窗口中筛选。")
            }
            Button { historyOpen = true } label: {
                Image(systemName: "clock.arrow.circlepath").frame(width: 27)
            }.buttonStyle(ControlStyle(height: 28, kind: .muted)).help("审阅历史  H")
                .accessibilityLabel("审阅历史")
                .popover(isPresented: $historyOpen) { ReviewHistoryView(workspace: workspace) }
            Button {
                workspace.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 28)
            }.disabled(!workspace.canUndo).help("撤销上次确认  ⌘Z").buttonStyle(ControlStyle(height: 28, kind: .plain))
            Button {
                showingKeys.toggle()
            } label: {
                Image(systemName: "keyboard").frame(width: 30)
            }.buttonStyle(ControlStyle(height: 28, kind: .muted))
                .help("审阅快捷键  ?").accessibilityLabel("审阅快捷键")
                .popover(isPresented: $showingKeys) { ReviewKeyGuide() }
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }

    private func resultNeedsReview(_ group: ReviewGroup) -> Bool {
        workspace.reviewResult?.faces[group.id]?.needsReview == true
    }

    private var groupList: some View {
        let currentGroupID = group?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { index, entry in
                        let selected = entry.id == currentGroupID
                        Button {
                            workspace.chooseReviewGroup(entry)
                        } label: {
                            HStack(spacing: 9) {
                                Thumbnail(photo: entry.photos[0], height: 38)
                                    .frame(width: 49)
                                VStack(alignment: .leading, spacing: 4) {
                                    if kind.singlePhoto {
                                        if let state = workspace.decision(entry, kind: kind) {
                                            Text(state).font(.caption).foregroundStyle(Palette.rating)
                                        } else if kind == .portrait, resultNeedsReview(entry) {
                                            Text("建议复核").font(.caption).foregroundStyle(Palette.rating)
                                        }
                                        Text(entry.photos[0].name)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    } else {
                                        Text("第 \(index + 1) 组 " + (workspace.decision(entry, kind: kind) ?? ""))
                                        let pending = entry.photos.filter { workspace.status($0) == .pending }.count
                                        Text(kind.usesComparison && pending < entry.photos.count
                                             ? "剩 \(pending) / \(entry.photos.count) 张" : "\(entry.photos.count) 张")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Palette.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(5)
                        }
                        .buttonStyle(ControlStyle(height: nil, kind: selected ? .selected : .plain))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(kind.singlePhoto ? entry.photos[0].relativePath : "查看第 \(index + 1) 组")
                        .id(entry.id)
                    }
                }
                .padding(9)
            }
            .onChange(of: workspace.reviewCursor.groupID, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .background(Palette.panel)
    }

    private func sideBySide(_ step: ReviewStep, reference: Photo, candidate: Photo) -> some View {
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                comparisonCaption(reference, isReference: true, step: step)
                Rule(vertical: true)
                comparisonCaption(candidate, isReference: false, step: step)
            }
            .frame(height: 48)
            Rule()
            PhotoComparisonView(reference: reference, candidate: candidate, workspace: workspace, reviewing: true)
                .id(reference.id)
                .task(id: [reference.previewKey, candidate.previewKey]) {
                    guard !workspace.remoteSource else { return }
                    let next = step.group.photos.lazy.filter {
                        $0.id != reference.id && $0.id != candidate.id && workspace.status($0) == .pending
                    }.prefix(2)
                    for photo in next {
                        guard !Task.isCancelled else { return }
                        _ = await PhotoPreview.load(photo, maximumPixelSize: 1600, prefetch: true)
                    }
                }
            if evidence { EvidenceView(photos: [reference, candidate], workspace: workspace) }
            if showEyes { FaceStrip(photos: [reference, candidate], workspace: workspace, keys:workspace.keys.review).id(reference.id) }
            thumbnailStrip(step.group).id(reference.id)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func comparisonCaption(_ photo: Photo, isReference: Bool, step: ReviewStep) -> some View {
        let status = workspace.status(photo)
        let chosen = keeper?.id == photo.id
        return HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 3) {
                let pinned = isReference && step.hasLeader
                let recommended = isReference && photo.id == step.group.recommendedID
                HStack(spacing: 8) {
                    Label(pinned ? "上轮胜出" : (isReference ? (recommended ? "推荐图" : "参考图") : "对比图"),
                          systemImage: pinned ? "pin.fill" : (recommended ? "sparkle" : "photo"))
                        .foregroundStyle(isReference ? Palette.accent : Palette.secondary)
                    if step.pendingCount >= 2 {
                        HStack(spacing: 4) {
                            Text(isReference ? "1" : "2")
                                .monospacedDigit().frame(width: 15, height: 14)
                                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 3))
                            Text(isReference ? "选左并继续" : "选右并继续")
                                .foregroundStyle(Palette.secondary)
                        }
                        .help("按数字键直接确认当前对比，无需回车。⌘Z 撤销。")
                        .accessibilityLabel(isReference ? "按 1 选左图并继续" : "按 2 选右图并继续")
                    }
                }.font(.system(size: 10, weight: .semibold)).fixedSize()
                Text(photo.relativePath)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(photo.relativePath)
            }
            Spacer(minLength: 3)
            PhotoDetailsButton(photo: photo, workspace: workspace, showsLabel: false, reviewButton: true)
            if status != .pending {
                badge("已\(status.title)", symbol: status.symbol, color: status.tint)
            }
            if let choice = workspace.reviewCursor.pairChoice, status == .pending {
                badge("待" + choice.mark.title, symbol: choice.mark.symbol, color: choice.mark.tint)
            } else if chosen && status == .pending {
                badge(step.carriesWinner ? "暂选" : "待保留", symbol: "flag.fill", color: Palette.accent)
            } else if !chosen && status == .pending {
                Button {
                    workspace.chooseKeeper(photo)
                } label: {
                    Text(step.carriesWinner ? "选这张" : "选为保留").padding(.horizontal, 7)
                }
                .buttonStyle(ControlStyle(height: 27, kind: .muted))
                .accessibilityLabel("选择\(photo.name)")
                .help(isReference ? "选左图  P" : "选右图  空格")
                .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .disabled(workspace.swappingPreview)
    }

    private func singlePreview(_ group: ReviewGroup, photo: Photo) -> some View {
        VStack(spacing: 0) {
            ReviewPreview(photo: photo, enlarged: enlarged)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            HStack(spacing: 9) {
                Text(photo.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(photo.relativePath)
                let status = workspace.status(photo)
                if status != .pending {
                    badge(status.title, symbol: status.symbol, color: status.tint)
                }
                Spacer(minLength: 4)
                RatingBadge(value: workspace.rating(photo))
                PhotoDetailsButton(photo: photo, workspace: workspace, reviewButton: true)
                if !single, keeper?.id == photo.id, status == .pending {
                    badge("待保留", symbol: "flag.fill", color: Palette.accent)
                }
                if !single, keeper?.id != photo.id, status == .pending {
                    Button("选为保留") { workspace.chooseKeeper(photo) }
                        .fixedSize()
                }
                Button {
                    workspace.reviewCursor.enlarged.toggle()
                } label: {
                    Image(systemName: enlarged ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass")
                        .frame(width: 30)
                }
                .buttonStyle(ControlStyle(height: 30, kind: .plain))
                .accessibilityLabel(enlarged ? "适合窗口" : "放大照片")
                .help(enlarged ? "适合窗口" : "放大照片")
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            if showEyes { FaceStrip(photos: [photo], workspace: workspace, keys:workspace.keys.review).id(photo.id) }
            if group.photos.count > 1 {
                thumbnailStrip(group)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func thumbnailStrip(_ group: ReviewGroup) -> some View {
        let chosenID = keeper?.id
        let previewedID = focusedPhoto?.id
        let referenceID = workspace.reviewStep?.reference?.id
        let pairChoice = workspace.reviewCursor.pairChoice
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 7) {
                    ForEach(group.photos) { photo in
                        let status = workspace.status(photo)
                        let inPair = photo.id == previewedID || photo.id == referenceID
                        let staged = inPair ? pairChoice?.mark : nil
                        let chosen = chosenID == photo.id || staged == .keep
                        let isLeft = referenceID == photo.id
                        let recommended = isLeft && group.recommendedID == photo.id
                        let label =
                            "\(photo.name)，\(status.title)，\(workspace.rating(photo).title)\(recommended ? "，左侧推荐图" : "")\(chosen ? "，选为保留" : "")"
                        let tile = thumbnail(photo, status: status, recommended: recommended, chosen: chosen,
                                             rejecting: staged == .reject)
                        if status != .pending {
                            Button { editing = photo } label: { tile }
                                .buttonStyle(ControlStyle(height: nil, kind: .muted))
                                .help("重新参选或修改标记 · " + photo.name)
                                .accessibilityLabel(label + "，修改决定").id(photo.id)
                        } else if isLeft {
                            tile
                                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 6))
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(label)
                                .help("左侧参考图 · \(photo.relativePath)")
                                .id(photo.id)
                        } else {
                            Button {
                                workspace.focusCandidate(photo)
                            } label: {
                                tile
                            }
                            .buttonStyle(ControlStyle(height: nil, kind: previewedID == photo.id ? .selected : .muted))
                            .accessibilityAddTraits(previewedID == photo.id ? .isSelected : [])
                            .accessibilityLabel(label)
                            .help(photo.relativePath)
                            .id(photo.id)
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.hidden)
            .frame(height: 64)
            .onAppear { if let previewedID { proxy.scrollTo(previewedID) } }
            .onChange(of: previewedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func thumbnail(_ photo: Photo, status: PickStatus, recommended: Bool, chosen: Bool, rejecting: Bool) -> some View {
        Thumbnail(photo: photo, height: 47)
            .frame(width: 72)
            .overlay(alignment: .topLeading) {
                if recommended { tileMark("sparkle", color: Palette.accent) }
            }
            .overlay(alignment: .topTrailing) {
                if status != .pending {
                    tileMark(status.symbol, color: status.tint)
                } else if rejecting {
                    tileMark("xmark", color: Palette.reject)
                } else if chosen {
                    tileMark("flag.fill", color: Palette.accent)
                }
            }
            .overlay(alignment: .bottomTrailing) { RatingBadge(value: workspace.rating(photo)) }
            .padding(3)
    }

    private func singleTitle(_ photo: Photo) -> String {
        if kind == .portrait { return workspace.reviewResult?.faces[photo.id]?.summary ?? "人像" }
        if kind == .exposure { return workspace.reviewResult?.quality[photo.id]?.clipping?.summary ?? "曝光复核" }
        return "疑似模糊"
    }

    private func confirmationBar(_ step: ReviewStep) -> some View {
        let photo = step.candidate
        return HStack(spacing: 12) {
            if step.pendingCount < step.group.photos.count {
                Button {
                    if step.group.photos.count == 1 { editing = photo } else { restart = true }
                } label: {
                    Image(systemName: "arrow.counterclockwise.circle").frame(width: 26)
                }.help("重新审阅本组").accessibilityLabel("重新审阅本组")
            }
            if step.single {
                VStack(alignment: .leading, spacing: 4) {
                    Text(step.continuing ? "本组最后一张 · 请选择保留或淘汰"
                        : singleTitle(photo))
                        .font(.system(size: 12, weight: .semibold))
                    Text(step.continuing ? "空格 待保留    X 待淘汰    ↩ 确认后完成本组" :
                        "空格 待保留    X 待淘汰    ↩ 确认并前进    ↑ ↓ 切图")
                        .help(step.continuing ? "单独确认本组最后一张，不改变此前标记。" : "人脸清晰度按最低分显示，闭眼为估计，请放大复核。")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
                Spacer()
                if workspace.status(photo) == .pending {
                    if let choice = workspace.reviewCursor.singleChoice {
                        badge("待" + choice.title, symbol: choice.symbol, color: choice.tint)
                    }
                    if step.continuing { advanceToggle }
                    let advance = !step.continuing || advanceAfterReviewGroup
                    Button("确认保留") { workspace.confirmReview(singleChoice: .keep, advance: advance) }
                    Button("确认淘汰") { workspace.confirmReview(singleChoice: .reject, advance: advance) }
                } else {
                    badge(
                        "已\(workspace.status(photo).title)", symbol: workspace.status(photo).symbol,
                        color: workspace.status(photo).tint)
                    nextButton
                }
            } else {
                let pair = workspace.reviewCursor.pairChoice
                let changes = workspace.reviewProposal(for: step)
                let winner = workspace.keeper(for: step)
                let lastRound = step.pairOnly && pair == nil && step.pendingCount == 2
                let remaining = step.pendingCount - changes.count
                let keepCount = changes.values.filter { $0 == .keep }.count
                let rejectCount = changes.count - keepCount
                let outside = changes.keys.filter { !workspace.isVisible($0) }.count
                VStack(alignment: .leading, spacing: 4) {
                    if changes.isEmpty {
                        Text("本组已完成").font(.system(size: 12, weight: .semibold))
                    } else if let pair {
                        Text(pair.title + " · 仅当前两张")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(pair.mark.tint)
                    } else if let keeper = winner {
                        HStack(spacing: 5) {
                            Text(step.carriesWinner ? "下一轮固定在左侧" : (lastRound ? "最终保留" : "本组保留"))
                                .fixedSize()
                            Text(keeper.relativePath)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .help(keeper.relativePath)
                    } else {
                        Text("本组没有可选的保留照片")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    let progress = remaining > 0 ? "确认后剩 \(remaining) 张" : "确认后完成本组"
                    let summary = step.carriesWinner
                        ? "仅淘汰另 1 张 · 筛选外 \(outside) 张 · 还有 \(remaining - 1) 张待对比"
                        : "保留 \(keepCount) 张 · 淘汰 \(rejectCount) 张 · 筛选外 \(outside) 张 · \(progress)"
                    let hint = step.reference.flatMap {
                        workspace.reviewResult?.comparisonHint($0, photo, style: workspace.shootingStyle)
                    }
                    Text(changes.isEmpty ? "点已审缩略图改选 · H 查看历史" : (hint.map { $0 + " · " } ?? "") + summary)
                        .lineLimit(1).help(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 6)
                if pair != nil {
                    Button("取消双选") { workspace.reviewCursor.pairChoice = nil }
                        .help("恢复单选")
                } else if step.reference != nil && step.pendingCount > 2 {
                    Button(workspace.reviewCursor.finishGroup ? "返回逐张对比" : "直接选定整组") {
                        workspace.toggleGroupFinish()
                    }
                    .help("⇧↩ 切换整组确认预览，回车才会淘汰其余待审照片")
                }
                advanceToggle
                if !changes.isEmpty {
                    Button {
                        workspace.confirmReview(advance: advanceAfterReviewGroup)
                    } label: {
                        Text(step.carriesWinner ? "确认并继续  ↩" :
                             (lastRound ? "确认胜出  ↩" : (step.pairOnly ? "确认两张  ↩" : "确认本组  ↩")))
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(ControlStyle(height: 34, kind: .primary))
                    .disabled(!workspace.pairCanCommit)
                } else {
                    nextButton
                }
            }
        }
        .padding(.horizontal, 17)
        .frame(height: 60)
        .background(Palette.panel)
    }

    private var advanceToggle: some View {
        Toggle("整组完成后跳转", isOn: $advanceAfterReviewGroup)
            .toggleStyle(.checkbox).font(.system(size: 11))
            .help("组内自动继续。勾选后，鼠标确认最后一张或一对时跳到下一组。回车始终前进。")
    }

    @ViewBuilder
    private var nextButton: some View {
        if groups.indices.contains(groupIndex + 1) {
            Button(kind.singlePhoto ? "下一张" : "下一组") {
                workspace.moveReviewGroup(1)
            }
        }
    }

    private var similarityButton: some View {
        Button { showingSimilarity = true } label: {
            Label("相似设置 · \(workspace.similaritySettings.summary)", systemImage: "slider.horizontal.3")
                .padding(.horizontal, 10)
        }
        .buttonStyle(ControlStyle(height: 28, kind: .muted))
        .help("分别调整画面内容、构图和配色的匹配条件")
    }

    private var emptyCategory: some View {
        VStack(spacing: 11) {
            Image(systemName: kind.symbol)
                .font(.system(size: 29, weight: .light))
                .foregroundStyle(Palette.secondary)
                .accessibilityHidden(true)
            Text(kind == .blur ? "未发现疑似模糊的照片" : "未发现\(kind.title)照片")
                .font(.system(size: 17, weight: .semibold))
            if (kind == .composition && !workspace.similaritySettings.composition)
                || (kind == .palette && !workspace.similaritySettings.palette) {
                Text("此项已关闭，可在「相似设置」中开启。").foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
    }

    private func badge(_ title: String, symbol: String, color: Color) -> some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(color.opacity(0.13), in: Capsule())
            .fixedSize()
    }

    private func tileMark(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Palette.ink)
            .frame(width: 15, height: 15)
            .background(color, in: Circle())
            .padding(3)
            .accessibilityHidden(true)
    }
}

private struct ReviewPreview: View {
    let photo: Photo
    let enlarged: Bool
    @State private var preview: PreviewData?
    @State private var loadedKey: String?

    private var loadKey: String { "\(photo.previewKey)|\(enlarged)" }

    var body: some View {
        ZStack {
            Palette.canvas
            if loadedKey == loadKey {
                if let image = preview?.image {
                    if enlarged {
                        ScrollView([.horizontal, .vertical]) {
                            Image(decorative: image, scale: NSApp.keyWindow?.backingScaleFactor ?? 2)
                                .interpolation(.none)
                                .accessibilityLabel(photo.name)
                                .padding(12)
                        }
                    } else {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(12)
                            .accessibilityLabel(photo.name)
                    }
                } else {
                    Label("无法预览这张照片", systemImage: "photo.badge.exclamationmark")
                        .foregroundStyle(Palette.secondary)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: loadKey) {
            let key = loadKey
            let limit = PhotoPreview.detailPixelLimit(for: preview?.originalSize)
            let data = await PhotoPreview.load(photo, maximumPixelSize: enlarged ? limit : 2560, preferEmbedded: false)
            guard !Task.isCancelled else { return }
            preview = data
            loadedKey = key
        }
    }
}

struct SimilarityTabs: View {
    let workspace: Workspace
    var allowEmpty = true
    let select: (ReviewKind) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(ReviewKind.similarityTabs) { tab in
                let count = workspace.reviewResult?[tab].count ?? 0
                let active = workspace.currentKind == tab
                Button {
                    if !active { select(tab) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbol)
                        Text(tab.title)
                        Text("\(count) 组").monospacedDigit().foregroundStyle(Palette.secondary)
                    }
                    .padding(.horizontal, 10)
                }
                .buttonStyle(ControlStyle(height: 28, kind: active ? .selected : .plain))
                .accessibilityAddTraits(active ? .isSelected : [])
                .disabled(!allowEmpty && count == 0)
                .help("\(tab.title) · \(count) 组。同一照片的已确认标记在各页共享。")
            }
        }.fixedSize()
    }
}
