import SwiftUI

struct QuickPreview: View {
    let workspace: Workspace
    let photo: Photo
    @State private var zoom = ComparisonViewport()

    var body: some View {
        VStack(spacing: 0) {
            Loupe(photo: photo, workspace: workspace, zoom: $zoom, keys: workspace.keys.quick)
            HStack {
                Text(photo.name).lineLimit(1).truncationMode(.middle)
                RatingBadge(value: workspace.rating(photo))
                Spacer()
                Text("← → 切换    ⌥0–5 评分    + / − 缩放    ⌘1 原始像素    空格 关闭")
                    .font(.caption).foregroundStyle(Palette.secondary).fixedSize()
                Button("关闭") { workspace.quickLook = false }.keyboardShortcut(.cancelAction)
            }.padding(12)
        }.frame(width: 820, height: 510).background(Palette.panel)
            .onChange(of: photo.id) { _, _ in zoom = ComparisonViewport() }
            .background {
                SheetKeyboard { key in
                    guard workspace.quickLook else { return false }
                    switch key {
                    case .escape, .space: workspace.quickLook = false
                    case .left, .right: workspace.move(by: key == .left ? -1 : 1)
                    case .rating(let value): workspace.rateViewer(value, photo: photo)
                    case .zoom(let command): workspace.keys.quick.zoom.send(command)
                    case .character("z"): workspace.keys.quick.zoom.send(.toggle)
                    case .confirm: break
                    default: return false
                    }
                    return true
                }.frame(width: 1, height: 1)
            }
    }
}
