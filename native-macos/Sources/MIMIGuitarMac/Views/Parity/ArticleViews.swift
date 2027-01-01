import MIMICore
import SwiftUI

struct ArticleListView: View {
    @EnvironmentObject private var model: AppModel
    var isSearchResults = false

    @State private var selectedCategory: String = "全部"
    private let categories = ["全部", "软件教程", "演奏技巧", "乐理视奏", "琴房心得", "选琴指南"]

    private var rawRows: [CatalogArticle] { isSearchResults ? model.searchArticles : model.articles }

    private var cleanRows: [CatalogArticle] {
        rawRows.filter { a in
            let isClean = !a.title.hasPrefix("测试文章") && !a.title.hasPrefix("M7 验收文章")
            if selectedCategory == "全部" {
                return isClean
            } else {
                return isClean && (a.category == selectedCategory)
            }
        }
    }

    private var pageCount: Int { max(1, Int(ceil(Double(model.articleTotal) / 9))) }
    private var searchQuery: String { isSearchResults ? model.searchText : model.articleSearch }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text(isSearchResults ? "文章搜索结果" : "专栏")
                    .font(MIMITheme.displayFont(size: MIMITypeSize.title, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(categories, id: \.self) { category in
                    Button(category) { selectedCategory = category }
                        .buttonStyle(UnderlineTabStyle(isSelected: selectedCategory == category))
                }
                Spacer(minLength: 8)
            }
            HStack(alignment: .center, spacing: 16) {
                TextField("搜索文章", text: isSearchResults ? $model.searchText : $model.articleSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: MIMITypeSize.body))
                    .onSubmit { model.searchArticlesDidChange() }
                    .padding(.horizontal, 10)
                    .frame(width: 260, height: 32)
                    .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
                    .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))
                Button("最新") { model.articleSort = .newest }
                    .buttonStyle(UnderlineTabStyle(isSelected: model.articleSort == .newest))
                Button("最热") { model.articleSort = .popular }
                    .buttonStyle(UnderlineTabStyle(isSelected: model.articleSort == .popular))
                if model.articleListIsLoading { ProgressView().controlSize(.small) }
                Spacer(minLength: 8)
                Button("写文章") { model.navigate(.publishArticle) }
                    .buttonStyle(PaperSecondaryButtonStyle())
            }

            if let message = model.articleListMessage {
                HStack(alignment: .top, spacing: 12) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.soundingText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("重试") { retryArticleList() }
                        .buttonStyle(PaperSecondaryButtonStyle()).disabled(model.articleListIsLoading)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(MIMIPalette.soundingText.opacity(0.07), in: RoundedRectangle(cornerRadius: MIMIRadius.sheet))
                .overlay(RoundedRectangle(cornerRadius: MIMIRadius.sheet).stroke(MIMIPalette.soundingText.opacity(0.2), lineWidth: 1))
                .accessibilityElement(children: .contain)
            }

            if model.articleListIsLoading && cleanRows.isEmpty {
                ContentEmptyStrip(title: "正在载入文章", detail: "")
            } else if cleanRows.isEmpty && model.articleListMessage == nil {
                ContentEmptyStrip(title: searchQuery.isEmpty ? "这一类还没有文章" : "没有找到与“\(searchQuery)”有关的文章", detail: searchQuery.isEmpty ? "" : "换一个更短的词试试。")
            } else {
                VStack(spacing: 0) {
                    ForEach(cleanRows) { article in
                        ArticleRow(article: article) { model.navigate(.article(id: article.id)) }
                    }
                }
            }

            if !isSearchResults && model.articlePage == 1 {
                ArticleQuickReference { id in model.navigate(.article(id: id)) }
                    .padding(.top, 20)
            }

            // Pagination Controls
            if pageCount > 1 {
                HStack(spacing: 9) {
                    if model.articlePage > 1 {
                        Button("上一页") { model.setArticlePage(model.articlePage - 1) }.buttonStyle(PaperSecondaryButtonStyle())
                    }
                    ForEach(1...pageCount, id: \.self) { page in
                        Button("\(page)") { model.setArticlePage(page) }.buttonStyle(PageNumberStyle(selected: model.articlePage == page))
                    }
                    if model.articlePage < pageCount {
                        Button("下一页") { model.setArticlePage(model.articlePage + 1) }.buttonStyle(PaperSecondaryButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
            }

            if !isSearchResults {
                ScoreFinderSection()
                    .padding(.top, 40)
                    .id(ScoreFinderSection.anchor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .onAppear {
            if !isSearchResults { model.loadArticles(immediately: true) }
        }
        .onChange(of: model.articleSort) { _ in model.articleSortDidChange() }
        .onChange(of: model.searchText) { _ in if isSearchResults { model.searchArticlesDidChange() } }
        .onChange(of: model.articleSearch) { _ in if !isSearchResults { model.searchArticlesDidChange() } }
    }

    private func retryArticleList() {
        if model.bootstrapMessage != nil || model.contentRoot == nil { model.retryBootstrap() }
        else if isSearchResults { model.searchArticlesDidChange() }
        else { model.loadArticles(immediately: true) }
    }
}

struct ArticleDetailView: View {
    @EnvironmentObject private var model: AppModel
    let articleID: String

    private var relatedArticles: [CatalogArticle] {
        model.articles.filter { $0.id != articleID && !$0.title.hasPrefix("测试") && !$0.title.hasPrefix("M7") }.prefix(3).map { $0 }
    }

    var body: some View {
        Group {
            if let article = model.selectedArticle, article.id == articleID {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 16) {
                        QuietButton(title: "返回专栏") { returnToArticleList() }
                        Spacer()
                        QuietButton(title: "复制标题") { copyArticleTitle(article.title) }
                        QuietButton(title: "分享") { shareArticle(article) }
                    }
                    .padding(.bottom, 24)

                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(article.title)
                                .font(MIMITheme.displayFont(size: MIMITypeSize.title, weight: .bold))
                                .foregroundStyle(MIMIPalette.ink)
                                .lineSpacing(6)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            Text([article.category, articleDate(article.createdAt), "\(articleHeat(article.views)) 次阅读"].compactMap { $0 }.joined(separator: "  "))
                                .font(.system(size: MIMITypeSize.body))
                                .foregroundStyle(MIMIPalette.muted)
                        }
                        .padding(.bottom, 28)

                        ArticleEditorialContent(articleID: article.id, content: article.content)
                            .padding(.bottom, 36)

                    }
                    .frame(maxWidth: 860, alignment: .leading)

                    if !relatedArticles.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            PaperPageTitle(title: "接着读")
                            ForEach(relatedArticles) { related in
                                ArticleRow(article: related) { model.navigate(.article(id: related.id)) }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if model.articleDetailIsLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在载入文章…").font(MIMITheme.bodyFont(size: 13, weight: .medium))
                    Text("文章正文正在从本机索引读取。")
                        .font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMIPalette.muted)
                }.frame(maxWidth: .infinity, minHeight: 240).mimiCard(fill: MIMIPalette.surface)
            } else if let message = model.articleDetailMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 24)).foregroundStyle(MIMIPalette.soundingText)
                    Text("文章暂时无法载入").font(MIMITheme.displayFont(size: 18, weight: .semibold))
                    Text(message).font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted).multilineTextAlignment(.center).textSelection(.enabled)
                    HStack(spacing: 9) {
                        Button("重试") { retryArticle() }.buttonStyle(PaperProminentButtonStyle())
                        Button("返回文章列表") { returnToArticleList() }.buttonStyle(PaperSecondaryButtonStyle())
                    }
                }.frame(maxWidth: .infinity, minHeight: 280).mimiCard(fill: MIMIPalette.surface)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "text.book.closed").font(.system(size: 24, weight: .light)).foregroundStyle(MIMIPalette.wound)
                    Text("未找到这篇文章").font(MIMITheme.displayFont(size: 18, weight: .semibold))
                    Text("请检查文章编号，或返回文章列表重新选择。")
                        .font(MIMITheme.bodyFont(size: 13)).foregroundStyle(MIMIPalette.muted)
                    Button("返回文章列表") { returnToArticleList() }.buttonStyle(PaperSecondaryButtonStyle())
                }.frame(maxWidth: .infinity, minHeight: 280).mimiCard(fill: MIMIPalette.surface)
            }
        }.onAppear { if model.selectedArticle?.id != articleID { model.loadArticle(id: articleID) } }
    }

    private func articleDate(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return String(value.prefix(10))
    }

    private func articleHeat(_ views: Int) -> String {
        guard views >= 10_000 else { return "\(views)" }
        return String(format: "%.1f万", locale: Locale(identifier: "en_US_POSIX"), Double(views) / 10_000)
    }

    private func returnToArticleList() {
        if model.canNavigateBack { model.navigateBack() }
        else { model.navigate(.articles) }
    }

    private func retryArticle() {
        if model.bootstrapMessage != nil || model.contentRoot == nil { model.retryBootstrap() }
        else { model.loadArticle(id: articleID) }
    }

    private func shareArticle(_ article: CatalogArticle) {
        guard let url = model.articleShareURL(id: article.id) else {
            model.presentAlert(title: "分享地址不可用", message: "当前文章服务地址无效或尚未配置，无法生成文章链接。你仍可复制标题后手动分享。")
            return
        }
        guard let content = NSApp.keyWindow?.contentView else {
            model.presentAlert(title: "无法打开分享面板", message: "当前窗口不可用，请稍后重试，或使用“复制标题”。")
            return
        }
        let picker = NSSharingServicePicker(items: [article.title, url])
        picker.show(relativeTo: content.bounds, of: content, preferredEdge: .minY)
    }

    private func copyArticleTitle(_ title: String) {
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(title, forType: .string) {
            model.presentAlert(title: "文章标题已复制", message: "可以粘贴分享文章标题。")
        } else {
            model.presentAlert(title: "无法复制文章标题", message: "剪贴板暂时不可用，请重试。")
        }
    }
}

struct PublishArticleView: View {
    @EnvironmentObject private var model: AppModel
    private var titleValid: Bool { !model.articleTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.articleTitle.count <= 100 }
    private var bodyValid: Bool { model.articleContent.trimmingCharacters(in: .whitespacesAndNewlines).count >= 10 }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            PaperPageHeader(title: "发布文章", subtitle: "把练琴心得、乐理笔记或曲谱解析分享给更多琴友。")
            if model.remoteUser == nil {
                VStack(spacing: 13) { Text("发布文章需要登录").font(MIMITheme.displayFont(size: 18, weight: .semibold)); Button("去登录") { model.navigate(.login) }.buttonStyle(PaperProminentButtonStyle()) }.frame(maxWidth: .infinity, minHeight: 180).mimiCard(fill: MIMIPalette.surface)
            } else {
                VStack(alignment: .leading, spacing: 15) {
                    labeledInput("标题", hint: "文章标题，最多 100 个字符") { TextField("文章标题", text: $model.articleTitle).textFieldStyle(.roundedBorder).onChange(of: model.articleTitle) { if $0.count > 100 { model.articleTitle = String($0.prefix(100)) } } }
                    labeledInput("分类", hint: "如：入门 / 乐理 / 技巧") { Picker("分类", selection: $model.articleCategory) { ForEach(["技巧", "入门", "乐理", "曲谱解析", "练习心得", "资讯"], id: \.self) { Text($0).tag($0) } }.frame(width: 220) }
                    VStack(alignment: .leading, spacing: 6) { Text("内容").font(MIMITheme.bodyFont(size: 13, weight: .semibold)); Text("支持 Markdown 排版，段落用空行分隔。正文至少 10 个字符。").font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMIPalette.muted); TextEditor(text: $model.articleContent).font(MIMITheme.bodyFont(size: 13)).frame(minHeight: 260).padding(6).background(MIMIPalette.ground, in: RoundedRectangle(cornerRadius: MIMIRadius.control)).overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1)) }
                    if let message = model.accountMessage { PaperNotice(text: message, error: model.accountMessageIsError) }
                    HStack { Button("发布") { model.publishArticle() }.buttonStyle(PaperProminentButtonStyle()).disabled(!titleValid || !bodyValid || model.articleBusy); if model.articleBusy { ProgressView().controlSize(.small) }; Button("取消") { model.navigate(.articles) }.buttonStyle(PaperSecondaryButtonStyle()) }
                    Text("发布会向已配置的真实文章 API 发送内容；失败时保留草稿并显示服务器错误。不会生成伪成功状态。")
                        .font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMIPalette.muted)
                }.padding(22).mimiCard(radius: 20, fill: MIMIPalette.surface)
            }
        }.frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity, alignment: .top).padding(.top, 9)
    }
    private func labeledInput<Content: View>(_ label: String, hint: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(label).font(MIMITheme.bodyFont(size: 13, weight: .semibold)); content(); Text(hint).font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMIPalette.muted) }
    }
}

