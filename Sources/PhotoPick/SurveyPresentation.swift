import AppKit
import SwiftUI

// The survey can itself be a sheet on another sheet. Move only its content
// to full screen, leaving both presenters and the live SwiftUI session intact.
struct SurveyView: View {
    let workspace: Workspace
    @State private var size = CGSize(
        width: min(1520, max(850, (NSApp.mainWindow?.frame.width ?? 1180) - 44)),
        height: min(980, max(530, (NSApp.mainWindow?.frame.height ?? 800) - 80))
    )

    var body: some View {
        SurveyHost(workspace: workspace)
            .frame(width: size.width, height: size.height)
            .background(Palette.window)
            .interactiveDismissDisabled()
    }
}

private struct SurveyHost: NSViewRepresentable {
    let workspace: Workspace

    func makeCoordinator() -> SurveyPresentation { SurveyPresentation() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let content = SurveyContent(workspace: workspace, presentation: context.coordinator)
        let host = NSHostingView(rootView: content.preferredColorScheme(.dark))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        host.frame = container.bounds
        container.addSubview(host)
        context.coordinator.host = host
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: SurveyPresentation) {
        coordinator.exit()
    }
}

@MainActor @Observable
final class SurveyPresentation {
    @ObservationIgnored weak var host: NSView?
    private(set) var fullScreen = false

    func toggle() {
        if fullScreen { exit(); return }
        guard let host, let screen = host.window?.screen else { return }
        let options: NSApplication.PresentationOptions = [.autoHideMenuBar, .autoHideDock]
        fullScreen = host.enterFullScreenMode(screen, withOptions: [
            .fullScreenModeAllScreens: false,
            .fullScreenModeApplicationPresentationOptions: options.rawValue
        ])
    }

    func exit() {
        guard fullScreen else { return }
        host?.exitFullScreenMode(options: nil)
        fullScreen = false
        host?.window?.makeKey()
    }
}
