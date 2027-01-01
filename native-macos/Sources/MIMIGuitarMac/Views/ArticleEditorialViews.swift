import AppKit
import SwiftUI
import MIMICore

struct ArticleRow: View {
    let article: CatalogArticle
    let onSelect: () -> Void

    private var excerpt: String {
        let plain = article.content
            .replacingOccurrences(of: "> [!TIP]", with: "")
            .replacingOccurrences(of: "> [!NOTE]", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "#*>`\r\n"))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(plain.prefix(120))
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(article.title)
                        .font(MIMITheme.displayFont(size: MIMITypeSize.subheading, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                    Text(excerpt)
                        .font(.system(size: MIMITypeSize.body))
                        .foregroundStyle(MIMIPalette.muted)
                }
                .lineLimit(1)
                Spacer(minLength: 12)
                Text([article.category, article.createdAt.map { String($0.prefix(10)) }].compactMap { $0 }.joined(separator: "  "))
                    .font(.system(size: MIMITypeSize.body).monospacedDigit())
                    .foregroundStyle(MIMIPalette.muted)
                    .fixedSize()
            }
        }
        .buttonStyle(RuledRowButtonStyle(minHeight: 72))
    }
}

/// Four answers people come back for, each leading to the full article.
struct ArticleQuickReference: View {
    let onSelect: (String) -> Void

    private static let notes: [(title: String, lines: [String], articleID: String)] = [
        ("变调夹换调", ["夹 2 品变 D 调，夹 5 品变 F 调", "紧靠品丝约 2 毫米安装", "女生唱男生的歌，先试 5 品"], "art-capo"),
        ("工坊键盘录入", ["1 到 6 切换时值", "0 到 24 键入品位", "空格试听，⌘S 保存"], "art-studio"),
        ("六线谱符号", ["h 击弦，p 勾弦，/ 滑音", "b 推弦，~ 颤音", "上细下粗，和低头看琴一样"], "art-tab"),
        ("循环练难点", ["只圈卡手的小节", "从一半速度开始", "每天加快 5 拍"], "art-practice"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PaperPageTitle(title: "速查")
            HStack(alignment: .top, spacing: 28) {
                ForEach(Self.notes, id: \.articleID) { note in
                    Button { onSelect(note.articleID) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(note.title)
                                .font(MIMITheme.displayFont(size: MIMITypeSize.lead, weight: .bold))
                                .foregroundStyle(MIMIPalette.ink)
                            ForEach(note.lines, id: \.self) { Text($0) }
                        }
                        .font(.system(size: MIMITypeSize.body))
                        .foregroundStyle(MIMIPalette.muted)
                        .padding(.top, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .top) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Native SwiftUI Tutorial Diagram Views

/// Vector diagram of the Player Architecture for `art-player`
struct PlayerArchitectureDiagramView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                Text("FIG. 01 · 交互播放器工作台四大视窗协同全景")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.muted)
                Spacer()
                Text("AlphaTab 60FPS 内核")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.soundingText)
            }

            // 1. Fluid Audio Waveform
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("① 顶部流体波形条与全局时间针")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                    Spacer()
                    Text("01:24 / 03:48 · BPM 78")
                        .font(.system(size: 11))
                        .foregroundStyle(MIMIPalette.muted)
                }

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: MIMIRadius.control)
                        .fill(MIMIPalette.surface)
                        .frame(height: 38)
                        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))

                    // Waveform lines
                    HStack(spacing: 3) {
                        ForEach(0..<45) { idx in
                            let h = CGFloat(6 + ((idx * 13 + 5) % 26))
                            RoundedRectangle(cornerRadius: 1)
                                .fill(idx < 18 ? MIMIPalette.sounding.opacity(0.7) : MIMIPalette.wound.opacity(0.4))
                                .frame(width: 4, height: h)
                        }
                    }
                    .padding(.horizontal, 12)

                    // Playhead cursor
                    Rectangle()
                        .fill(MIMIPalette.sounding)
                        .frame(width: 2, height: 34)
                        .offset(x: 140)
                }
            }

            // 2. Score follow-scroll area
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("② 60FPS 垂直/水平曲谱视窗（含 A-B 攻坚循环区）")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                    Spacer()
                    Text("自动连贯跟谱 · 无翻页顿挫")
                        .font(.system(size: 11))
                        .foregroundStyle(MIMITheme.green)
                }

                ZStack {
                    RoundedRectangle(cornerRadius: MIMIRadius.control)
                        .fill(MIMIPalette.surface)
                        .frame(height: 100)
                        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))

                    VStack(spacing: 10) {
                        // 6 stave lines
                        ForEach(0..<6) { line in
                            Rectangle()
                                .fill(MIMIPalette.rule)
                                .frame(height: 1)
                        }
                    }
                    .padding(.horizontal, 16)

                    // Measure dividers & A-B loop area
                    HStack(spacing: 0) {
                        Spacer().frame(width: 60)
                        Text("T\nA\nB")
                            .font(MIMITheme.displayFont(size: 13, weight: .bold))
                            .foregroundStyle(MIMIPalette.muted)
                            .lineSpacing(2)

                        Spacer().frame(width: 40)

                        // Measure 1
                        HStack(spacing: 24) {
                            Text("3").font(.system(size: 13, weight: .bold))
                            Text("0").font(.system(size: 13, weight: .bold))
                        }

                        // Bar line
                        Rectangle().fill(MIMIPalette.ink).frame(width: 1.5, height: 60).padding(.horizontal, 16)

                        // Measure 2 (Loop A-B)
                        ZStack {
                            RoundedRectangle(cornerRadius: MIMIRadius.control)
                                .fill(MIMIPalette.wound.opacity(0.15))
                                .overlay(
                                    RoundedRectangle(cornerRadius: MIMIRadius.control)
                                        .stroke(MIMIPalette.wound, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                )

                            HStack(spacing: 20) {
                                Text("A").font(.system(size: 11, weight: .heavy)).foregroundStyle(MIMIPalette.soundingText)
                                Text("2").font(.system(size: 13, weight: .heavy)).foregroundStyle(MIMIPalette.soundingText)
                                    .padding(4)
                                    .background(Circle().fill(MIMIPalette.sounding.opacity(0.15)))
                                Text("2").font(.system(size: 13, weight: .bold))
                                Text("B").font(.system(size: 11, weight: .heavy)).foregroundStyle(MIMIPalette.soundingText)
                            }
                        }
                        .frame(width: 160, height: 70)

                        // Bar line
                        Rectangle().fill(MIMIPalette.ink).frame(width: 1.5, height: 60).padding(.horizontal, 16)

                        // Measure 3
                        HStack(spacing: 20) {
                            Text("0").font(.system(size: 13, weight: .bold))
                            Text("1").font(.system(size: 13, weight: .bold))
                        }

                        Spacer()
                    }
                }
            }

            // 3. Floating HUD Controls
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(MIMIPalette.wound).frame(width: 18, height: 18)
                        .overlay(Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(MIMIPalette.ground))
                    Text("播放 / 暂停")
                        .font(.system(size: 11, weight: .bold))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(MIMIPalette.ink, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
                .foregroundStyle(MIMIPalette.ground)

                Text("0.85x 变速")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))

                Text("节拍器: 开启")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))

                Text("Capo: 2品")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.soundingText)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(MIMIPalette.sounding.opacity(0.1), in: RoundedRectangle(cornerRadius: MIMIRadius.control))

                Text("循环 A-B [开启]")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.woundText)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(MIMIPalette.wound.opacity(0.2), in: RoundedRectangle(cornerRadius: MIMIRadius.control))

                Spacer()
                Text("③ 浮动控制舱")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.muted)
            }

            // 4. Virtual Fretboard
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("④ 底部木质虚拟指板（音位火花尾迹实时映射）")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                    Spacer()
                    Text("支持鼠标点击试听")
                        .font(.system(size: 11))
                        .foregroundStyle(MIMIPalette.muted)
                }

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: MIMIRadius.control)
                        .fill(MIMIPalette.surface)
                        .frame(height: 52)
                        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))

                    // Strings
                    VStack(spacing: 6) {
                        ForEach(0..<6) { s in
                            Rectangle()
                                .fill(MIMIPalette.ink)
                                .frame(height: CGFloat(1.0 + Double(s) * 0.25))
                        }
                    }
                    .padding(.horizontal, 24)

                    // Fret wires
                    HStack(spacing: 48) {
                        ForEach(1..<7) { fret in
                            VStack(spacing: 2) {
                                Rectangle().fill(MIMIPalette.rule).frame(width: 2, height: 46)
                                Text("\(fret)品").font(.system(size: 11)).foregroundStyle(MIMIPalette.muted)
                            }
                        }
                    }
                    .padding(.leading, 60)

                    // Note spark dot on 4th string 2nd fret
                    Circle()
                        .fill(MIMIPalette.sounding)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(MIMIPalette.rule, lineWidth: 1.5))
                        .overlay(Text("E").font(.system(size: 11, weight: .bold)).foregroundStyle(MIMIPalette.ground))
                        .offset(x: 130, y: -2)
                }
            }
        }
        .padding(18)
        .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.sheet))
        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.sheet).stroke(MIMIPalette.rule, lineWidth: 1.5))
    }
}

/// Vector diagram of the Studio Workflow for `art-studio`
struct StudioWorkflowDiagramView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("FIG. 02 · 制谱工坊 PRO 工作台与全键盘驱动体系")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.muted)
                Spacer()
                Text("分段蓝图 · 和弦调色板 · 歌词排版")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MIMIPalette.woundText)
            }

            // Top Toolbar + Blueprint Timeline
            HStack(spacing: 8) {
                Text("晴天 (指弹独奏版)")
                    .font(MIMITheme.displayFont(size: 13, weight: .bold))
                Text("BPM: 76 · 4/4拍 · G调")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))

                Spacer()

                // Blueprints
                HStack(spacing: 4) {
                    blueprintBadge("Intro 前奏", color: MIMIPalette.wound)
                    blueprintBadge("Verse 主歌", color: MIMIPalette.sounding)
                    blueprintBadge("Chorus 副歌", color: MIMITheme.signalBlue)
                    blueprintBadge("Outro 尾奏", color: MIMIPalette.ink)
                }
            }

            // Middle Area: Sheet Canvas + Chord Palette
            HStack(alignment: .top, spacing: 12) {
                // Editing Canvas
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("TAB 乐谱编辑视窗")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MIMIPalette.muted)
                        Spacer()
                        Text("当前光标: 第 6 小节 第 2 拍")
                            .font(.system(size: 11))
                            .foregroundStyle(MIMIPalette.soundingText)
                    }

                    ZStack {
                        RoundedRectangle(cornerRadius: MIMIRadius.control)
                            .fill(MIMIPalette.surface)
                            .frame(height: 90)
                            .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))

                        VStack(spacing: 10) {
                            ForEach(0..<6) { _ in
                                Rectangle().fill(MIMIPalette.rule).frame(height: 1)
                            }
                        }
                        .padding(.horizontal, 14)

                        HStack(spacing: 24) {
                            Text("Em7").font(.system(size: 11, weight: .bold)).foregroundStyle(MIMIPalette.muted)
                            Text("0").font(.system(size: 13, weight: .bold))
                            Text("2").font(.system(size: 13, weight: .bold))

                            // Active edit cursor box
                            ZStack {
                                RoundedRectangle(cornerRadius: MIMIRadius.control)
                                    .fill(MIMIPalette.sounding.opacity(0.15))
                                    .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.sounding, lineWidth: 1.5))
                                Text("3").font(.system(size: 13, weight: .heavy)).foregroundStyle(MIMIPalette.soundingText)
                            }
                            .frame(width: 22, height: 20)

                            Text("0").font(.system(size: 13, weight: .bold))
                            Text("Cadd9").font(.system(size: 11, weight: .bold)).foregroundStyle(MIMIPalette.muted)
                            Text("3").font(.system(size: 13, weight: .bold))
                        }
                    }

                    // Lyrics Drawer mini
                    HStack(spacing: 6) {
                        Image(systemName: "text.alignleft").font(.system(size: 11)).foregroundStyle(MIMIPalette.muted)
                        Text("歌词对齐: 故事的小黄花 从出生那年就飘着...")
                            .font(MIMITheme.proseFont(size: 11))
                            .foregroundStyle(MIMIPalette.muted)
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)

                // Chord Palette & Shortcut Box
                VStack(alignment: .leading, spacing: 6) {
                    Text("和弦调色板 (一键置入)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MIMIPalette.muted)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                        chordPill("G")
                        chordPill("Em7")
                        chordPill("Cadd9")
                        chordPill("Dsus4")
                        chordPill("Am7")
                        chordPill("D/F#")
                    }

                    // Shortcut key pills
                    VStack(alignment: .leading, spacing: 2) {
                        Text("⚡ 快捷键: 1~6切时值 · 0~24按品 · Space试听")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(MIMIPalette.muted)
                    }
                    .padding(.top, 4)
                }
                .frame(width: 170)
            }
        }
        .padding(18)
        .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.sheet))
        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.sheet).stroke(MIMIPalette.rule, lineWidth: 1.5))
    }

    private func blueprintBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2.5)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: MIMIRadius.control))
    }

    private func chordPill(_ name: String) -> some View {
        Text(name)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(MIMIPalette.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
            .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))
    }
}

/// Vector diagram of TAB Anatomy for `art-tab`
struct TabAnatomyDiagramView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("FIG. 03 · 吉他六线谱（TAB）物理映射与技巧符号对照")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.muted)
                Spacer()
                Text("直观指位 · 上细下粗")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMITheme.signalBlue)
            }

            // 6 Strings diagram with labels
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .trailing, spacing: 10) {
                    Text("1 弦 (高音 E · 最细)").font(.system(size: 11, weight: .bold)).foregroundStyle(MIMIPalette.soundingText)
                    Text("2 弦 (B 音)").font(.system(size: 11)).foregroundStyle(MIMIPalette.ink)
                    Text("3 弦 (G 音)").font(.system(size: 11)).foregroundStyle(MIMIPalette.ink)
                    Text("4 弦 (D 音)").font(.system(size: 11)).foregroundStyle(MIMIPalette.ink)
                    Text("5 弦 (A 音)").font(.system(size: 11)).foregroundStyle(MIMIPalette.ink)
                    Text("6 弦 (低音 E · 最粗)").font(.system(size: 11, weight: .bold)).foregroundStyle(MIMIPalette.soundingText)
                }
                .frame(width: 130)

                // Stave lines with example notes
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: MIMIRadius.control)
                        .fill(MIMIPalette.surface)
                        .frame(height: 140)
                        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))

                    VStack(spacing: 16) {
                        ForEach(0..<6) { idx in
                            Rectangle()
                                .fill(MIMIPalette.ink)
                                .frame(height: CGFloat(1.0 + Double(idx) * 0.25))
                        }
                    }
                    .padding(.horizontal, 16)

                    HStack(spacing: 32) {
                        VStack(spacing: 4) {
                            Text("0").font(.system(size: 13, weight: .bold))
                            Text("空弦音").font(.system(size: 11)).foregroundStyle(MIMIPalette.muted)
                        }

                        VStack(spacing: 4) {
                            Text("0 h 2").font(.system(size: 13, weight: .bold)).foregroundStyle(MIMITheme.signalBlue)
                            Text("击弦(Hammer)").font(.system(size: 11)).foregroundStyle(MIMITheme.signalBlue)
                        }

                        VStack(spacing: 4) {
                            Text("2 / 4").font(.system(size: 13, weight: .bold)).foregroundStyle(MIMIPalette.woundText)
                            Text("滑音(Slide)").font(.system(size: 11)).foregroundStyle(MIMIPalette.woundText)
                        }

                        VStack(spacing: 4) {
                            Text("3 p 0").font(.system(size: 13, weight: .bold)).foregroundStyle(MIMITheme.signalBlue)
                            Text("勾弦(Pull-off)").font(.system(size: 11)).foregroundStyle(MIMITheme.signalBlue)
                        }

                        // G Chord column
                        ZStack {
                            RoundedRectangle(cornerRadius: MIMIRadius.control)
                                .fill(MIMIPalette.wound.opacity(0.15))
                            VStack(spacing: 3) {
                                Text("3").font(.system(size: 11, weight: .bold))
                                Text("0").font(.system(size: 11, weight: .bold))
                                Text("0").font(.system(size: 11, weight: .bold))
                                Text("0").font(.system(size: 11, weight: .bold))
                                Text("2").font(.system(size: 11, weight: .bold))
                                Text("3").font(.system(size: 11, weight: .bold))
                            }
                        }
                        .frame(width: 32, height: 110)

                        Text("纵向排列\n=和弦同时弹")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MIMIPalette.muted)
                            .lineSpacing(2)
                    }
                    .padding(.leading, 24)
                }
            }
        }
        .padding(18)
        .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.sheet))
        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.sheet).stroke(MIMIPalette.rule, lineWidth: 1.5))
    }
}

/// Vector diagram of Capo Transposition Matrix for `art-capo`
struct CapoTranspositionDiagramView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("FIG. 04 · 变调夹（Capo）常用定调换算速查表")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.muted)
                Spacer()
                Text("人声黄金换 Key")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(MIMIPalette.soundingText)
            }

            VStack(spacing: 4) {
                // Table header
                HStack {
                    Text("目标原曲调").font(.system(size: 11, weight: .bold)).frame(width: 90, alignment: .leading)
                    Text("建议使用指法").font(.system(size: 11, weight: .bold)).frame(width: 120, alignment: .leading)
                    Text("变调夹品位").font(.system(size: 11, weight: .bold)).frame(width: 110, alignment: .leading)
                    Text("特点与说明").font(.system(size: 11, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(MIMIPalette.ink)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))

                capoRow(target: "D 调", finger: "C 调指法", capo: "Capo 2 品", desc: "温暖中音，流行弹唱最常用", highlight: false)
                capoRow(target: "E 调", finger: "C 调 / D 调指法", capo: "Capo 4品 / 2品", desc: "声音清脆通透，适合民谣女声", highlight: false)
                capoRow(target: "F 调", finger: "C 调指法", capo: "变调夹 5 品", desc: "彻底免除大横按，女生唱男生歌首选", highlight: true)
                capoRow(target: "G 调", finger: "G 调指法", capo: "Capo 0 (不夹)", desc: "最经典扫弦和声织体", highlight: false)
                capoRow(target: "A 调", finger: "G 调指法", capo: "Capo 2 品", desc: "欢快跳跃，适合轻快节奏", highlight: false)
            }

            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill").font(.system(size: 11)).foregroundStyle(MIMIPalette.woundText)
                Text("安装秘诀: 靠近音孔侧品丝 2mm 夹持，夹好后在 MIMI 详情页轻拨试听校音。")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(MIMIPalette.muted)
            }
            .padding(.top, 4)
        }
        .padding(18)
        .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.sheet))
        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.sheet).stroke(MIMIPalette.rule, lineWidth: 1.5))
    }

    private func capoRow(target: String, finger: String, capo: String, desc: String, highlight: Bool) -> some View {
        HStack {
            Text(target).font(MIMITheme.displayFont(size: 13, weight: .bold)).frame(width: 90, alignment: .leading)
            Text(finger).font(.system(size: 11)).frame(width: 120, alignment: .leading)
            Text(capo)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(highlight ? MIMIPalette.soundingText : MIMIPalette.ink)
                .frame(width: 110, alignment: .leading)
            Text(desc).font(.system(size: 11)).foregroundStyle(MIMIPalette.ink).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(highlight ? MIMIPalette.sounding.opacity(0.06) : MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
    }
}

// MARK: - Rich Article Editorial Markdown Content Components

/// Physical keyboard keycap badge component
struct EditorialKeycapView: View {
    let key: String

    var body: some View {
        Text(key)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(MIMIPalette.ink)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: MIMIRadius.control)
                    .fill(MIMIPalette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: MIMIRadius.control)
                    .stroke(MIMIPalette.rule, lineWidth: 1)
            )
    }
}

/// Rich inline markdown text renderer that strips raw syntax (**bold**, `code`) and renders styled text
struct EditorialFormattedText: View {
    let markdown: String
    let fontSize: CGFloat
    let color: Color
    let isBoldDefault: Bool

    init(_ markdown: String, fontSize: CGFloat = 14.5, color: Color = MIMIPalette.ink, isBoldDefault: Bool = false) {
        self.markdown = markdown
        self.fontSize = fontSize
        self.color = color
        self.isBoldDefault = isBoldDefault
    }

    var body: some View {
        if let attr = try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            Text(attr)
                .font(isBoldDefault ? MIMITheme.displayFont(size: fontSize, weight: .bold) : MIMITheme.proseFont(size: fontSize))
                .foregroundStyle(color)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(markdown)
                .font(isBoldDefault ? MIMITheme.displayFont(size: fontSize, weight: .bold) : MIMITheme.proseFont(size: fontSize))
                .foregroundStyle(color)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Single cell renderer supporting keycap pills and rich text
struct EditorialTableCellView: View {
    let text: String

    var body: some View {
        let keycaps = parseKeycaps(text)
        if keycaps.count > 1 || (keycaps.first?.isKey == true) {
            HStack(spacing: 4) {
                ForEach(0..<keycaps.count, id: \.self) { idx in
                    let item = keycaps[idx]
                    if item.isKey {
                        EditorialKeycapView(key: item.text)
                    } else {
                        EditorialFormattedText(item.text, fontSize: 13, color: MIMIPalette.ink)
                    }
                }
            }
        } else {
            EditorialFormattedText(text, fontSize: 13.5, color: MIMIPalette.ink)
        }
    }

    private func parseKeycaps(_ raw: String) -> [(isKey: Bool, text: String)] {
        guard raw.contains("`") else { return [(isKey: false, text: raw)] }
        var result: [(isKey: Bool, text: String)] = []
        let parts = raw.components(separatedBy: "`")
        for (i, part) in parts.enumerated() {
            if part.isEmpty { continue }
            result.append((isKey: i % 2 == 1, text: part))
        }
        return result
    }
}

/// Rich tutorial table view with aesthetic header, zebra striping, and keycaps
struct EditorialTableView: View {
    let headers: [String]
    let rows: [[String]]

    var body: some View {
        VStack(spacing: 0) {
            // Header Row
            HStack(spacing: 12) {
                ForEach(0..<headers.count, id: \.self) { colIdx in
                    let h = headers[colIdx]
                    Text(h)
                        .font(MIMITheme.displayFont(size: 13, weight: .bold))
                        .foregroundStyle(MIMIPalette.ink)
                        .frame(maxWidth: colIdx == headers.count - 1 ? .infinity : columnWidth(colIdx, total: headers.count), alignment: .leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(MIMIPalette.surface)

            Divider().background(MIMIPalette.rule)

            // Body Rows
            ForEach(0..<rows.count, id: \.self) { rowIdx in
                let row = rows[rowIdx]
                let isEven = rowIdx % 2 == 1
                HStack(spacing: 12) {
                    ForEach(0..<row.count, id: \.self) { colIdx in
                        let cell = row[colIdx]
                        EditorialTableCellView(text: cell)
                            .frame(maxWidth: colIdx == row.count - 1 ? .infinity : columnWidth(colIdx, total: row.count), alignment: .leading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(isEven ? MIMIPalette.surface : MIMIPalette.surface)

                if rowIdx < rows.count - 1 {
                    Divider().background(MIMIPalette.surface.opacity(0.7))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: MIMIRadius.sheet))
        .overlay(
            RoundedRectangle(cornerRadius: MIMIRadius.sheet)
                .stroke(MIMIPalette.rule, lineWidth: 1.2)
        )
        .padding(.vertical, 6)
    }

    private func columnWidth(_ idx: Int, total: Int) -> CGFloat? {
        if total == 3 {
            if idx == 0 { return 110 }
            if idx == 1 { return 150 }
            return nil
        } else if total == 4 {
            if idx == 0 { return 90 }
            if idx == 1 { return 130 }
            if idx == 2 { return 120 }
            return nil
        }
        return 120
    }
}

/// Structured list item data model
struct EditorialListItem: Identifiable {
    let id = UUID()
    let level: Int
    let term: String?
    let text: String
    let keycaps: [(isKey: Bool, text: String)]
}

/// Rich list view supporting indent levels, custom bullets, bold term highlights, and keycaps
struct EditorialListView: View {
    let items: [EditorialListItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 8) {
                    if item.level == 0 {
                        Text("❖")
                            .font(.system(size: 11))
                            .foregroundStyle(MIMIPalette.woundText)
                            .padding(.top, 5)
                            .frame(width: 14, alignment: .center)
                    } else {
                        Spacer().frame(width: 20)
                        Text("–")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MIMIPalette.muted)
                            .padding(.top, 3)
                            .frame(width: 14, alignment: .center)
                    }

                    if let term = item.term {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(term)
                                .font(MIMITheme.displayFont(size: 15, weight: .bold))
                                .foregroundStyle(MIMIPalette.ink)
                            EditorialFormattedText(item.text, fontSize: 14, color: MIMIPalette.ink)
                        }
                    } else if item.keycaps.count > 1 || (item.keycaps.first?.isKey == true) {
                        HStack(spacing: 5) {
                            ForEach(0..<item.keycaps.count, id: \.self) { kIdx in
                                let kc = item.keycaps[kIdx]
                                if kc.isKey {
                                    EditorialKeycapView(key: kc.text)
                                } else {
                                    EditorialFormattedText(kc.text, fontSize: 14, color: MIMIPalette.ink)
                                }
                            }
                        }
                    } else {
                        EditorialFormattedText(item.text, fontSize: 14, color: MIMIPalette.ink)
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// Step header component with badge and SF Symbol icon
struct EditorialStepHeaderView: View {
    let step: String
    let title: String
    let icon: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                Text(step)
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(MIMIPalette.soundingText)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(MIMIPalette.sounding.opacity(0.1), in: RoundedRectangle(cornerRadius: MIMIRadius.control))
            .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.sounding.opacity(0.25), lineWidth: 1))

            if !title.isEmpty {
                Text(title)
                    .font(MIMITheme.displayFont(size: 18, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
            }
        }
        .padding(.top, 10)
    }
}

/// Callout card view stripping leading `>` and rendering clean iconography and text
struct EditorialCalloutView: View {
    let isTip: Bool
    let title: String
    let lines: [String]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isTip ? "lightbulb.fill" : "info.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(isTip ? MIMIPalette.woundText : MIMITheme.signalBlue)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isTip ? MIMIPalette.muted : MIMITheme.signalBlue)

                ForEach(0..<lines.count, id: \.self) { idx in
                    let l = lines[idx]
                    if l.hasPrefix("- ") || l.hasPrefix("* ") {
                        HStack(alignment: .top, spacing: 6) {
                            Text("•")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(isTip ? MIMIPalette.woundText : MIMITheme.signalBlue)
                            EditorialFormattedText(String(l.dropFirst(2)).trimmingCharacters(in: .whitespaces), fontSize: 13.5, color: MIMIPalette.ink)
                        }
                    } else {
                        EditorialFormattedText(l, fontSize: 13.5, color: MIMIPalette.ink)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: MIMIRadius.sheet)
                .fill(isTip ? MIMIPalette.surface : MIMIPalette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: MIMIRadius.sheet)
                .stroke(isTip ? MIMIPalette.rule : MIMIPalette.rule, lineWidth: 1.2)
        )
        .padding(.vertical, 4)
    }
}

// MARK: - Rich Article Editorial Markdown Content Renderer

/// Structured editorial renderer that renders headings, callout boxes, diagrams, tables, and lists
struct ArticleEditorialContent: View {
    let articleID: String
    let content: String

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // First check if this article corresponds to a special tutorial with an interactive diagram!
            if articleID == "art-player" {
                PlayerArchitectureDiagramView()
                    .padding(.bottom, 8)
            } else if articleID == "art-studio" {
                StudioWorkflowDiagramView()
                    .padding(.bottom, 8)
            } else if articleID == "art-tab" {
                TabAnatomyDiagramView()
                    .padding(.bottom, 8)
            } else if articleID == "art-capo" {
                CapoTranspositionDiagramView()
                    .padding(.bottom, 8)
            }

            // Parse content into rich sections
            ForEach(parseSections(content), id: \.id) { block in
                switch block.kind {
                case .h1(let text):
                    VStack(alignment: .leading, spacing: 6) {
                        Text(text)
                            .font(MIMITheme.displayFont(size: 24, weight: .bold))
                            .foregroundStyle(MIMIPalette.ink)
                        Rectangle().fill(MIMIPalette.wound).frame(width: 48, height: 2.5)
                    }
                    .padding(.top, 10)

                case .h2(let text):
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: MIMIRadius.control).fill(MIMIPalette.sounding).frame(width: 4, height: 18)
                        Image(systemName: h2Icon(for: text))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(MIMIPalette.soundingText)
                        Text(text)
                            .font(MIMITheme.displayFont(size: 18, weight: .bold))
                            .foregroundStyle(MIMIPalette.ink)
                    }
                    .padding(.top, 14)

                case .step(let step, let title, let icon):
                    EditorialStepHeaderView(step: step, title: title, icon: icon)

                case .h3(let text):
                    Text(text)
                        .font(MIMITheme.displayFont(size: 15, weight: .bold))
                        .foregroundStyle(MIMIPalette.muted)
                        .padding(.top, 8)

                case .table(let headers, let rows):
                    EditorialTableView(headers: headers, rows: rows)

                case .list(let items):
                    EditorialListView(items: items)

                case .tip(let title, let lines):
                    EditorialCalloutView(isTip: true, title: title, lines: lines)

                case .note(let title, let lines):
                    EditorialCalloutView(isTip: false, title: title, lines: lines)

                case .paragraph(let text):
                    EditorialFormattedText(text, fontSize: 15, color: MIMIPalette.ink)

                case .divider:
                    HStack(spacing: 8) {
                        Rectangle().fill(MIMIPalette.rule).frame(height: 1)
                        Text("").font(.system(size: 11)).foregroundStyle(MIMIPalette.muted)
                        Rectangle().fill(MIMIPalette.rule).frame(height: 1)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private func h2Icon(for title: String) -> String {
        if title.contains("快捷键") || title.contains("键盘") || title.contains("按键") {
            return "keyboard.fill"
        }
        if title.contains("流程") || title.contains("指引") || title.contains("上手") || title.contains("步骤") {
            return "list.bullet.rectangle.portrait.fill"
        }
        if title.contains("和弦") || title.contains("调式") || title.contains("乐理") {
            return "music.quarternote.3"
        }
        if title.contains("六线谱") || title.contains("TAB") || title.contains("琴弦") {
            return "guitars.fill"
        }
        if title.contains("变调夹") || title.contains("Capo") || title.contains("横按") {
            return "tuningfork"
        }
        if title.contains("攻坚") || title.contains("练习") || title.contains("片段") {
            return "flag.fill"
        }
        if title.contains("？") || title.contains("?") || title.contains("为什么") {
            return "questionmark.circle.fill"
        }
        if title.contains("符号") || title.contains("解构") || title.contains("准则") {
            return "character.book.closed.fill"
        }
        return "bookmark.fill"
    }

    private enum BlockKind {
        case h1(String)
        case h2(String)
        case h3(String)
        case step(step: String, title: String, icon: String)
        case table(headers: [String], rows: [[String]])
        case list(items: [EditorialListItem])
        case tip(title: String, lines: [String])
        case note(title: String, lines: [String])
        case paragraph(String)
        case divider
    }

    private struct ContentBlock: Identifiable {
        let id: Int
        let kind: BlockKind
    }

    private func parseSections(_ raw: String) -> [ContentBlock] {
        let lines = raw.components(separatedBy: "\n")
        var blocks: [ContentBlock] = []
        var idCounter = 0
        var i = 0
        let n = lines.count

        while i < n {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            if trimmed == "---" {
                blocks.append(ContentBlock(id: idCounter, kind: .divider))
                idCounter += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix("# ") {
                let text = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                blocks.append(ContentBlock(id: idCounter, kind: .h1(text)))
                idCounter += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix("## ") {
                let text = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                blocks.append(ContentBlock(id: idCounter, kind: .h2(text)))
                idCounter += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix("### ") {
                let h3Text = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                if h3Text.hasPrefix("第") && h3Text.contains("步") {
                    let parts = h3Text.components(separatedBy: "：")
                    let stepStr = parts[0]
                    let titleStr = parts.count > 1 ? parts.dropFirst().joined(separator: "：") : ""
                    var icon = "star.fill"
                    if stepStr.contains("一") || stepStr.contains("1") { icon = "slider.horizontal.3" }
                    else if stepStr.contains("二") || stepStr.contains("2") { icon = "keyboard.fill" }
                    else if stepStr.contains("三") || stepStr.contains("3") { icon = "pianokeys" }
                    else if stepStr.contains("四") || stepStr.contains("4") { icon = "text.quote" }
                    blocks.append(ContentBlock(id: idCounter, kind: .step(step: stepStr, title: titleStr, icon: icon)))
                } else if let fc = h3Text.first, fc.isNumber, let dot = h3Text.firstIndex(of: ".") {
                    let num = String(h3Text[..<dot])
                    let titleStr = String(h3Text[h3Text.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
                    var icon = "star.fill"
                    if num == "1" { icon = "scissors" }
                    else if num == "2" { icon = "chart.line.uptrend.xyaxis" }
                    else if num == "3" { icon = "clock.arrow.circlepath" }
                    blocks.append(ContentBlock(id: idCounter, kind: .step(step: "步骤 \(num)", title: titleStr, icon: icon)))
                } else {
                    blocks.append(ContentBlock(id: idCounter, kind: .h3(h3Text)))
                }
                idCounter += 1
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                var calloutLines: [String] = []
                while i < n && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var l = lines[i].trimmingCharacters(in: .whitespaces)
                    while l.hasPrefix(">") {
                        l = l.dropFirst().trimmingCharacters(in: .whitespaces)
                    }
                    if !l.isEmpty { calloutLines.append(l) }
                    i += 1
                }
                var isTip = false
                var title = "重要说明"
                var startIdx = 0
                if !calloutLines.isEmpty {
                    let first = calloutLines[0]
                    if first.hasPrefix("[!TIP]") {
                        isTip = true
                        title = String(first.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                        if title.isEmpty { title = "琴房手账贴士" }
                        startIdx = 1
                    } else if first.hasPrefix("[!NOTE]") {
                        isTip = false
                        title = String(first.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                        if title.isEmpty { title = "重要说明" }
                        startIdx = 1
                    }
                }
                let bodyLines = Array(calloutLines[startIdx...])
                let kind: BlockKind = isTip ? .tip(title: title, lines: bodyLines) : .note(title: title, lines: bodyLines)
                blocks.append(ContentBlock(id: idCounter, kind: kind))
                idCounter += 1
                continue
            }

            if trimmed.hasPrefix("|") && trimmed.contains("|") {
                var tableLines: [String] = []
                while i < n && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    tableLines.append(lines[i].trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                func parseRow(_ l: String) -> [String] {
                    var r = l
                    if r.hasPrefix("|") { r.removeFirst() }
                    if r.hasSuffix("|") { r.removeLast() }
                    return r.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                }
                if tableLines.count >= 2 {
                    let headers = parseRow(tableLines[0])
                    var rows: [[String]] = []
                    for tl in tableLines.dropFirst() {
                        if tl.contains("---") { continue }
                        rows.append(parseRow(tl))
                    }
                    blocks.append(ContentBlock(id: idCounter, kind: .table(headers: headers, rows: rows)))
                    idCounter += 1
                }
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                var listItems: [EditorialListItem] = []
                while i < n {
                    let cur = lines[i]
                    let t = cur.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty {
                        if i + 1 < n && (lines[i+1].trimmingCharacters(in: .whitespaces).hasPrefix("- ") || lines[i+1].trimmingCharacters(in: .whitespaces).hasPrefix("* ")) {
                            i += 1
                            continue
                        } else {
                            break
                        }
                    }
                    if t.hasPrefix("- ") || t.hasPrefix("* ") {
                        let indent = cur.prefix(while: { $0 == " " || $0 == "\t" }).count
                        let level = indent >= 2 ? 1 : 0
                        let c = String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                        listItems.append(parseListItem(c, level: level))
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(ContentBlock(id: idCounter, kind: .list(items: listItems)))
                idCounter += 1
                continue
            }

            // Normal paragraph
            var pLines: [String] = []
            while i < n {
                let cur = lines[i]
                let t = cur.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t == "---" || t.hasPrefix("#") || t.hasPrefix(">") || t.hasPrefix("|") || t.hasPrefix("- ") || t.hasPrefix("* ") {
                    break
                }
                pLines.append(t)
                i += 1
            }
            if !pLines.isEmpty {
                blocks.append(ContentBlock(id: idCounter, kind: .paragraph(pLines.joined(separator: "\n"))))
                idCounter += 1
            }
        }
        return blocks
    }

    private func parseListItem(_ raw: String, level: Int) -> EditorialListItem {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("**") {
            if let endIdx = s.range(of: "**", range: s.index(s.startIndex, offsetBy: 2)..<s.endIndex) {
                let term = String(s[s.index(s.startIndex, offsetBy: 2)..<endIdx.lowerBound])
                var remainder = String(s[endIdx.upperBound...]).trimmingCharacters(in: .whitespaces)
                if remainder.hasPrefix("：") || remainder.hasPrefix(":") {
                    remainder = String(remainder.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                return EditorialListItem(level: level, term: term, text: remainder, keycaps: parseKeycaps(remainder))
            }
        }
        return EditorialListItem(level: level, term: nil, text: s, keycaps: parseKeycaps(s))
    }

    private func parseKeycaps(_ text: String) -> [(isKey: Bool, text: String)] {
        guard text.contains("`") else { return [(isKey: false, text: text)] }
        var result: [(isKey: Bool, text: String)] = []
        let parts = text.components(separatedBy: "`")
        for (i, part) in parts.enumerated() {
            if part.isEmpty { continue }
            result.append((isKey: i % 2 == 1, text: part))
        }
        return result
    }
}
