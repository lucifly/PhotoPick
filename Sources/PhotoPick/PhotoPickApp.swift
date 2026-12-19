import AppKit
import SwiftUI

#if !PHOTO_PICK_TESTING
@main
#endif
@MainActor
struct PhotoPickApp: App {
    @State private var workspace = Workspace()

    var body: some Scene {
        Window("选片", id: "workspace") {
            WorkspaceView(workspace: workspace)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1420, height: 880)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开照片文件夹…", action: workspace.chooseFolder)
                    .keyboardShortcut("o")
                    .disabled(workspace.loading || workspace.exporting || workspace.reviewPresented || workspace.ratingSyncPresented || workspace.utilityPresented)
                Button("重新扫描文件夹", action: workspace.reload)
                    .keyboardShortcut("r")
                    .disabled(workspace.folder == nil || workspace.loading || workspace.exporting || workspace.reviewPresented || workspace.ratingSyncPresented || workspace.utilityPresented)
                Button("自动筛选…", action: workspace.openReviewShortcut)
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                    .disabled(!workspace.canReview)
                Divider()
                Button(workspace.exportTitle(.kept) + "…") { workspace.chooseExportDestination(.kept) }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!workspace.canExport(.kept))
                Button("导出当前筛选…") { workspace.chooseExportDestination(.filtered) }
                    .keyboardShortcut("e")
                    .disabled(!workspace.canExport(.filtered))
                Button("导出筛选内四星及以上…") { workspace.chooseExportDestination(.four) }
                    .keyboardShortcut("e",modifiers:[.command,.option])
                    .disabled(!workspace.canExport(.four))
                Button("导出筛选内五星…") { workspace.chooseExportDestination(.five) }
                    .keyboardShortcut("e",modifiers:[.command,.option,.shift])
                    .disabled(!workspace.canExport(.five))
                Button("导出筛选内 JPEG…") { workspace.chooseExportDestination(.jpeg) }
                    .keyboardShortcut("j",modifiers:[.command,.shift])
                    .disabled(!workspace.canExport(.jpeg))
            }
            CommandGroup(replacing: .undoRedo) {
                Button(workspace.undoTitle, action: workspace.undo)
                    .keyboardShortcut("z")
                    .disabled(!workspace.canUndo)
                Button("重做", action: workspace.redo).keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!workspace.canRedo)
            }
            CommandMenu("浏览与筛选") {
                ForEach(LibraryKey.browse) { binding in
                    Button(binding.title) { workspace.runLibraryAction(binding.action) }
                        .keyboardShortcut(KeyEquivalent(binding.key), modifiers:binding.flags)
                        .disabled(!workspace.canRun(binding.action))
                }
            }
            CommandMenu("项目") { StudioActions(workspace:workspace) }
            CommandMenu("选片工具") {
                Button("核对旧进度…") { workspace.recoveryPresented = true }.keyboardShortcut("r",modifiers:[.command,.shift])
                    .disabled(!workspace.canReview || workspace.recoverable.isEmpty)
                if workspace.surveying {
                    Button("切换多图选优全屏") { workspace.keys.toggleSurveyFullScreen.send(()) }
                } else {
                    Button(workspace.immersive ? "退出沉浸全屏" : "沉浸全屏") { workspace.toggleImmersive() }
                        .disabled(workspace.selectedPhoto == nil && !workspace.immersive)
                }
                Button(workspace.reference == nil ? "对比照片" : "退出对比", action: workspace.switchCompare)
                    .keyboardShortcut("c", modifiers: [.shift, .command])
                    .disabled(workspace.visiblePhotos.count < 2 || !workspace.canReview || workspace.immersive)
                Button("多图选优…") { workspace.presentSurvey() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(!workspace.canPresentSurvey)
                Button("快捷键速查与自定义…") { workspace.shortcutGuide = false; workspace.shortcutsPresented = true }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(workspace.utilityPresented || workspace.ratingSyncPresented || workspace.reviewPresented)
                Divider()
                Toggle("联动 RAW 与 JPEG", isOn: Binding(get: { workspace.linkPairs }, set: { workspace.linkPairs = $0 }))
                    .keyboardShortcut("l",modifiers:[.command,.shift])
                    .disabled(workspace.pairs.isEmpty || workspace.utilityPresented || workspace.ratingSyncPresented || workspace.reviewPresented || workspace.loading)
                Button("补选可见配对照片", action: workspace.selectPairs).keyboardShortcut("k",modifiers:[.command,.shift])
                    .disabled(workspace.mode != .grid || workspace.pairs.isEmpty || workspace.ratingSyncPresented || workspace.reviewPresented || workspace.utilityPresented || workspace.loading)
                Menu("颜色标签") {
                    ForEach(ColorLabel.allCases) { value in
                        Button(value.title) { workspace.setLabel(value) }
                    }
                }.disabled(workspace.selectedPhoto == nil)
            }
            CommandMenu("评分") {
                ForEach(PhotoRating.stars, id: \.self) { rating in
                    ratingCommand(rating, title: "评为\(rating.title)")
                }
                Divider()
                ratingCommand(.unrated, title: "清除评分")
                Button("回写所选评分…") { workspace.presentRatingSync(in: workspace.defaultRatingSyncScope) }
                    .keyboardShortcut("s")
                    .disabled(!workspace.canSyncRatings(in: workspace.defaultRatingSyncScope))
                Button("回写整个文件夹…") { workspace.presentRatingSync(in: .folder) }.keyboardShortcut("s",modifiers:[.option,.command])
                    .disabled(!workspace.canSyncRatings(in: .folder))
                Divider()
                Button("恢复回写备份…") { workspace.backupPresented = true }.keyboardShortcut("b",modifiers:[.command,.shift])
                    .disabled(!workspace.canReview)
            }
        }
    }

    private func ratingCommand(_ rating: PhotoRating, title: String) -> some View {
        Button(title) {
            workspace.rateSelection(rating)
        }
        .keyboardShortcut(KeyEquivalent(Character(String(rating.rawValue))), modifiers: .option)
        .disabled(workspace.selectedPhoto == nil || workspace.loading || workspace.reviewPresented || workspace.ratingSyncPresented || workspace.utilityPresented)
    }
}

@MainActor
struct KeyboardMonitor: NSViewRepresentable {
    let workspace: Workspace

    func makeNSView(context: Context) -> NSView {
        let surface = NSView()
        context.coordinator.surface = surface
        context.coordinator.install()
        return surface
    }

    func updateNSView(_ view: NSView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(workspace: workspace) }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }

    @MainActor
    final class Coordinator {
        private let workspace: Workspace
        weak var surface: NSView?
        private var monitor: Any?

        init(workspace: Workspace) {
            self.workspace = workspace
        }

        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // AppKit delivers local event monitors on the main thread.
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window = surface?.window, window.isKeyWindow, event.window === window,
                  !(window is NSPanel), window.attachedSheet == nil, window.sheetParent == nil,
                  !(window.firstResponder is NSTextView),
                  !workspace.reviewPresented, !workspace.ratingSyncPresented, !workspace.utilityPresented else { return false }

            return workspace.handleLibraryKey(code:event.keyCode, text:event.charactersIgnoringModifiers ?? "",
                flags:event.modifierFlags,repeated:event.isARepeat)
        }

        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
