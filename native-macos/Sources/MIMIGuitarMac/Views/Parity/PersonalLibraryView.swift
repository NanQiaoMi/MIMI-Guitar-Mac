import AppKit
import MIMICore
import SwiftUI
import UniformTypeIdentifiers

struct PersonalLibraryView: View {
    @EnvironmentObject private var model: AppModel
    var onRequestScrollToSection: ((String) -> Void)? = nil

    enum PersonalLibraryTab: String, CaseIterable, Identifiable {
        case queue = "待练队列"
        case favorites = "我的收藏"
        case imported = "本地导入"
        case projects = "工坊工程"
        case archived = "已归档"
        case recent = "最近浏览"
        case search = "曲库查找"

        var id: String { rawValue }

    }

    @State private var selectedTab: PersonalLibraryTab = .queue
    @State private var localFilterText = ""
    @State private var catalogQuery = ""
    @State private var catalogSearchCategory = "guitar"
    @State private var catalogResults: [CatalogItem] = []
    @State private var catalogSearchMessage: String?
    @State private var catalogSearchError = false
    @State private var catalogSearchIsBusy = false
    @State private var catalogSearchGeneration = 0
    @State private var actionMessage: String?
    @State private var noteDrafts: [String: String] = [:]
    @State private var noteBases: [String: String] = [:]
    @State private var noteMessages: [String: String] = [:]
    @State private var editingNoteScoreID: String?
    @State private var selectedCategory = "guitar"

    private var allScores: [PersonalScore] { model.personalScores }
    private var queueScores: [PersonalScore] {
        model.practiceItems.filter { $0.status != .archived }.compactMap { item in model.personalScoresByID[item.scoreId] ?? allScores.first { $0.id == item.scoreId } }
    }
    private var archivedScores: [PersonalScore] {
        model.practiceItems.filter { $0.status == .archived }.compactMap { item in model.personalScoresByID[item.scoreId] ?? allScores.first { $0.id == item.scoreId } }
    }
    private var favoriteScores: [PersonalScore] {
        let favoriteIDs = Set(model.personalSnapshot.favorites)
        return allScores.filter { favoriteIDs.contains($0.id) }
    }
    private var importedScores: [PersonalScore] { allScores.filter { $0.source == "private" } }

    private func tabCount(for tab: PersonalLibraryTab) -> Int? {
        switch tab {
        case .queue: return queueScores.count
        case .favorites: return favoriteScores.count
        case .imported: return importedScores.count
        case .projects: return model.personalSnapshot.projects.count
        case .archived: return archivedScores.count
        case .recent: return model.recentEntries.count
        case .search: return nil
        }
    }

    private func filterScores(_ scores: [PersonalScore]) -> [PersonalScore] {
        let q = localFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return scores }
        return scores.filter {
            $0.title.lowercased().contains(q) ||
            $0.artist.lowercased().contains(q) ||
            $0.category.lowercased().contains(q)
        }
    }

    private func synchronizeLibraryLocation(for section: LibrarySection) {
        if model.showArchivedPracticeQueueOnLibrary {
            selectedTab = .archived
            DispatchQueue.main.async {
                if model.showArchivedPracticeQueueOnLibrary {
                    model.showArchivedPracticeQueueOnLibrary = false
                }
            }
            onRequestScrollToSection?("library-archived")
            return
        }

        switch section {
        case .allScores:
            selectedTab = .search
        case .guitar:
            catalogSearchCategory = "guitar"
            selectedTab = .search
        case .ukulele:
            catalogSearchCategory = "ukulele"
            selectedTab = .search
        case .bass:
            selectedCategory = "bass"
            model.selectedImportCategory = "bass"
            selectedTab = .imported
        case .favorites:
            selectedTab = .favorites
        case .queue:
            selectedTab = .queue
        case .recent:
            selectedTab = .recent
        case .imported:
            selectedTab = .imported
        case .projects:
            selectedTab = .projects
        }

        onRequestScrollToSection?("library-content")
    }

    private func consumeLibraryScrollRequest() {
        guard let section = model.requestedLibraryScrollSection else { return }
        model.requestedLibraryScrollSection = nil
        synchronizeLibraryLocation(for: section)
    }

    private func restoreLibraryCategorySelection() {
        selectedCategory = model.selectedImportCategory
        switch model.selectedLibrarySection {
        case .guitar:
            catalogSearchCategory = "guitar"
            selectedTab = .search
        case .ukulele:
            catalogSearchCategory = "ukulele"
            selectedTab = .search
        case .bass:
            selectedCategory = "bass"
            selectedTab = .imported
        case .favorites:
            selectedTab = .favorites
        case .queue:
            selectedTab = .queue
        case .imported:
            selectedTab = .imported
        case .projects:
            selectedTab = .projects
        case .recent:
            selectedTab = .recent
        default:
            break
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            headerSection

            if let actionMessage {
                PaperNotice(text: actionMessage, error: actionMessage.contains("失败"))
            }

            VStack(alignment: .leading, spacing: 18) {
                tabBarSection
                contentSection
            }
            .id("library-content")
        }
        .onAppear {
            model.refreshPersonalData()
            restoreLibraryCategorySelection()
            consumeLibraryScrollRequest()
        }
        .onChange(of: model.requestedLibraryScrollSection) { section in
            if section != nil { consumeLibraryScrollRequest() }
        }
        .onChange(of: model.showArchivedPracticeQueueOnLibrary) { shouldShowArchived in
            if shouldShowArchived { consumeLibraryScrollRequest() }
        }
        .onChange(of: selectedCategory) { model.selectedImportCategory = $0 }
        .onChange(of: catalogSearchCategory) { _ in invalidateCatalogSearch() }
        .onChange(of: catalogQuery) { _ in invalidateCatalogSearch() }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("我的谱")
                .font(MIMITheme.displayFont(size: MIMITypeSize.title, weight: .bold))
                .foregroundStyle(MIMIPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 16)
            PaperMenuPicker(
                title: "乐器",
                selection: $selectedCategory,
                options: [
                    PaperMenuOption("guitar", "吉他"),
                    PaperMenuOption("ukulele", "尤克里里"),
                    PaperMenuOption("bass", "贝斯"),
                ],
                prefix: "导入为"
            )
            Button(model.isImporting ? "正在导入" : "导入曲谱") {
                model.selectedImportCategory = selectedCategory
                model.importScoreWithPanel()
            }
            .buttonStyle(PaperProminentButtonStyle())
            .disabled(model.isImporting)
            .help("支持 IBE、Guitar Pro 和 XHE")
            Button("数据与备份") { model.navigate(.dataSettings) }
                .buttonStyle(PaperSecondaryButtonStyle())
        }
    }

    private var tabBarSection: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            ForEach(PersonalLibraryTab.allCases) { tab in
                let count = tabCount(for: tab) ?? 0
                Button(count > 0 ? "\(tab.rawValue) \(count)" : tab.rawValue) { selectedTab = tab }
                    .buttonStyle(UnderlineTabStyle(isSelected: selectedTab == tab))
            }
            Spacer(minLength: 8)
            if selectedTab != .search {
                TextField("筛选", text: $localFilterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: MIMITypeSize.body))
                    .padding(.horizontal, 10)
                    .frame(width: 180, height: 32)
                    .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
                    .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))
            }
        }
    }

    @ViewBuilder
    private var contentSection: some View {
        switch selectedTab {
        case .queue:
            queueView
                .id("library-practice")
        case .favorites:
            favoritesView
                .id("library-favorites")
        case .imported:
            importedView
                .id("library-imported")
                .id("library-import")
        case .projects:
            projectsView
                .id("library-projects")
        case .archived:
            archivedView
                .id("library-archived")
        case .recent:
            recentView
                .id("library-recent")
        case .search:
            catalogSearchView
                .id("library-catalog-search")
        }
    }

    private var queueView: some View {
        VStack(alignment: .leading, spacing: 14) {
            let filtered = filterScores(queueScores)
            if queueScores.isEmpty {
                sectionEmpty(title: "待练队列是空的", detail: "在曲库里找到想练的曲子加入待练，或导入自己的谱。", action: "前往曲库查找", destination: nil) {
                    selectedTab = .search
                }
            } else if filtered.isEmpty {
                sectionEmpty(title: "没有匹配筛选结果的待练曲谱", detail: "请尝试更改搜索关键词或清空筛选条件。")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, score in
                        personalScoreCard(score, mode: .queue(index: index))
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var favoritesView: some View {
        VStack(alignment: .leading, spacing: 14) {
            let filtered = filterScores(favoriteScores)
            if favoriteScores.isEmpty {
                sectionEmpty(title: "还没有收藏的曲谱", detail: "在曲谱卡片或详情页点击心形图标即可收藏到这里。", action: "前往曲库查找", destination: nil) {
                    selectedTab = .search
                }
            } else if filtered.isEmpty {
                sectionEmpty(title: "没有匹配筛选结果的收藏曲谱", detail: "请尝试更改搜索关键词或清空筛选条件。")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { score in
                        personalScoreCard(score, mode: .favorite)
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var importedView: some View {
        VStack(alignment: .leading, spacing: 18) {
            let filtered = filterScores(importedScores)
            if importedScores.isEmpty {
                sectionEmpty(title: "还没有导入个人曲谱", detail: "选择“导入曲谱”，可以打开 Guitar Pro、IBE 和 XHE 文件。原始文件会完整保留。")
            } else if filtered.isEmpty {
                sectionEmpty(title: "没有匹配筛选结果的导入曲谱", detail: "请尝试更改搜索关键词或清空筛选条件。")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { score in
                        personalScoreCard(score, mode: .imported)
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var projectsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button("新建工程") { model.navigate(.studio) }
                .buttonStyle(PaperSecondaryButtonStyle())

            let filtered = model.personalSnapshot.projects.filter { p in
                let q = localFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !q.isEmpty else { return true }
                return p.title.lowercased().contains(q)
            }.sorted { $0.updatedAt > $1.updatedAt }

            if model.personalSnapshot.projects.isEmpty {
                sectionEmpty(title: "还没有工坊工程", detail: "在工坊里从空白谱或现有曲谱开始制谱，保存后会出现在这里。", action: "打开工坊", destination: .studio)
            } else if filtered.isEmpty {
                sectionEmpty(title: "没有匹配筛选结果的工程", detail: "请尝试更改搜索关键词或清空筛选条件。")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { project in
                        HStack(spacing: 12) {
                            rowText(title: project.title, detail: "\(project.tracks.count) 条音轨，\(project.bars.count) 小节，\(project.key) 调，每分钟 \(project.initialTempo) 拍") {
                                model.navigate(.studioProject(id: project.id))
                            }
                            Button("继续编辑") { model.navigate(.studioProject(id: project.id)) }
                                .buttonStyle(PaperSecondaryButtonStyle())
                        }
                        .modifier(RuledRow())
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var archivedView: some View {
        VStack(alignment: .leading, spacing: 14) {
            let filtered = filterScores(archivedScores)
            if archivedScores.isEmpty {
                sectionEmpty(title: "没有已归档曲谱", detail: "在待练队列中点击“归档”的曲谱会显示在这里，可随时恢复到待练。")
            } else if filtered.isEmpty {
                sectionEmpty(title: "没有匹配筛选结果的归档曲谱", detail: "请尝试更改搜索关键词。")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { score in
                        personalScoreCard(score, mode: .archived)
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private var recentView: some View {
        VStack(alignment: .leading, spacing: 12) {
            let filtered = model.recentEntries.filter { e in
                let q = localFilterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !q.isEmpty else { return true }
                return e.title.lowercased().contains(q) || (e.artist ?? "").lowercased().contains(q)
            }
            if model.recentEntries.isEmpty {
                sectionEmpty(title: "还没有浏览记录", detail: "在播放器中打开曲谱后会自动记录在这里。清理记录不会删除曲谱。")
            } else if filtered.isEmpty {
                sectionEmpty(title: "没有匹配筛选结果的浏览记录", detail: "请尝试更改搜索关键词。")
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(filtered.prefix(16))) { entry in
                        rowText(title: entry.title, detail: "\(entry.artist ?? "未知歌手")  \(Date(timeIntervalSince1970: entry.time / 1000).formatted(date: .abbreviated, time: .shortened))") {
                            openHistoryEntry(entry)
                        }
                        .modifier(RuledRow())
                    }
                }
            }
        }
    }

    private var catalogSearchView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                PaperMenuPicker(
                    title: "曲库分类",
                    selection: $catalogSearchCategory,
                    options: [
                        PaperMenuOption("guitar", "吉他"),
                        PaperMenuOption("ukulele", "尤克里里"),
                    ]
                )

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(MIMITheme.mutedInk)
                    TextField("输入曲名或艺人名搜索…", text: $catalogQuery)
                        .textFieldStyle(.plain)
                        .font(MIMITheme.bodyFont(size: 13))
                        .onSubmit(searchCatalog)
                    if !catalogQuery.isEmpty {
                        Button { catalogQuery = ""; invalidateCatalogSearch() } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(MIMITheme.mutedInk)
                    }
                }
                .padding(.horizontal, 12).frame(height: 37)
                .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
                .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))

                Button(catalogSearchIsBusy ? "正在搜索…" : "搜索曲库", action: searchCatalog)
                    .buttonStyle(PaperProminentButtonStyle())
                    .disabled(catalogSearchIsBusy || catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.contentRoot == nil)
            }

            if catalogSearchIsBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在搜索“\(catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines))”…")
                        .font(MIMITheme.bodyFont(size: 12))
                        .foregroundStyle(MIMITheme.mutedInk)
                }
                .padding(.vertical, 4)
            }

            if let catalogSearchMessage {
                PaperNotice(text: catalogSearchMessage, error: catalogSearchError)
            }

            if !catalogResults.isEmpty {
                Text("显示 \(catalogResults.count) 个搜索结果")
                    .font(MIMITheme.bodyFont(size: 11))
                    .foregroundStyle(MIMITheme.mutedInk)

                LazyVStack(spacing: 0) {
                    ForEach(catalogResults) { item in
                        catalogSearchResult(item)
                    }
                }
            }
        }
    }

    private func catalogSearchResult(_ item: CatalogItem) -> some View {
        HStack(alignment: .center, spacing: 10) {
            rowText(title: item.title, detail: [item.artist ?? "未知歌手", item.category == "ukulele" ? "尤克里里" : "吉他", (item.format == "xhe" || item.scoreURL?.isEmpty != false) ? "仅可阅读" : nil].compactMap { $0 }.joined(separator: "  ")) {
                model.openCatalogItem(item)
            }
            Button(model.isFavorite(item) ? "已收藏" : "收藏") {
                if !model.isFavorite(item) { model.toggleFavorite(for: item) }
            }
            .buttonStyle(PaperSecondaryButtonStyle())
            .disabled(model.isFavorite(item))

            Button(model.isQueued(item) ? "已在待练" : "加入待练") {
                if !model.isQueued(item) { model.toggleQueue(for: item) }
            }
            .buttonStyle(PaperProminentButtonStyle())
            .disabled(model.isQueued(item) || item.format == "xhe" || item.scoreURL?.isEmpty != false)
            .help(item.format == "xhe" || item.scoreURL?.isEmpty != false ? "这份曲谱没有可播放下载资源；仍可打开文本谱阅读" : "加入本设备待练队列")
        }
        .modifier(RuledRow())
    }

    private func sectionEmpty(title: String, detail: String, action: String? = nil, destination: NativeRoute? = nil, customAction: (() -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(MIMITheme.displayFont(size: MIMITypeSize.subheading, weight: .bold))
                .foregroundStyle(MIMIPalette.ink)
            Text(detail)
                .font(.system(size: MIMITypeSize.body))
                .foregroundStyle(MIMIPalette.muted)
            if let action {
                Button(action) {
                    if let customAction {
                        customAction()
                    } else if let destination {
                        model.navigate(destination)
                    }
                }
                .buttonStyle(PaperProminentButtonStyle())
                .padding(.top, 6)
            }
        }
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowText(title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                Text(detail)
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private enum ScoreCardMode {
        case queue(index: Int)
        case archived
        case favorite
        case imported
    }

    private func personalScoreCard(_ score: PersonalScore, mode: ScoreCardMode) -> some View {
        let practice = model.personalSnapshot.practiceItems.first(where: { $0.scoreId == score.id })
        let note = noteDrafts[score.id] ?? practice?.note ?? ""
        let isEditingNote = editingNoteScoreID == score.id || noteDrafts[score.id] != nil

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                rowText(title: score.title, detail: scoreDetail(score, practice: practice)) { model.openPersonalScore(score) }
                scoreActions(score, practice: practice, mode: mode)
            }
            if let warnings = score.warnings, !warnings.isEmpty {
                Text(warnings.joined(separator: "；"))
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.soundingText)
                    .lineLimit(2)
            }
            if case .queue = mode {
                if isEditingNote {
                    noteEditor(score, note: note, savedNote: practice?.note ?? "")
                } else {
                    Button(note.isEmpty ? "添加备注" : note) { editingNoteScoreID = score.id }
                        .font(.system(size: MIMITypeSize.body))
                        .foregroundStyle(note.isEmpty ? MIMIPalette.muted : MIMIPalette.ink)
                        .lineLimit(3)
                        .buttonStyle(.plain)
                        .help("编辑练习备注")
                }
            }
        }
        .modifier(RuledRow())
    }

    private func scoreDetail(_ score: PersonalScore, practice: PracticeItem?) -> String {
        [
            score.artist.isEmpty ? "未知歌手" : score.artist,
            categoryLabel(score.category),
            score.source == "private" ? "自己导入" : nil,
            practice.map { statusLabel($0.status) },
        ].compactMap { $0 }.joined(separator: "  ")
    }

    @ViewBuilder
    private func scoreActions(_ score: PersonalScore, practice: PracticeItem?, mode: ScoreCardMode) -> some View {
        switch mode {
        case .queue(let index):
            orderButton("chevron.up", help: "上移", isEnabled: index > 0) { model.movePracticeScore(score.id, offset: -1) }
            orderButton("chevron.down", help: "下移", isEnabled: index < queueScores.count - 1) { model.movePracticeScore(score.id, offset: 1) }
            Button("练习") { model.navigate(.practice(scoreID: score.id)) }
                .buttonStyle(PaperSecondaryButtonStyle())
        case .archived:
            Button("恢复到待练") { model.setPracticeStatus(scoreID: score.id, status: .todo) }
                .buttonStyle(PaperSecondaryButtonStyle())
        case .favorite, .imported:
            if let practice, practice.status != .archived {
                Button("继续练习") { model.navigate(.practice(scoreID: score.id)) }
                    .buttonStyle(PaperSecondaryButtonStyle())
            } else {
                Button("加入待练") { addPersonalScoreToPractice(score) }
                    .buttonStyle(PaperSecondaryButtonStyle())
            }
        }
        ActionMenuButton(label: "《\(score.title)》的更多操作") { menuEntries(score, practice: practice, mode: mode) }
    }

    private func menuEntries(_ score: PersonalScore, practice: PracticeItem?, mode: ScoreCardMode) -> [ActionMenuButton.Entry] {
        var entries: [ActionMenuButton.Entry] = [.action("打开曲谱") { model.openPersonalScore(score) }]
        switch mode {
        case .queue:
            entries.append(.divider)
            entries += [PracticeStatus.todo, .practicing, .mastered].map { status in
                .action("标为\(statusLabel(status))", isOn: practice?.status == status) { model.setPracticeStatus(scoreID: score.id, status: status) }
            }
            entries += [
                .divider,
                .action("归档") { model.setPracticeStatus(scoreID: score.id, status: .archived) },
                .action("移出待练队列") { model.removePracticeScore(score.id) },
            ]
        case .archived:
            entries.append(.action("移出待练队列") { model.removePracticeScore(score.id) })
        case .favorite:
            entries.append(.action("取消收藏") { removeFavorite(score) })
        case .imported:
            entries += [
                .action("导出原始文件") { model.exportOriginal(score) },
                .divider,
                .action("删除") { model.deletePrivateScore(score) },
            ]
        }
        return entries
    }

    private func orderButton(_ symbol: String, help: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MIMIPalette.ink.opacity(isEnabled ? 1 : 0.3))
                .frame(width: 28, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help("在待练队列中\(help)")
        .accessibilityLabel(help)
    }

    private func noteEditor(_ score: PersonalScore, note: String, savedNote: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: Binding(get: { note }, set: { value in
                if noteBases[score.id] == nil { noteBases[score.id] = savedNote }
                noteDrafts[score.id] = String(value.prefix(5000))
                noteMessages[score.id] = nil
            }))
            .font(.system(size: MIMITypeSize.body))
            .scrollContentBackground(.hidden)
            .frame(minHeight: 65, maxHeight: 95)
            .padding(7)
            .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
            .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))
            HStack {
                if let message = noteMessages[score.id] {
                    Text(message)
                        .font(.system(size: MIMITypeSize.body))
                        .foregroundStyle(message.contains("冲突") || message.contains("失败") ? MIMIPalette.soundingText : MIMITheme.green)
                }
                Spacer()
                Button("取消") {
                    editingNoteScoreID = nil
                    noteDrafts[score.id] = nil
                }
                .buttonStyle(PaperSecondaryButtonStyle())
                Button("保存备注") {
                    saveNote(scoreID: score.id, text: note, expectedBase: noteBases[score.id] ?? savedNote)
                    editingNoteScoreID = nil
                }
                .buttonStyle(PaperProminentButtonStyle())
                .disabled(noteDrafts[score.id] == nil || note == savedNote)
            }
        }
    }

    private func categoryLabel(_ cat: String) -> String {
        switch cat.lowercased() {
        case "ukulele": return "尤克里里"
        case "bass": return "贝斯"
        default: return "吉他"
        }
    }

    private func statusLabel(_ status: PracticeStatus) -> String {
        switch status {
        case .todo: return "待练"
        case .practicing: return "练习中"
        case .mastered: return "已掌握"
        case .archived: return "已归档"
        }
    }

    private func searchCatalog() {
        let text = catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let contentRoot = model.contentRoot else { return }
        catalogSearchGeneration += 1
        let generation = catalogSearchGeneration
        let category = catalogSearchCategory
        let databaseURL = AppPaths.catalogURL(contentRoot: contentRoot)
        catalogResults = []
        catalogSearchMessage = nil
        catalogSearchError = false
        catalogSearchIsBusy = true
        Task { @MainActor in
            do {
                let rows = try await Task.detached(priority: .userInitiated) { () throws -> [CatalogItem] in
                    let store = try CatalogStore(databaseURL: databaseURL)
                    let page = try await store.search(CatalogQuery(text: text, category: category, sort: .popular, limit: 20))
                    return page.items
                }.value
                guard generation == catalogSearchGeneration else { return }
                catalogResults = rows
                catalogSearchMessage = rows.isEmpty ? "没有找到匹配的曲谱。" : nil
                catalogSearchIsBusy = false
            } catch {
                guard generation == catalogSearchGeneration else { return }
                catalogSearchError = true
                catalogSearchMessage = "本地曲库搜索失败：\(error.localizedDescription)"
                catalogSearchIsBusy = false
            }
        }
    }

    private func invalidateCatalogSearch() {
        catalogSearchGeneration += 1
        catalogResults = []
        catalogSearchMessage = nil
        catalogSearchIsBusy = false
        catalogSearchError = false
    }

    private func addPersonalScoreToPractice(_ score: PersonalScore) {
        guard let store = model.personalStore else { return }
        Task { @MainActor in
            do {
                _ = try await store.joinPractice(score)
                model.personalDataDidChange()
                actionMessage = "已将《\(score.title)》加入待练。"
            } catch { actionMessage = "加入待练失败：\(error.localizedDescription)" }
        }
    }

    private func removeFavorite(_ score: PersonalScore) {
        guard let store = model.personalStore else { return }
        Task { @MainActor in
            do {
                try await store.toggleFavorite(score.id)
                model.personalDataDidChange()
                actionMessage = "已从本机收藏移除《\(score.title)》。"
            } catch { actionMessage = "取消收藏失败：\(error.localizedDescription)" }
        }
    }

    private func openHistoryEntry(_ entry: PersonalHistoryEntry) {
        if let score = allScores.first(where: { $0.id == entry.id || $0.sourceId == entry.id || $0.id == "catalog:\(entry.id)" }) {
            model.openPersonalScore(score)
        } else {
            let id = entry.id.hasPrefix("catalog:") ? String(entry.id.dropFirst("catalog:".count)) : entry.id
            model.navigate(.score(id: id))
        }
    }

    private func saveNote(scoreID: String, text: String, expectedBase: String) {
        guard let store = model.personalStore else { return }
        let submittedText = String(text.prefix(5000))
        Task { @MainActor in
            do {
                _ = try await store.updatePracticeNote(
                    scoreID: scoreID,
                    note: submittedText,
                    expectedNote: expectedBase
                )
                if noteDrafts[scoreID] == text {
                    noteBases[scoreID] = nil
                    noteDrafts[scoreID] = nil
                    noteMessages[scoreID] = "备注已保存。"
                } else {
                    noteBases[scoreID] = submittedText
                    noteMessages[scoreID] = "已保存本次提交；后续编辑尚未保存。"
                }
                model.personalDataDidChange()
            } catch { noteMessages[scoreID] = "保存失败：\(error.localizedDescription)" }
        }
    }
}


