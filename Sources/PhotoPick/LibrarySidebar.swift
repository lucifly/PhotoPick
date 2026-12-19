import SwiftUI

struct LibrarySidebar: View {
    let workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    Menu { StudioActions(workspace:workspace) } label: {
                        Label("项目与工具", systemImage:"square.stack.3d.up").frame(maxWidth:.infinity,alignment:.leading)
                    }.menuStyle(.borderlessButton).padding(.horizontal,10).frame(height:36)
                    heading("我的照片")
                    ForEach(PhotoFilter.allCases) { filter in
                        item(workspace.filterTitle(filter), icon: symbol(filter), count: workspace.count(filter), active: workspace.filter == filter) {
                            if filter == .all { workspace.showAllPhotos() }
                            else { workspace.chooseFilter(filter) }
                        }
                    }
                    heading("按评分筛选")
                    ForEach([RatingFilter.atLeast(.four), .exact(.five), .unrated], id: \.self) { filter in
                        let count = workspace.starCounts.reduce(0) { $0 + (filter.includes($1.key) ? $1.value : 0) }
                        item(filter.title, icon: filter == .unrated ? "circle.dashed" : "star", count: count, active: workspace.ratingFilter == filter) {
                            workspace.chooseRatingFilter(workspace.ratingFilter == filter ? .all : filter)
                        }
                    }
                    Menu {
                        FilterMenu(workspace: workspace)
                    } label: {
                        Label("更多筛选", systemImage: "line.3.horizontal.decrease").frame(maxWidth: .infinity, alignment: .leading)
                    }.menuStyle(.borderlessButton).padding(.horizontal, 10).frame(height: 30)
                    if !workspace.recent.isEmpty {
                        Menu("最近打开") {
                            ForEach(workspace.recent, id: \.self) { path in
                                Button(workspace.projects[path]?.name ?? path) { Task { await workspace.open(URL(fileURLWithPath: path)) } }
                            }
                        }.menuStyle(.borderlessButton).padding(.horizontal, 9).frame(height: 30)
                    }
                    heading("文件夹")
                    if workspace.folder != nil {
                        item(workspace.locationTitle, icon: "folder.fill", count: workspace.count(.all), active: workspace.subfolder == nil) {
                            workspace.chooseFolderFilter(nil)
                        }
                        if workspace.folderCounts.count > 1 || workspace.folderCounts[""] == nil {
                            ForEach(workspace.folderCounts.keys.sorted(), id: \.self) { path in
                                item(path.isEmpty ? "仅根目录" : path, icon: "folder", count: workspace.folderCounts[path], active: workspace.subfolder == path) {
                                    workspace.chooseFolderFilter(workspace.subfolder == path ? nil : path)
                                }.padding(.leading, 9)
                            }
                        }
                    }
                    item("打开文件夹…", icon: "folder.badge.plus", action: workspace.chooseFolder)
                    heading("自动审阅")
                    ForEach(ReviewKind.allCases) { kind in
                        let unit = kind.singlePhoto ? "张" : "组"
                        let suffix = workspace.reviewResult.map { " · \($0[kind].count) \(unit)" } ?? ""
                        item(kind.title + suffix, icon: kind.symbol) {
                            if workspace.reviewResult != nil { workspace.showAnalysis(kind) }
                            else { workspace.startReview(workspace.suggestedScope, kind: kind) }
                        }.disabled(!workspace.canReview || workspace.visiblePhotos.isEmpty)
                            .help("审阅当前筛选的 \(workspace.visiblePhotos.count) 张照片")
                    }
                    if !workspace.recoverable.isEmpty {
                        item("核对旧进度", icon: "clock.arrow.circlepath", count: workspace.recoverable.count) {
                            workspace.recoveryPresented = true
                        }
                    }
                }.padding(.horizontal, 8).padding(.bottom, 10)
            }
            let total = workspace.count(.all)
            let done = total - workspace.count(.pending)
            VStack(spacing: 6) {
                HStack { Text(workspace.workflow.stage.map { $0 + "进度" } ?? "选片进度"); Spacer(); Text("\(done) / \(total)") }
                    .foregroundStyle(Palette.secondary).font(.caption).monospacedDigit()
                ProgressView(value: Double(done), total: Double(max(1, total))).tint(Palette.accent)
            }.padding(15)
        }.background(Palette.panel)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold))
            .padding(.leading, 9).padding(.top, 17).padding(.bottom, 6)
    }
    private func symbol(_ filter: PhotoFilter) -> String {
        switch filter {
        case .keep: "flag"
        case .reject: "flag.slash"
        default: filter.symbol
        }
    }
    private func item(_ name: String, icon: String, count: Int? = nil, active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon).frame(width: 16)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if let count { Text("\(count)").monospacedDigit().foregroundStyle(Palette.secondary) }
            }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).font(.system(size: 12))
            .background(active ? Palette.window : .clear, in: RoundedRectangle(cornerRadius: 4))
            .help(name)
    }
}

struct FilterMenu: View {
    let workspace: Workspace
    var body: some View {
        Button("清除全部筛选", action: workspace.showAllPhotos)
        if workspace.workflow.stage != nil {
            Button("退出分轮选片", action: workspace.clearFilters)
        }
        Picker("评分", selection: Binding(get: { workspace.ratingFilter }, set: workspace.chooseRatingFilter)) {
            Text("全部评分").tag(RatingFilter.all)
            Text("未评分").tag(RatingFilter.unrated)
            ForEach(PhotoRating.stars, id: \.self) { value in
                Text(value.title).tag(RatingFilter.exact(value))
                Text("\(value.title)及以上").tag(RatingFilter.atLeast(value))
            }
        }.pickerStyle(.menu)
        Picker("颜色", selection: Binding(get: { workspace.labelFilter }, set: workspace.chooseLabelFilter)) {
            Text("全部颜色").tag(nil as ColorLabel?)
            ForEach(ColorLabel.allCases) { value in Text(value.title).tag(Optional(value)) }
        }.pickerStyle(.menu)
        Divider()
        Toggle("联动 RAW 与 JPEG（含筛选外配对）", isOn: Binding(get: { workspace.linkPairs }, set: { workspace.linkPairs = $0 }))
            .disabled(workspace.pairs.isEmpty)
    }
}
