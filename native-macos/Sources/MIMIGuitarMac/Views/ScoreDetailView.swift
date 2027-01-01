import AppKit
import MIMICore
import SwiftUI

struct ScoreDetailView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("mimi.motion.preference") private var motionPreference = "system"
    @State private var baseZoom: Double = 1.0

    private var motionPolicy: MIMIMotionPolicy {
        MIMIMotionPolicy.resolve(preference: motionPreference, reduceMotion: reduceMotion)
    }

    var body: some View {
        Group {
            if let item = model.selectedItem {
                catalogDetail(item)
                    .transition(.opacity)
            } else if let score = model.selectedPersonalScore {
                personalDetail(score)
                    .transition(.opacity)
            } else if let message = model.loadMessage {
                loadFailure(message)
            } else if model.isLoading {
                VStack(spacing: 11) {
                    ProgressView()
                    Text("正在载入曲谱…").font(MIMITheme.displayFont(size: 18, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
                    Text("正在从本机曲库或个人资料中读取所选曲谱。")
                        .font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let message = model.bootstrapMessage {
                bootstrapFailure(message)
            } else {
                emptyState(title: "选择一首曲谱", message: "从曲库或个人资料中选择曲谱，即可查看谱面与播放控制。")
            }
        }
        .background(MIMIPalette.ground)
        .animation(motionPolicy.pageAnimation, value: model.selectedItem?.id ?? model.selectedPersonalScore?.id)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MIMI.Player.ZoomReset"))) { _ in
            baseZoom = 1.0
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MIMI.Player.ZoomIn"))) { _ in
            baseZoom = min(1.6, baseZoom + 0.1)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("MIMI.Player.ZoomOut"))) { _ in
            baseZoom = max(0.6, baseZoom - 0.1)
        }
    }

    private func emptyState(title: String, message: String) -> some View {
        VStack(spacing: 11) {
            Image(systemName: "music.note.list").font(.system(size: 34, weight: .light)).foregroundStyle(MIMIPalette.wound)
            Text(title).font(MIMITheme.displayFont(size: 24, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
            Text(message).font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted).multilineTextAlignment(.center).frame(maxWidth: 440)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadFailure(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(MIMIPalette.soundingText)
            Text("曲谱暂时无法载入").font(MIMITheme.displayFont(size: 24, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
            Text(message).font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
                .multilineTextAlignment(.center).textSelection(.enabled).frame(maxWidth: 480)
            HStack(spacing: 9) {
                if let scoreID = requestedScoreID {
                    Button("重试") { model.loadScore(id: scoreID) }.buttonStyle(PaperProminentButtonStyle())
                }
                Button("返回曲库") { returnFromScore() }.buttonStyle(PaperSecondaryButtonStyle())
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func bootstrapFailure(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(MIMIPalette.soundingText)
            Text("本地曲库尚未就绪").font(MIMITheme.displayFont(size: 24, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
            Text(message).font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
                .multilineTextAlignment(.center).textSelection(.enabled).frame(maxWidth: 480)
            HStack(spacing: 9) {
                Button("重试") { model.retryBootstrap() }.buttonStyle(PaperProminentButtonStyle())
                Button("返回曲库") { returnFromScore() }.buttonStyle(PaperSecondaryButtonStyle())
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var explicitScoreID: String? = nil

    private var requestedScoreID: String? {
        if let explicitScoreID { return explicitScoreID }
        guard case .score(let id) = model.route else { return nil }
        return id
    }

    private func returnFromScore() {
        if model.canNavigateBack { model.navigateBack() }
        else { model.navigate(.catalog(.all)) }
    }

    private func catalogDetail(_ item: CatalogItem) -> some View {
        GeometryReader { geometry in
            let viewportHeight = playerViewportHeight(in: geometry.size.height)
            let pageInset = scorePageInset(for: geometry.size.width)
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: model.isScoreFocused ? 0 : 16) {
                    if !model.isScoreFocused { catalogHero(item).padding(.horizontal, pageInset) }
                    if let contentRoot = model.contentRoot, let store = model.personalStore {
                        NativePlayerPane(
                            item: item,
                            personalScore: model.selectedPersonalScore,
                            contentRoot: contentRoot,
                            personalStore: store,
                            importedFileURL: model.selectedImportedFileURL,
                            onPersonalDataChanged: model.personalDataDidChange,
                            isFocused: model.isScoreFocused,
                            viewportHeight: viewportHeight,
                            onToggleFocus: { model.toggleScoreFullscreen() }
                        )
                        .frame(maxWidth: .infinity)
                        .overlay { if !model.isScoreFocused { Rectangle().stroke(MIMIPalette.rule, lineWidth: 1) } }
                        .padding(.horizontal, model.isScoreFocused ? 0 : pageInset)
                        .gesture(scorePinchGesture)

                        if !model.isScoreFocused {
                            screenshotAndMetadata(item).padding(.horizontal, pageInset)
                            if !model.relatedItems.isEmpty { relatedSection(model.relatedItems, category: item.category).padding(.horizontal, pageInset) }
                            recentHistorySection(for: item).padding(.horizontal, pageInset)
                        }
                    } else {
                        WorkspaceUnavailableView(title: "播放器资料尚未就绪", message: model.bootstrapMessage ?? "播放器依赖本地曲谱资源和个人资料索引。")
                            .frame(height: 420)
                    }

                    if !model.isScoreFocused {
                        MIMISiteFooter()
                            .padding(.top, 12)
                    }
                }
                .padding(.vertical, model.isScoreFocused ? 0 : 20)
                .frame(maxWidth: model.isScoreFocused ? .infinity : 1240, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
                .background(RouteScrollPositionTracker(model: model, route: .score(id: requestedScoreID ?? "")).frame(width: 0, height: 0), alignment: .topLeading)
            }
            .scrollIndicators(.automatic)
            .scrollDisabled(model.isScoreFocused)
            .background(MIMIPalette.ground)
        }
    }

    private func personalDetail(_ score: PersonalScore) -> some View {
        GeometryReader { geometry in
            let viewportHeight = playerViewportHeight(in: geometry.size.height)
            let pageInset = scorePageInset(for: geometry.size.width)
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: model.isScoreFocused ? 0 : 16) {
                    if !model.isScoreFocused { personalHero(score).padding(.horizontal, pageInset) }
                    if let contentRoot = model.contentRoot, let store = model.personalStore {
                        NativePlayerPane(
                            item: nil,
                            personalScore: score,
                            contentRoot: contentRoot,
                            personalStore: store,
                            importedFileURL: model.selectedImportedFileURL,
                            onPersonalDataChanged: model.personalDataDidChange,
                            isFocused: model.isScoreFocused,
                            viewportHeight: viewportHeight,
                            onToggleFocus: { model.toggleScoreFullscreen() }
                        )
                        .frame(maxWidth: .infinity)
                        .overlay { if !model.isScoreFocused { Rectangle().stroke(MIMIPalette.rule, lineWidth: 1) } }
                        .padding(.horizontal, model.isScoreFocused ? 0 : pageInset)
                        .gesture(scorePinchGesture)

                        if !model.isScoreFocused, let warnings = score.warnings, !warnings.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("原件迁移说明", systemImage: "exclamationmark.triangle.fill").font(MIMITheme.bodyFont(size: 13, weight: .semibold)).foregroundStyle(MIMIPalette.soundingText)
                                ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in Text(warning).font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMIPalette.muted) }
                            }.padding(16).frame(maxWidth: .infinity, alignment: .leading).mimiCard(radius: 16, fill: MIMIPalette.surface, shadowOpacity: 0.025).padding(.horizontal, pageInset)
                        }
                    } else {
                        WorkspaceUnavailableView(title: "播放器资料尚未就绪", message: model.bootstrapMessage ?? "本机曲谱资源正在准备。")
                            .frame(height: 420)
                    }

                    if !model.isScoreFocused {
                        MIMISiteFooter()
                            .padding(.top, 12)
                    }
                }
                .padding(.vertical, model.isScoreFocused ? 0 : 20)
                .frame(maxWidth: model.isScoreFocused ? .infinity : 1240, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
                .background(RouteScrollPositionTracker(model: model, route: .score(id: requestedScoreID ?? "")).frame(width: 0, height: 0), alignment: .topLeading)
            }
            .scrollIndicators(.automatic)
            .scrollDisabled(model.isScoreFocused)
            .background(MIMIPalette.ground)
        }
    }

    private var scorePinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                let target = min(1.6, max(0.6, ((baseZoom * Double(scale) * 100).rounded() / 100)))
                NotificationCenter.default.post(
                    name: Notification.Name("MIMI.Player.SetZoom"),
                    object: NSNumber(value: target)
                )
            }
            .onEnded { scale in
                let finalZoom = min(1.6, max(0.6, ((baseZoom * Double(scale) * 100).rounded() / 100)))
                baseZoom = finalZoom
                NotificationCenter.default.post(
                    name: Notification.Name("MIMI.Player.SetZoom"),
                    object: NSNumber(value: finalZoom)
                )
            }
    }

    private func playerViewportHeight(in availableHeight: CGFloat) -> CGFloat {
        let usableHeight = availableHeight.isFinite && availableHeight > 0 ? availableHeight : 760
        if model.isScoreFocused { return max(480, usableHeight) }
        let nonFocusedAvailable = max(520, usableHeight - 156)
        return min(860, nonFocusedAvailable)
    }

    private func scorePageInset(for geometryWidth: CGFloat) -> CGFloat {
        let rootSize = min(17.5, max(14, 13.44 + 0.0035 * geometryWidth))
        return rootSize * (geometryWidth >= 640 ? 1.5 : 1)
    }

    private func catalogHero(_ item: CatalogItem) -> some View {
        scoreHeader(
            title: item.title,
            artist: nonempty(item.artist),
            facts: [
                categoryName(item.category),
                item.sheetForm > 0 ? item.sheetFormLabel : nil,
                item.difficulty > 0 ? item.difficultyLabel : nil,
                nonempty(item.key).map { $0.hasSuffix("调") ? $0 : "\($0) 调" },
                item.bpm.map { "每分钟 \($0) 拍" },
                item.capo.flatMap { $0 > 0 ? "变调夹第 \($0) 品" : nil },
            ]
        ) { catalogQuickActions(item) }
        .help(scoreDescription(item))
    }

    private func personalHero(_ score: PersonalScore) -> some View {
        scoreHeader(
            title: score.title,
            artist: nonempty(score.artist),
            facts: [categoryName(score.category), score.format.uppercased(), score.source == "private" ? "只保存在这台 Mac" : "来自曲库"]
        ) { personalActions(score) }
    }

    /// One compact block, so that the score starts as high on the page as possible.
    private func scoreHeader<Actions: View>(title: String, artist: String?, facts: [String?], @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title)
                        .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    Text(artist ?? "未知歌手")
                        .font(.system(size: MIMITypeSize.lead))
                        .foregroundStyle(MIMIPalette.ink)
                }
                Text(facts.compactMap { $0 }.joined(separator: "  "))
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            actions().fixedSize()
        }
    }

    private func catalogQuickActions(_ item: CatalogItem) -> some View {
        HStack(spacing: 6) {
            catalogQuickActionButtons(item)
            ScoreDetailActionMenu(item: item).id(item.id)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private func catalogQuickActionButtons(_ item: CatalogItem) -> some View {
        ScoreActionButton(title: model.isFavorite(item) ? "已收藏" : "收藏", symbol: model.isFavorite(item) ? "heart.fill" : "heart", action: { model.toggleFavorite(for: item) })
            .disabled(item.id.hasPrefix("imported-"))
            .help(item.id.hasPrefix("imported-") ? "本机导入谱暂不支持收藏" : "收藏这首曲谱")
        ScoreActionButton(title: model.isQueued(item) ? "移出待练" : "加入待练", symbol: model.isQueued(item) ? "text.badge.minus" : "text.badge.plus", prominent: true, action: { model.toggleQueue(for: item) })
            .disabled(item.id.hasPrefix("imported-"))
            .help(item.id.hasPrefix("imported-") ? "本机导入谱暂不支持加入待练" : "加入或移出待练列表")
        ScoreActionButton(title: "分享", symbol: "square.and.arrow.up", action: { model.share(item) })
    }

    private func personalActions(_ score: PersonalScore) -> some View {
        NativeScoreDetailFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
            ScoreActionButton(title: "改编到工坊", symbol: "square.and.pencil", action: { model.navigate(.studioScore(id: score.id)) })
            ScoreActionButton(title: "练习回顾", symbol: "metronome", prominent: true, action: { model.preparePracticeScore(score.id); model.navigate(.practice(scoreID: score.id)) })
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func scoreDescription(_ item: CatalogItem) -> String {
        let form = item.sheetForm > 0 ? item.sheetFormLabel : "曲谱"
        let formName = form.hasSuffix("谱") ? String(form.dropLast()) : form
        if item.difficulty == 0 { return "\(categoryName(item.category))\(form)，适合吉他爱好者学习弹唱" }
        let descriptions = [
            1: "适合完全没接触过吉他的初学者，和弦简单、节奏平稳，容易上手。",
            2: "节奏简单易上手，适合刚入门、正在积累曲库的吉他爱好者。",
            3: "节奏与和弦有一定变化，适合有一定基础的练习者。",
            4: "指法与节奏较复杂，适合中高级进阶练习。",
            5: "编配完整、难度较高，适合专业水平的演奏者。",
        ]
        return "\(item.difficultyLabel)\(formName)谱，\(descriptions[min(5, max(1, item.difficulty))] ?? "适合对应水平的练习者。")"
    }

    private func screenshotAndMetadata(_ item: CatalogItem) -> some View {
        HStack(alignment: .top, spacing: 32) {
            if let screenshot = nonempty(item.screenshotURL) {
                CatalogThumbnail(reference: screenshot, contentRoot: model.contentRoot, size: CGSize(width: 420, height: 270))
            }
            VStack(alignment: .leading, spacing: 14) {
                PaperPageTitle(title: "曲谱信息")
                Text(scoreDescription(item))
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 8) {
                    Group {
                        metadata("曲风", styleName(item.style))
                        metadata("调弦", item.tuningText ?? item.tuning ?? "未标注")
                        metadata("拍号", item.timeSignature ?? "未标注")
                        metadata("变调夹", item.capo.map { "第 \($0) 品" } ?? "未标注")
                        metadata("速度", item.bpm.map { "每分钟 \($0) 拍" } ?? "未标注")
                        metadata("格式", item.format.uppercased())
                    }
                    Group {
                        metadata("热度", item.displayHeat)
                        metadata("上传者", item.uploader ?? "未标注")
                        metadata("发布日期", (item.publishDate ?? item.createdAt).map { String($0.prefix(10)) } ?? "未标注")
                        if let updatedAt = item.updatedAt { metadata("更新日期", String(updatedAt.prefix(10))) }
                        if !tags(for: item).isEmpty { metadata("标签", tags(for: item).joined(separator: "、")) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 20)
    }

    private func metadata(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).foregroundStyle(MIMIPalette.muted).frame(width: 56, alignment: .leading)
            Text(value).foregroundStyle(MIMIPalette.ink).lineLimit(2).textSelection(.enabled)
        }
        .font(.system(size: MIMITypeSize.body))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func relatedSection(_ items: [CatalogItem], category: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                PaperPageTitle(title: "相近的曲谱")
                Spacer()
                QuietButton(title: "更多") { model.navigate(.catalog(CatalogCategory(rawValue: category) ?? .all)) }
            }
            ForEach(items) { item in
                Button { model.openCatalogItem(item) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(item.title)
                            .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                            .foregroundStyle(MIMIPalette.ink)
                        Text(item.artist ?? "未知歌手")
                        Spacer(minLength: 12)
                        Text([item.key.map { "\($0) 调" }, item.sheetFormLabel, item.difficulty > 0 ? item.difficultyLabel : nil].compactMap { $0 }.joined(separator: "  "))
                    }
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
                    .lineLimit(1)
                }
                .buttonStyle(RuledRowButtonStyle())
            }
        }
        .padding(.top, 20)
    }

    private func recentHistorySection(for item: CatalogItem) -> some View {
        let recent = Array(model.recentEntries.filter { $0.id != item.id && ($0.category == item.category || $0.artist == item.artist) }.prefix(6))
        return Group {
            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    PaperPageTitle(title: "最近看过")
                    ForEach(recent) { entry in
                        Button { model.navigate(.score(id: entry.id.hasPrefix("catalog:") ? String(entry.id.dropFirst("catalog:".count)) : entry.id)) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(entry.title)
                                    .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                                    .foregroundStyle(MIMIPalette.ink)
                                Text(entry.artist ?? "")
                                Spacer(minLength: 12)
                                Text(Date(timeIntervalSince1970: entry.time / 1_000).formatted(date: .abbreviated, time: .shortened))
                            }
                            .font(.system(size: MIMITypeSize.body))
                            .foregroundStyle(MIMIPalette.muted)
                            .lineLimit(1)
                        }
                        .buttonStyle(RuledRowButtonStyle())
                    }
                }
                .padding(.top, 20)
            }
        }
    }

    private func nonempty(_ value: String?) -> String? { value?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
    private func tags(for item: CatalogItem) -> [String] {
        guard let rawTags = nonempty(item.tags) else { return [] }
        let values: [String]
        if let data = rawTags.data(using: .utf8), let decoded = try? JSONDecoder().decode([String].self, from: data) {
            values = decoded
        } else if rawTags.hasPrefix("[") && rawTags.hasSuffix("]") {
            return []
        } else {
            values = rawTags.split(whereSeparator: { ",，;；|#、\n".contains($0) }).map(String.init)
        }
        return values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private func categoryName(_ value: String) -> String {
        switch value.lowercased() { case "guitar": return "吉他"; case "ukulele": return "尤克里里"; case "bass": return "贝斯"; default: return value }
    }
    private func styleName(_ value: Int?) -> String {
        guard let value else { return "未标注" }
        return [101: "流行", 102: "摇滚", 103: "民谣", 105: "配乐", 107: "乡村", 109: "金属"][value] ?? "其他"
    }
}

private struct NativeScoreDetailFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widthLimit = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widestRow: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + horizontalSpacing + size.width > widthLimit {
                widestRow = max(widestRow, x)
                y += rowHeight + verticalSpacing
                x = 0
                rowHeight = 0
            }
            if x > 0 { x += horizontalSpacing }
            x += size.width
            rowHeight = max(rowHeight, size.height)
        }

        widestRow = max(widestRow, x)
        return CGSize(width: widthLimit.isFinite ? widthLimit : widestRow, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + horizontalSpacing + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            if x > bounds.minX { x += horizontalSpacing }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            x += size.width
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct ScoreDetailActionMenu: View {
    @EnvironmentObject private var model: AppModel
    let item: CatalogItem

    var body: some View {
        Menu {
            Button {
                NotificationCenter.default.post(name: Notification.Name("MIMI.TogglePlayback"), object: nil)
            } label: {
                Label("播放 / 暂停曲谱", systemImage: "playpause.fill")
            }
            Button("改编到制谱工坊") { model.navigate(.studioClone(sourceID: item.id)) }
            Button("加入练习并打开回顾") { model.preparePracticeScore(item.id); model.navigate(.practice(scoreID: item.id)) }
            Divider()
            Button("下载原始曲谱…") { model.openDownload(for: item) }
            Button("复制曲谱链接") { model.copyShareLink(for: item) }
            Button("分享曲谱…") { model.share(item) }
        } label: {
            Label("更多", systemImage: "ellipsis")
                .font(.system(size: MIMITypeSize.body, weight: .medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(MIMIPalette.ink)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("播放、改编、下载或分享")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}