import AppKit
import Combine
import SwiftUI

enum ZoomKey: Equatable {
    case increase, decrease, fit, actual, toggle
    case pan(Int, Int)

    static func decode(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags) -> Self? {
        if flags == .command, text == "0" { return .fit }
        if flags == .command, text == "1" { return .actual }
        if flags == [.option, .shift] {
            switch code {
            case 123: return .pan(1, 0)
            case 124: return .pan(-1, 0)
            case 125: return .pan(0, -1)
            case 126: return .pan(0, 1)
            default: break
            }
        }
        guard flags.isEmpty || flags == .command || flags == .shift || flags == [.command, .shift] else { return nil }
        if text == "+" || text == "=" { return .increase }
        if text == "-" || text == "−" { return .decrease }
        return nil
    }

    func apply(to state: ComparisonViewport, layouts: [ComparisonLayout], actual: CGFloat? = nil) -> ComparisonViewport {
        guard let layout = layouts.first else { return state }
        let amount: CGFloat
        switch self {
        case .increase: amount = state.zoom * 1.5
        case .decrease: amount = state.zoom / 1.5
        case .fit: return ComparisonViewport()
        case .actual:
            guard let actual, actual.isFinite, actual > 0 else { return state }
            amount = actual
        case .toggle:
            if state.zoom != 1 { return ComparisonViewport() }
            amount = 2
        case .pan(let x, let y):
            return state.panned(by: CGSize(width: x * 40, height: y * 40), from: layout, in: layouts)
        }
        return state.magnified(
            to: amount, around: .center, from: layout, in: layouts,
            range: min(1, actual ?? 1)...max(ComparisonViewport.maximumZoom, actual ?? 1))
    }
}

// Only the surface receiving a key should react. Multiple viewers can coexist in a sheet stack.
final class CanvasKeys {
    let zoom = PassthroughSubject<ZoomKey, Never>()
    let focusFace = PassthroughSubject<Void, Never>()
    let face = PassthroughSubject<Int, Never>()
    let info = PassthroughSubject<String, Never>()
}
final class WorkspaceKeys {
    enum Panel { case search, sidebar, inspector, details, eyes, lock }
    let panel = PassthroughSubject<Panel, Never>()
    let row = PassthroughSubject<(offset: Int, extending: Bool), Never>()
    let main = CanvasKeys()
    let review = CanvasKeys()
    let quick = CanvasKeys()
    let survey = CanvasKeys()
    let toggleSurveyFullScreen = PassthroughSubject<Void, Never>()
}

enum LibraryAction: Hashable {
    case search, inspector, clear, unscored, first, last, selectPartners, link, skipped
    case filter(PhotoFilter)
    case stars(Int)
    case panel(StudioPanel)
    case syncSelected, syncFolder, backup
    case reveal, reverse, nextPending, previousPending
}

struct LibraryKey: Identifiable {
    var id: String { label }
    let title: String
    let key: Character
    let flags: EventModifiers
    let action: LibraryAction
    init(_ title: String, _ key: Character, _ flags: EventModifiers = .command, _ action: LibraryAction) {
        self.title = title
        self.key = key
        self.flags = flags
        self.action = action
    }
    var label: String {
        (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
            + String(key).uppercased()
    }
    static let browse: [Self] =
        [
            .init("搜索照片", "f", .command, .search), .init("选片面板", "i", .command, .inspector),
            .init("在 Finder 中显示所选", "r", [.option, .command], .reveal),
            .init("清除筛选并退出轮次", "f", [.command, .shift], .clear),
            .init("只看保留", "k", .command, .filter(.keep)), .init("只看淘汰", "j", .command, .filter(.reject)),
            .init("只看未筛选", "u", .command, .filter(.pending)), .init("只看未评分", "0", [.option, .command], .unscored),
        ] + (1...5).map { .init("筛选 \($0) 星及以上", Character(String($0)), [.command, .option], .stars($0)) }
    static let projects: [Self] = [
        .init("项目与离线", "p", [.shift, .command], .panel(.projects)),
        .init("导入与备份", "i", [.shift, .command], .panel(.transfer)),
        .init("智能相册", "s", [.shift, .command], .panel(.filters)),
        .init("分轮选片", "d", [.shift, .command], .panel(.passes)),
        .init("淘汰片复核", "x", [.shift, .command], .panel(.recycle)),
    ]
    static let tools: [Self] = [
        .init("补选可见配对照片", "k", [.command, .shift], .selectPartners),
        .init("联动 RAW 与 JPEG", "l", [.command, .shift], .link),
        .init("所选评分回写预览", "s", .command, .syncSelected),
        .init("全库评分回写预览", "s", [.option, .command], .syncFolder),
        .init("查看回写备份", "b", [.shift, .command], .backup),
    ]
    static let all = browse + projects + tools
    static func lookup(_ text: String, flags: NSEvent.ModifierFlags) -> Self? {
        guard flags.contains(.command), !flags.contains(.control) else { return nil }
        var target: EventModifiers = .command
        if flags.contains(.option) { target.insert(.option) }
        if flags.contains(.shift) { target.insert(.shift) }
        return all.first { String($0.key) == text && $0.flags == target }
    }
}

extension Workspace {
    var libraryActive: Bool {
        !loading && !utilityPresented && !reviewPresented && !ratingSyncPresented && notice == nil
    }
    func canRun(_ action: LibraryAction) -> Bool {
        guard libraryActive else { return false }
        switch action {
        case .panel(let panel):
            return !exporting && !incomplete && (folder != nil || panel == .projects || panel == .transfer)
        case .search: return !immersive
        case .inspector: return !immersive && selectedPhoto != nil
        case .reveal: return !offline && selectedPhoto != nil
        case .syncSelected: return canSyncRatings(in: defaultRatingSyncScope)
        case .syncFolder: return canSyncRatings(in: .folder)
        case .backup: return canReview
        case .selectPartners: return mode == .grid && !pairs.isEmpty && selectedPhoto != nil
        case .link: return !pairs.isEmpty
        case .skipped: return workflow.stage != nil
        default: return folder != nil
        }
    }
    func runLibraryAction(_ action: LibraryAction) {
        guard canRun(action) else { return }
        switch action {
        case .panel(let panel): studioPanel = panel
        case .search: keys.panel.send(.search)
        case .inspector: keys.panel.send(.inspector)
        case .clear: clearFilters()
        case .reverse: flipOrder()
        case .filter(let value): chooseFilter(filter == value ? .all : value)
        case .unscored: chooseRatingFilter(ratingFilter == .unrated ? .all : .unrated)
        case .stars(let stars):
            if let rating = PhotoRating(rawValue: stars) {
                let value: RatingFilter = .atLeast(rating)
                chooseRatingFilter(ratingFilter == value ? .all : value)
            }
        case .syncSelected: presentRatingSync(in: defaultRatingSyncScope)
        case .syncFolder: presentRatingSync(in: .folder)
        case .backup: backupPresented = true
        case .selectPartners: selectPairs()
        case .link: linkPairs.toggle()
        case .skipped: showSkipped()
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting(scopeSelection.map(\.url))
        case .first, .last:
            let list = visiblePhotos
            let item = action == .first ? list.first { $0.id != referenceID } : list.last { $0.id != referenceID }
            if let item { select(item.id) }
        case .nextPending, .previousPending:
            let step = action == .nextPending ? 1 : -1
            var index = (selectionIndex ?? 0) + step
            while visiblePhotos.indices.contains(index) {
                let item = visiblePhotos[index]
                if item.id != referenceID && status(item) == .pending && !isReviewed(item) {
                    select(item.id)
                    break
                }
                index += step
            }
        }
    }

    func runHotkey(_ action: Hotkey) {
        guard libraryActive else { return }
        switch action {
        case .analyze:
            guard canReview else { return }
            hideHint = false
            switch analysisPhase {
            case .idle: beginAnalysis(suggestedScope)
            case .working: pauseAnalysis()
            case .paused, .failed: resumeAnalysis()
            case .complete: showAnalysis()
            }
        case .sidebar: if !immersive { keys.panel.send(.sidebar) }
        case .reverse: runLibraryAction(.reverse)
        case .nextSkipped: runLibraryAction(.skipped)
        case .grid:
            if immersive { toggleImmersive() }
            mode = .grid
        default:
            guard let photo = selectedPhoto else { return }
            switch action {
            case .finish, .skip: if workflow.stage != nil { advancePass(skip: action == .skip) }
            case .keep: mark(.keep)
            case .reject: mark(.reject)
            case .reset: mark(.pending)
            case .preview:
                referenceID = nil
                mode = .preview
            case .immersive: toggleImmersive()
            case .cycleLabel:
                let values = ColorLabel.allCases
                let index = values.firstIndex(of: label(photo)) ?? 0
                setLabel(values[(index + 1) % values.count])
            case .eyes: if !immersive { keys.panel.send(.eyes) }
            case .details: if !immersive { keys.panel.send(.details) }
            case .lock: if reference == nil { keys.panel.send(.lock) }
            case .zoom:
                if mode == .grid { mode = .preview } else { keys.main.zoom.send(.toggle) }
            default: break
            }
        }
    }

    @discardableResult
    func handleLibraryKey(code: UInt16, text: String, flags: NSEvent.ModifierFlags, repeated: Bool = false) -> Bool {
        let letter = text.lowercased()
        let mods = flags.intersection([.command, .shift, .control, .option])
        if mods == .command, letter == ".", !utilityPresented, !reviewPresented, !ratingSyncPresented, notice == nil {
            if loading || hydrating {
                if !repeated { stopReading() }
                return true
            }
            if analysisPhase == .working {
                if !repeated { pauseAnalysis() }
                return true
            }
        }
        guard libraryActive else { return false }
        if mods == .command, (code == 36 || code == 76), workflow.stage != nil {
            if !repeated { enterNextStage() }
            return true
        }
        if let binding = LibraryKey.lookup(letter, flags: mods) {
            if !repeated { runLibraryAction(binding.action) }
            return true
        }
        if mods == .shift, let choice = PairChoice(rawValue: letter), mode == .preview, !immersive, reference != nil {
            if !repeated { markBothCompared(choice) }
            return true
        }
        if mods == .shift && (code == 44 || text == "?") {
            if !repeated {
                shortcutGuide = true
                shortcutsPresented = true
            }
            return true
        }
        if let zoom = ZoomKey.decode(code, text, mods) {
            if !repeated || zoom != .actual && zoom != .fit { keys.main.zoom.send(zoom) }
            return true
        }
        if mods == .option, let n = Int(letter), let rating = PhotoRating(rawValue: n) {
            if !repeated { rateSelection(rating) }
            return true
        }
        if mods == .command && letter == "a" && mode == .grid {
            selectAllInGrid()
            return true
        }
        if mods == .shift && mode == .grid && (code == 123 || code == 124) {
            let index = (selectionIndex ?? 0) + (code == 123 ? -1 : 1)
            if visiblePhotos.indices.contains(index) {
                selectInGrid(visiblePhotos[index].id, extending: true, toggling: false)
            }
            return true
        }
        if mode == .grid && (code == 125 || code == 126) && (mods == .shift || mods.isEmpty) {
            keys.row.send((code == 125 ? 1 : -1, mods == .shift))
            return true
        }
        if (code == 123 || code == 124) && (mods == .command || mods == .option) {
            if mods == .command {
                runLibraryAction(code == 123 ? .first : .last)
            } else {
                runLibraryAction(code == 123 ? .previousPending : .nextPending)
            }
            return true
        }
        if mods.contains(.shift), let index = [UInt16(29), 18, 19, 20, 21, 23].firstIndex(of: code) {
            let label = ColorLabel.allCases[index]
            switch mods {
            case .shift:
                if !repeated { setLabel(label) }
            case [.shift, .control]:
                if !repeated { chooseLabelFilter(labelFilter == label ? nil : label) }
            case [.shift, .option]:
                guard let rating = PhotoRating(rawValue: index) else { return false }
                let value: RatingFilter = index == 0 ? .unrated : .exact(rating)
                if !repeated { chooseRatingFilter(ratingFilter == value ? .all : value) }
            default: return false
            }
            return true
        }
        guard mods.isEmpty else { return false }
        if code == 53 {
            if immersive {
                toggleImmersive()
            } else if reference != nil {
                referenceID = nil
            } else if bulkCount > 0 {
                clearGridSelection()
            } else {
                return false
            }
            return true
        }
        if code == 48 {
            if !repeated { hidePanels.toggle() }
            return true
        }
        if let action = shortcuts.action(letter) {
            if !repeated { runHotkey(action) }
            return true
        }
        guard let photo = selectedPhoto else { return false }
        switch code {
        case 36, 76: if !repeated { runHotkey(mode == .grid ? .preview : .grid) }
        case 49: if !repeated { quickLook = true }
        case 123, 124: move(by: code == 123 ? -1 : 1)
        case 115, 119: runLibraryAction(code == 115 ? .first : .last)
        default:
            if text == "," || text == "." {
                keys.main.face.send(text == "," ? -1 : 1)
            } else if let ref = reference, !immersive, ["[", "]", "\\"].contains(text) {
                if !repeated {
                    if text == "\\" { select(ref.id) } else { keepCompared(text == "[" ? ref : photo) }
                }
            } else {
                return false
            }
        }
        return true
    }
}
