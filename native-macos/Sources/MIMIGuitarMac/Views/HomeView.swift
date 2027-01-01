import MIMICore
import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var model: AppModel

    private static let artists = ["周杰伦", "陶喆", "赵雷", "痛仰", "押尾桑", "岸部真明", "蔡健雅"]

    /// Six songs from the curated set, starting at a different one on every launch.
    private var todaysSongs: [CatalogItem] {
        let all = model.homeMasterpieces
        guard !all.isEmpty else { return [] }
        return (0..<min(6, all.count)).map { all[(model.heroIndex + $0) % all.count] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 56) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("今天弹哪一首")
                        .font(MIMITheme.displayFont(size: MIMITypeSize.title, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if model.homeMasterpieces.count > 6 {
                        QuietButton(title: "换一组") { model.heroIndex = (model.heroIndex + 6) % model.homeMasterpieces.count }
                    }
                }
                if model.homeMasterpieces.isEmpty, !model.isLoadingHome, let message = model.bootstrapMessage {
                    Text(message)
                        .font(.system(size: MIMITypeSize.body))
                        .foregroundStyle(MIMIPalette.soundingText)
                }
                HomeSongStrings(items: todaysSongs, controller: model.auditionController, onOpen: { model.openCatalogItem($0) })
            }
            HomePracticeSection()
            HomeRankingSection(artists: Self.artists)
            if !model.homeArticles.isEmpty { articles }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { model.pickInitialHeroIfNeeded() }
    }

    private var articles: some View {
        VStack(alignment: .leading, spacing: 8) {
            HomeSectionTitle(title: "专栏", action: "全部文章") { model.navigate(.articles) }
            ForEach(model.homeArticles) { article in
                Button { model.navigate(.article(id: article.id)) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(article.title)
                            .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                            .foregroundStyle(MIMIPalette.ink)
                        Spacer(minLength: 12)
                        if let category = article.category {
                            Text(category)
                                .font(.system(size: MIMITypeSize.body))
                                .foregroundStyle(MIMIPalette.muted)
                        }
                    }
                    .lineLimit(1)
                }
                .buttonStyle(RuledRowButtonStyle())
            }
        }
    }
}

// MARK: - Practice

private struct HomePracticeSection: View {
    @EnvironmentObject private var model: AppModel

    private var latest: PracticeSession? { model.personalSnapshot.sessions.max { $0.updatedAt < $1.updatedAt } }
    private var waitingCount: Int {
        model.personalSnapshot.practiceItems.filter { $0.status == .todo || $0.status == .practicing }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HomeSectionTitle(title: "继续练习", action: "打开练习") { model.navigate(.practice(scoreID: nil)) }
            if let latest {
                let score = model.personalScoresByID[latest.scoreId]
                let minutes = Int(latest.slices.reduce(0) { $0 + $1.durationMs } / 60_000)
                Button { model.navigate(.practice(scoreID: latest.scoreId)) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(score?.title ?? "曲谱已不在这台 Mac 上")
                            .font(MIMITheme.displayFont(size: MIMITypeSize.subheading, weight: .bold))
                            .foregroundStyle(MIMIPalette.ink)
                        Text(latest.note.isEmpty ? (score?.artist ?? "") : latest.note)
                            .font(.system(size: MIMITypeSize.body))
                            .foregroundStyle(MIMIPalette.muted)
                        Spacer(minLength: 12)
                        Text("上次练了 \(max(1, minutes)) 分钟，还有 \(waitingCount) 首待练")
                            .font(.system(size: MIMITypeSize.body).monospacedDigit())
                            .foregroundStyle(MIMIPalette.muted)
                    }
                    .lineLimit(1)
                }
                .buttonStyle(RuledRowButtonStyle())
            } else {
                Text(waitingCount > 0
                     ? "有 \(waitingCount) 首待练。打开其中一首开始练习，进度会留在这里。"
                     : "打开任意曲谱，选择“加入练习”。练到哪里、多快，都会留在这里。")
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
                    .padding(.vertical, 8)
            }
        }
    }
}

// MARK: - Ranking

private struct HomeRankingSection: View {
    @EnvironmentObject private var model: AppModel
    let artists: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                Text("热门曲谱")
                    .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                ForEach(RankingPeriod.allCases) { period in
                    Button(period.title) { model.loadRankings(for: period) }
                        .buttonStyle(UnderlineTabStyle(isSelected: model.rankingPeriod == period))
                }
                Spacer()
                QuietButton(title: "全部曲谱") {
                    model.navigate(.catalog(.all))
                    model.sort = .popular
                    model.sortDidChange()
                }
            }
            let rows = Array(model.homeRankings.prefix(10))
            if rows.isEmpty {
                Text("这段时间还没有榜单。")
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
                    .padding(.vertical, 8)
            } else {
                HStack(alignment: .top, spacing: 40) {
                    column(rows, 0..<min(5, rows.count))
                    column(rows, min(5, rows.count)..<rows.count)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("按歌手找")
                    .foregroundStyle(MIMIPalette.muted)
                ForEach(artists, id: \.self) { artist in
                    QuietButton(title: artist) { model.navigate(.search(query: artist, domain: .all)) }
                }
            }
            .font(.system(size: MIMITypeSize.body))
            .padding(.top, 10)
        }
    }

    private func column(_ rows: [CatalogItem], _ range: Range<Int>) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(range), id: \.self) { index in
                let item = rows[index]
                Button { model.openCatalogItem(item) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.system(size: MIMITypeSize.body).monospacedDigit())
                            .foregroundStyle(MIMIPalette.muted)
                            .frame(width: 18, alignment: .trailing)
                        Text(item.title)
                            .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                            .foregroundStyle(MIMIPalette.ink)
                        Text(item.artist ?? "未知歌手")
                            .font(.system(size: MIMITypeSize.body))
                            .foregroundStyle(MIMIPalette.muted)
                        Spacer(minLength: 8)
                        Text(item.displayHeat)
                            .font(.system(size: MIMITypeSize.body).monospacedDigit())
                            .foregroundStyle(MIMIPalette.muted)
                    }
                    .lineLimit(1)
                }
                .buttonStyle(RuledRowButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

// MARK: - Shared

private struct HomeSectionTitle: View {
    let title: String
    let action: String
    let onAction: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
                .foregroundStyle(MIMIPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            QuietButton(title: action, action: onAction)
        }
    }
}
