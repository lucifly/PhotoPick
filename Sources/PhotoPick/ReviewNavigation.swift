import Foundation

enum PairChoice: String, CaseIterable, Codable {
    case keep = "k"
    case reject = "x"

    var mark: PickStatus { self == .keep ? .keep : .reject }
    var title: String { "两张都" + mark.title }
    var shortcut: String { "⇧" + rawValue.uppercased() }
}

struct ReviewCursor: Codable {
    let kind: ReviewKind?
    let groupID: Photo.ID?
    let signature: String?
    var finishGroup = false

    init(kind: ReviewKind? = nil, group: ReviewGroup? = nil) {
        self.kind = kind
        groupID = group?.id
        if let kind, kind.usesComparison { signature = group?.signature(kind) }
        else { signature = nil }
    }
    var focusedID: Photo.ID?
    var keeperID: Photo.ID?
    var pairChoice: PairChoice?
    var singleChoice: PickStatus?
    var enlarged = false
}

extension ReviewKind {
    var singlePhoto: Bool { self == .blur || self == .portrait || self == .exposure }
}

extension ReviewGroup {
    var referencePhoto: Photo { photos.first { $0.id == recommendedID } ?? photos[0] }
}

// The original group stays intact for progress, resuming and undo. Derive the
// visible pair from its pending photos so an undo restores the same two panes.
struct ReviewStep {
    let group: ReviewGroup
    let pendingCount: Int
    let continuing: Bool
    let single: Bool
    let reference: Photo?
    let candidates: [Photo]
    let candidate: Photo
    let pairOnly: Bool

    let carriesWinner: Bool
    let hasLeader: Bool

    init(group: ReviewGroup, kind: ReviewKind, cursor: ReviewCursor, leaderID: Photo.ID?, status: (Photo) -> PickStatus) {
        self.group = group
        let pending = group.photos.filter { status($0) == .pending }
        pendingCount = pending.count
        continuing = kind.usesComparison && !pending.isEmpty && pending.count < group.photos.count
        let items = continuing ? pending : group.photos
        single = kind.singlePhoto || (kind.usesComparison && items.count == 1)
        let leader = pending.first { $0.id == leaderID }
        hasLeader = leader != nil
        let fallback = pending.isEmpty ? items.first { status($0) == .keep } : nil
        let left = kind.usesComparison && !single
            ? (leader ?? fallback ?? items.first { $0.id == group.recommendedID } ?? items[0]) : nil
        reference = left
        candidates = left.map { fixed in items.filter { $0.id != fixed.id } } ?? items
        let target = cursor.focusedID ?? (kind.usesComparison ? nil : group.recommendedID)
        candidate = candidates.first { $0.id == target } ?? candidates[0]
        pairOnly = left != nil && !cursor.finishGroup
        carriesWinner = pairOnly && cursor.pairChoice == nil && pending.count > 2
    }
}

extension Workspace {
    var currentKind: ReviewKind { reviewCursor.kind ?? reviewKind ?? reviewResult?.firstKind ?? .similar }
    var currentGroups: [ReviewGroup] { reviewResult?[currentKind] ?? [] }
    var currentGroupIndex: Int { currentGroups.firstIndex { $0.id == reviewCursor.groupID } ?? 0 }
    var currentGroup: ReviewGroup? {
        let groups = currentGroups
        guard !groups.isEmpty else { return nil }
        let group = groups[currentGroupIndex]
        guard currentKind.usesComparison, let result = reviewResult else { return group }
        return result.ranked(group, style: shootingStyle)
    }
    var reviewStep: ReviewStep? {
        guard let group = currentGroup, !group.photos.isEmpty else { return nil }
        let leader = reviewCursor.signature.flatMap { session.leaders?[$0] }
        return ReviewStep(group: group, kind: currentKind, cursor: reviewCursor, leaderID: leader, status: status)
    }
    var currentCandidate: Photo? { reviewStep?.candidate }
    var currentKeeper: Photo? {
        guard let step = reviewStep else { return nil }
        return keeper(for: step)
    }
    func keeper(for step: ReviewStep) -> Photo? {
        guard reviewCursor.pairChoice == nil, !step.single, step.pendingCount > 0 else { return nil }
        if let left = step.reference {
            return reviewCursor.keeperID == step.candidate.id ? step.candidate : left
        }
        let eligible = step.group.photos.filter { status($0) != .reject }
        return eligible.first { $0.id == (reviewCursor.keeperID ?? step.group.recommendedID) }
            ?? eligible.first { status($0) == .keep } ?? eligible.first
    }

    func prepareReviewCursor() {
        guard reviewPresented, let result = reviewResult else { return }
        let previous = session.activeKind.flatMap { result[$0].isEmpty ? nil : $0 }
        let kind = reviewKind ?? previous ?? result.firstKind
        let entry = preferredGroup(for: kind)
        reviewCursor = ReviewCursor(kind: kind, group: entry)
        if let key = reviewCursor.signature, key == session.lastPairKey {
            reviewCursor.focusedID = session.lastCandidate
        }
    }

    func preferredGroup(for kind: ReviewKind) -> ReviewGroup? {
        guard let groups = reviewResult?[kind] else { return nil }
        let cursor = session.activeKind == kind ? session.cursor : session.similarityCursors?[kind.rawValue]
        if let cursor, let previous = groups.first(where: { $0.id == cursor }),
           decision(previous, kind: kind) != "已审" { return previous }
        return groups.first { decision($0, kind: kind) == nil } ?? groups.first
    }

    func selectCategory(_ kind: ReviewKind) {
        guard kind != currentKind else { return }
        chooseReviewGroup(preferredGroup(for: kind), kind: kind)
    }

    func chooseReviewGroup(_ entry: ReviewGroup?, kind: ReviewKind? = nil) {
        let category = kind ?? currentKind
        reviewCursor = ReviewCursor(kind: category, group: entry)
        saveReview(entry, kind: category)
    }

    func moveReviewGroup(_ offset: Int) {
        let index = currentGroupIndex + offset
        if currentGroups.indices.contains(index) { chooseReviewGroup(currentGroups[index]) }
    }
    func moveCategory(_ offset: Int) {
        guard let result = reviewResult, abs(offset) == 1 else { return }
        let all = ReviewKind.allCases
        guard let start = all.firstIndex(of: currentKind) else { return }
        for step in 1..<all.count {
            let kind = all[(start + step * offset + all.count) % all.count]
            if !result[kind].isEmpty {
                selectCategory(kind)
                return
            }
        }
    }

    func moveUnreviewed(_ offset: Int) {
        guard offset == -1 || offset == 1 else { return }
        let groups = currentGroups
        var index = currentGroupIndex + offset
        while groups.indices.contains(index) {
            if decision(groups[index], kind: currentKind) == nil {
                chooseReviewGroup(groups[index])
                return
            }
            index += offset
        }
    }
    func moveCandidate(_ offset: Int) {
        guard let step = reviewStep else { return }
        let items = step.candidates
        guard items.count > 1, let index = items.firstIndex(where: { $0.id == step.candidate.id }) else { return }
        focusCandidate(items[(index + offset + items.count) % items.count])
    }
    func focusCandidate(_ photo: Photo) {
        guard let step = reviewStep, step.candidates.contains(where: { $0.id == photo.id }) else { return }
        if step.candidate.id != photo.id {
            reviewCursor.pairChoice = nil
            reviewCursor.finishGroup = false
            if step.reference != nil { reviewCursor.keeperID = nil }
        }
        reviewCursor.focusedID = photo.id
        reviewCursor.enlarged = false
    }
    func chooseKeeper(_ photo: Photo) {
        guard let step = reviewStep, !step.single, step.pendingCount > 0, status(photo) != .reject else { return }
        if step.reference != nil {
            guard photo.id == step.candidate.id || photo.id == step.reference?.id else { return }
        } else {
            guard step.group.photos.contains(where: { $0.id == photo.id }) else { return }
        }
        reviewCursor.pairChoice = nil
        reviewCursor.keeperID = photo.id
    }

    func reviewPairMarks(_ choice: PairChoice) -> [Photo.ID: PickStatus] {
        guard let step = reviewStep, let left = step.reference, step.pendingCount >= 2 else { return [:] }
        return [left.id: choice.mark, step.candidate.id: choice.mark]
    }

    func toggleGroupFinish() {
        guard reviewPresented, !utilityPresented, reviewWarning == nil, let step = reviewStep,
            step.reference != nil, step.pendingCount > 2, reviewCursor.pairChoice == nil else { return }
        reviewCursor.finishGroup.toggle()
    }

    // A provisional winner stays pending so it can still lose a later round.
    // Only the last round or explicit whole-group choice commits a keeper.
    func reviewProposal(for step: ReviewStep, singleChoice: PickStatus? = nil) -> [Photo.ID: PickStatus] {
        guard step.pendingCount > 0 else { return [:] }
        if step.single {
            guard let choice = singleChoice ?? reviewCursor.singleChoice, choice != .pending else { return [:] }
            return [step.candidate.id: choice]
        }
        if let pair = reviewCursor.pairChoice { return reviewPairMarks(pair) }
        guard let keeper = keeper(for: step) else { return [:] }
        if step.pairOnly, let left = step.reference {
            let loser = keeper.id == left.id ? step.candidate : left
            if step.carriesWinner { return [loser.id: .reject] }
            return [keeper.id: .keep, loser.id: .reject]
        }
        return step.group.proposedMarks(keeping: keeper.id, status: status)
    }

    func stageReviewPair(_ choice: PairChoice) {
        guard reviewPresented, currentKind.usesComparison, !utilityPresented, !ratingSyncPresented,
            reviewWarning == nil, reviewStep?.reference != nil else { return }
        guard !reviewPairMarks(choice).isEmpty else {
            reviewWarning = "这两张照片已有标记。自动审阅不会覆盖已有标记，请先撤销或在主窗口修改。"
            return
        }
        reviewCursor.finishGroup = false
        reviewCursor.pairChoice = choice
    }
    func stageSingle(_ choice: PickStatus) {
        guard let step = reviewStep, step.single, status(step.candidate) == .pending else { return }
        reviewCursor.singleChoice = reviewCursor.singleChoice == choice ? nil : choice
    }
    func skipReview() {
        guard let group = currentGroup else { return }
        saveReview(group, kind: currentKind, as: "跳过")
        reviewCursor.singleChoice = nil
        reviewCursor.pairChoice = nil
        reviewCursor.finishGroup = false
        moveReviewGroup(1)
    }
    func flagReview() {
        guard let group = currentGroup else { return }
        toggleReviewFlag(group, kind: currentKind)
    }

    // Mouse and keyboard confirmations share the same frozen group and file checks.
    func confirmReview(singleChoice: PickStatus? = nil, advance: Bool = true) {
        guard reviewPresented, reviewWarning == nil, !utilityPresented, !ratingSyncPresented,
            let step = reviewStep else { return }
        if step.pendingCount == 0 {
            if advance { moveReviewGroup(1) }
            return
        }
        guard pairCanCommit else { return }
        let changes = reviewProposal(for: step, singleChoice: singleChoice)
        guard !changes.isEmpty else { return }
        // Validate both panes even when only the loser receives a mark.
        var ids = Set(changes.keys)
        if let left = step.reference {
            ids.formUnion([left.id, step.candidate.id])
        } else if !step.single {
            ids.formUnion(step.group.photos.map(\.id))
        }
        guard ids.isSubset(of: reviewIDs), validate(ids) else {
            reviewWarning = "本组文件已变化，请重新扫描。"
            return
        }
        let focus = keeper(for: step)?.id ?? step.candidate.id
        let nextLeader = step.carriesWinner ? focus : nil
        guard applyReviewMarks(changes, focusedID: focus, nextLeader: nextLeader) > 0 else { return }
        reviewCursor = ReviewCursor(kind: currentKind, group: step.group)
        if currentKind.usesComparison && step.group.photos.contains(where: { status($0) == .pending }) {
            saveReview(step.group, kind: currentKind)
            return
        }
        if advance { moveReviewGroup(1) }
    }

    func openReviewShortcut() {
        guard canReview else { return }
        if reviewResult != nil {
            showAnalysis()
            return
        }
        if analysisPhase != .idle && !reviewIDs.isEmpty {
            reviewPresented = true
        } else {
            presentReview()
        }
    }
    @discardableResult
    func handleReviewKey(_ key: SheetKey) -> Bool {
        guard reviewPresented, !utilityPresented, reviewWarning == nil, !ratingSyncPresented else { return false }
        if key == .escape {
            reviewPresented = false
            return true
        }
        if key == .undo {
            undo()
            return true
        }
        if key == .character("[") || key == .character("]") {
            moveCategory(key == .character("[") ? -1 : 1)
            return true
        }
        guard let step = reviewStep else {
            return key == .confirm || key == .space
        }
        let group = step.group
        let photo = step.candidate
        switch key {
        case .pending(let offset): moveUnreviewed(offset)
        case .character("f") where step.reference != nil: keys.review.focusFace.send(())
        case .character("\u{60}") where step.reference != nil:
            if pairCanCommit { swappingPreview = true }
        case .character(","), .character("."): keys.review.face.send(key == .character(",") ? -1 : 1)
        case .zoom, .character("z"):
            let command: ZoomKey
            if case .zoom(let value) = key { command = value } else { command = .toggle }
            if step.reference != nil {
                keys.review.zoom.send(command)
            } else {
                switch command {
                case .fit, .decrease: reviewCursor.enlarged = false
                case .increase, .actual: reviewCursor.enlarged = true
                case .toggle: reviewCursor.enlarged.toggle()
                case .pan: return false
                }
            }
        case .rating(let stars):
            guard reviewIDs.contains(photo.id), validate([photo.id]) else {
                reviewWarning = "该照片已变化，请重新扫描。"
                return true
            }
            rate(stars, for: photo)
        case .shifted("return") where step.reference != nil: toggleGroupFinish()
        case .shifted(let letter) where step.reference != nil:
            guard let choice = PairChoice(rawValue: letter) else { return false }
            stageReviewPair(choice)
        case .character("1"), .character("2"):
            guard pairCanCommit else { return true }
            guard let left = step.reference, step.pendingCount >= 2 else { return false }
            // A direct pick always resolves just this duel, even from a group or pair preview.
            reviewCursor.finishGroup = false
            chooseKeeper(key == .character("1") ? left : photo)
            confirmReview()
        case .confirm: confirmReview()
        case .left: moveCandidate(-1)
        case .right: moveCandidate(1)
        case .up: moveReviewGroup(-1)
        case .down: moveReviewGroup(1)
        case .space:
            if step.single { stageSingle(.keep) } else { chooseKeeper(photo) }
        case .character("x") where step.single: stageSingle(.reject)
        case .character("p") where !step.single: chooseKeeper(step.reference ?? group.referencePhoto)
        case .character("s"): skipReview()
        case .character("r"): flagReview()
        case .character("m"):
            if group.photos.count > 1 { presentSurvey(group.photos) }
        default: return false
        }
        return true
    }
}
