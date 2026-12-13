import CryptoKit
import SwiftUI

enum AnalysisPhase { case idle, working, paused, complete, failed }

struct ReviewSession: Codable {
    var scope: ReviewScope = .filtered
    var ids = Set<String>()
    var activeKind: ReviewKind?
    var cursor: String?
    var lastPairKey: String?
    var lastCandidate: String?
    var decisions: [String: String] = [:]
    // Optional for journals written before sequential comparison was added.
    var leaders: [String: Photo.ID]?
    var originalKeys: [Photo.ID: String]?
    var actions: [ReviewAction]?
    var style: ShootingStyle?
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
                Text("\(workspace.reviewScope.rawValue) · \(workspace.reviewIDs.count) 张").fontWeight(.medium)
                if workspace.analysisPhase == .working {
                    if let p = workspace.progress {
                        Text(p.stage.rawValue)
                        ProgressView(value: Double(p.completed), total: Double(max(1, p.total))).frame(maxWidth: 170)
                        Text("\(p.completed) / \(p.total)").monospacedDigit()
                    }
                    Button("暂停") { workspace.pauseAnalysis() }
                } else if workspace.analysisPhase == .complete {
                    Text(
                        "分析完成 · 相似 \(workspace.reviewResult?[.similar].count ?? 0) 组 · 疑似模糊 \(workspace.reviewResult?[.blur].count ?? 0) 张 · \(workspace.reviewResult?.unanalysedCount ?? 0) 张不可读"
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
