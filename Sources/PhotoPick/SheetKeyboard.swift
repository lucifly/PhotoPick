import AppKit
import SwiftUI

enum SheetKey: Equatable {
    case endSwap
    case fullScreen, toggleTools, confirmSurvey, closeSurvey
    case confirm, space, left, right, up, down, undo, escape, help
    case character(String)
    case rating(PhotoRating)
    case zoom(ZoomKey)
    case shifted(String)
    case layout(Int)
    case removeCandidate
    case pending(Int)

    static func decode(code: UInt16, text: String, modifiers: NSEvent.ModifierFlags, survey: Bool = false) -> Self? {
        let flags = modifiers.intersection([.shift, .command, .control, .option])
        let letter = text.lowercased()
        if let zoom = ZoomKey.decode(code, text, flags) { return .zoom(zoom) }
        if flags == .option, code == 123 || code == 124 { return .pending(code == 123 ? -1 : 1) }
        if flags == .shift {
            if code == 36 || code == 76 { return .shifted("return") }
            if let count = [UInt16(19): 2, 21: 4, 22: 6, 25: 9][code] { return .layout(count) }
            if PairChoice(rawValue: letter) != nil || ["l", "p", "b", "e"].contains(letter) { return .shifted(letter) }
        }
        if flags == .option, let number = Int(letter), (0...5).contains(number), let value = PhotoRating(rawValue: number) {
            return .rating(value)
        }
        if survey {
            if flags == [.control, .command], code == 3 || letter == "f" { return .fullScreen }
            if flags == .command, code == 36 || code == 76 { return .confirmSurvey }
            if flags == .command && letter == "w" { return .closeSurvey }
            if flags.isEmpty && code == 48 { return .toggleTools }
        }
        if flags == .command && letter == "z" { return .undo }
        if flags == [.command, .shift] && letter == "m" { return .character("m") }
        if flags == .shift && (letter == "?" || letter == "/" || code == 44) { return .help }
        guard flags.isEmpty else { return nil }
        switch code {
        case 51, 117: return .removeCandidate
        case 36, 76: return .confirm
        case 49: return .space
        case 53: return .escape
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        default: return letter.isEmpty ? nil : .character(letter)
        }
    }
    var repeats: Bool {
        switch self {
        case .left, .right, .up, .down, .zoom(.increase), .zoom(.decrease), .zoom(.pan): true
        default: false
        }
    }
}

// Scope the monitor to the actual sheet. Parent shortcuts must not fire in a
// child sheet, alert, popover, or text editor, even while the views coexist.
struct SheetKeyboard: NSViewRepresentable {
    var survey = false
    let handle: (SheetKey) -> Bool

    func makeNSView(context: Context) -> KeySurface {
        let view = KeySurface()
        view.survey = survey
        view.handle = handle
        view.install()
        return view
    }
    func updateNSView(_ view: KeySurface, context: Context) {
        view.survey = survey
        view.handle = handle
    }
    static func dismantleNSView(_ view: KeySurface, coordinator: ()) { view.remove() }

    final class KeySurface: NSView {
        var survey = false
        var handle: ((SheetKey) -> Bool)?
        private var monitor: Any?
        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.consume(event) == true }
                return handled ? nil : event
            }
        }
        func consume(_ event: NSEvent) -> Bool {
            if event.type == .keyUp {
                if event.keyCode == 50 || event.charactersIgnoringModifiers == "\u{60}" { _ = handle?(.endSwap) }
                return false
            }
            guard let window, event.window === window, window.isKeyWindow, window.attachedSheet == nil,
                !(window.firstResponder is NSTextView), !isHiddenOrHasHiddenAncestor,
                let key = SheetKey.decode(
                    code: event.keyCode, text: event.charactersIgnoringModifiers ?? "", modifiers: event.modifierFlags, survey: survey)
            else { return false }
            // A held confirmation or direct pick must not spill into the next comparison.
            if event.isARepeat && !key.repeats {
                return true
            }
            return handle?(key) ?? false
        }
        func remove() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            handle = nil
        }
    }
}

struct ReviewKeyGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("自动筛选审阅", systemImage: "keyboard").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                row("1 / 2", "双图选左 / 选右，立即确认并继续")
                row("↩  Enter", "确认暂选并前进，长按只确认一次")
                row("←  →", "切换待审候选，左侧参考图固定")
                row("↑  ↓", "上一组 / 下一组，单张时切换照片")
                row("P / 空格", "暂选左图 / 右图，再按回车确认")
                row("⇧↩", "切换整组确认预览，再按回车提交")
                row("⇧K / ⇧X", "两张都保留 / 都淘汰，确认后组内继续")
                row("X", "单张审阅时选为待淘汰")
                row("S  /  R", "跳过并前进 / 切换待复核")
                row("⌘ Z / H", "撤销上次确认 / 打开审阅历史")
                row("⌥ 0–5", "给当前候选图评分，0 清除评分")
                row("M / E / B", "多图选优 / 眼部复核 / 推荐依据")
                row("[  /  ]", "上一类 / 下一类，跳过空类别")
                row("⌥ ← / →", "上一组 / 下一组未审内容")
                row("I / Z", "候选图信息 / 放大或还原")
                row("F / 按住 \u{60}", "双图定位人脸 / 临时交换画面，松开复原")
                row("+ / − / ⌘0", "缩放 / 适合窗口，双图用 ⌘1 看原始像素")
                row(",  /  .", "眼部复核时切换人物")
                row("Esc  /  ?", "退出审阅 / 快捷键速查")
            }
            Divider()
            Text("逐张选优时只淘汰落选图，最后一轮标记保留。单张用空格或 X 暂选，再按回车。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(width: 397)
    }
    private func row(_ keys: String, _ action: String) -> some View {
        GridRow {
            Text(keys).font(.system(.body, design: .monospaced).weight(.medium))
            Text(action)
        }
    }
}
