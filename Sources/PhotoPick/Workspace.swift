import AppKit
import Observation
import SwiftUI

struct ProgressRecovery: Codable {
    let stamp: FileStamp
    let status: PickStatus
    let label: ColorLabel
    let stars: Int?
}

enum ReviewScope: String, Codable, CaseIterable {
    case selection = "网格所选"
    case filtered = "当前筛选"
    case folder = "整个文件夹"
}

@MainActor
@Observable
final class Workspace {
    enum ViewMode: String, CaseIterable {
        case preview, grid

        var title: String { self == .preview ? "大图" : "网格" }
        var symbol: String { self == .preview ? "photo" : "square.grid.2x2" }
    }

    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        var folder: URL?
    }

    enum ExportScope {
        case kept, filtered, five, four, jpeg

        var title: String {
            switch self {
            case .kept: "导出全部保留"
            case .filtered: "导出当前筛选"
            case .five: "筛选内 · 五星精修"
            case .four: "筛选内 · 四星及以上"
            case .jpeg: "筛选内 · 仅 JPEG"
            }
        }
        var folderLabel: String { self == .kept ? "保留照片" : self == .filtered ? "筛选结果" : title }
    }

    enum RatingSyncScope {
        case folder
        case selection(Set<Photo.ID>)

        var buttonTitle: String {
            switch self {
            case .folder: "回写评分"
            case .selection: "回写所选评分"
            }
        }

        var description: String {
            switch self {
            case .folder: "当前文件夹"
            case .selection(let ids): "网格所选 \(ids.count) 张照片"
            }
        }

        func includes(_ id: Photo.ID) -> Bool {
            switch self {
            case .folder: true
            case .selection(let ids): ids.contains(id)
            }
        }
    }

    private struct ReviewLead {
        let signature: String
        let id: Photo.ID?
    }

    private func restoreLead(_ lead: ReviewLead?) {
        guard let lead else { return }
        if session.leaders == nil && lead.id != nil { session.leaders = [:] }
        session.leaders?[lead.signature] = lead.id
    }

    private enum Change {
        case labels(focusedID: Photo.ID, previous: [Photo.ID: ColorLabel])
        case marks(focusedID: Photo.ID, previous: [Photo.ID: PickStatus], lead: ReviewLead? = nil, pass: PassProgress? = nil, event: ReviewAction? = nil)
        case rating(focusedID: Photo.ID, previous: [Photo.ID: RatingEdit?])
    }

    private let journalURL: URL
    private let writer: JournalWriter
    private var backupRoot: URL {
        journalURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
    }
    private var cacheRoot: URL { journalURL.deletingLastPathComponent().appendingPathComponent("Cache", isDirectory: true) }
    private var identities: [Photo.ID: FileStamp] = [:]
    private var indices: [Photo.ID: Int] = [:]
    private var labels: [Photo.ID: ColorLabel] = [:]
    private(set) var pairs: [Photo.ID: Photo.ID] = [:]
    private(set) var labelFilter: ColorLabel?
    let shortcuts = KeyMap()
    let keys = WorkspaceKeys()
    var shortcutGuide = false
    var linkPairs = false
    var immersive = false
    private var enteredFullScreen = false
    func toggleImmersive() {
        guard let window = NSApp.keyWindow, !utilityPresented, !reviewPresented, !ratingSyncPresented else { return }
        if immersive {
            immersive = false
            if enteredFullScreen && window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
            enteredFullScreen = false
        } else if selectedPhoto != nil {
            mode = .preview
            immersive = true
            enteredFullScreen = !window.styleMask.contains(.fullScreen)
            if enteredFullScreen { window.toggleFullScreen(nil) }
        }
    }
    var shortcutsPresented = false
    var backupPresented = false
    var recoveryPresented = false
    private(set) var recoverable: [String: ProgressRecovery] = [:]
    var recoveryPhotos: [Photo] { photos.filter { recoverable[$0.id] != nil } }
    func recoverProgress(_ ids: Set<String>) {
        guard !loading, !writingRatings, !reviewPresented, !ratingSyncPresented else { return }
        for id in ids {
            guard let entry = recoverable[id], let i = indices[id], photos[i].stamp == entry.stamp,
                FileStamp(photos[i].url) == entry.stamp, marks[id] == nil, labels[id] == nil, manualRatings[id] == nil
            else { continue }
            if entry.status != .pending { marks[id] = entry.status }
            if entry.label != .none { labels[id] = entry.label }
            if let stars = entry.stars.flatMap(PhotoRating.init(rawValue:)) {
                manualRatings[id] = RatingEdit(rating: stars, baseline: nil)
            }
            identities[id] = entry.stamp
            recoverable[id] = nil
        }
        updateCounts()
        refreshFilterSelection()
        save()
        flushJournal()
    }
    var utilityPresented: Bool {
        backupPresented || shortcutsPresented || recoveryPresented || surveying || quickLook || studioPanel != nil
            || preparing
    }
    private var journal = PhotoJournal()
    var studioPanel: StudioPanel?
    var workflow = Workflow()
    var rules = CatalogFilter()
    private(set) var offline = false
    private(set) var readOnly = false
    var preparing = false
    var prepared = 0
    var offlineReport = ""
    @ObservationIgnored var preparation: Task<Void, Never>?
    var deliveredCount: Int {
        photos.filter { workflow.delivered[$0.id] != nil && workflow.delivered[$0.id] == $0.stamp }.count
    }
    var pendingRatingCount: Int { manualRatings.keys.filter { indices[$0] != nil }.count }
    func projectStatus(_ key: String) -> String {
        guard let record = journal.folders[key] else { return "尚未开始" }
        let step = record.workflow?.stage ?? "选片"
        let date = projects[key]?.shootDate.map { $0 + " · " } ?? ""
        return date + "\(step) · 已标记 \(record.marks.count) · 交付 \(record.workflow?.delivered.count ?? 0)"
    }
    var projects: [String: Project] { journal.projects ?? [:] }
    var currentProject: Project? { folder.flatMap { projects[$0.path] } }
    var locationTitle: String { currentProject?.name ?? folder?.lastPathComponent ?? "选片" }
    var storage: URL { journalURL.deletingLastPathComponent() }
    var unlocked: Bool { !incomplete && !offline && !readOnly && !loading && !writingRatings && !preparing }
    var scopeSelection: [Photo] { selectedPhotos }
    var allPhotos: [Photo] { photos }
    var offlineLocation: URL? {
        folder.map {
            DiskCache.file(storage.appendingPathComponent("Offline"), folder: $0, kind: "project").deletingPathExtension()
        }
    }
    func ratingDescription(_ photo: Photo) -> String {
        if let edit = manualRatings[photo.id] { return edit.rating == .unrated ? "本机零分" : edit.rating.title }
        guard let file = importedRatings[photo.id] else { return "无评分字段" }
        return file == .unrated ? "显式零分" : file.title
    }
    private var canWriteJournal = true
    private var history: [Change] = []
    private var future: [Change] = []
    var reviewCursor = ReviewCursor()
    var requireRenderedPair = false
    var renderedPair: [String] = []
    var swappingPreview = false
    var pairCanCommit: Bool {
        guard !swappingPreview else { return false }
        guard requireRenderedPair, let step = reviewStep, let left = step.reference else { return true }
        return renderedPair == [left.previewKey, step.candidate.previewKey]
    }
    private struct Confirmation {
        let historyIndex: Int
        let cursor: ReviewCursor
        let signature: String?
        let previousDecision: String?
        let id: UUID
    }
    private var confirmations = [Confirmation]()
    private func snapshot(_ ids: Set<String>, stage: String?) -> PassProgress? {
        guard let stage, let pass = workflow.passes[stage] else { return nil }
        return PassProgress(stage: stage, generation: pass.generation,
                            completed: ids.intersection(pass.completed), skipped: ids.intersection(pass.skipped))
    }

    private func matchingPass(_ previous: PassProgress?) -> String? {
        guard let previous, let existing = workflow.passes[previous.stage],
              existing.generation == previous.generation else { return nil }
        return previous.stage
    }

    private func restoreMarks(_ values: [String: PickStatus], _ pass: PassProgress?) {
        setStatuses(values, trackPass: false)
        guard let pass, matchingPass(pass) != nil else { return }
        workflow.passes[pass.stage]?.completed.subtract(values.keys)
        workflow.passes[pass.stage]?.completed.formUnion(pass.completed)
        workflow.passes[pass.stage]?.skipped.subtract(values.keys)
        workflow.passes[pass.stage]?.skipped.formUnion(pass.skipped)
        invalidateLaterPasses(pass.stage)
    }

    private func invalidateLaterPasses(_ stage: String) {
        guard let i = Workflow.stages.firstIndex(of: stage) else { return }
        for later in Workflow.stages.dropFirst(i + 1) { workflow.passes[later]?.outdated = true }
    }

    private func remember(_ action: Change, restoring entry: ReviewAction? = nil) {
        var change = action
        if case .marks(let id, let values, let lead, _, _) = action {
            let stage = entry == nil ? workflow.stage : matchingPass(entry?.pass)
            change = .marks(focusedID: id, previous: values, lead: lead, pass: snapshot(Set(values.keys), stage: stage))
        }
        if reviewPresented, case .marks = change {
            let signature = currentGroup?.signature(currentKind)
            let decision = signature.flatMap { session.decisions[$0] }
            confirmations.append(Confirmation(historyIndex:history.count, cursor:reviewCursor,
                                               signature:signature, previousDecision:decision, id: UUID()))
            if let signature { session.decisions[signature] = nil }
        }
        history.append(change)
        future.removeAll()
    }
    var canRedo: Bool { !future.isEmpty && !loading && !ratingSyncPresented && !utilityPresented && !reviewPresented }

    private func inverse(_ change: Change) -> Change {
        switch change {
        case .marks(let id, let values, let lead, let pass, let event):
            return .marks(
                focusedID: id, previous: Dictionary(uniqueKeysWithValues: values.keys.map { ($0, marks[$0] ?? .pending) }),
                lead: lead.map { ReviewLead(signature: $0.signature, id: session.leaders?[$0.signature]) },
                pass: snapshot(Set(values.keys), stage: matchingPass(pass)), event: event)
        case .labels(let id, let values):
            return .labels(
                focusedID: id, previous: Dictionary(uniqueKeysWithValues: values.keys.map { ($0, labels[$0] ?? .none) }))
        case .rating(let id, let values):
            return .rating(
                focusedID: id, previous: Dictionary(uniqueKeysWithValues: values.keys.map { ($0, manualRatings[$0]) }))
        }
    }
    private var didRestore = false
    private var photos: [Photo] = []
    private var photoURLs: [Photo.ID: URL] = [:]
    private var reviewWorkID: UUID?
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    private(set) var analysisPhase: AnalysisPhase = .idle
    private(set) var progress: AnalysisProgress?
    private(set) var remoteSource = false
    private(set) var session = ReviewSession()
    var hideHint = false
    var hidePanels = false
    var quickLook = false
    var reviewWarning: String?
    var suggestedScope: ReviewScope { gridSelection.isEmpty ? .filtered : .selection }
    var recent: [String] { journal.recent ?? [] }
    var autoAnalysis: Bool {
        if remoteSource { return journal.autoSources?.contains(folder?.path ?? "") == true }
        return journal.autoLocal == true
    }
    func setAuto(_ enabled: Bool) {
        guard let folder else { return }
        if remoteSource {
            var allowed = journal.autoSources ?? []
            if enabled { allowed.insert(folder.path) } else { allowed.remove(folder.path) }
            journal.autoSources = allowed
        } else {
            journal.autoLocal = enabled
        }
        persist()
    }
    var partialReview: Bool { deferredReview != nil || analysisPhase == .working || analysisPhase == .paused }
    private var deferredReview: ReviewResult?
    var survey: [Photo] = []
    var surveying = false
    var surveyFromReview = false
    func presentSurvey(_ photos: [Photo]? = nil) {
        let selected = photos ?? (gridSelection.count > 1 ? selectedPhotos : visiblePhotos)
        guard selected.count > 1, !loading, !incomplete, !offline else { return }
        if reviewPresented {
            reviewCursor.pairChoice = nil
            reviewCursor.finishGroup = false
        }
        survey = selected
        surveyFromReview = reviewPresented
        surveying = true
    }
    func saveReview(_ group: ReviewGroup?, kind: ReviewKind, as state: String? = nil) {
        session.cursor = group?.id
        session.activeKind = kind
        if let group, let state { session.decisions[group.signature(kind)] = state }
        save()
    }
    func toggleReviewFlag(_ group: ReviewGroup, kind: ReviewKind) {
        let key = group.signature(kind)
        session.decisions[key] = session.decisions[key] == "待复核" ? nil : "待复核"
        saveReview(group, kind:kind)
    }
    func decision(_ group: ReviewGroup, kind: ReviewKind) -> String? {
        let value = session.decisions[group.signature(kind)]
        if value == "待复核" { return value }
        if group.photos.allSatisfy({ status($0) != .pending }) { return "已审" }
        return value
    }
    private var marks: [String: PickStatus] = [:]
    private var manualRatings: [Photo.ID: RatingEdit] = [:]
    private var importedRatings: [Photo.ID: PhotoRating] = [:]
    private(set) var folderCounts: [String: Int] = [:]
    private(set) var starCounts: [PhotoRating: Int] = [:]
    private(set) var query = ""
    private(set) var subfolder: String?
    private(set) var reversed = false
    private(set) var layoutRevision = 0
    var referenceID: Photo.ID?
    func switchCompare() {
        if reference != nil { referenceID = nil } else { compare() }
    }
    var reference: Photo? {
        guard let referenceID, let row = position(referenceID), referenceID != selectedID else { return nil }
        return visiblePhotos[row]
    }
    func compare() {
        guard visiblePhotos.count > 1, let index = selectionIndex else { return }
        let current = selectedID
        mode = .preview
        referenceID = current
        select(visiblePhotos[(index + 1) % visiblePhotos.count].id)
    }
    func chooseFolderFilter(_ value: String?) {
        subfolder = value
        refreshFilterSelection()
    }
    func search(_ value: String) {
        query = value
        refreshFilterSelection()
    }
    func flipOrder() {
        reversed.toggle()
        refreshFilterSelection()
    }
    func clearFilters() {
        rules = CatalogFilter()
        workflow.stage = nil
        filter = .all
        ratingFilter = .all
        subfolder = nil
        labelFilter = nil
        query = ""
        refreshFilterSelection()
    }

    // Both orders use the immutable catalog positions. Removing one row requires no index rebuild.
    private func position(_ id: String) -> Int? {
        guard let target = indices[id] else { return nil }
        var low = 0
        var high = visiblePhotos.count
        while low < high {
            let mid = (low + high) / 2
            guard let value = indices[visiblePhotos[mid].id] else { return nil }
            if value == target { return mid }
            if reversed ? value > target : value < target { low = mid + 1 } else { high = mid }
        }
        return nil
    }
    private var gridAnchor: Photo.ID?

    private(set) var folder: URL?
    private(set) var filter = PhotoFilter.all
    private(set) var ratingFilter = RatingFilter.all
    private(set) var visiblePhotos: [Photo] = []
    private(set) var selectedID: String? {
        didSet {
            guard let selectedID, referenceID == selectedID else { return }
            if let oldValue, oldValue != selectedID, position(oldValue) != nil {
                referenceID = oldValue
            } else {
                referenceID = nil
            }
        }
    }
    private(set) var gridSelection: Set<Photo.ID> = []
    private(set) var counts: [PhotoFilter: Int] = [:]
    private(set) var loading = false
    private(set) var hydrating = false
    @ObservationIgnored private var cancelRead: (() -> Void)?
    func stopReading() { cancelRead?() }
    var incomplete: Bool { hydrating || interrupted }
    private(set) var interrupted = false
    private(set) var exportScope: ExportScope?
    private(set) var unreadableCount = 0
    private(set) var persistenceProblem: String?
    private(set) var reviewResult: ReviewResult?
    var notice: Notice?
    var mode = ViewMode.grid {
        didSet {
            if mode == .grid { referenceID = nil }
            if mode != .grid {
                clearGridSelection()
                if selectedID == nil { selectedID = visiblePhotos.first?.id }
            }
        }
    }
    var showInspector = true
    var reviewPresented = false {
        didSet {
            guard oldValue != reviewPresented else { return }
            confirmations.removeAll()
            renderedPair = []
            swappingPreview = false
            requireRenderedPair = false
            reviewWarning = nil
            if reviewPresented {
                reviewCursor = ReviewCursor()
                prepareReviewCursor()
            }
            if !reviewPresented, let group = currentGroup {
                session.lastPairKey = reviewCursor.signature
                session.lastCandidate = currentCandidate?.id
                saveReview(group, kind: currentKind)
            }
            if !reviewPresented, let deferredReview {
                reviewResult = deferredReview
                self.deferredReview = nil
            }
        }
    }
    var ratingSyncPresented = false
    private(set) var ratingSyncScope: RatingSyncScope = .folder
    private(set) var writingRatings = false

    var selectionIndex: Int? { selectedID.flatMap { position($0) } }
    var selectedPhoto: Photo? { selectionIndex.map { visiblePhotos[$0] } }
    var bulkCount: Int { gridSelection.count }
    private var actionPhotos: [Photo] {
        let chosen = selectedPhotos
        guard linkPairs else { return chosen }
        var ids = Set(chosen.map(\.id))
        return chosen
            + chosen.compactMap { item in
                guard let other = pairs[item.id], ids.insert(other).inserted, let index = indices[other] else { return nil }
                return photos[index]
            }
    }
    var effectiveCount: Int { linkPairs ? actionPhotos.count : max(bulkCount, selectedID == nil ? 0 : 1) }
    private var selectedPhotos: [Photo] {
        if mode == .grid && !gridSelection.isEmpty {
            if gridSelection.count == 1, let selectedPhoto, gridSelection.contains(selectedPhoto.id) {
                return [selectedPhoto]
            }
            return visiblePhotos.filter { gridSelection.contains($0.id) }
        }
        return selectedPhoto.map { [$0] } ?? []
    }
    var bulkRating: PhotoRating? {
        let group = actionPhotos
        guard let first = group.first else { return nil }
        let value = rating(first)
        return group.allSatisfy { rating($0) == value } ? value : nil
    }
    var canUndo: Bool {
        !loading && !ratingSyncPresented && !utilityPresented
            && (reviewPresented ? reviewWarning == nil && (!confirmations.isEmpty || lastRestorable != nil) : !history.isEmpty)
    }
    var undoTitle: String {
        if reviewPresented { return "撤销上次审阅确认" }
        if case .labels = history.last { return "撤销颜色标签" }
        if case .rating = history.last { return "撤销评分" }
        return "撤销标记"
    }
    var exporting: Bool { exportScope != nil }
    var canReview: Bool {
        !incomplete && !offline && !photos.isEmpty && !loading && !exporting && !reviewPresented && !ratingSyncPresented
            && !utilityPresented
    }
    var defaultRatingSyncScope: RatingSyncScope {
        if mode == .grid && !gridSelection.isEmpty { return .selection(gridSelection) }
        return .selection(selectedPhoto.map { [$0.id] } ?? [])
    }

    init(journalURL: URL = PhotoJournal.defaultURL) {
        self.journalURL = journalURL
        writer = JournalWriter(journalURL)
        do {
            journal = try PhotoJournal.read(from: journalURL)
            if journal.format == nil && FileManager.default.fileExists(atPath: journalURL.path) {
                let copy = journalURL.deletingLastPathComponent().appendingPathComponent("Before-v2-\(UUID()).json")
                try FileManager.default.copyItem(at: journalURL, to: copy)
                guard try Data(contentsOf: copy) == Data(contentsOf: journalURL) else { throw StudioError("旧版记录备份失败") }
            }
            journal.format = 2
        } catch {
            canWriteJournal = false
            persistenceProblem = "无法读取已保存的进度，本次标记和评分仅在应用打开期间有效。"
        }
    }

    func count(_ filter: PhotoFilter) -> Int { counts[filter, default: 0] }
    func status(_ photo: Photo) -> PickStatus { marks[photo.id, default: .pending] }
    func rating(_ photo: Photo) -> PhotoRating { manualRatings[photo.id]?.rating ?? importedRatings[photo.id] ?? .unrated }

    func restore() async {
        guard !didRestore else { return }
        didRestore = true
        guard let path = journal.lastFolderPath else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        if projects[path] != nil || (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            await open(folder)
        } else {
            await open(folder, useOffline: true)
        }
    }

    func chooseFolder() {
        guard !hydrating, !loading, !exporting, !reviewPresented, !ratingSyncPresented && !utilityPresented else { return }
        directoryPanel(
            title: "打开照片文件夹",
            prompt: "打开",
            initialFolder: folder?.deletingLastPathComponent(),
            canCreateDirectories: false
        ) { [weak self] url in
            Task { await self?.open(url) }
        }
    }

    func acceptDrop(_ urls: [URL]) -> Bool {
        guard !hydrating, !loading, !exporting, !reviewPresented, !ratingSyncPresented && !utilityPresented,
            let url = urls.first, urls.count == 1,
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        else {
            return false
        }
        Task { await open(url) }
        return true
    }

    func reload() {
        guard let folder else { return }
        Task { await open(folder) }
    }

    func open(_ url: URL, restoring: Bool = false, useOffline: Bool = false) async {
        guard !loading, !hydrating, !exporting, !reviewPresented, !ratingSyncPresented, !utilityPresented || restoring
        else { return }
        pauseAnalysis()
        loading = true
        defer {
            loading = false
            cancelRead = nil
            hydrating = false
        }
        let location = url.resolvingSymlinksInPath().standardizedFileURL
        let exportedFolders = journal.exportedFolderPaths ?? []
        let cache = DiskCache.file(cacheRoot, folder: location, kind: "ratings4")
        let root = cacheRoot
        let project = projects[location.path]
        let offlineDir = DiskCache.file(storage.appendingPathComponent("Offline"), folder: location, kind: "project")
            .deletingPathExtension()
        let roots = project?.sources ?? [location]
        do {
            let read = Task.detached(priority: .userInitiated) {
                let scan: ScanResult
                var disconnected = useOffline
                let remote = useOffline || roots.contains(where: Project.remote)
                do {
                    if useOffline { throw StudioError("离线") }
                    if let project {
                        scan = try project.scan(cache: root, excluding: exportedFolders, progressive: true)
                    } else {
                        scan = try PhotoLibrary.scan(
                            location, excluding: exportedFolders, cacheURL: cache, progressive: true)
                    }
                } catch {
                    try Task.checkCancellation()
                    guard let index = try? OfflineIndex.load(offlineDir) else { throw error }
                    scan = index.offline(at: offlineDir)
                    disconnected = true
                }
                let locked = disconnected || roots.contains { !FileManager.default.isWritableFile(atPath: $0.path) }
                return (scan, PhotoPairs.matches(scan.photos), disconnected, remote, locked)
            }
            cancelRead = { read.cancel() }
            let (result, matches, isOffline, remote, locked) = try await read.value
            if read.isCancelled { return }
            if isOffline, let saved = journal.folders[location.path]?.identities {
                let old = Dictionary(uniqueKeysWithValues: result.photos.map { ($0.id, $0.stamp) })
                if saved.contains(where: { old[$0.key] != nil && old[$0.key]! != $0.value }) {
                    throw StudioError("缓存版本早于选片记录，请重连原片并更新离线预览。")
                }
            }
            interrupted = false
            offline = isOffline
            readOnly = locked
            let sameFolder = folder?.path == location.path
            let previousSelection = sameFolder ? selectedID : journal.folders[location.path]?.selectedID
            folder = location
            photos = result.photos
            folderCounts = result.folders
            referenceID = nil
            indices = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($1.id, $0) })
            pairs = matches
            importedRatings = result.ratings
            photoURLs = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0.url) })
            reviewResult = nil
            reviewWorkID = nil
            deferredReview = nil
            hideHint = false
            progress = nil
            var paths = recent.filter { $0 != location.path }
            paths.insert(location.path, at: 0)
            journal.recent = Array(paths.prefix(12))
            remoteSource = remote
            if !sameFolder {
                reversed = false
                workflow = journal.folders[location.path]?.workflow ?? Workflow()
                rules = CatalogFilter()
            }
            offlineReport = ""
            if isOffline { offlineReport = "离线预览 · 重新连接后请核对评分" }
            session = journal.folders[location.path]?.review ?? ReviewSession()
            reviewIDs = session.ids.intersection(indices.keys)
            reviewScope = session.scope
            reviewKind = nil
            analysisPhase = session.unfinished && !reviewIDs.isEmpty ? .paused : .idle
            unreadableCount = result.unreadableCount
            if !sameFolder {
                mode = .grid
                let record = journal.folders[location.path]
                if let record, record.identities == nil, !record.marks.isEmpty || record.ratings?.isEmpty == false {
                    archivePreviousRecord(location)
                    notice = Notice(title: "已备份旧版进度", message: "旧版没有记录文件身份，已按路径载入进度。首次回写前，请核对这些照片，旧评分与磁盘不一致时默认跳过。")
                }
                recoverable = record?.recovery ?? [:]
                marks = record?.marks ?? [:]
                labels = record?.labels ?? [:]
                labelFilter = nil
                subfolder = nil
                query = ""
                linkPairs = false
                identities = record?.identities ?? [:]
                manualRatings = [:]
                for (id, value) in record?.ratings ?? [:] {
                    if let rating = PhotoRating(rawValue: value) {
                        let baseline =
                            identities[id] == nil ? nil : record?.ratingBaselines?[id].flatMap(PhotoRating.init(rawValue:))
                        manualRatings[id] = RatingEdit(
                            rating: rating, baseline: baseline, wasAbsent: record?.absentRatings?.contains(id) == true)
                    }
                }
                clearGridSelection()
                filter = .all
                ratingFilter = .all
                history.removeAll()
                future.removeAll()
            }
            if sameFolder
                && identities.contains(where: { id, previous in
                    guard let index = indices[id] else { return true }
                    return photos[index].stamp != previous
                })
            {
                history.removeAll()
                future.removeAll()
            }
            recoverable = recoverable.filter { id, entry in
                guard let index = indices[id] else { return false }
                return photos[index].stamp == entry.stamp
            }
            // Progress belongs to a specific file, including completion without a mark.
            let progressed = workflow.passes.values.reduce(into: Set<String>()) {
                $0.formUnion($1.completed)
                $0.formUnion($1.skipped)
            }
            var replaced = 0
            for photo in photos {
                if let previous = identities[photo.id], previous != photo.stamp {
                    if marks[photo.id] != nil || manualRatings[photo.id] != nil || labels[photo.id] != nil {
                        replaced += 1
                        if let latest = photo.stamp, previous.device == latest.device, previous.inode == latest.inode,
                            previous.bytes == latest.bytes
                        {
                            recoverable[photo.id] = ProgressRecovery(
                                stamp: latest, status: status(photo), label: label(photo),
                                stars: manualRatings[photo.id]?.rating.rawValue)
                        }
                    }
                    for stage in Array(workflow.passes.keys) where progressed.contains(photo.id) {
                        workflow.passes[stage]?.completed.remove(photo.id)
                        workflow.passes[stage]?.skipped.remove(photo.id)
                        if workflow.passes[stage]?.reference == photo.id { workflow.passes[stage]?.reference = nil }
                    }
                    session.originalKeys?[photo.id] = nil
                    marks[photo.id] = nil
                    manualRatings[photo.id] = nil
                    labels[photo.id] = nil
                    gridSelection.remove(photo.id)
                }
                if progressed.contains(photo.id) || session.originalKeys?[photo.id] != nil ||
                    marks[photo.id] != nil || manualRatings[photo.id] != nil || labels[photo.id] != nil {
                    identities[photo.id] = photo.stamp
                } else {
                    identities[photo.id] = nil
                }
            }
            if replaced > 0 {
                notice = Notice(
                    title: "检测到照片文件变化",
                    message: "\(replaced) 张照片已变化，已隔离旧的标记、标签和本机评分，避免套用到新照片。"
                        + (recoverable.isEmpty ? "" : "可在「选片工具 → 核对旧进度」逐张恢复。"))
                archivePreviousRecord(location)
            }
            if let keys = session.originalKeys {
                for (id, key) in keys {
                    if let index = indices[id], identities[id] == photos[index].stamp { photos[index].reviewIdentity = key }
                }
            }
            if let first = result.initialCount {
                hydrating = true
                photos = Array(photos.prefix(first))
                indices = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($1.id, $0) })
                pairs = [:]
            }
            if let stage = workflow.stage, let round = workflow.passes[stage] {
                reversed = round.reversed
                referenceID = round.reference
            }
            updateCounts()
            updateVisible()
            if !gridSelection.isEmpty, !gridSelection.contains(previousSelection ?? "") {
                selectedID = visiblePhotos.first { gridSelection.contains($0.id) }?.id
            } else if let previousSelection, position(previousSelection) != nil {
                selectedID = previousSelection
            } else {
                selectedID = visiblePhotos.first?.id
            }
            loading = false
            if hydrating {
                let initialID = selectedID
                let restoredRef = workflow.stage.flatMap { workflow.passes[$0]?.reference }
                let reviewKeys = session.originalKeys
                let fill = Task.detached(priority: .userInitiated) {
                    var all = result.photos
                    if let reviewKeys {
                        for i in all.indices { all[i].reviewIdentity = reviewKeys[all[i].id] }
                    }
                    let ratings = PhotoRatingMetadata.readRatings(for: &all, sidecars: result.sidecars, cacheURL: cache,
                                                                    initialCount: result.initialCount ?? 0, initialRatings: result.ratings)
                    return (all, ratings)
                }
                cancelRead = { fill.cancel() }
                let (all, scores) = await fill.value
                hydrating = false
                if fill.isCancelled {
                    interrupted = true
                    save()
                    return
                }
                photos = all
                importedRatings = scores
                pairs = matches
                indices = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($1.id, $0) })
                updateCounts()
                updateVisible()
                if selectedID == initialID, let id = previousSelection, isVisible(id) { selectedID = id }
                if selectedPhoto == nil { selectedID = visiblePhotos.first?.id }
                if let restoredRef, referenceID == nil, isVisible(restoredRef), selectedID != restoredRef {
                    referenceID = restoredRef
                }
            }
            if project != nil && !offline {
                journal.projects?[location.path]?.shootDate = photos.lazy.compactMap { $0.info?.captureTime }.first.map {
                    String($0.prefix(10))
                }
            }
            save()
            if !offline && autoAnalysis && !restoring && analysisPhase == .idle {
                if reviewIDs.isEmpty { beginAnalysis(.filtered) } else { resumeAnalysis() }
            }
        } catch {
            if error is CancellationError { return }
            notice = Notice(title: "无法打开文件夹", message: error.localizedDescription)
        }
    }

    func chooseFilter(_ value: PhotoFilter) {
        guard filter != value else { return }
        filter = value
        refreshFilterSelection()
    }

    func chooseRatingFilter(_ value: RatingFilter) {
        guard ratingFilter != value else { return }
        ratingFilter = value
        refreshFilterSelection()
    }

    private func refreshFilterSelection() {
        updateVisible()
        repairSelection(near: 0)
        save(selectionOnly: true)
    }

    func select(_ id: String) {
        guard position(id) != nil else { return }
        clearGridSelection()
        guard selectedID != id else { return }
        selectedID = id
        save(selectionOnly: true)
    }

    func selectInGrid(_ id: Photo.ID, extending: Bool, toggling: Bool) {
        guard mode == .grid, let index = position(id) else { return }
        if extending, let anchor = (gridAnchor ?? selectedID).flatMap({ position($0) }) {
            let range = min(anchor, index)...max(anchor, index)
            gridSelection = Set(visiblePhotos[range].map(\.id))
            gridAnchor = visiblePhotos[anchor].id
            selectedID = id
        } else if toggling {
            if gridSelection.isEmpty, let selectedID { gridSelection = [selectedID] }
            if gridSelection.remove(id) == nil {
                gridSelection.insert(id)
                selectedID = id
            } else if selectedID == id {
                selectedID = visiblePhotos.first(where: { gridSelection.contains($0.id) })?.id
            }
            gridAnchor = selectedID
        } else {
            select(id)
            gridAnchor = id
            return
        }
        save(selectionOnly: true)
    }

    func selectAllInGrid() {
        guard mode == .grid, !loading, !visiblePhotos.isEmpty else { return }
        gridSelection = Set(visiblePhotos.map(\.id))
        selectedID = selectedID ?? visiblePhotos.first?.id
        gridAnchor = selectedID
        save(selectionOnly: true)
    }

    func clearGridSelection() {
        gridSelection.removeAll()
        gridAnchor = nil
    }

    func move(by offset: Int) {
        guard !visiblePhotos.isEmpty else { return }
        var index = min(max(0, (selectionIndex ?? 0) + offset), visiblePhotos.count - 1)
        if visiblePhotos[index].id == referenceID {
            index += offset
            guard visiblePhotos.indices.contains(index) else { return }
        }
        select(visiblePhotos[index].id)
    }

    func keepCompared(_ photo: Photo) {
        markCompared([photo], as: .keep, focusedID: photo.id)
    }

    func markBothCompared(_ choice: PairChoice) {
        guard mode == .preview, !immersive, let left = reference, let right = selectedPhoto,
            left.id != right.id else { return }
        markCompared([left, right], as: choice.mark, focusedID: right.id)
    }

    private func markCompared(_ items: [Photo], as mark: PickStatus, focusedID: Photo.ID) {
        guard libraryActive, items.allSatisfy({ isVisible($0.id) }) else { return }
        let previous = Dictionary(uniqueKeysWithValues: items.compactMap { photo -> (Photo.ID, PickStatus)? in
            let old = status(photo)
            return old == mark ? nil : (photo.id, old)
        })
        guard !previous.isEmpty else { return }
        let index = selectionIndex ?? 0
        remember(.marks(focusedID: focusedID, previous: previous))
        setStatuses(previous.mapValues { _ in mark })
        repairSelection(near: index)
        save()
    }

    func mark(_ status: PickStatus) {
        guard !loading, !reviewPresented, !ratingSyncPresented && !utilityPresented,
            let photo = selectedPhoto, let oldIndex = selectionIndex
        else { return }
        if effectiveCount > 1 {
            let advancesPair = linkPairs && bulkCount <= 1
            let batch = actionPhotos
            let partners = advancesPair ? Set(batch.map(\.id)) : []
            let previous = Dictionary(
                uniqueKeysWithValues: batch.filter { self.status($0) != status }.map { ($0.id, self.status($0)) })
            if !previous.isEmpty {
                remember(.marks(focusedID: photo.id, previous: previous))
                setStatuses(previous.mapValues { _ in status })
                repairSelection(near: oldIndex)
            }
            if advancesPair {
                clearGridSelection()
                if let next = visiblePhotos.dropFirst(oldIndex).first(where: { !partners.contains($0.id) }) {
                    selectedID = next.id
                }
            }
            save()
            return
        }
        clearGridSelection()
        let previous = self.status(photo)
        guard previous != status else {
            if status != .pending { move(by: 1) }
            return
        }
        remember(.marks(focusedID: photo.id, previous: [photo.id: previous]))
        setStatuses([photo.id: status])
        if visiblePhotos.isEmpty {
            selectedID = nil
        } else if reference != nil && selectionIndex != nil {
            move(by: 1)
        } else {
            let next = selectionIndex == nil ? oldIndex : oldIndex + 1
            selectedID = visiblePhotos[min(next, visiblePhotos.count - 1)].id
        }
        save()
    }

    func rate(_ value: PhotoRating, for photo: Photo) {
        let other = linkPairs && !reviewPresented ? pairs[photo.id].flatMap { indices[$0] }.map { photos[$0] } : nil
        rate(value, photos: [photo] + [other].compactMap { $0 }, focusedID: photo.id)
    }

    func rateSelection(_ value: PhotoRating) {
        guard !reviewPresented, let selectedID else { return }
        rate(value, photos: actionPhotos, focusedID: selectedID)
    }

    func rateViewer(_ value:PhotoRating, photo:Photo) {
        guard !loading, !ratingSyncPresented, !preparing, studioPanel == nil, !shortcutsPresented,
              !backupPresented, !recoveryPresented,
              (quickLook && selectedID == photo.id) || (surveying && survey.contains(where: { $0.id == photo.id })),
              !reviewPresented || reviewIDs.contains(photo.id),
              offline || validate([photo.id]) else { return }
        rate(value,photos:[photo],focusedID:photo.id,viewer:true)
        if quickLook && selectedPhoto == nil { quickLook = false }
    }

    private func rate(_ value: PhotoRating, photos: [Photo], focusedID: Photo.ID, viewer:Bool = false) {
        guard !loading, !ratingSyncPresented && (!utilityPresented || viewer) else { return }
        let changes = photos.filter { photoURLs[$0.id] == $0.url && rating($0) != value }
        guard !changes.isEmpty else { return }
        let previousIndex = selectionIndex ?? 0
        let previous = Dictionary(uniqueKeysWithValues: changes.map { ($0.id, manualRatings[$0.id]) })
        remember(.rating(focusedID: focusedID, previous: previous))
        for photo in changes {
            let baseline: PhotoRating?
            if let edit = manualRatings[photo.id] {
                baseline = edit.baseline
            } else {
                baseline = importedRatings[photo.id] ?? .unrated
            }
            identities[photo.id] = photo.stamp
            starCounts[rating(photo), default: 0] -= 1
            starCounts[value, default: 0] += 1
            let wasAbsent = manualRatings[photo.id]?.wasAbsent ?? (importedRatings[photo.id] == nil)
            manualRatings[photo.id] = RatingEdit(rating: value, baseline: baseline, wasAbsent: wasAbsent)
        }
        if ratingFilter != .all || rules.delivery == "待回写" { updateVisible() }
        repairSelection(near: previousIndex)
        save()
    }

    private func repairSelection(near index: Int) {
        if selectionIndex == nil {
            selectedID =
                (gridSelection.isEmpty ? nil : visiblePhotos.first(where: { gridSelection.contains($0.id) })?.id)
                ?? (visiblePhotos.isEmpty ? nil : visiblePhotos[min(index, visiblePhotos.count - 1)].id)
        }
    }

    func undo() {
        guard canUndo else { return }
        // Ratings made between confirmations remain independent of the review undo stack.
        if reviewPresented {
            guard let step = confirmations.popLast(), history.indices.contains(step.historyIndex) else {
                if let latest = lastRestorable { restoreReviewAction(latest, asUndo: true) }
                return
            }
            session.actions?.removeAll { $0.id == step.id }
            let change = history.remove(at: step.historyIndex)
            future.append(inverse(change))
            reviewCursor = step.cursor
            if let key = step.signature { session.decisions[key] = step.previousDecision }
            session.activeKind = currentKind
            session.cursor = currentGroup?.id
            // Undo review marks without resetting filters or the original grid selection.
            if case .marks(_, let previous, let lead, let pass, _) = change {
                restoreLead(lead)
                let near = selectionIndex ?? 0
                restoreMarks(previous, pass)
                repairSelection(near:near)
                save()
            }
        } else if let change = history.popLast() {
            future.append(inverse(change))
            restoreChange(change)
        }
    }

    func redo() {
        guard canRedo, let change = future.popLast() else { return }
        history.append(inverse(change))
        restoreChange(change, redo: true)
    }

    private func restoreChange(_ change: Change, redo: Bool = false) {
        let oldPosition = selectionIndex ?? 0
        let photoID: Photo.ID
        switch change {
        case .labels(let id, let previous):
            photoID = id
            for (key, value) in previous { labels[key] = value == .none ? nil : value }
            if labelFilter != nil { updateVisible() }
        case .marks(let id, let previous, let lead, let pass, let event):
            if let event {
                if redo {
                    appendReviewAction(event)
                    session.decisions[event.signature] = nil
                } else {
                    session.actions?.removeAll { $0.id == event.id }
                    session.decisions[event.signature] = event.decision
                }
            }
            restoreLead(lead)
            photoID = id
            restoreMarks(previous, pass)
        case .rating(let id, let previous):
            photoID = id
            for (photoID, edit) in previous { manualRatings[photoID] = edit }
            updateStarCounts()
            if ratingFilter != .all || rules.delivery == "待回写" { updateVisible() }
        }
        clearGridSelection()
        if !redo, position(photoID) == nil, let photo = photos.first(where: { $0.id == photoID }) {
            if let required = filter.status, status(photo) != required { filter = .all }
            if let labelFilter, labelFilter != label(photo) { self.labelFilter = nil }
            if !ratingFilter.includes(rating(photo)) { ratingFilter = .all }
            updateVisible()
        }
        if position(photoID) != nil {
            selectedID = photoID
        } else if selectionIndex == nil {
            repairSelection(near: oldPosition)
        }
        save()
    }

    var shootingStyle: ShootingStyle { session.style ?? .general }
    func setShootingStyle(_ style: ShootingStyle) {
        guard !swappingPreview, shootingStyle != style else { return }
        session.style = style
        reviewCursor = ReviewCursor(kind: currentKind, group: currentGroup)
        save()
    }

    var reviewActions: [ReviewAction] { session.actions ?? [] }

    private func recordConfirmation(_ changes: [String: PickStatus]) {
        guard reviewPresented, let step = confirmations.last, let signature = step.signature,
              case .marks(let focus, let previous, let lead, let pass, _) = history.last else { return }
        let entry = ReviewAction(id: step.id, date: Date(), kind: currentKind, signature: signature,
                                 cursor: step.cursor, before: previous, after: changes, previousLeader: lead?.id,
                                 nextLeader: session.leaders?[signature], decision: step.previousDecision, pass: pass)
        history[step.historyIndex] = .marks(focusedID: focus, previous: previous, lead: lead, pass: pass, event: entry)
        appendReviewAction(entry)
    }

    private func appendReviewAction(_ entry: ReviewAction) {
        if session.actions == nil { session.actions = [] }
        session.actions?.append(entry)
        if let count = session.actions?.count, count > 500 { session.actions?.removeFirst(count - 500) }
    }

    func availableGroup(_ item: ReviewAction) -> ReviewGroup? {
        guard let groups = reviewResult?[item.kind],
              let group = groups.first(where: { $0.id == item.cursor.groupID }),
              group.signature(item.kind) == item.signature,
              item.after.allSatisfy({ (marks[$0.key] ?? .pending) == $0.value }),
              Set(item.before.keys) == Set(item.after.keys),
              Set(item.after.keys).isSubset(of: Set(group.photos.map(\.id))) else { return nil }
        return group
    }

    private var lastRestorable: ReviewAction? {
        guard let entry = session.actions?.last, availableGroup(entry) != nil else { return nil }
        return entry
    }

    // Only a direct Undo consumes history. Targeted restores are new, reversible edits.
    func restoreReviewAction(_ item: ReviewAction, asUndo: Bool = false) {
        guard reviewPresented, !utilityPresented, let group = availableGroup(item),
              let index = session.actions?.firstIndex(where: { $0.id == item.id }),
              validate(Set(group.photos.map(\.id))) else {
            reviewWarning = "照片或审阅状态已变化，请重新核对本组。"
            return
        }
        let latest = session.actions?.dropFirst(index + 1).contains { $0.signature == item.signature } != true
        let leader = latest ? item.previousLeader : session.leaders?[item.signature]
        chooseReviewGroup(group, kind: item.kind)
        if asUndo {
            guard index == (session.actions?.count ?? 0) - 1 else { return }
            session.actions?.removeLast()
            // An earlier session can still be on the library undo stack, behind more recent ratings.
            if let i = history.lastIndex(where: {
                if case .marks(_, _, _, _, let event) = $0 { return event?.id == item.id }
                return false
            }) {
                let removed = history.remove(at: i)
                future.append(inverse(removed))
            }
            restoreMarks(item.before, item.pass)
            if item.kind.usesComparison { restoreLead(ReviewLead(signature: item.signature, id: leader)) }
            session.decisions[item.signature] = item.decision
            reviewCursor = item.cursor
            repairSelection(near: 0)
            save()
        } else {
            editReviewed(item.before, leader: leader, focus: item.cursor.focusedID, restoring: item)
        }
    }

    func reselect(_ photo: Photo, as status: PickStatus) {
        guard let step = reviewStep, step.group.photos.contains(where: { $0.id == photo.id }),
              self.status(photo) != .pending else { return }
        var changes = [photo.id: status]
        var leader = step.hasLeader ? step.reference?.id : nil
        if status == .pending && currentKind.usesComparison {
            let opponent = step.reference?.id == photo.id ? step.candidate : (step.reference ?? step.candidate)
            if opponent.id != photo.id {
                if self.status(opponent) == .keep { changes[opponent.id] = .pending }
                if self.status(opponent) != .reject { leader = opponent.id }
            }
        }
        editReviewed(changes, leader: leader, focus: photo.id)
    }

    func restartGroup() {
        guard let group = currentGroup else { return }
        editReviewed(Dictionary(uniqueKeysWithValues: group.photos.map { ($0.id, PickStatus.pending) }),
                     leader: nil, focus: nil)
    }

    private func editReviewed(_ values: [String: PickStatus], leader: String?, focus: String?, restoring entry: ReviewAction? = nil) {
        guard reviewPresented, !utilityPresented, reviewWarning == nil, let group = currentGroup else { return }
        let ids = Set(group.photos.map(\.id))
        let changes = values.filter { (marks[$0.key] ?? .pending) != $0.value }
        guard let first = changes.keys.sorted().first else { return }
        guard Set(changes.keys).isSubset(of: ids), ids.isSubset(of: reviewIDs), validate(ids) else {
            reviewWarning = "原片或范围已变化，请重新分析。"
            return
        }
        let prior = reviewCursor.signature.map { ReviewLead(signature: $0, id: session.leaders?[$0]) }
        let previous = Dictionary(uniqueKeysWithValues: changes.keys.map { ($0, marks[$0] ?? .pending) })
        remember(.marks(focusedID: first, previous: previous, lead: prior), restoring: entry)
        if let prior { restoreLead(ReviewLead(signature: prior.signature, id: leader)) }
        if let entry { restoreMarks(changes, entry.pass) }
        else { setStatuses(changes) }
        recordConfirmation(changes)
        repairSelection(near: 0)
        reviewCursor = ReviewCursor(kind: currentKind, group: group)
        reviewCursor.focusedID = focus
        saveReview(group, kind: currentKind)
    }

    private(set) var reviewScope = ReviewScope.filtered
    private(set) var reviewIDs = Set<String>()
    private(set) var reviewKind: ReviewKind?
    func commitSurvey(_ choices: [String: PickStatus]) -> Bool {
        let ids = Set(choices.keys)
        guard surveying, let first = choices.keys.sorted().first, ids.isSubset(of: Set(survey.map(\.id))),
            !surveyFromReview || ids.isSubset(of: reviewIDs), validate(ids),
            choices.allSatisfy({ marks[$0.key] == nil && $0.value != .pending })
        else { return false }
        let near = selectionIndex ?? 0
        remember(.marks(focusedID: first, previous: choices.mapValues { _ in .pending }))
        setStatuses(choices)
        recordConfirmation(choices)
        repairSelection(near: near)
        save()
        return true
    }

    func scopeCount(_ scope: ReviewScope) -> Int {
        switch scope {
        case .selection: mode == .grid ? max(gridSelection.count, selectedID == nil ? 0 : 1) : 0
        case .filtered: visiblePhotos.count
        case .folder: photos.count
        }
    }

    func presentReview() { startReview(gridSelection.isEmpty ? .filtered : .selection) }

    func startReview(_ scope: ReviewScope, kind: ReviewKind? = nil) {
        guard canReview, scopeCount(scope) > 0 else { return }
        reviewScope = scope
        let snapshot: [Photo]
        switch scope {
        case .folder: snapshot = photos
        case .filtered: snapshot = visiblePhotos
        case .selection: snapshot = selectedPhotos
        }
        let ids = Set(snapshot.map(\.id))
        if reviewIDs != ids {
            clearAnalysis()
            session.activeKind = nil
            session.cursor = nil
        }
        reviewIDs = ids
        reviewKind = kind
        reviewPresented = true
    }
    func isVisible(_ id: Photo.ID) -> Bool { position(id) != nil }

    func canSyncRatings(in scope: RatingSyncScope) -> Bool {
        unlocked && folder != nil && !loading && !exporting && !reviewPresented && !ratingSyncPresented && !utilityPresented
            && manualRatings.keys.contains { photoURLs[$0] != nil && scope.includes($0) }
    }

    func presentRatingSync(in scope: RatingSyncScope) {
        guard canSyncRatings(in: scope) else { return }
        ratingSyncScope = scope
        ratingSyncPresented = true
    }

    func prepareRatingSync() async throws -> [RatingSyncEntry] {
        guard ratingSyncPresented, folder != nil else { return [] }
        let snapshot = photos
        let edits = manualRatings.filter { ratingSyncScope.includes($0.key) }
        let task = Task.detached(priority: .userInitiated) {
            try RatingSync.prepare(photos: snapshot, edits: edits)
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func applyRatingSync(_ entries: [RatingSyncEntry], choices: [Photo.ID: RatingSyncChoice]) async -> RatingSyncResult {
        guard unlocked, ratingSyncPresented, let folder, !writingRatings else { return RatingSyncResult() }
        writingRatings = true
        defer { writingRatings = false }
        // Stop in-flight work, but retain the frozen scope and cursor for resuming after a sync.
        pauseAnalysis()
        let applicable = entries.filter {
            ratingSyncScope.includes($0.id) && photoURLs[$0.id] == $0.photo.url
                && manualRatings[$0.id]?.rating == $0.edit.rating
        }
        let backups = backupRoot
        let result = await Task.detached(priority: .userInitiated) {
            RatingSync.apply(applicable, choices: choices, folder: folder, backups: backups)
        }.value
        let updated = Set(result.applied.map(\.id))
        for applied in result.applied {
            if applied.wroteFile {
                if let index = indices[applied.id] {
                    let old = photos[index]
                    var refreshed = applied.photo
                    if refreshed.stamp != old.stamp, refreshed.stamp != nil {
                        reviewResult = nil
                        deferredReview = nil
                        analysisPhase = .idle
                        session.unfinished = false
                        let key = old.reviewIdentity ?? old.previewKey
                        if session.originalKeys == nil { session.originalKeys = [:] }
                        session.originalKeys?[applied.id] = key
                        refreshed.reviewIdentity = key
                    }
                    photos[index] = refreshed
                }
                identities[applied.id] = applied.photo.stamp
            }
            importedRatings[applied.id] = applied.rating
            manualRatings.removeValue(forKey: applied.id)
        }
        if !updated.isEmpty {
            updateStarCounts()
            future.removeAll()
            // A local undo must not revive an edit that was already reconciled with disk.
            history = history.compactMap { change in
                guard case .rating(let focusedID, let previous) = change else { return change }
                let remaining = previous.filter { !updated.contains($0.key) }
                guard let remainingID = remaining.keys.sorted().first else { return nil }
                let focus = remaining.keys.contains(focusedID) ? focusedID : remainingID
                return .rating(focusedID: focus, previous: remaining)
            }
            let previousIndex = selectionIndex ?? 0
            updateVisible()
            repairSelection(near: previousIndex)
            save()
        }
        flushJournal()
        return result
    }

    func beginAnalysis(_ scope: ReviewScope) {
        guard canReview, scopeCount(scope) > 0 else { return }
        pauseAnalysis()
        reviewKind = nil
        reviewScope = scope
        switch scope {
        case .folder: reviewIDs = Set(indices.keys)
        case .selection: reviewIDs = Set(selectedPhotos.map(\.id))
        case .filtered: reviewIDs = Set(visiblePhotos.map(\.id))
        }
        reviewResult = nil
        deferredReview = nil
        resumeAnalysis()
    }

    func pauseAnalysis() {
        reviewWorkID = nil
        analysisTask?.cancel()
        analysisTask = nil
        if analysisPhase == .working { analysisPhase = .paused }
    }

    func clearAnalysis() {
        pauseAnalysis()
        reviewResult = nil
        deferredReview = nil
        reviewIDs = []
        session.unfinished = false
        session.ids = []
        analysisPhase = .idle
        save()
    }

    func resumeAnalysis() {
        guard !incomplete, !offline, !reviewIDs.isEmpty, analysisPhase != .working, !loading else { return }
        let workID = UUID()
        reviewWorkID = workID
        analysisPhase = .working
        progress = nil
        session.ids = reviewIDs
        session.scope = reviewScope
        session.unfinished = true
        save()
        let snapshot = photos.filter { reviewIDs.contains($0.id) }
        let hasRaw = snapshot.contains { PhotoLibrary.isRaw($0.url) }
        let catalog = Set(indices.keys)
        let cache = folder.map { DiskCache.file(cacheRoot, folder: $0, kind: "analysis5") }
        let serial = remoteSource
        analysisTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                // Publish complete prefixes. The final pass always groups the full frozen scope.
                var end = min(48, snapshot.count)
                while true {
                    try Task.checkCancellation()
                    let chunk = Array(snapshot.prefix(end))
                    let result = try await PhotoAnalysis.scan(
                        chunk, cacheURL: cache, catalog: catalog, concurrency: serial ? 1 : (hasRaw ? 2 : 3)
                    ) { p in
                        await self.acceptProgress(p, workID)
                    }
                    try Task.checkCancellation()
                    await self.acceptResult(result, workID, final: end == snapshot.count)
                    if end == snapshot.count { return }
                    end = min(snapshot.count, end * 4)
                }
            } catch {
                await self.analysisFailed(workID)
            }
        }
    }

    private func acceptProgress(_ value: AnalysisProgress, _ work: UUID) {
        if reviewWorkID == work { progress = value }
    }
    private func analysisFailed(_ work: UUID) {
        if reviewWorkID == work { analysisPhase = .failed }
    }
    private func acceptResult(_ value: ReviewResult, _ work: UUID, final: Bool) {
        guard reviewWorkID == work else { return }
        if reviewPresented && reviewResult != nil {
            deferredReview = value
        } else {
            reviewResult = value
            prepareReviewCursor()
        }
        if final {
            session.unfinished = false
            analysisPhase = .complete
            analysisTask = nil
            save()
        }
    }
    func showAnalysis(_ kind: ReviewKind? = nil) {
        guard canReview, reviewResult != nil else { return }
        reviewKind = kind ?? session.activeKind
        reviewPresented = true
    }
    func analyseForReview(progress: @escaping @MainActor @Sendable (AnalysisProgress) -> Void) async {
        guard reviewPresented else { return }
        if reviewResult == nil && analysisPhase != .working { resumeAnalysis() }
        await analysisTask?.value
        if let current = self.progress { progress(current) }
    }

    func validate(_ ids: Set<String>) -> Bool {
        ids.allSatisfy { id in
            guard let i = indices[id], let expected = photos[i].stamp else { return false }
            return FileStamp(photos[i].url) == expected
        }
    }

    @discardableResult
    func applyReviewMarks(_ proposed: [Photo.ID: PickStatus], focusedID: Photo.ID, nextLeader: Photo.ID? = nil) -> Int {
        guard reviewPresented, reviewResult != nil else { return 0 }
        let updates = proposed.filter { id, status in
            reviewIDs.contains(id) && photoURLs[id] != nil && marks[id, default: .pending] == .pending && status != .pending
        }
        guard !updates.isEmpty else { return 0 }

        let previousIndex = selectionIndex ?? 0
        guard validate(Set(updates.keys)) else {
            reviewWarning = "原片已改变或不可访问。本组未提交，请重新扫描。"
            return 0
        }
        let original = updates.mapValues { _ in PickStatus.pending }
        let prior = reviewCursor.signature.map { ReviewLead(signature: $0, id: session.leaders?[$0]) }
        remember(.marks(focusedID: focusedID, previous: original, lead: prior))
        if let prior { restoreLead(ReviewLead(signature: prior.signature, id: nextLeader)) }
        setStatuses(updates)
        recordConfirmation(updates)
        repairSelection(near: previousIndex)
        save()
        return updates.count
    }

    func exportCount(_ scope: ExportScope) -> Int {
        scope == .kept ? count(.keep) : scope == .filtered ? visiblePhotos.count : photosToExport(scope).count
    }

    func canExport(_ scope: ExportScope) -> Bool {
        !incomplete && !offline && folder != nil && exportCount(scope) > 0 && !exporting && !loading && !reviewPresented
            && !ratingSyncPresented && !utilityPresented
    }

    func photosToExport(_ scope: ExportScope) -> [Photo] {
        switch scope {
        case .kept: photos.filter { status($0) == .keep }
        case .filtered: visiblePhotos
        case .four: visiblePhotos.filter { rating($0).rawValue >= 4 }
        case .five: visiblePhotos.filter { rating($0) == .five }
        case .jpeg: visiblePhotos.filter { ["jpg", "jpeg", "jpe"].contains($0.url.pathExtension.lowercased()) }
        }
    }

    func chooseExportDestination(_ scope: ExportScope) {
        guard canExport(scope), let folder else { return }
        refreshFilterSelection()
        let plan = ExportPlan(self, scope: scope, pending: Set(manualRatings.keys))
        guard !plan.items.isEmpty else { return }
        let chosen = plan.items.map(\.photo)
        let options = ExportOptions()
        let ratingSnapshot = manualRatings.mapValues(\.rating)
        directoryPanel(
            title: "\(scope.title) · \(chosen.count) 张 · 仅范围内文件，附评分、XMP 和清单",
            prompt: "导出照片",
            initialFolder: (currentProject?.sources.first ?? folder).deletingLastPathComponent(),
            canCreateDirectories: true, exportPlan: plan, options: options
        ) { [weak self] url in
            Task { @MainActor in
                guard let self, self.folder == folder else { return }
                self.refreshFilterSelection()
                guard plan.matches(self, pending: Set(self.manualRatings.keys)) else {
                    self.notice = Notice(title: "导出范围已变化", message: "请重新核对筛选、评分和照片数量后再导出。")
                    return
                }
                await self.export(chosen, from: folder, to: url, scope: scope, ratings: ratingSnapshot, embedJPEG: options.embedJPEG)
            }
        }
    }

    func export(
        _ chosen: [Photo], from source: URL, to destination: URL, scope: ExportScope,
        ratings ratingSnapshot: [Photo.ID: PhotoRating]? = nil, embedJPEG: Bool = false
    ) async {
        guard !incomplete, !offline, folder == source, !chosen.isEmpty, !exporting, !loading, !reviewPresented,
            !ratingSyncPresented && !utilityPresented
        else { return }
        exportScope = scope
        defer { exportScope = nil }
        let folderLabel = scope.folderLabel
        let displaySource = currentProject.map { _ in URL(fileURLWithPath: "/项目") } ?? source
        let local = ratingSnapshot ?? manualRatings.mapValues(\.rating)
        let imported = importedRatings
        let exportedRatings = imported.merging(local) { _, value in value }

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                var originals: [Photo.ID: URL] = [:]
                var versions: [Photo.ID: FileStamp] = [:]
                for (directory, batch) in Dictionary(grouping: chosen, by: { $0.url.deletingLastPathComponent() }) {
                    let associations = try RatingSync.companionIndex(directory)
                    for photo in batch {
                        guard let item = associations[photo.name], !item.ambiguous,
                            item.full == nil || item.short == nil,
                            photo.stamp != nil, FileStamp(photo.url) == photo.stamp,
                            photo.url.resolvingSymlinksInPath().standardizedFileURL.path
                                == photo.url.standardizedFileURL.path
                        else {
                            throw CocoaError(
                                .fileReadUnknown,
                                userInfo: [NSLocalizedDescriptionKey: "\(photo.id) 已变化或 XMP 归属不明，请检查同名文件并重新扫描。"])
                        }
                        if let sidecar = item.first {
                            guard let version = FileStamp(sidecar) else { throw CocoaError(.fileReadUnknown) }
                            versions[photo.id] = version
                            originals[photo.id] = sidecar
                        }
                        let disk = autoreleasepool { PhotoRatingMetadata.readRating(for: photo, companions: item) }
                        guard disk == imported[photo.id] else {
                            throw CocoaError(
                                .fileReadUnknown,
                                userInfo: [NSLocalizedDescriptionKey: "\(photo.id) 的文件评分已经变化。请按 ⌘R 重新扫描，核对筛选结果后再导出。"])
                        }
                    }
                }
                return try PhotoLibrary.export(
                    chosen, from: displaySource, to: destination, folderLabel: folderLabel, ratings: exportedRatings,
                    sourceSidecars: originals, edited: Set(local.keys), versions: versions, embedJPEG: embedJPEG)
            }.value
            let exportPath = result.folder.resolvingSymlinksInPath().standardizedFileURL.path
            var exportedFolders = journal.exportedFolderPaths ?? []
            exportedFolders.insert(exportPath)
            journal.exportedFolderPaths = exportedFolders
            workflow.lastManifest = result.manifest
            workflow.failures = result.failures + result.ratingFailures
            for photo in chosen where result.verified.contains(photo.id) {
                workflow.delivered[photo.id] = photo.stamp
            }
            if rules.delivery != "全部" { refreshFilterSelection() }
            save()
            flushJournal()
            var lines = ["已复制 \(result.copiedCount) 张照片到「\(result.folder.lastPathComponent)」。"]
            if result.ratedCount > 0 {
                lines.append("已附带 \(result.ratedCount) 张照片的评分。")
            }
            if result.sidecarCount > 0 {
                lines.append("已附带 \(result.sidecarCount) 个 .xmp 文件，请与照片一起移动。")
            }
            if !result.failures.isEmpty {
                lines.append("\(result.failures.count) 张照片复制失败。")
                lines.append(contentsOf: result.failures.prefix(5))
                if result.failures.count > 5 { lines.append("…") }
            }
            if !result.ratingFailures.isEmpty {
                lines.append("\(result.ratingFailures.count) 张照片的 XMP 或评分写入失败。")
                lines.append(contentsOf: result.ratingFailures.prefix(5))
                if result.ratingFailures.count > 5 { lines.append("…") }
            }
            let title: String
            if !result.failures.isEmpty {
                title = "部分照片复制失败"
            } else if !result.ratingFailures.isEmpty {
                title = "部分 XMP 或评分写入失败"
            } else {
                title = "导出完成"
            }
            notice = Notice(title: title, message: lines.joined(separator: "\n"), folder: result.folder)
        } catch {
            workflow.failures = [error.localizedDescription]
            save()
            notice = Notice(title: "无法导出", message: error.localizedDescription)
        }
    }

    private func setStatuses(_ updates: [Photo.ID: PickStatus], trackPass: Bool = true) {
        if trackPass, let stage = workflow.stage {
            for (id, status) in updates where workflow.passes[stage]?.ids.contains(id) == true {
                if status == .pending {
                    workflow.passes[stage]?.skipped.remove(id)
                    workflow.passes[stage]?.completed.remove(id)
                } else {
                    workflow.passes[stage]?.completed.insert(id)
                    workflow.passes[stage]?.skipped.remove(id)
                }
            }
            invalidateLaterPasses(stage)
        }
        for (id, status) in updates {
            if let index = indices[id] {
                let old = marks[id] ?? .pending
                if let from = PhotoFilter(rawValue: old.rawValue), let to = PhotoFilter(rawValue: status.rawValue) {
                    counts[from, default: 0] -= 1
                    counts[to, default: 0] += 1
                }
                identities[id] = photos[index].stamp
            }
            marks[id] = status == .pending ? nil : status
        }
        guard filter != .all else { return }
        if updates.count == 1, let (id, next) = updates.first, next != filter.status, let row = position(id) {
            visiblePhotos.remove(at: row)
            gridSelection.remove(id)
            if gridAnchor == id { gridAnchor = nil }
            if referenceID == id || visiblePhotos.count < 2 { referenceID = nil }
            layoutRevision &+= 1
        } else {
            updateVisible()
        }
    }

    private func updateCounts() {
        var updated: [PhotoFilter: Int] = [.all: photos.count]
        for photo in photos {
            if let key = PhotoFilter(rawValue: status(photo).rawValue) {
                updated[key, default: 0] += 1
            }
        }
        counts = updated
        updateStarCounts()
    }
    private func updateStarCounts() {
        var counts: [PhotoRating: Int] = [:]
        for photo in photos { counts[rating(photo), default: 0] += 1 }
        starCounts = counts
    }

    private func updateVisible() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = subfolder
        if filter == .all && ratingFilter == .all && labelFilter == nil && term.isEmpty && folder == nil {
            visiblePhotos = photos
        } else {
            let required = filter.status
            visiblePhotos = photos.filter { photo in
                (required == nil || status(photo) == required) && ratingFilter.includes(rating(photo))
                    && (labelFilter == nil || labelFilter == label(photo))
                    && (folder == nil || photo.subfolder == folder)
                    && (term.isEmpty || photo.relativePath.localizedStandardContains(term)
                        || photo.camera?.localizedStandardContains(term) == true)
            }
        }
        if rules != CatalogFilter() || workflow.stage != nil {
            let pass = workflow.stage.flatMap { workflow.passes[$0] }
            visiblePhotos = visiblePhotos.filter { photo in
                (pass?.ids.contains(photo.id) ?? true)
                    && rules.accepts(
                        photo, pending: manualRatings[photo.id] != nil,
                        delivered: workflow.delivered[photo.id] != nil && workflow.delivered[photo.id] == photo.stamp,
                        fileRating: importedRatings[photo.id])
            }
        }
        if reversed { visiblePhotos.reverse() }
        layoutRevision &+= 1
        if let referenceID, position(referenceID) == nil || visiblePhotos.count < 2 { self.referenceID = nil }
        gridSelection = gridSelection.filter { position($0) != nil }
        if let gridAnchor, position(gridAnchor) == nil { self.gridAnchor = nil }
    }

    private func save(selectionOnly: Bool = false) {
        guard let folder else { return }
        let path = folder.path
        if let stage = workflow.stage, !incomplete {
            workflow.passes[stage]?.focus = selectedID
            workflow.passes[stage]?.reference = referenceID
            workflow.passes[stage]?.reversed = reversed
            journal.folders[path]?.workflow = workflow
        }
        if selectionOnly, journal.folders[path] != nil {
            journal.folders[path]?.workflow = workflow
            if let selectedID { journal.folders[path]?.selectedID = selectedID }
            persist()
            return
        }
        if !recoverable.isEmpty {
            recoverable = recoverable.filter {
                marks[$0.key] == nil && labels[$0.key] == nil && manualRatings[$0.key] == nil
            }
        }
        let previousSelection = journal.folders[path]?.selectedID
        let baselines = manualRatings.compactMapValues { $0.baseline?.rawValue }
        journal.folders[path] = FolderRecord(
            marks: marks, selectedID: selectedID ?? previousSelection,
            ratings: manualRatings.isEmpty ? nil : manualRatings.mapValues { $0.rating.rawValue },
            identities: identities, labels: labels.isEmpty ? nil : labels,
            ratingBaselines: baselines.isEmpty ? nil : baselines,
            absentRatings: Set(manualRatings.filter { $0.value.wasAbsent }.keys), workflow: workflow, review: session,
            recovery: recoverable.isEmpty ? nil : recoverable
        )
        journal.lastFolderPath = path
        persist()
    }

    private func persist() {
        guard canWriteJournal else { return }
        writer.schedule(journal) { [weak self] ok in
            self?.persistenceProblem = ok ? nil : "未能保存筛选进度。请检查本机存储空间和访问权限。"
        }
    }

    func flushJournal() { writer.flush() }

    private func archivePreviousRecord(_ folder: URL) {
        guard let record = journal.folders[folder.path] else { return }
        let url = backupRoot.appendingPathComponent("previous-\(UUID().uuidString).json")
        do {
            try PhotoJournal(lastFolderPath: folder.path, folders: [folder.path: record]).write(to: url)
        } catch {
            canWriteJournal = false
            persistenceProblem = "无法隔离旧记录，暂停写入本机进度。"
        }
    }

    func label(_ photo: Photo) -> ColorLabel { labels[photo.id] ?? .none }

    func chooseLabelFilter(_ value: ColorLabel?) {
        labelFilter = value
        refreshFilterSelection()
    }

    func setLabel(_ value: ColorLabel) {
        guard !loading, !reviewPresented, !ratingSyncPresented, !utilityPresented, let selectedID else { return }
        let previous = Dictionary(
            uniqueKeysWithValues: actionPhotos.filter { label($0) != value }.map { ($0.id, label($0)) })
        guard !previous.isEmpty else { return }
        remember(.labels(focusedID: selectedID, previous: previous))
        let index = selectionIndex ?? 0
        for key in previous.keys {
            labels[key] = value == .none ? nil : value
            if let index = indices[key] { identities[key] = photos[index].stamp }
        }
        if labelFilter != nil {
            updateVisible()
            repairSelection(near: index)
        }
        save()
    }

    func selectPairs() {
        guard mode == .grid, let selectedID else { return }
        var expanded = gridSelection.isEmpty ? Set([selectedID]) : gridSelection
        for key in expanded {
            if let mate = pairs[key], position(mate) != nil { expanded.insert(mate) }
        }
        gridSelection = expanded
    }

    func backups() async -> [BackupBatch] {
        guard let folder else { return [] }
        let root = backupRoot
        return await Task.detached { BackupRecord.batches(in: root, for: folder) }.value
    }

    func restoreBackup(_ batch: BackupBatch) async -> [String] {
        guard !incomplete, !offline, !readOnly, let folder, backupPresented, !writingRatings,
            batch.directory.deletingLastPathComponent().standardizedFileURL.path == backupRoot.standardizedFileURL.path
        else {
            return ["无法访问备份"]
        }
        writingRatings = true
        defer { writingRatings = false }
        let current = Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) })
        let root = backupRoot
        let (changed, failures) = await Task.detached {
            let batches = BackupRecord.batches(in: root, for: folder)
            let latest = batches.first { $0.directory == batch.directory }?.records ?? []
            var failed: [String] = []
            var restored: [Photo] = []
            var directories: [URL: [String: PhotoRatingMetadata.Companions]] = [:]
            let available = Dictionary(uniqueKeysWithValues: latest.map { ($0.id, $0) })
            for entry in batch.records {
                guard let record = available[entry.id] else {
                    failed.append(entry.photo)
                    continue
                }
                do {
                    guard let photo = current[record.photo] else { throw CocoaError(.fileNoSuchFile) }
                    if record.target != photo.name {
                        let directory = photo.url.deletingLastPathComponent()
                        if directories[directory] == nil {
                            directories[directory] = try RatingSync.companionIndex(directory)
                        }
                        guard let files = directories[directory]?[photo.name], !files.ambiguous,
                            files.first?.lastPathComponent == record.target
                        else { throw CocoaError(.fileReadUnknown) }
                    }
                    restored.append(try record.restore(in: batch.directory, folder: folder, current: photo))
                    record.reconnect(
                        in: batches, output: photo.url.deletingLastPathComponent().appendingPathComponent(record.target))
                } catch { failed.append(record.photo) }
            }
            return (restored, failed)
        }.value
        for photo in changed { identities[photo.id] = photo.stamp }
        if !changed.isEmpty {
            reviewResult = nil
            history.removeAll()
            future.removeAll()
            await open(folder, restoring: true)
            flushJournal()
        }
        return failures
    }

    private func directoryPanel(
        title: String,
        prompt: String,
        initialFolder: URL?,
        canCreateDirectories: Bool,
        exportPlan: ExportPlan? = nil, options: ExportOptions? = nil,
        completion: @escaping (URL) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.directoryURL = initialFolder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = canCreateDirectories
        panel.resolvesAliases = true
        if let exportPlan, let options {
            options.directory = initialFolder
            panel.delegate = options
            panel.accessoryView = NSHostingView(rootView: ExportAccessory(plan: exportPlan, options: options))
            panel.isAccessoryViewDisclosed = true
        }
        let didClose: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            completion(url)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: didClose)
        } else {
            panel.begin(completionHandler: didClose)
        }
    }
}

extension Workspace {
    var rejectsForReview: [Photo] {
        (bulkCount > 0 ? scopeSelection : visiblePhotos).filter { status($0) == .reject }
    }
    func pending(_ id: String) -> Bool { manualRatings[id] != nil }
    func waitForAnalysis() async { await analysisTask?.value }
    func createProject(name: String, roots: [URL]) async throws {
        let project = try Project(name: name, roots: roots)
        let key = storage.resolvingSymlinksInPath().appendingPathComponent("Projects").appendingPathComponent(
            UUID().uuidString
        ).standardizedFileURL
        if journal.projects == nil { journal.projects = [:] }
        journal.projects?[key.path] = project
        persist()
        studioPanel = nil
        await open(key)
    }

    func forgetProject(_ key: String) {
        guard projects[key] != nil, folder?.path != key else { return }
        journal.projects?[key] = nil
        journal.recent?.removeAll { $0 == key }
        persist()
    }

    func reconnect(_ index: Int, root: URL) async throws {
        guard let key = folder?.path, var project = currentProject, project.sources.indices.contains(index),
            let directory = offlineLocation
        else { throw StudioError("请先建立项目和离线校验记录。") }
        let replacement = root.resolvingSymlinksInPath().standardizedFileURL
        guard
            !project.sources.enumerated().contains(where: {
                $0.offset != index && FileProof.overlap($0.element, replacement)
            })
        else { throw StudioError("来源目录重复或互相包含。") }
        project.sources[index] = replacement
        project.volumes[index] = Project.volume(replacement)
        let updated = project
        let cache = cacheRoot
        let excluded = journal.exportedFolderPaths ?? []
        let checked = try await Task.detached {
            let old = try OfflineIndex.load(directory)
            let fresh = try updated.scan(cache: cache, excluding: excluded)
            guard !old.proofs.isEmpty else { throw StudioError("缺少原片校验记录。") }
            try old.verify(fresh)
            return (old.result, fresh)
        }.value
        guard folder?.path == key else { throw StudioError("项目已切换。") }
        let original = Dictionary(uniqueKeysWithValues: checked.0.photos.map { ($0.id, $0.stamp) })
        for photo in checked.1.photos {
            if let old = original[photo.id], let known = identities[photo.id], known == old {
                identities[photo.id] = photo.stamp
            }
        }
        journal.projects?[key] = project
        save()
        studioPanel = nil
        await open(URL(fileURLWithPath: key))
    }

    func prepareOffline(limit: Int) {
        guard let key = folder?.path, let directory = offlineLocation, !offline, !preparing, !photos.isEmpty else { return }
        journal.projects?[key]?.budgetMB = limit
        let scan = ScanResult(
            photos: photos, unreadableCount: unreadableCount, ratings: importedRatings, sidecars: [], folders: folderCounts)
        preparing = true
        prepared = 0
        offlineReport = ""
        preparation = Task {
            defer {
                preparing = false
                preparation = nil
            }
            let work = Task.detached(priority: .utility) {
                try await OfflineIndex.build(scan, directory: directory, limit: limit * 1_048_576) { n in
                    await self.progressOffline(n)
                }
            }
            do {
                let index = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                offlineReport = "已缓存 \(index.count) / \(scan.photos.count) 张，未缓存的原片离线时不可预览。"
                persist()
            } catch { offlineReport = "未完成，重新开始将复用已缓存预览。\(error.localizedDescription)" }
        }
    }
    private func progressOffline(_ n: Int) { prepared = n }
    func deleteOffline() throws {
        guard !preparing, !offline, let url = offlineLocation,
            url.deletingLastPathComponent().standardizedFileURL.path
                == storage.appendingPathComponent("Offline").standardizedFileURL.path
        else { throw StudioError("请先连接原片。") }
        try FileManager.default.removeItem(at: url)
        offlineReport = "已移除本项目的离线预览与定位索引。"
    }
    func useRules(_ value: CatalogFilter, name: String = "") {
        rules = value
        if !name.isEmpty {
            workflow.albums.append(
                Album(
                    name: name, rules: value, query: query, status: filter, stars: ratingFilter, color: labelFilter,
                    directory: subfolder))
        }
        refreshFilterSelection()
        save()
    }
    func useAlbum(_ album: Album) {
        workflow.stage = nil
        query = album.query
        filter = album.status
        ratingFilter = album.stars
        labelFilter = album.color
        subfolder = album.directory
        useRules(album.rules)
    }
    func removeAlbum(_ id: UUID) {
        workflow.albums.removeAll { $0.id == id }
        save()
    }
    func beginPass(_ stage: String) {
        guard !visiblePhotos.isEmpty else { return }
        let ids = Set(visiblePhotos.map(\.id))
        if let index = Workflow.stages.firstIndex(of: stage) {
            for later in Workflow.stages.dropFirst(index + 1) { workflow.passes[later]?.outdated = true }
        }
        workflow.passes[stage] = SelectionPass(ids: ids, reversed: reversed, reference: referenceID, focus: selectedID)
        resumePass(stage)
    }
    func resumePass(_ stage: String) {
        guard let round = workflow.passes[stage] else { return }
        clearFilters()
        workflow.stage = stage
        reversed = round.reversed
        updateVisible()
        selectedID = round.focus.flatMap { isVisible($0) ? $0 : nil } ?? visiblePhotos.first?.id
        referenceID = round.reference.flatMap { isVisible($0) && selectedID != $0 ? $0 : nil }
        if referenceID != nil { mode = .preview }
        save()
    }
    func advancePass(skip: Bool) {
        guard let stage = workflow.stage, let id = selectedID else { return }
        if let index = indices[id] { identities[id] = photos[index].stamp }
        if skip {
            workflow.passes[stage]?.skipped.insert(id)
            workflow.passes[stage]?.completed.remove(id)
        } else {
            workflow.passes[stage]?.completed.insert(id)
            workflow.passes[stage]?.skipped.remove(id)
        }
        if let round = workflow.passes[stage] {
            let candidates = visiblePhotos.filter { !round.completed.contains($0.id) && !round.skipped.contains($0.id) }
            if let next = candidates.first(where: { (position($0.id) ?? 0) > (selectionIndex ?? 0) }) ?? candidates.first {
                select(next.id)
            }
        }
        save()
    }
    func showSkipped() {
        guard let stage = workflow.stage, let round = workflow.passes[stage],
            let photo = visiblePhotos.first(where: { round.skipped.contains($0.id) })
        else { return }
        select(photo.id)
    }
}
