import SwiftUI

struct PhotoLine: Identifiable, Sendable {
    let range: Range<Int>
    let height: CGFloat
    var id: Int { range.lowerBound }

    // Follow the center of the visible tile rather than assuming a fixed column count.
    static func verticalTarget(_ index:Int, offset:Int, photos:[Photo], rows:[PhotoLine]) -> Int? {
        guard let i = rows.firstIndex(where:{ $0.range.contains(index) }), rows.indices.contains(i+offset) else { return nil }
        func centers(_ row:PhotoLine) -> [(Int,Double)] {
            var edge = 0.0
            return row.range.map { item in
                let width = row.height * photos[item].aspect
                defer { edge += width + 4 }
                return (item,edge + width/2)
            }
        }
        guard let x = centers(rows[i]).first(where:{ $0.0 == index })?.1 else { return nil }
        return centers(rows[i+offset]).min { abs($0.1 - x) < abs($1.1 - x) }?.0
    }

    static func layout(_ photos: [Photo], width: CGFloat, target: CGFloat) -> [PhotoLine] {
        var rows: [PhotoLine] = []
        var start = 0
        var sum: CGFloat = 0
        let width = max(1, width)
        func append(_ end: Int, last: Bool) {
            let height = max(1, (width - CGFloat(end - start - 1) * 4) / sum)
            rows.append(PhotoLine(range: start..<end, height: last ? min(target, height) : height))
            start = end
            sum = 0
        }
        for (index, photo) in photos.enumerated() {
            if index > start && (sum + 0.53 * photo.aspect) * target > width { append(index, last: false) }
            sum += photo.aspect
        }
        if start < photos.count { append(photos.count, last: true) }
        return rows
    }
}

struct PhotoWall: View {
    let workspace: Workspace
    let target: CGFloat
    var body: some View {
        GeometryReader { geo in
            WallRows(workspace: workspace, revision: workspace.layoutRevision, width: geo.size.width, target: target)
                .equatable()
        }
    }
}

private struct WallRows: View, Equatable {
    let workspace: Workspace
    let revision: Int
    let width: CGFloat
    let target: CGFloat

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision && lhs.width == rhs.width && lhs.target == rhs.target && lhs.workspace === rhs.workspace
    }

    var body: some View {
        let photos = workspace.visiblePhotos
        let rows = PhotoLine.layout(photos, width: width - 8, target: target)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { row in
                        HStack(spacing: 4) {
                            ForEach(photos[row.range]) { photo in
                                WallTile(photo: photo, workspace: workspace, grid: true, height: row.height)
                                    .frame(width: row.height * photo.aspect)
                            }
                        }.id(row.id)
                    }
                }.padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .onReceive(workspace.keys.row) { movement in
                guard let i = PhotoLine.verticalTarget(workspace.selectionIndex ?? 0,offset:movement.offset,photos:photos,rows:rows)
                else { return }
                workspace.selectInGrid(photos[i].id,extending:movement.extending,toggling:false)
            }
            .onChange(of: workspace.selectionIndex, initial: true) { _, index in
                if let index, let row = rows.first(where: { $0.range.contains(index) }) { proxy.scrollTo(row.id) }
            }
        }
    }
}

struct Filmstrip: View {
    let workspace: Workspace
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 4) {
                    ForEach(workspace.visiblePhotos) { photo in
                        WallTile(photo: photo, workspace: workspace, grid: false, height: 74)
                            .frame(width: 116).id(photo.id)
                    }
                }.padding(.horizontal, 8)
            }
            .scrollIndicators(.hidden)
            .frame(height: 114)
            .onChange(of: workspace.selectedID, initial: true) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }.background(Palette.window)
    }
}

private struct WallTile: View {
    let photo: Photo
    let workspace: Workspace
    let grid: Bool
    let height: CGFloat

    var body: some View {
        let selected = grid && !workspace.gridSelection.isEmpty
            ? workspace.gridSelection.contains(photo.id) : workspace.selectedID == photo.id
        let status = workspace.status(photo)
        let reviewed = status == .pending && workspace.isReviewed(photo)
        let rating = workspace.rating(photo)
        let label = workspace.label(photo)
        Button {
            if grid {
                let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                workspace.selectInGrid(photo.id, extending: flags.contains(.shift), toggling: flags.contains(.command))
            } else { workspace.select(photo.id) }
        } label: {
            VStack(spacing: 4) {
                if !grid {
                    Text(photo.name).font(.system(size: 10)).foregroundStyle(Palette.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Thumbnail(photo: photo, height: height, pixels: grid ? (height > 214 ? 1280 : 768) : 360)
                    .opacity(status == .reject ? 0.42 : 1)
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 3) {
                            if label != .none { Circle().fill(label.tint).frame(width: 9, height: 9) }
                            if rating == .rejected { Text("−1") } else if rating != .unrated { Text(String(repeating: "★", count: rating.rawValue)) }
                            if status != .pending { Image(systemName: status == .keep ? "flag.fill" : "flag.slash") }
                            else if reviewed { Image(systemName: "checkmark.circle") }
                            if workspace.pairs[photo.id] != nil { Image(systemName: "link") }
                        }
                        .lineLimit(1).minimumScaleFactor(0.65).font(.system(size: grid ? 12 : 9))
                        .foregroundStyle(.white).shadow(color: .black, radius: 2).padding(grid ? 8 : 4)
                    }
                    .overlay(alignment: .topLeading) {
                        if workspace.referenceID == photo.id || (selected && workspace.bulkCount > 1) {
                            Image(systemName: grid ? "checkmark.circle.fill" : "pin.fill")
                                .foregroundStyle(.white).shadow(radius: 2).padding(7)
                        }
                    }
                    .overlay { if selected { Rectangle().strokeBorder(.white, lineWidth: 2) } }
            }.padding(grid ? 0 : 5).background(!grid && selected ? Palette.surface : Palette.window)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard grid, NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty else { return }
            workspace.select(photo.id)
            workspace.mode = .preview
        })
        .accessibilityLabel("\(photo.name)，\(reviewed ? "已审阅" : status.title)，\(rating.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(grid ? "\(photo.relativePath) · ⌘ 多选 · ⇧ 连选" : photo.relativePath)
        .contextMenu {
            if grid {
                Button(selected ? "移出选择" : "加入多选") { workspace.selectInGrid(photo.id, extending: false, toggling: true) }
                Button("补选可见配对照片", action: workspace.selectPairs).disabled(workspace.pairs.isEmpty)
                Button("全选当前列表", action: workspace.selectAllInGrid)
                Button("以此图为参考对比") { workspace.select(photo.id); workspace.compare() }
                    .disabled(workspace.visiblePhotos.count < 2)
            }
            Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([photo.url]) }.disabled(workspace.offline)
        }
    }
}
