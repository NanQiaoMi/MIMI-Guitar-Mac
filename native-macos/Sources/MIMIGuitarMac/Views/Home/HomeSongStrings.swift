import MIMICore
import SwiftUI

/// Today's six songs, one on each string.
struct HomeSongStrings: View {
    let items: [CatalogItem]
    let controller: NativeAuditionController
    let onOpen: (CatalogItem) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { index in
                if items.indices.contains(index) {
                    HomeSongString(number: index + 1, item: items[index], controller: controller, onOpen: { onOpen(items[index]) })
                        .id(items[index].id)
                } else {
                    // Keep the instrument in place while the catalog loads.
                    GuitarStringView(number: index + 1)
                        .frame(height: GuitarStringView.height)
                        .frame(height: HomeSongString.height, alignment: .bottom)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

private struct HomeSongString: View {
    static let height: CGFloat = 66

    let number: Int
    let item: CatalogItem
    let onOpen: () -> Void
    private let controller: NativeAuditionController
    @StateObject private var audition: AuditionItemViewState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("mimi.motion.preference") private var motionPreference = "system"
    @State private var isHovered = false

    init(number: Int, item: CatalogItem, controller: NativeAuditionController, onOpen: @escaping () -> Void) {
        self.number = number
        self.item = item
        self.controller = controller
        self.onOpen = onOpen
        _audition = StateObject(wrappedValue: controller.viewState(itemID: item.id, tracksClock: true))
    }

    private var playback: AuditionPlaybackSnapshot { audition.snapshot }
    private var canPlay: Bool { item.scoreURL?.isEmpty == false }
    private var progress: Double? {
        guard playback.isActive else { return nil }
        let clock = audition.clock
        return clock.endTime > 0 ? clock.currentTime / clock.endTime : 0
    }
    private var status: String? {
        if playback.isLoading { return "正在载入" }
        if playback.isPlaying { return "正在播放" }
        return playback.errorMessage
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Button(action: onOpen) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(item.title)
                            .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
                            .foregroundStyle(playback.isPlaying ? MIMIPalette.soundingText : MIMIPalette.ink)
                            .underline(isHovered)
                        Text(item.artist ?? "未知歌手")
                            .font(.system(size: MIMITypeSize.body))
                            .foregroundStyle(MIMIPalette.muted)
                        if let status {
                            Text(status)
                                .font(.system(size: MIMITypeSize.body))
                                .foregroundStyle(MIMIPalette.soundingText)
                        }
                    }
                    .lineLimit(1)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .help("打开《\(item.title)》")

                Spacer(minLength: 12)

                Text([item.key.map { "\($0) 调" }, item.sheetFormLabel, item.difficultyLabel].compactMap { $0 }.joined(separator: "  "))
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(MIMIPalette.muted)
                    .lineLimit(1)
                Button { controller.toggle(item: item) } label: {
                    Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(playback.isPlaying ? MIMIPalette.soundingText : MIMIPalette.ink)
                        .frame(width: 32, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canPlay)
                .help(playback.isPlaying ? "暂停试听" : "试听《\(item.title)》")
                .accessibilityLabel(playback.isPlaying ? "暂停试听《\(item.title)》" : "试听《\(item.title)》")
            }
            GuitarStringView(
                number: number,
                progress: progress,
                isPlaying: playback.isPlaying,
                allowsMotion: MIMIMotionPolicy.resolve(preference: motionPreference, reduceMotion: reduceMotion).allowsSpatialMotion
            )
            .frame(height: GuitarStringView.height)
        }
        .frame(height: Self.height, alignment: .bottom)
    }
}
