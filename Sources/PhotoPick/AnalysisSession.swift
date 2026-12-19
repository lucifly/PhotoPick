import CryptoKit
import SwiftUI

enum AnalysisPhase { case idle, working, paused, complete, failed }

struct ReviewSession: Codable {
    var scope: ReviewScope = .filtered
    var ids = Set<String>()
    var activeKind: ReviewKind?
    var cursor: String?
    var similarityCursors: [String: String]?
    var lastPairKey: String?
    var lastCandidate: String?
    var decisions: [String: String] = [:]
    // Optional for journals written before sequential comparison was added.
    var leaders: [String: Photo.ID]?
    var originalKeys: [Photo.ID: String]?
    var actions: [ReviewAction]?
    var style: ShootingStyle?
    var similarity: SimilaritySettings?
    var unfinished = false
}

extension ReviewGroup {
    func signature(_ kind: ReviewKind) -> String {
        let keys = photos.map { $0.reviewIdentity ?? $0.previewKey }.joined(separator: "\u{0}")
        return kind.rawValue + Data(SHA256.hash(data: Data(keys.utf8))).base64EncodedString()
    }
}

struct AnalysisBar: View {
    @Bindable var workspace: Workspace
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkle.magnifyingglass")
            switch workspace.analysisPhase {
            case .idle:
                Button {
                    workspace.beginAnalysis(workspace.suggestedScope)
                } label: {
                    Text("开始分析 \(workspace.scopeCount(workspace.suggestedScope)) 张").padding(.horizontal, 11)
                }.buttonStyle(ControlStyle(height: 25, kind: .primary))
                    .disabled(!workspace.canReview || workspace.scopeCount(workspace.suggestedScope) == 0)
                if !workspace.reviewIDs.isEmpty {
                    Button("继续上次审阅") { workspace.resumeAnalysis() }.disabled(!workspace.canReview)
                }
                Text(workspace.suggestedScope.rawValue + " · 只生成建议，由你确认标记")
                Spacer()
                Toggle(
                    workspace.remoteSource ? "此项目自动分析" : "以后自动分析本地文件夹",
                    isOn: Binding(get: { workspace.autoAnalysis }, set: workspace.setAuto))
                Button {
                    workspace.hideHint = true
                } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(.plain)
            case .working, .paused, .failed, .complete:
                Text("\(workspace.scopeTitle(workspace.reviewScope)) · \(workspace.reviewIDs.count) 张").fontWeight(.medium)
                if workspace.analysisPhase == .working {
                    if let p = workspace.progress {
                        Text(p.stage.rawValue)
                        ProgressView(value: Double(p.completed), total: Double(max(1, p.total))).frame(maxWidth: 170)
                        Text("\(p.completed) / \(p.total)").monospacedDigit()
                    }
                    Button("暂停") { workspace.pauseAnalysis() }
                } else if workspace.analysisPhase == .complete {
                    Text(
                        "分析完成 · 相似 \(workspace.reviewResult?.similarityCount ?? 0) 组 · 疑似模糊 \(workspace.reviewResult?[.blur].count ?? 0) 张 · \(workspace.reviewResult?.unanalysedCount ?? 0) 张不可读"
                    )
                } else {
                    Text(workspace.analysisPhase == .failed ? "分析未完成，请核对来源" : "已暂停")
                    Button(workspace.analysisPhase == .failed ? "重试" : "继续分析") { workspace.resumeAnalysis() }
                }
                Spacer()
                if workspace.reviewResult != nil {
                    Button("审阅结果") { workspace.showAnalysis() }.disabled(!workspace.canReview)
                }
                Button {
                    workspace.clearAnalysis()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain).help("结束本次分析，保留已确认的标记")
            }
        }.font(.system(size: 12)).lineLimit(1).controlSize(.small)
            .padding(.horizontal, 16).frame(height: 37).background(Palette.surface)
    }
}

@MainActor
struct SimilaritySettingsView: View {
    let workspace: Workspace
    @State private var draft: SimilaritySettings
    @Environment(\.dismiss) private var dismiss

    init(workspace: Workspace) {
        self.workspace = workspace
        _draft = State(initialValue: workspace.similaritySettings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("相似设置", systemImage: "slider.horizontal.3").font(.title3.bold())
            HStack {
                Text("画面内容").font(.headline)
                Spacer()
                Picker("画面内容", selection: $draft.level) {
                    ForEach([SimilaritySettings.Level.relaxed, .standard, .strict], id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 210)
            }
            Rule()
            option("构图相似", "轮廓位置和明暗布局", enabled: $draft.composition,
                   threshold: $draft.compositionThreshold)
            option("配色相似", "主要颜色和面积占比", enabled: $draft.palette,
                   threshold: $draft.paletteThreshold)
            Rule()
            VStack(alignment: .leading, spacing: 4) {
                Text("此文件夹各轮共用。重复文件和连拍的判断不变。")
                if workspace.willRegroup {
                    Text("将对原范围内的 \(workspace.reviewIDs.count) 张照片重新分组，保留已确认的标记和评分。")
                }
            }
            .foregroundStyle(Palette.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button("恢复默认") { draft = SimilaritySettings() }
                    .buttonStyle(.plain).disabled(draft == SimilaritySettings())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(workspace.willRegroup ? "应用并重新分组" : "应用") {
                    workspace.setSimilaritySettings(draft)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft == workspace.similaritySettings)
            }
        }
        .padding(22).frame(width: 414).background(Palette.panel)
    }

    private func option(_ title: String, _ detail: String, enabled: Binding<Bool>, threshold: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(Palette.secondary)
                Spacer()
                Text(String(threshold.wrappedValue)).monospacedDigit().fontWeight(.medium)
                    .foregroundStyle(enabled.wrappedValue ? Palette.primary : Palette.secondary)
                Toggle(title, isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            HStack(spacing: 10) {
                Text("宽松")
                Slider(value: Binding(
                    get: { Double(threshold.wrappedValue) },
                    set: { threshold.wrappedValue = Int($0.rounded()) }
                ), in: 0...100, step: 1)
                .accessibilityLabel(title + "严格程度")
                .accessibilityValue("\(threshold.wrappedValue) / 100")
                .disabled(!enabled.wrappedValue)
                Text("严格")
            }
            .font(.caption).foregroundStyle(Palette.secondary)
            .opacity(enabled.wrappedValue ? 1 : 0.55)
        }
    }
}
