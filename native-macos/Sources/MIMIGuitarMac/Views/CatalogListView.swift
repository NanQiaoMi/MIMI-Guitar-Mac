import MIMICore
import SwiftUI

private enum CatalogBrowseMode: String, CaseIterable, Identifiable {
    case gallery, list, folio
    var id: String { rawValue }
    var title: String {
        switch self { case .gallery: return "画廊"; case .list: return "列表"; case .folio: return "展卷" }
    }
    var symbol: String {
        switch self { case .gallery: return "square.grid.2x2"; case .list: return "list.bullet"; case .folio: return "books.vertical" }
    }
}

struct CatalogListView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("mimi.catalog.browseMode") private var browseMode = CatalogBrowseMode.list.rawValue
    @AppStorage("mimi.catalog.previewSeconds") private var previewSeconds = 30
    var isSearchResults = false

    private var mode: CatalogBrowseMode { CatalogBrowseMode(rawValue: browseMode) ?? .list }
    private var categories: [(String, CatalogCategory)] {
        [("全部", .all), ("吉他谱", .guitar), ("尤克里里", .ukulele)]
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 24) {
            filterPaper
            HStack(alignment: .firstTextBaseline) {
                Text(model.isLoading && model.totalMatches == 0 ? "正在检索本地曲库…" : "共找到 \(model.totalMatches.formatted()) 份曲谱")
                    .font(MIMITheme.bodyFont(size: 12))
                    .foregroundStyle(MIMIPalette.muted)
                Spacer()
                if model.isLoading { ProgressView().controlSize(.small) }
                CatalogPreviewLengthMenu()
                Text("第 \(model.catalogPage) / \(model.catalogPageCount) 页")
                    .font(.system(size: MIMITypeSize.body).monospacedDigit())
                    .foregroundStyle(MIMIPalette.muted)
            }
            if let message = model.bootstrapMessage {
                WorkspaceUnavailableView(title: "本地曲库暂不可用", message: message)
                    .frame(minHeight: 320)
            } else if !model.loadMessage.isNilOrEmpty {
                loadError
            } else if model.items.isEmpty && !model.isLoading {
                emptyState
            } else {
                contentForMode
            }
            if model.catalogPageCount > 1 { pageNavigation }
        }
        .onChange(of: model.searchText) { _ in model.searchDidChange() }
        .onChange(of: model.searchField) { _ in model.filterDidChange() }
        .onChange(of: model.sort) { _ in model.sortDidChange() }
        .onChange(of: model.difficultyFilter) { _ in model.filterDidChange() }
        .onChange(of: model.styleFilter) { _ in model.filterDidChange() }
        .onChange(of: model.sheetFormFilter) { _ in model.filterDidChange() }
        .onChange(of: model.keyFilter) { _ in model.filterDidChange() }
        .onChange(of: model.tuningFilter) { _ in model.filterDidChange() }
        .onChange(of: browseMode) { _ in model.selectedItemID = nil }
    }

    private var filterPaper: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text(isSearchResults ? "搜索结果" : "曲库")
                    .font(MIMITheme.displayFont(size: MIMITypeSize.title, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(categories.enumerated()), id: \.offset) { _, row in
                    Button(row.0) { model.selectCatalogCategory(row.1) }
                        .buttonStyle(UnderlineTabStyle(isSelected: isSelected(row.1)))
                }
                Spacer(minLength: 8)
                searchField
            }
            HStack(spacing: 18) {
                filterMenu(title: difficultyTitle, options: [("全部难度", nil), ("零基础", 1), ("初级", 2), ("中级", 3), ("高级", 4), ("专业", 5)], selection: model.difficultyFilter) { model.difficultyFilter = $0 }
                filterMenu(title: formTitle, options: [("全部谱型", nil), ("弹唱谱", 1), ("指弹谱", 2), ("和弦谱", 3), ("六线谱（版式 4）", 4), ("六线谱（版式 7）", 7)], selection: model.sheetFormFilter) { model.sheetFormFilter = $0 }
                filterMenu(title: styleTitle, options: [("全部类型", nil), ("流行", 101), ("摇滚", 102), ("民谣", 103), ("配乐", 105), ("乡村", 107), ("金属", 109)], selection: model.styleFilter) { model.styleFilter = $0 }
                filterMenu(title: model.keyFilter.map { "\($0) 调" } ?? "全部调性", options: [("全部调性", nil)] + ["C", "C#", "D", "Db", "E", "Eb", "F", "F#", "G", "G#", "A", "Ab", "B", "Bb"].map { ($0, $0) }, selection: model.keyFilter) { model.keyFilter = $0 }
                filterMenu(title: model.tuningFilter ?? "全部调弦", options: [("全部调弦", nil)] + ["Standard", "Half-Step Down", "Drop D", "Open G", "DADGAD", "Open D"].map { ($0, $0) }, selection: model.tuningFilter) { model.tuningFilter = $0 }
                if hasActiveFilters { QuietButton(title: "清除筛选", action: resetFilters) }
                Spacer(minLength: 8)
                filterMenu(title: "按\(sortTitle(model.sort))", options: [CatalogSort.popular, .newest, .difficulty, .title, .providedOrder].map { (sortTitle($0), $0) }, selection: model.sort) { if let sort = $0 { model.sort = sort } }
                CatalogBrowsePicker()
            }
        }
    }

    private func resetFilters() {
        model.difficultyFilter = nil
        model.styleFilter = nil
        model.sheetFormFilter = nil
        model.keyFilter = nil
        model.tuningFilter = nil
        model.searchText = ""
    }

    private var hasActiveFilters: Bool {
        model.difficultyFilter != nil || model.styleFilter != nil || model.sheetFormFilter != nil || model.keyFilter != nil || model.tuningFilter != nil || !model.searchText.isEmpty
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(MIMIPalette.muted)
            TextField("搜索曲名或歌手", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(MIMITheme.bodyFont(size: 13))
                .frame(minWidth: 190, idealWidth: 240, maxWidth: 280)
            CatalogSearchScopeMenu(selection: model.searchField) { model.searchField = $0 }.equatable()
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))
    }

    private func filterMenu<Value: Equatable>(title: String, options: [(String, Value?)], selection: Value?, action: @escaping (Value?) -> Void) -> some View {
        CatalogFilterMenu(title: title, options: options, selection: selection, action: action).equatable()
    }

    private func sortTitle(_ sort: CatalogSort) -> String {
        switch sort {
        case .popular: return "热度"
        case .newest: return "最新"
        case .difficulty: return "难度"
        case .title: return "曲名"
        case .providedOrder: return "默认顺序"
        }
    }

    private var itemPairs: [(CatalogItem, CatalogItem?)] {
        stride(from: 0, to: model.items.count, by: 2).map { index in
            (model.items[index], index + 1 < model.items.count ? model.items[index + 1] : nil)
        }
    }

    private var itemTriplets: [(CatalogItem, CatalogItem?, CatalogItem?, Int)] {
        stride(from: 0, to: model.items.count, by: 3).map { index in
            let baseIndex = index + (model.catalogPage - 1) * model.pageSize
            return (
                model.items[index],
                index + 1 < model.items.count ? model.items[index + 1] : nil,
                index + 2 < model.items.count ? model.items[index + 2] : nil,
                baseIndex
            )
        }
    }

    @ViewBuilder
    private var contentForMode: some View {
        let playingItemID = model.auditionController.isPlaying ? model.auditionController.activeItem?.id : nil
        let contentRoot = model.contentRoot
        let favoriteIDs = model.personalState.favoriteIDs
        switch mode {
        case .gallery:
            ForEach(itemPairs, id: \.0.id) { pair in
                HStack(alignment: .top, spacing: 16) {
                    GalleryScoreCard(
                        item: pair.0,
                        contentRoot: contentRoot,
                        isFavorite: favoriteIDs.contains(pair.0.id),
                        isAuditioning: playingItemID == pair.0.id,
                        onOpen: { model.openCatalogItem(pair.0) },
                        onToggleFavorite: { model.toggleFavorite(for: pair.0) },
                        onAudition: { model.auditionController.toggle(item: pair.0, previewDuration: TimeInterval(previewSeconds)) }
                    )
                    .frame(maxWidth: .infinity)

                    if let second = pair.1 {
                        GalleryScoreCard(
                            item: second,
                            contentRoot: contentRoot,
                            isFavorite: favoriteIDs.contains(second.id),
                            isAuditioning: playingItemID == second.id,
                            onOpen: { model.openCatalogItem(second) },
                            onToggleFavorite: { model.toggleFavorite(for: second) },
                            onAudition: { model.auditionController.toggle(item: second, previewDuration: TimeInterval(previewSeconds)) }
                        )
                        .frame(maxWidth: .infinity)
                    } else {
                        Spacer().frame(maxWidth: .infinity)
                    }
                }
            }
        case .list:
            LazyVStack(spacing: 0) {
                // Rows are identified by position, so new results update the rows on screen
                // instead of tearing them all down and building them again.
                ForEach(Array(model.items.enumerated()), id: \.offset) { _, item in
                    CatalogTableRow(
                        previewSeconds: previewSeconds,
                        item: item,
                        contentRoot: contentRoot,
                        isFavorite: favoriteIDs.contains(item.id),
                        isAuditioning: playingItemID == item.id,
                        onOpen: { model.openCatalogItem(item) },
                        onToggleFavorite: { model.toggleFavorite(for: item) },
                        onAudition: { model.auditionController.toggle(item: item, previewDuration: TimeInterval(previewSeconds)) }
                    )
                    .equatable()
                }
            }
        case .folio:
            ForEach(itemTriplets, id: \.0.id) { triplet in
                HStack(alignment: .top, spacing: 16) {
                    FolioScoreCard(
                        item: triplet.0,
                        index: triplet.3,
                        contentRoot: contentRoot,
                        isAuditioning: playingItemID == triplet.0.id,
                        onOpen: { model.openCatalogItem(triplet.0) },
                        onAudition: { model.auditionController.toggle(item: triplet.0, previewDuration: TimeInterval(previewSeconds)) }
                    )
                    .frame(maxWidth: .infinity)

                    if let second = triplet.1 {
                        FolioScoreCard(
                            item: second,
                            index: triplet.3 + 1,
                            contentRoot: contentRoot,
                            isAuditioning: playingItemID == second.id,
                            onOpen: { model.openCatalogItem(second) },
                            onAudition: { model.auditionController.toggle(item: second, previewDuration: TimeInterval(previewSeconds)) }
                        )
                        .frame(maxWidth: .infinity)
                    } else {
                        Spacer().frame(maxWidth: .infinity)
                    }

                    if let third = triplet.2 {
                        FolioScoreCard(
                            item: third,
                            index: triplet.3 + 2,
                            contentRoot: contentRoot,
                            isAuditioning: playingItemID == third.id,
                            onOpen: { model.openCatalogItem(third) },
                            onAudition: { model.auditionController.toggle(item: third, previewDuration: TimeInterval(previewSeconds)) }
                        )
                        .frame(maxWidth: .infinity)
                    } else {
                        Spacer().frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private var pageNavigation: some View {
        HStack(spacing: 7) {
            Button { model.setCatalogPage(model.catalogPage - 1) } label: {
                Label("上一页", systemImage: "chevron.left")
            }
            .disabled(model.catalogPage <= 1 || model.isLoading)
            .buttonStyle(PageButtonStyle())
            ForEach(pageNumbers, id: \.self) { page in
                if page == -1 {
                    Text("…").foregroundStyle(MIMIPalette.muted).frame(width: 30)
                } else {
                    Button("\(page)") { model.setCatalogPage(page) }
                        .buttonStyle(PageNumberStyle(selected: page == model.catalogPage))
                }
            }
            Button {
                model.setCatalogPage(model.catalogPage + 1)
            } label: { Label("下一页", systemImage: "chevron.right").labelStyle(.titleAndIcon) }
                .disabled(model.catalogPage >= model.catalogPageCount || model.isLoading)
                .buttonStyle(PageButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    private var pageNumbers: [Int] {
        let last = model.catalogPageCount
        if last <= 7 { return Array(1...last) }
        var values = [1]
        if model.catalogPage > 3 { values.append(-1) }
        values += Array(max(2, model.catalogPage - 1)...min(last - 1, model.catalogPage + 1))
        if model.catalogPage < last - 2 { values.append(-1) }
        values.append(last)
        return values
    }

    private var emptyState: some View {
        VStack(spacing: 13) {
            Image(systemName: model.searchText.isEmpty ? "music.note.list" : "magnifyingglass")
                .font(.system(size: 30, weight: .light)).foregroundStyle(MIMIPalette.wound)
            Text(model.searchText.isEmpty ? "这里暂时没有曲谱" : "没有找到匹配的曲谱")
                .font(MIMITheme.displayFont(size: 21, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
            Text(model.searchText.isEmpty ? "试试清除筛选，或浏览其他分类。" : "试试更短的曲名、歌手或清除部分筛选条件。")
                .font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
            Button("清除筛选", action: resetFilters)
            .buttonStyle(.bordered).tint(MIMIPalette.woundText)
        }
        .frame(maxWidth: .infinity, minHeight: 270)
    }

    private var loadError: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MIMIPalette.soundingText)
            VStack(alignment: .leading, spacing: 4) {
                Text("本页曲谱暂时无法载入").font(MIMITheme.bodyFont(size: 14, weight: .semibold))
                Text(model.loadMessage ?? "请稍后重试。").font(MIMITheme.bodyFont(size: 12)).foregroundStyle(MIMIPalette.muted)
            }
            Spacer()
            Button("重试") { model.updateSearch() }.buttonStyle(.bordered)
        }
        .padding(20).mimiCard(fill: MIMIPalette.surface)
    }

    private func isSelected(_ category: CatalogCategory) -> Bool {
        switch model.route {
        case .catalog(let active), .catalogQuery(let active, _): return active == category
        default: break
        }
        return category == .all
    }
    private var difficultyTitle: String { model.difficultyFilter.map(difficultyName) ?? "全部难度" }
    private var formTitle: String { model.sheetFormFilter.map(formName) ?? "全部谱型" }
    private var styleTitle: String { model.styleFilter.map(styleName) ?? "全部类型" }
    private func difficultyName(_ value: Int) -> String { [1: "零基础", 2: "初级", 3: "中级", 4: "高级", 5: "专业"][value] ?? "全部难度" }
    private func formName(_ value: Int) -> String { [1: "弹唱谱", 2: "指弹谱", 3: "和弦谱", 4: "六线谱（版式 4）", 7: "六线谱（版式 7）"][value] ?? "全部谱型" }
    private func styleName(_ value: Int) -> String { [101: "流行", 102: "摇滚", 103: "民谣", 105: "配乐", 107: "乡村", 109: "金属"][value] ?? "全部类型" }
}

// The catalog page is evaluated again on every typed character. AppKit-backed menus and pickers are
// the most expensive part of it, so each one compares its own values and is left alone otherwise.

private struct CatalogFilterMenu<Value: Equatable>: View, Equatable {
    let title: String
    let options: [(String, Value?)]
    let selection: Value?
    let action: (Value?) -> Void

    /// `options` is fixed for each menu.
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.title == rhs.title && lhs.selection == rhs.selection }

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button { action(option.1) } label: {
                    if selection == option.1 { Label(option.0, systemImage: "checkmark") } else { Text(option.0) }
                }
            }
        } label: {
            Text(title)
                .font(.system(size: MIMITypeSize.body, weight: title.hasPrefix("全部") ? .regular : .semibold))
                .foregroundStyle(MIMIPalette.ink)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

private struct CatalogSearchScopeMenu: View, Equatable {
    let selection: CatalogSearchField
    let action: (CatalogSearchField) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.selection == rhs.selection }

    var body: some View {
        Menu {
            Picker("搜索范围", selection: Binding(get: { selection }, set: action)) {
                Text("曲名与歌手").tag(CatalogSearchField.all)
                Text("只搜曲名").tag(CatalogSearchField.title)
                Text("只搜歌手").tag(CatalogSearchField.artist)
            }
        } label: {
            Image(systemName: "slider.horizontal.3").foregroundStyle(MIMIPalette.ink)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .help("选择搜索范围")
    }
}

private struct CatalogPreviewLengthMenu: View {
    @AppStorage("mimi.catalog.previewSeconds") private var previewSeconds = 30

    var body: some View {
        Menu {
            Button("试听 30 秒") { previewSeconds = 30 }
            Button("试听 60 秒") { previewSeconds = 60 }
        } label: {
            Label("试听 \(previewSeconds) 秒", systemImage: "waveform")
                .font(MIMITheme.bodyFont(size: 11, weight: .medium))
                .foregroundStyle(MIMIPalette.ink)
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
        .help("试听时长从实际播放开始计时")
    }
}

private struct CatalogBrowsePicker: View {
    @AppStorage("mimi.catalog.browseMode") private var browseMode = CatalogBrowseMode.list.rawValue

    var body: some View {
        Picker("显示方式", selection: $browseMode) {
            ForEach(CatalogBrowseMode.allCases) { candidate in
                Image(systemName: candidate.symbol)
                    .help("\(candidate.title)视图")
                    .accessibilityLabel("\(candidate.title)视图")
                    .tag(candidate.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

private struct AuditionButton: View {
    let item: CatalogItem
    let isPlaying: Bool
    let action: () -> Void
    private var canPlay: Bool { item.scoreURL?.isEmpty == false }

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 13))
                .foregroundStyle(isPlaying ? MIMIPalette.soundingText : MIMIPalette.ink)
                .opacity(canPlay ? 1 : 0.3)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canPlay)
        .help(isPlaying ? "暂停试听" : "试听")
        .accessibilityLabel(isPlaying ? "暂停试听《\(item.title)》" : "试听《\(item.title)》")
    }
}

private struct FavoriteButton: View {
    let isFavorite: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 13))
                .foregroundStyle(MIMIPalette.ink)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isFavorite ? "取消收藏" : "收藏")
        .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")
    }
}

private extension CatalogItem {
    var facts: String { [key.map { "\($0) 调" }, sheetFormLabel, difficultyLabel].compactMap { $0 }.joined(separator: "  ") }
}

private struct GalleryScoreCard: View {
    let item: CatalogItem
    let contentRoot: URL?
    let isFavorite: Bool
    let isAuditioning: Bool
    let onOpen: () -> Void
    let onToggleFavorite: () -> Void
    let onAudition: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Button(action: onOpen) {
                HStack(spacing: 16) {
                    CatalogThumbnail(reference: item.screenshotURL, contentRoot: contentRoot, size: CGSize(width: 112, height: 112))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title)
                            .font(MIMITheme.displayFont(size: MIMITypeSize.subheading, weight: .bold))
                            .foregroundStyle(isAuditioning ? MIMIPalette.soundingText : MIMIPalette.ink)
                        Text(item.artist ?? "未知歌手")
                        Text(item.facts)
                        Text("热度 \(item.displayHeat)").monospacedDigit()
                    }
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(spacing: 4) {
                AuditionButton(item: item, isPlaying: isAuditioning, action: onAudition)
                FavoriteButton(isFavorite: isFavorite, action: onToggleFavorite)
            }
        }
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
    }
}

private struct CatalogTableRow: View, Equatable {
    /// Only captured by `onAudition`; compared so that the closure never goes stale.
    let previewSeconds: Int
    let item: CatalogItem
    let contentRoot: URL?
    let isFavorite: Bool
    let isAuditioning: Bool
    let onOpen: () -> Void
    let onToggleFavorite: () -> Void
    let onAudition: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item == rhs.item && lhs.isFavorite == rhs.isFavorite && lhs.isAuditioning == rhs.isAuditioning
            && lhs.previewSeconds == rhs.previewSeconds && lhs.contentRoot == rhs.contentRoot
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    CatalogThumbnail(reference: item.screenshotURL, contentRoot: contentRoot, size: CGSize(width: 40, height: 40))
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(item.title)
                            .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                            .foregroundStyle(isAuditioning ? MIMIPalette.soundingText : MIMIPalette.ink)
                            .layoutPriority(1)
                        Text(item.artist ?? "未知歌手")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(item.key ?? "").frame(width: 44, alignment: .leading)
                    Text(item.sheetFormLabel).frame(width: 56, alignment: .leading)
                    Text(item.difficultyLabel).frame(width: 56, alignment: .leading)
                    Text(item.displayHeat).monospacedDigit().frame(width: 72, alignment: .trailing)
                }
                .font(.system(size: MIMITypeSize.body))
                .foregroundStyle(MIMIPalette.muted)
                .lineLimit(1)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 12)
            FavoriteButton(isFavorite: isFavorite, action: onToggleFavorite)
            AuditionButton(item: item, isPlaying: isAuditioning, action: onAudition)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
    }
}

private struct FolioScoreCard: View {
    let item: CatalogItem
    let index: Int
    let contentRoot: URL?
    let isAuditioning: Bool
    let onOpen: () -> Void
    let onAudition: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 10) {
                    GeometryReader { geometry in
                        CatalogThumbnail(reference: item.screenshotURL, contentRoot: contentRoot, size: CGSize(width: max(1, geometry.size.width), height: 220))
                    }
                    .frame(height: 220)
                    Text(item.title)
                        .font(MIMITheme.displayFont(size: MIMITypeSize.subheading, weight: .bold))
                        .foregroundStyle(isAuditioning ? MIMIPalette.soundingText : MIMIPalette.ink)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 10) {
                Text(item.artist ?? "未知歌手")
                Text(item.facts)
                Spacer(minLength: 0)
                AuditionButton(item: item, isPlaying: isAuditioning, action: onAudition)
            }
            .font(.system(size: MIMITypeSize.body))
            .foregroundStyle(MIMIPalette.muted)
            .lineLimit(1)
        }
        .padding(.bottom, 12)
    }
}

private struct PageButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: MIMITypeSize.body))
            .foregroundStyle(MIMIPalette.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A text tab; the current one is underlined.
struct UnderlineTabStyle: ButtonStyle {
    let isSelected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: MIMITypeSize.body, weight: isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? MIMIPalette.ink : MIMIPalette.muted)
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) { if isSelected { Rectangle().fill(MIMIPalette.ink).frame(height: 2) } }
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PageNumberStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: MIMITypeSize.body, weight: selected ? .semibold : .regular).monospacedDigit())
            .foregroundStyle(selected ? MIMIPalette.ground : MIMIPalette.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(selected ? MIMIPalette.ink : .clear, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private extension Optional where Wrapped == String {
    var isNilOrEmpty: Bool { self?.isEmpty != false }
}
