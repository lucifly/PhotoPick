import AppKit

extension Regression {
    @MainActor static func libraryKeyboardCheck(_ root: URL) async throws {
        let suite = "LibraryKeys-\(UUID())"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(["keep": "a", "reject": "s"], forKey: "PhotoPick.shortcuts")
        let map = KeyMap(defaults: preferences)
        check(
            map.action("a") == .keep && map.action("s") == .reject
                && Set(Hotkey.allCases.map { map.key($0) }).count == Hotkey.allCases.count,
            "migrate customized keys before assigning new defaults")
        map.bind(.zoom, to: "a")
        let restored = KeyMap(defaults: preferences)
        check(restored.action("a") == .zoom && restored.action("z") == .keep, "swap and persist custom keys")
        check(
            Set(LibraryKey.all.map(\.label)).count == LibraryKey.all.count
                && LibraryKey.all.allSatisfy { entry in
                    var flags: NSEvent.ModifierFlags = .command
                    if entry.flags.contains(.option) { flags.insert(.option) }
                    if entry.flags.contains(.shift) { flags.insert(.shift) }
                    return LibraryKey.lookup(String(entry.key), flags: flags)?.action == entry.action
                }, "command shortcuts unique and routable")
        check(
            SheetKey.decode(code: 19, text: "@", modifiers: .shift) == .layout(2)
                && SheetKey.decode(code: 51, text: "", modifiers: []) == .removeCandidate
                && SheetKey.decode(code: 35, text: "P", modifiers: .shift) == .shifted("p")
                && SheetKey.decode(code: 124, text: "", modifiers: [.option, .function]) == .pending(1),
            "survey and review navigation decoded separately")
        let layout = ComparisonLayout(pane: CGSize(width: 300, height: 200), image: CGSize(width: 900, height: 600))
        let zoom = ZoomKey.actual.apply(to: ComparisonViewport(), layouts: [layout], actual: 3)
        let moved = ZoomKey.pan(-1, 0).apply(to: zoom, layouts: [layout])
        check(
            zoom.zoom == 3 && moved != zoom && ZoomKey.fit.apply(to: moved, layouts: [layout]).zoom == 1,
            "actual pixel zoom, keyboard pan and fit")
        let w = Workspace(journalURL: root.appendingPathComponent("grid-keys.json"))
        await w.open(root.appendingPathComponent("Keyboard"))
        w.mode = .grid
        let photos = w.visiblePhotos
        let lines = PhotoLine.layout(photos, width: 550, target: 150)
        check(
            lines.count > 1
                && PhotoLine.verticalTarget(0, offset: 1, photos: photos, rows: lines) == lines[1].range.lowerBound
                && PhotoLine.verticalTarget(0, offset: -1, photos: photos, rows: lines) == nil,
            "move between variable-width rows and clamp at first row")
        @MainActor func press(_ code: UInt16, _ text: String = "", _ flags: NSEvent.ModifierFlags = [], held: Bool = false)
        {
            w.handleLibraryKey(code: code, text: text, flags: flags, repeated: held)
        }
        press(123, "", .command)
        check(!w.handleLibraryKey(code: 7, text: "X", flags: .shift), "pair shortcut unavailable in grid")
        w.compare()
        let left = w.reference!
        let right = w.selectedPhoto!
        press(40, "K", .shift)
        check(w.status(left) == .keep && w.status(right) == .keep && w.count(.keep) == 2,
            "manual Shift-K marks only the two displayed photos")
        press(7, "X", .shift, held: true)
        check(w.count(.keep) == 2, "held pair shortcut cannot change marks")
        press(7, "X", .shift)
        check(w.count(.reject) == 2 && w.count(.keep) == 0, "manual Shift-X rejects both")
        w.undo()
        check(w.count(.keep) == 2, "manual undo restores both former marks")
        w.redo()
        check(w.count(.reject) == 2, "manual pair redo is atomic")
        w.undo()
        w.undo()
        w.keepCompared(left)
        w.markBothCompared(.reject)
        w.undo()
        check(w.status(left) == .keep && w.status(right) == .pending, "pair undo restores different prior statuses")
        w.undo()
        w.mode = .grid
        w.chooseFilter(.pending)
        w.compare()
        w.markBothCompared(.reject)
        check(w.reference == nil && w.visiblePhotos.count == photos.count - 2 && w.selectedPhoto != nil,
            "pending filter removes both photos and repairs selection")
        w.undo()
        w.mode = .grid
        w.clearFilters()
        press(123, "", .command)
        press(124, "", .shift)
        press(124, "", .shift)
        press(123, "", .shift)
        check(w.gridSelection == Set(photos.prefix(2).map(\.id)), "shift range selection keeps the anchor when reversing")
        press(21, "4", .option)
        press(18, "!", .shift)
        check(
            photos.prefix(2).allSatisfy { w.label($0) == .red && w.rating($0) == .four } && w.label(photos[2]) == .none,
            "color and rating commands target selected grid photos only")
        press(1, "s", .command)
        let entries = try await w.prepareRatingSync()
        check(
            w.ratingSyncPresented && Set(entries.map(\.id)) == w.gridSelection && !w.writingRatings,
            "Cmd-S previews only selected edits")
        check(!w.handleLibraryKey(code: 18, text: "1", flags: []) && w.count(.keep) == 0, "preview blocks library commands")
        w.ratingSyncPresented = false
        press(21, "4", [.option, .command])
        press(21, "4", [.option, .command], held: true)
        check(w.visiblePhotos.count == 2, "held rating filter cannot toggle twice")
        press(21, "4", [.option, .command])
        check(w.visiblePhotos.count == photos.count, "rating filter toggles back to all")
        press(18, "!", [.control, .shift])
        press(21, "$", [.option, .shift])
        check(w.labelFilter == .red && w.ratingFilter == .exact(.four) && w.visiblePhotos.count == 2,
            "exact star and color filters intersect without changing labels")
        press(18, "!", [.control, .shift])
        press(21, "$", [.option, .shift])
        check(w.visiblePhotos.count == photos.count && w.labelFilter == nil, "exact filters toggle off independently")
        press(29, "0", [.option, .command])
        check(w.visiblePhotos.count == photos.count - 2, "show unrated photos")
        press(3, "F", [.command, .shift])
        press(124, "", .command)
        check(w.selectedID == photos.last?.id && w.visiblePhotos.count == photos.count, "clear filters then select last")
        press(123, "", .option)
        check(w.selectedID == photos[photos.count - 2].id, "previous pending photo")
        press(49)
        w.rateViewer(.five, photo: photos[0])
        check(w.quickLook && w.rating(photos[0]) == .four, "quick look cannot rate another photo")
        w.quickLook = false
        press(44, "?", .shift)
        check(w.shortcutsPresented && w.shortcutGuide, "open shortcut search")
        w.shortcutsPresented = false
        press(35, "P", [.command, .shift])
        check(w.studioPanel == .projects && !w.libraryActive, "project panel isolates library keys")
        w.studioPanel = nil
        w.beginAnalysis(.folder)
        press(47, ".", .command)
        check(w.analysisPhase == .paused && w.count(.pending) == photos.count, "command-period pauses analysis without marking")
        w.clearAnalysis()
        w.flushJournal()
    }
}
