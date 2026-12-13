import SwiftUI

struct ReviewAction: Codable, Identifiable {
    let id: UUID
    let date: Date
    let kind: ReviewKind
    let signature: String
    let cursor: ReviewCursor
    let before: [String: PickStatus]
    let after: [String: PickStatus]
    let previousLeader: String?
    let nextLeader: String?
    let decision: String?
    let pass: PassProgress?

    var summary: String {
        PickStatus.allCases.compactMap { status -> String? in
            let count = after.values.filter { $0 == status }.count
            guard count > 0 else { return nil }
            return (status == .pending ? "重新参选" : status.title) + " \(count)"
        }.joined(separator: " · ")
    }
}

struct ReviewHistoryView: View {
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var thisGroup = true

    private var entries: [ReviewAction] {
        let key = workspace.currentGroup?.signature(workspace.currentKind)
        return workspace.reviewActions.reversed().filter { !thisGroup || $0.signature == key }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("审阅历史").font(.headline)
                Spacer()
                Picker("", selection: $thisGroup) {
                    Text("本组").tag(true)
                    Text("全部").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 148)
            }
            Text("保留最近 500 次决定。只恢复该次改动的标记，保留评分。组或标记已变化时无法恢复。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                LazyVStack(spacing: 12) {
                    if entries.isEmpty { Text("暂无审阅记录").foregroundStyle(.secondary).padding() }
                    ForEach(entries) { entry in
                        let names = entry.after.keys.sorted().joined(separator: "、")
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.kind.title + " · " + entry.summary).fontWeight(.medium)
                                Text(names).lineLimit(1).truncationMode(.middle).help(names)
                                Text(entry.date.formatted(date: .abbreviated, time: .standard))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("撤回这次") {
                                dismiss()
                                workspace.restoreReviewAction(entry)
                            }.disabled(workspace.availableGroup(entry) == nil)
                        }
                        Divider()
                    }
                }
            }
        }.padding(16).frame(width: 392, height: 360)
    }
}

struct ReviewEditView: View {
    let photo: Photo
    let workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(photo.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Text("当前已" + workspace.status(photo).title + " · 评分不变").foregroundStyle(.secondary)
            if let step = workspace.reviewStep, workspace.currentKind.usesComparison,
               let other = step.reference?.id == photo.id ? step.candidate : step.reference,
               workspace.status(other) != .reject {
                Text("重新参选将与 \(other.name) 再次对比。两张均回到待选，其他标记不变。")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("重新参选") { change(.pending) }
                Button("保留") { change(.keep) }.disabled(workspace.status(photo) == .keep)
                Button("淘汰") { change(.reject) }.disabled(workspace.status(photo) == .reject)
            }
        }.padding(14).frame(width: 290)
    }
    private func change(_ status: PickStatus) {
        dismiss()
        workspace.reselect(photo, as: status)
    }
}
