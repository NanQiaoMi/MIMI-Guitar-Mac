import AppKit
import MIMICore
import SwiftUI
import UniformTypeIdentifiers

private struct PracticeDayBucket: Identifiable {
    let date: Date
    let durationMs: Double
    var id: TimeInterval { date.timeIntervalSince1970 }
}

struct PracticeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.mimiViewportHeight) private var viewportHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("mimi.motion.preference") private var motionPreference = "system"
    @State private var activeScoreID: String?
    @State private var didResolveInitialPracticeSelection = false
    @State private var focusedReviewSessionID: String?
    @State private var showCompleted = false

    private var motionPolicy: MIMIMotionPolicy {
        .resolve(preference: motionPreference, reduceMotion: reduceMotion)
    }

    private var scores: [PersonalScore] { model.personalScores }
    private var activePracticeScores: [PersonalScore] {
        model.practiceItems.filter { $0.status != .archived }.compactMap { item in
            scores.first(where: { $0.id == item.scoreId })
        }
    }
    private var practiceRows: [(PracticeItem, PersonalScore)] {
        model.practiceItems.compactMap { item in (model.personalScoresByID[item.scoreId] ?? scores.first(where: { $0.id == item.scoreId })).map { (item, $0) } }
            .filter { showCompleted ? $0.0.status == .mastered : $0.0.status == .todo || $0.0.status == .practicing }
    }
    private var sessions: [PracticeSession] { model.personalSnapshot.sessions.sorted { $0.updatedAt > $1.updatedAt } }
    private var recentSessions: [PracticeSession] { Array(sessions.prefix(12)) }
    private var requestedScore: PersonalScore? {
        guard let activeScoreID else { return nil }
        return scores.first(where: {
            $0.id == activeScoreID || ($0.source == "catalog" && ($0.sourceId == activeScoreID || "catalog:\($0.sourceId)" == activeScoreID))
        })
    }
    private var activeScore: PersonalScore? {
        guard let requestedScore,
              model.practiceItems.contains(where: { $0.scoreId == requestedScore.id && $0.status != .archived }) else { return nil }
        return requestedScore
    }
    private var selectionErrorMessage: String? {
        guard activeScoreID != nil else { return nil }
        guard let requestedScore else { return "请求的曲谱已从本机资料移除，或尚未加入待练。" }
        guard let queueItem = model.practiceItems.first(where: { $0.scoreId == requestedScore.id }) else {
            return "这份曲谱目前不在待练列表中；请先从“我的谱”加入待练。"
        }
        if queueItem.status == .archived { return "这份曲谱已归档，请先从“我的谱”恢复到待练。" }
        return nil
    }
    private var selectedReview: PracticeSession? { sessions.first(where: { $0.id == focusedReviewSessionID }) }
    private var totalTime: Double { sessions.flatMap(\.slices).reduce(0) { $0 + $1.durationMs } }
    private var localCalendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "zh_CN")
        value.timeZone = .current
        return value
    }
    private var dayBuckets: [PracticeDayBucket] {
        let calendar = localCalendar
        let today = calendar.startOfDay(for: Date())
        guard let firstDay = calendar.date(byAdding: .day, value: -6, to: today) else { return [] }
        let dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: firstDay) }
        var totals = Dictionary(uniqueKeysWithValues: dates.map { (calendar.startOfDay(for: $0), 0.0) })
        var unique = Set<String>()
        for session in model.personalSnapshot.sessions {
            for slice in session.slices {
                let uniqueKey = "\(session.id)\u{0}\(slice.id)"
                guard unique.insert(uniqueKey).inserted, slice.startedAt.isFinite, slice.durationMs.isFinite,
                      slice.startedAt >= 0, slice.durationMs > 0 else { continue }
                var cursor = Date(timeIntervalSince1970: slice.startedAt / 1000)
                let end = cursor.addingTimeInterval(slice.durationMs / 1000)
                while cursor < end, let interval = calendar.dateInterval(of: .day, for: cursor) {
                    let next = min(end, interval.end)
                    let day = calendar.startOfDay(for: cursor)
                    if totals[day] != nil { totals[day, default: 0] += next.timeIntervalSince(cursor) * 1000 }
                    guard next > cursor else { break }
                    cursor = next
                }
            }
        }
        return dates.map { day in PracticeDayBucket(date: day, durationMs: totals[calendar.startOfDay(for: day)] ?? 0) }
    }
    private var reviewWarnings: [String] {
        var result: [String] = []
        for session in model.personalSnapshot.sessions {
            for slice in session.slices where slice.id.isEmpty || !slice.startedAt.isFinite || !slice.durationMs.isFinite || slice.startedAt < 0 || slice.durationMs <= 0 {
                result.append("练习记录 \(session.id) 中有无效时段，未计入汇总")
            }
            if !scores.contains(where: { $0.id == session.scoreId }) { result.append("练习记录 \(session.id) 所关联的曲谱缺失") }
        }
        return Array(NSOrderedSet(array: result)) as? [String] ?? result
    }

    private static let dailyTips: [String] = [
        "慢练是通往飞速的唯一捷径：在 50% 速度下确保每个音清晰饱满，肌肉记忆自会成倍加速。",
        "左手换把位时拇指切忌大力抓握琴颈，先放松滑行再落指，换弦更轻盈自然。",
        "小节拆分法：把卡手的难点单独圈出 1~2 小节开启循环跟弹，攻克后再连贯演奏。",
        "倾听时值的饱满度：不仅要把音符弹对，更要让每个时值充分延展，伴奏与主旋律才能真正呼吸。",
        "节拍器是乐手最好的朋友：在节奏的律动中寻找松弛感，保持稳定的内拍比盲目提速更重要。",
        "右手拨弦手指以 45 度角切入琴弦，发出的音色最温润结实，避免干瘪杂音。",
        "温故而知新：每次练新曲子前，花 5 分钟弹一首完全掌握的老歌热身，迅速找回最佳手感。"
    ]

    private var dailyTipText: String {
        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        return Self.dailyTips[abs(dayOfYear) % Self.dailyTips.count]
    }

    /// Days practised in a row within the last week. Today counts only once practice has started.
    private func streakDays(_ buckets: [PracticeDayBucket]) -> Int {
        var days = buckets[...]
        if let today = days.last, today.durationMs <= 0 { days = days.dropLast() }
        return days.reversed().prefix { $0.durationMs > 0 }.count
    }

    private struct RecommendedScoreItem: Identifiable {
        let searchTitle: String
        let artist: String
        let reason: String
        var id: String { searchTitle }
    }

    private static let recommendedScores = [
        RecommendedScoreItem(searchTitle: "卡农", artist: "帕赫贝尔", reason: "和弦分解，练右手琶音轮指"),
        RecommendedScoreItem(searchTitle: "小步舞曲", artist: "巴赫", reason: "两个独立声部，练左手指尖力量"),
        RecommendedScoreItem(searchTitle: "爱的罗曼史", artist: "西班牙民谣", reason: "高低音呼应，练右手力度层次"),
        RecommendedScoreItem(searchTitle: "天空之城", artist: "久石让", reason: "慢速旋律加基础和弦，练连贯"),
    ]

    private static let chordDrills: [(name: String, fingering: String)] = [
        ("C", "X 3 2 0 1 0"), ("G", "3 2 0 0 0 3"), ("Am", "X 0 2 2 1 0"),
        ("Em", "0 2 2 0 0 0"), ("Fmaj7", "X X 3 2 1 0"), ("Dm", "X X 0 2 3 1"),
    ]

    /// Opens the practice player for a recommended piece, or searches for it when it is not at hand.
    private func practise(_ item: RecommendedScoreItem) {
        guard let match = model.items.first(where: { $0.title.localizedCaseInsensitiveContains(item.searchTitle) }) else {
            model.navigate(.search(query: item.searchTitle, domain: .all))
            return
        }
        model.preparePracticeScore(match.id)
        activeScoreID = "catalog:\(match.id)"
        model.navigate(.practice(scoreID: match.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: model.isScoreFocused ? 0 : 36) {
            let buckets = dayBuckets
            focusChrome {
                VStack(alignment: .leading, spacing: 18) {
                    practiceHeader(buckets)
                    if !activePracticeScores.isEmpty {
                        practiceScoreConsole
                    }
                }
            }
            if let activeScore, let root = model.contentRoot, let store = model.personalStore {
                NativePlayerPane(
                    item: nil,
                    personalScore: activeScore,
                    contentRoot: root,
                    personalStore: store,
                    mode: .practice,
                    onPersonalDataChanged: model.personalDataDidChange,
                    isFocused: model.isScoreFocused,
                    viewportHeight: model.isScoreFocused ? viewportHeight : nil,
                    onToggleFocus: { model.toggleScoreFullscreen() }
                )
                .frame(minHeight: model.isScoreFocused ? (viewportHeight ?? 640) : 640, maxHeight: model.isScoreFocused ? .infinity : nil)
                .mimiCard(radius: 20, fill: MIMITheme.paperWhite)
            } else if let selectionErrorMessage {
                PaperNotice(text: selectionErrorMessage, error: true)
            } else if activeScoreID != nil {
                PaperNotice(text: "本机个人资料尚未就绪，无法载入这份练习曲谱。", error: true)
            } else if activePracticeScores.isEmpty {
                practiceEmptyStateHub
            }
            focusChrome { practiceQueueManagement }
            focusChrome { practiceReview(buckets) }
            focusChrome { practiceToolbelt }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: model.isScoreFocused ? viewportHeight : nil, alignment: .top)
        .animation(motionPolicy.allowsSpatialMotion ? motionPolicy.panelAnimation : nil, value: model.isScoreFocused)
        .onAppear {
            model.refreshPersonalData()
            applyPracticeRouteSelection(model.route)
        }
        .onChange(of: model.route) { route in applyPracticeRouteSelection(route) }
        .onChange(of: model.personalSnapshot) { _ in
            if !didResolveInitialPracticeSelection { selectInitialPracticeScoreIfAvailable() }
        }
    }

    private func focusChrome<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(model.isScoreFocused ? 0 : 1)
        }
        .frame(height: model.isScoreFocused ? 0 : nil, alignment: .top)
        .clipped()
        .allowsHitTesting(!model.isScoreFocused)
        .accessibilityHidden(model.isScoreFocused)
    }

    private func applyPracticeRouteSelection(_ route: NativeRoute) {
        guard case .practice(let requestedID) = route else { return }
        guard let requestedID else {
            activeScoreID = nil
            didResolveInitialPracticeSelection = false
            selectInitialPracticeScoreIfAvailable()
            return
        }
        let matchingScore = scores.first(where: {
            $0.id == requestedID || ($0.source == "catalog" && ($0.sourceId == requestedID || "catalog:\($0.sourceId)" == requestedID))
        })
        activeScoreID = matchingScore?.id ?? requestedID
        didResolveInitialPracticeSelection = true
    }

    private func selectInitialPracticeScoreIfAvailable() {
        guard !didResolveInitialPracticeSelection, let firstScore = activePracticeScores.first else { return }
        activeScoreID = firstScore.id
        didResolveInitialPracticeSelection = true
    }

    private func practiceHeader(_ buckets: [PracticeDayBucket]) -> some View {
        let today = buckets.last?.durationMs ?? 0
        let streak = streakDays(buckets)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("练习")
                    .font(MIMITheme.displayFont(size: MIMITypeSize.title, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 16)
                Text(today > 0 ? "今天练了 \(durationLabel(today))" : "今天还没开始")
                if streak > 1 { Text("连续 \(streak) 天") }
            }
            .font(.system(size: MIMITypeSize.body))
            .foregroundStyle(MIMIPalette.ink)
            Text(dailyTipText)
                .font(.system(size: MIMITypeSize.body))
                .foregroundStyle(MIMIPalette.muted)
        }
    }

    private var practiceScoreConsole: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(activeScore?.title ?? "选一首来练")
                .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
                .foregroundStyle(MIMIPalette.ink)
                .lineLimit(1)
            Text(activeScore.map { $0.artist.isEmpty ? "未知歌手" : $0.artist } ?? "共 \(activePracticeScores.count) 首待练")
                .font(.system(size: MIMITypeSize.body))
                .foregroundStyle(MIMIPalette.muted)
                .lineLimit(1)

            Spacer(minLength: 10)

            Menu {
                Button("全部待练曲谱…") {
                    activeScoreID = nil
                    didResolveInitialPracticeSelection = true
                }
                ForEach(activePracticeScores) { score in
                    Button {
                        activeScoreID = score.id
                        didResolveInitialPracticeSelection = true
                    } label: {
                        if activeScoreID == score.id {
                            Label(score.artist.isEmpty ? score.title : "\(score.title) · \(score.artist)", systemImage: "checkmark")
                        } else {
                            Text(score.artist.isEmpty ? score.title : "\(score.title) · \(score.artist)")
                        }
                    }
                }
            } label: {
                Text("换一首")
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.ink)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            QuietButton(title: "管理我的谱") { model.navigate(.library) }
        }
    }

    private var practiceEmptyStateHub: some View {
        VStack(alignment: .leading, spacing: 36) {
            VStack(alignment: .leading, spacing: 10) {
                Text("先选一首想练的曲子")
                    .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                Text("加入待练后，可以在这里放慢速度、循环难点小节。跟着伴奏练习的时间会自动记下来。")
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
                HStack(spacing: 10) {
                    Button("打开曲库") { model.navigate(.catalog(.all)) }.buttonStyle(PaperProminentButtonStyle())
                    Button("导入自己的谱") { model.navigate(.library) }.buttonStyle(PaperSecondaryButtonStyle())
                    Button("读练习技巧") { model.navigate(.articles) }.buttonStyle(PaperSecondaryButtonStyle())
                }
                .padding(.top, 6)
            }
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 6) {
                    PaperSectionTitle(title: "适合热身的曲子")
                    ForEach(Self.recommendedScores) { item in
                        Button { practise(item) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(item.searchTitle)
                                    .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                                    .foregroundStyle(MIMIPalette.ink)
                                Text(item.artist)
                                Spacer(minLength: 8)
                                Text(item.reason)
                            }
                            .font(.system(size: MIMITypeSize.body))
                            .foregroundStyle(MIMIPalette.muted)
                            .lineLimit(1)
                        }
                        .buttonStyle(RuledRowButtonStyle())
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    PaperSectionTitle(title: "五分钟和弦热身")
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 0) {
                        ForEach(Self.chordDrills, id: \.name) { drill in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(drill.name)
                                    .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                                    .foregroundStyle(MIMIPalette.ink)
                                    .frame(width: 52, alignment: .leading)
                                Text(drill.fingering)
                                    .font(.system(size: MIMITypeSize.body).monospacedDigit())
                                    .foregroundStyle(MIMIPalette.muted)
                            }
                            .modifier(RuledRow())
                        }
                    }
                }
                .frame(width: 360)
            }
        }
    }

    private func weekdayLabel(_ date: Date) -> String {
        let calendar = localCalendar
        if calendar.isDateInToday(date) { return "今天" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()), calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天"
        }
        let weekday = calendar.component(.weekday, from: date)
        let map = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return weekday < map.count ? map[weekday] : ""
    }

    private func practiceDays(_ buckets: [PracticeDayBucket]) -> some View {
        let longest = max(1_800_000, buckets.map(\.durationMs).max() ?? 0)
        let total = buckets.reduce(0) { $0 + $1.durationMs }
        let today = buckets.last?.durationMs ?? 0
        let goal: Double = 20 * 60 * 1000
        return VStack(alignment: .leading, spacing: 14) {
            PaperSectionTitle(title: "最近七天", detail: "共 \(durationLabel(total))，平均每天 \(durationLabel(total / Double(max(1, buckets.count))))")
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(buckets) { bucket in
                    let isToday = localCalendar.isDateInToday(bucket.date)
                    VStack(spacing: 6) {
                        Text(bucket.durationMs > 0 ? "\(Int(ceil(bucket.durationMs / 60_000)))" : "")
                            .monospacedDigit()
                        Rectangle()
                            .fill(bucket.durationMs > 0 ? MIMIPalette.ink : MIMIPalette.rule)
                            .frame(width: 18, height: bucket.durationMs > 0 ? max(3, 72 * bucket.durationMs / longest) : 1)
                        Text(weekdayLabel(bucket.date))
                            .fontWeight(isToday ? .semibold : .regular)
                    }
                    .font(.system(size: MIMITypeSize.caption))
                    .foregroundStyle(isToday ? MIMIPalette.ink : MIMIPalette.muted)
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(weekdayLabel(bucket.date))，\(durationLabel(bucket.durationMs))")
                }
            }
            .frame(height: 112, alignment: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(today >= goal ? "今天的 20 分钟练完了" : "今天的 20 分钟，还差 \(Int(ceil((goal - today) / 60_000))) 分钟")
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.ink)
                GuitarStringView(number: 4, progress: today > 0 ? today / goal : nil)
                    .frame(height: GuitarStringView.height)
                    .accessibilityHidden(true)
            }
        }
    }

    private var practiceQueueManagement: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                PaperPageTitle(title: "待练队列")
                Button("正在练") { showCompleted = false }.buttonStyle(UnderlineTabStyle(isSelected: !showCompleted))
                Button("已掌握") { showCompleted = true }.buttonStyle(UnderlineTabStyle(isSelected: showCompleted))
                Spacer(minLength: 8)
                Text("共练习 \(sessions.count) 次，\(durationLabel(totalTime))")
                    .font(.system(size: MIMITypeSize.body).monospacedDigit())
                    .foregroundStyle(MIMIPalette.muted)
            }
            if practiceRows.isEmpty {
                Text(showCompleted ? "还没有标为已掌握的曲目。" : "队列是空的。在曲库里打开一首曲谱，就能加入待练。")
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
                    .padding(.vertical, 10)
            } else {
                let latest = Dictionary(sessions.map { ($0.scoreId, $0.id) }, uniquingKeysWith: { first, _ in first })
                ForEach(practiceRows, id: \.0.scoreId) { entry, score in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(score.title)
                                .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                                .foregroundStyle(MIMIPalette.ink)
                            Text([score.artist.isEmpty ? "未知歌手" : score.artist, statusLabel(entry.status), entry.note.isEmpty ? nil : entry.note].compactMap { $0 }.joined(separator: "  "))
                                .font(.system(size: MIMITypeSize.body))
                                .foregroundStyle(MIMIPalette.muted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 8)
                        if let sessionID = latest[score.id] {
                            QuietButton(title: "看回顾") { focusedReviewSessionID = sessionID }
                        }
                        Button(activeScoreID == score.id ? "正在练" : "练这首") {
                            activeScoreID = score.id
                            model.preparePracticeScore(score.id)
                        }
                        .buttonStyle(PaperSecondaryButtonStyle())
                        .disabled(activeScoreID == score.id)
                    }
                    .modifier(RuledRow())
                }
            }
        }
    }

    private var practiceToolbelt: some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 8) {
                PaperSectionTitle(title: "慢练三步")
                Text("1. 先用原速听一遍，记住呼吸和重音。")
                Text("2. 圈出卡手的一两个小节，循环跟弹。")
                Text("3. 从一半速度起步，连续三遍不出错，再加快 5 拍。")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                PaperSectionTitle(title: "速度参考")
                Text("每分钟 60 拍：抒情慢板")
                Text("每分钟 80 拍：流行中速")
                Text("每分钟 100 拍：扫弦")
                Text("每分钟 120 拍：轻快")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: MIMITypeSize.body))
        .foregroundStyle(MIMIPalette.ink)
    }

    private func practiceReview(_ buckets: [PracticeDayBucket]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                PaperPageTitle(title: "练习回顾")
                Text("统计的是伴奏播放时间，按 \(TimeZone.current.identifier) 时区计算。")
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
            }
            if !reviewWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("有几条记录没有计入").fontWeight(.semibold)
                    ForEach(reviewWarnings, id: \.self) { Text($0) }
                }
                .font(.system(size: MIMITypeSize.body))
                .foregroundStyle(MIMIPalette.soundingText)
            }
            HStack(alignment: .top, spacing: 40) {
                practiceDays(buckets).frame(width: 340)
                VStack(alignment: .leading, spacing: 6) {
                    PaperSectionTitle(title: "最近练习")
                    if recentSessions.isEmpty {
                        Text("在播放器里跟着伴奏练习后，记录会出现在这里。")
                            .font(.system(size: MIMITypeSize.body))
                            .foregroundStyle(MIMIPalette.muted)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(recentSessions) { session in reviewSessionRow(session) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let session = selectedReview { reviewDetail(session) }
        }
    }

    private func reviewSessionRow(_ session: PracticeSession) -> some View {
        let score = scores.first(where: { $0.id == session.scoreId })
        let item = model.personalSnapshot.practiceItems.first(where: { $0.scoreId == session.scoreId })
        let availability: String = score == nil ? "曲谱已不可用" : item?.status == .archived ? "已归档" : item == nil ? "已移出待练" : "待练队列"
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(score?.title ?? "曲谱已不可用")
                    .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                Text([durationLabel(sessionDuration(session)), timestampLabel(session.updatedAt, timezone: session.timezone), statusLabel(session.state), availability].joined(separator: "  "))
                    .foregroundStyle(MIMIPalette.muted)
                if !session.note.isEmpty { Text(session.note).foregroundStyle(MIMIPalette.ink) }
            }
            .font(.system(size: MIMITypeSize.body))
            .lineLimit(1)
            Spacer(minLength: 8)
            QuietButton(title: "看回顾") { focusedReviewSessionID = session.id }
            if score != nil, item?.status == .archived {
                QuietButton(title: "去恢复") { model.showArchivedPracticeQueue() }
            } else if score != nil, item == nil {
                QuietButton(title: "去管理") { model.selectSection(.queue) }
            } else if let score {
                QuietButton(title: "练这首") { activeScoreID = score.id; model.preparePracticeScore(score.id) }
            }
        }
        .modifier(RuledRow())
    }

    private func reviewDetail(_ session: PracticeSession) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack { PaperSectionTitle(title: "会话详情", detail: "\(session.timezone) · \(statusLabel(session.state))"); Spacer(); Button("关闭回顾") { focusedReviewSessionID = nil }.buttonStyle(PaperSecondaryButtonStyle()) }
            let score = scores.first(where: { $0.id == session.scoreId })
            Text("曲目：\(score?.title ?? "曲谱已不可用")\(score?.artist.isEmpty == false ? " · \(score!.artist)" : "")")
                .font(MIMITheme.bodyFont(size: 13, weight: .semibold)).foregroundStyle(MIMITheme.ink)
            Text("开始：\(timestampLabel(session.startedAt, timezone: session.timezone)) · 最近更新：\(timestampLabel(session.updatedAt, timezone: session.timezone))\(session.endedAt.map { " · 结束：\(timestampLabel($0, timezone: session.timezone))" } ?? "")")
                .font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMITheme.mutedInk)
            if !session.note.isEmpty { Text("会话备注：\n\(session.note)").font(MIMITheme.bodyFont(size: 12)).foregroundStyle(MIMITheme.bodyInk).textSelection(.enabled) }
            if let plan = session.speedPlan {
                Text("速度计划：\(plan.startBpm, specifier: "%.0f") → \(plan.targetBpm, specifier: "%.0f") BPM；每级 +\(plan.stepBpm, specifier: "%.0f")，每级 \(plan.lapsPerLevel) 圈；当前 \(plan.currentBpm, specifier: "%.0f") BPM，已完成 \(plan.completedLaps) 圈。\(plan.loopRange.map { "循环 tick \($0.startTick)–\($0.endTick)。" } ?? "")")
                    .font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMITheme.bodyInk)
            }
            PaperSectionTitle(title: "播放时段", detail: "按会话中保存的片段去重；跨本地午夜的片段按实际时长拆分到每日汇总。")
            if session.slices.isEmpty { Text("此会话尚无有效播放时段。") .font(MIMITheme.bodyFont(size: 11)).foregroundStyle(MIMITheme.mutedInk) }
            ForEach(session.slices.sorted { $0.sequence < $1.sequence }) { slice in
                HStack { Text("第 \(slice.sequence + 1) 段 · \(timestampLabel(slice.startedAt, timezone: session.timezone))"); Spacer(); Text(durationLabel(slice.durationMs)); Text(slice.epoch).foregroundStyle(MIMITheme.mutedInk) }
                    .font(MIMITheme.bodyFont(size: 10)).padding(.vertical, 5).overlay(alignment: .bottom) { Rectangle().fill(MIMITheme.faintBorder).frame(height: 1) }
            }
        }
        .padding(16).mimiCard()
    }

    private func sessionDuration(_ session: PracticeSession) -> Double {
        var ids = Set<String>()
        return session.slices.filter { ids.insert($0.id).inserted && $0.durationMs.isFinite && $0.durationMs > 0 }.reduce(0) { $0 + $1.durationMs }
    }
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
    private func timestampLabel(_ milliseconds: Double, timezone: String) -> String {
        guard milliseconds.isFinite, milliseconds > 0 else { return "时间未知" }
        let formatter = Self.timestampFormatter
        formatter.timeZone = TimeZone(identifier: timezone) ?? .current
        return formatter.string(from: Date(timeIntervalSince1970: milliseconds / 1000))
    }
    private func statusLabel(_ status: PracticeStatus) -> String { switch status { case .todo: return "待练"; case .practicing: return "练习中"; case .mastered: return "已掌握"; case .archived: return "已归档" } }
    private func statusLabel(_ state: String) -> String { switch state { case "active": return "进行中"; case "paused": return "已暂停"; case "interrupted": return "已中断"; case "completed": return "已完成"; default: return "未知状态" } }
    private func durationLabel(_ milliseconds: Double) -> String {
        guard milliseconds.isFinite, milliseconds > 0 else { return "0 分钟" }
        let seconds = Int(milliseconds / 1000); if seconds < 60 { return "\(seconds) 秒" }
        let hours = seconds / 3600, minutes = (seconds % 3600) / 60, remainder = seconds % 60
        return [hours > 0 ? "\(hours) 小时" : "", minutes > 0 ? "\(minutes) 分钟" : "", remainder > 0 ? "\(remainder) 秒" : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }
}


struct PracticeDeskIllustration: View {
    var body: some View {
        ZStack {
            let outer = Path { path in
                path.move(to: CGPoint(x: 48, y: 174))
                path.addLine(to: CGPoint(x: 76, y: 34))
                path.addLine(to: CGPoint(x: 104, y: 34))
                path.addLine(to: CGPoint(x: 132, y: 174))
                path.closeSubpath()
            }
            outer.fill(Color(hex: 0xEBE1CF))
            outer.stroke(Color(hex: 0xC2AD8D), lineWidth: 1)

            let inner = Path { path in
                path.move(to: CGPoint(x: 56, y: 164))
                path.addLine(to: CGPoint(x: 80, y: 46))
                path.addLine(to: CGPoint(x: 100, y: 46))
                path.addLine(to: CGPoint(x: 124, y: 164))
                path.closeSubpath()
            }
            inner.fill(Color(hex: 0xFAF5EB))
            inner.stroke(Color(hex: 0xD8CAB4), lineWidth: 1)

            Path { path in
                path.move(to: CGPoint(x: 87, y: 154))
                path.addLine(to: CGPoint(x: 105, y: 47))
            }
            .stroke(Color(hex: 0x725C3B), style: StrokeStyle(lineWidth: 3, lineCap: .round))

            RoundedRectangle(cornerRadius: 3)
                .fill(Color(hex: 0x9C7743))
                .frame(width: 15, height: 24)
                .rotationEffect(.degrees(10))
                .position(x: 101.5, y: 87)

            Circle().fill(Color(hex: 0x755C37)).frame(width: 14, height: 14).position(x: 87, y: 154)

            Path { path in
                path.move(to: CGPoint(x: 70, y: 179))
                path.addLine(to: CGPoint(x: 110, y: 179))
            }
            .stroke(Color(hex: 0x755C37), style: StrokeStyle(lineWidth: 4, lineCap: .round))

            Path { path in
                for (x, y) in [(70.0, 66.0), (67, 83), (64, 100), (61, 117), (58, 134)] {
                    path.move(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x + 12, y: y))
                }
            }
            .stroke(Color(hex: 0xD4C5AC), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        .frame(width: 180, height: 200)
        .accessibilityHidden(true)
    }
}

