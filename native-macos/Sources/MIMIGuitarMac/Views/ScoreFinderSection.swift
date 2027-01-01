import MIMICore
import SwiftUI

/// Ways into the catalog by level, key and style. Lives on the articles page.
struct ScoreFinderSection: View {
    static let anchor = "score-finder"
    @EnvironmentObject private var model: AppModel

    private struct Level: Identifiable {
        let id: Int
        let title: String
        let detail: String
        let songs: String
    }
    private struct Key: Identifiable {
        let id: String
        let title: String
        let mood: String
        let chords: String
    }
    private struct Style: Identifiable {
        let id: Int
        let title: String
        let detail: String
    }

    private static let levels = [
        Level(id: 1, title: "零基础", detail: "单音旋律、入门开放和弦与基础扫弦", songs: "小星星、老男孩"),
        Level(id: 2, title: "初级", detail: "常用大调和弦、基础切音与前奏滑音", songs: "晴天、后来、平凡之路"),
        Level(id: 3, title: "中级", detail: "F 大横按、击勾弦与中级指弹复调", songs: "反方向的钟、我记得、海阔天空"),
        Level(id: 4, title: "高级", detail: "拍弦、点弦、人工泛音与变拍子", songs: "卡农、加州旅馆、风之诗"),
        Level(id: 5, title: "专业", detail: "多声部、特殊调弦与极速独奏", songs: "Fight、Wings、黄昏"),
    ]
    private static let keys = [
        Key(id: "C", title: "C 大调", mood: "温暖明朗", chords: "C  G  Am  F"),
        Key(id: "G", title: "G 大调", mood: "清澈开阔", chords: "G  D  Em  C"),
        Key(id: "D", title: "D 大调", mood: "明快抒情", chords: "D  A  Bm  G"),
        Key(id: "A", title: "A 大调", mood: "清亮激昂", chords: "A  E  F#m  D"),
        Key(id: "E", title: "E 大调", mood: "浑厚深沉", chords: "E  B  C#m  A"),
        Key(id: "F", title: "F 大调", mood: "柔和浪漫", chords: "F  C  Dm  Bb"),
        Key(id: "Em", title: "E 小调", mood: "苍凉质朴", chords: "Em  C  G  D"),
        Key(id: "Am", title: "A 小调", mood: "凄美深情", chords: "Am  F  C  G"),
    ]
    private static let styles = [
        Style(id: 101, title: "流行", detail: "流行金曲、抒情弹唱"),
        Style(id: 102, title: "摇滚", detail: "经典摇滚、电声"),
        Style(id: 103, title: "民谣", detail: "原声吉他、校园民谣"),
        Style(id: 105, title: "配乐", detail: "影视、游戏与动漫"),
        Style(id: 107, title: "乡村", detail: "指尖律动、叙事"),
        Style(id: 109, title: "金属", detail: "强力和弦、失真"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            PaperPageTitle(title: "按乐理找谱")
            VStack(alignment: .leading, spacing: 6) {
                PaperSectionTitle(title: "难度")
                ForEach(Self.levels) { level in
                    Button { open(.guitar) { model.difficultyFilter = level.id } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(level.title)
                                .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                                .frame(width: 64, alignment: .leading)
                            Text(level.detail)
                            Spacer(minLength: 12)
                            Text(level.songs).foregroundStyle(MIMIPalette.muted)
                        }
                        .font(.system(size: MIMITypeSize.body))
                        .foregroundStyle(MIMIPalette.ink)
                        .lineLimit(1)
                    }
                    .buttonStyle(RuledRowButtonStyle())
                }
            }
            HStack(alignment: .top, spacing: 40) {
                VStack(alignment: .leading, spacing: 6) {
                    PaperSectionTitle(title: "调性")
                    ForEach(Self.keys) { key in
                        row(key.title, key.mood, key.chords) { open(.all) { model.keyFilter = key.id } }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    PaperSectionTitle(title: "风格")
                    ForEach(Self.styles) { style in
                        row(style.title, style.detail, nil) { open(.all) { model.styleFilter = style.id } }
                    }
                }
            }
        }
    }

    private func row(_ title: String, _ detail: String, _ trailing: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title)
                    .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                    .frame(width: 64, alignment: .leading)
                Text(detail)
                Spacer(minLength: 12)
                if let trailing { Text(trailing) }
            }
            .font(.system(size: MIMITypeSize.body))
            .foregroundStyle(MIMIPalette.muted)
            .lineLimit(1)
        }
        .buttonStyle(RuledRowButtonStyle())
    }

    private func open(_ category: CatalogCategory, filter: () -> Void) {
        model.navigate(.catalog(category))
        filter()
        model.filterDidChange()
    }
}
