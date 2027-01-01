import AppKit
import ImageIO
import MIMICore
import SwiftUI

struct MIMISectionHeading: View {
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
                    .foregroundStyle(MIMIPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(MIMITheme.bodyFont(size: 13))
                        .foregroundStyle(MIMIPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 4)
    }
}

private struct MIMIFooterNavigationActionKey: EnvironmentKey {
    static let defaultValue: (NativeRoute) -> Void = { _ in }
}

extension EnvironmentValues {
    var mimiFooterNavigate: (NativeRoute) -> Void {
        get { self[MIMIFooterNavigationActionKey.self] }
        set { self[MIMIFooterNavigationActionKey.self] = newValue }
    }
}

struct MIMISiteFooter: View {
    static let anchor = "site-footer"
    @Environment(\.mimiFooterNavigate) private var navigate

    private static let pages: [(String, NativeRoute)] = [
        ("吉他谱", .catalog(.guitar)), ("尤克里里", .catalog(.ukulele)), ("制谱工坊", .studio), ("专栏", .articles),
        ("练习", .practice(scoreID: nil)), ("我的谱", .library), ("数据与备份", .dataSettings), ("交互体验", .motion),
    ]
    private static let documents: [(String, NativeRoute)] = [
        ("使用帮助", .document(.help)), ("隐私", .document(.privacy)), ("用户协议", .document(.agreement)),
        ("版权说明", .document(.copyright)), ("授权说明", .document(.licenses)), ("上传政策", .document(.uploadPolicy)),
        ("联系我们", .document(.contact)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row(Self.pages, color: MIMIPalette.ink)
            row(Self.documents, color: MIMIPalette.muted)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .frame(maxWidth: 1240, alignment: .leading)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
    }

    private func row(_ links: [(String, NativeRoute)], color: Color) -> some View {
        HStack(spacing: 20) {
            ForEach(links, id: \.0) { title, route in
                Button(title) { navigate(route) }
                    .font(.system(size: MIMITypeSize.body))
                    .foregroundStyle(color)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
            }
        }
    }
}

/// A text button for secondary actions.
struct QuietButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: MIMITypeSize.body))
                .foregroundStyle(MIMIPalette.ink)
                .underline(isHovered)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// The same row for content that holds several controls.
struct RuledRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
    }
}

/// A full-width list row with a hairline below it.
struct RuledRowButtonStyle: ButtonStyle {
    var minHeight: CGFloat = 42

    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, minHeight: minHeight) }

    private struct Row: View {
        let configuration: Configuration
        let minHeight: CGFloat
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
                .background(MIMIPalette.surface.opacity(configuration.isPressed ? 1 : (isHovered ? 0.6 : 0)))
                .overlay(alignment: .bottom) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}

struct ContentEmptyStrip: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: MIMITypeSize.body, weight: .semibold)).foregroundStyle(MIMIPalette.ink)
            if !detail.isEmpty { Text(detail).font(.system(size: MIMITypeSize.body)).foregroundStyle(MIMIPalette.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }
}

/// A short fact about a score (key, form, level).
struct MIMIPill: View {
    let title: String
    var tint: Color = MIMIPalette.muted
    var fill: Color = .clear

    var body: some View {
        Text(title)
            .font(.system(size: MIMITypeSize.caption, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(fill, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
            .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1))
    }
}

struct DifficultyBadge: View {
    let difficulty: Int
    private var label: String {
        switch difficulty {
        case 1: return "零基础"
        case 2: return "初级"
        case 3: return "中级"
        case 4: return "高级"
        case 5...: return "专业"
        default: return "未标注"
        }
    }
    var body: some View { MIMIPill(title: label) }
}

struct CatalogThumbnail: View {
    let reference: String?
    let contentRoot: URL?
    var size: CGSize = CGSize(width: 360, height: 220)
    @State private var loadedImage: CGImage?
    @State private var loadedKey: String?
    @State private var loadFailed = false
    @Environment(\.displayScale) private var displayScale

    private var cacheKey: String { "\(reference ?? ""): \(Int(size.width * displayScale))x\(Int(size.height * displayScale))" }

    private var currentImage: CGImage? {
        if let cached = ThumbnailImageCache.shared.value(for: cacheKey) {
            return cached
        }
        return loadedKey == cacheKey ? loadedImage : nil
    }

    var body: some View {
        ZStack {
            MIMIPalette.ground
            if let displayImage = currentImage {
                Image(decorative: displayImage, scale: 1, orientation: .up)
                    .resizable()
                    .scaledToFill()
            } else if !loadFailed {
                Image(systemName: "music.note")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(MIMIPalette.wound.opacity(0.8))
            } else {
                Image(systemName: "music.note.list")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(MIMIPalette.muted.opacity(0.65))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: cacheKey) {
            guard let reference, let contentRoot else { loadFailed = true; return }
            let key = cacheKey
            if ThumbnailImageCache.shared.value(for: key) != nil {
                if loadFailed { loadFailed = false }
                return
            }
            if loadFailed { loadFailed = false }
            let pixelSize = Int(max(size.width, size.height) * displayScale * 1.35)
            let decodeTask = Task.detached(priority: .utility) { () -> CGImage? in
                guard !Task.isCancelled else { return nil }
                do {
                    let url = try AppPaths.resolve(reference: reference, contentRoot: contentRoot)
                    guard !Task.isCancelled else { return nil }
                    return ThumbnailImageCache.shared.load(url: url, maxPixelSize: max(64, pixelSize), key: key)
                } catch { return nil }
            }
            let next = await withTaskCancellationHandler {
                await decodeTask.value
            } onCancel: {
                decodeTask.cancel()
            }
            guard !Task.isCancelled else { return }
            loadedKey = key
            loadedImage = next
            loadFailed = next == nil
        }
    }
}

private final class CGImageStorage: NSObject {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

private final class ThumbnailImageCache {
    static let shared = ThumbnailImageCache()
    private let cache = NSCache<NSString, CGImageStorage>()
    private let decodeSemaphore = DispatchSemaphore(value: 4)

    private init() {
        cache.countLimit = 500
        cache.totalCostLimit = 128 * 1_024 * 1_024
    }

    func value(for key: String) -> CGImage? { cache.object(forKey: key as NSString)?.image }

    func load(url: URL, maxPixelSize: Int, key: String) -> CGImage? {
        if let image = value(for: key) { return image }
        decodeSemaphore.wait()
        defer { decodeSemaphore.signal() }
        if let image = value(for: key) { return image }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let cost = image.bytesPerRow * image.height
        cache.setObject(CGImageStorage(image), forKey: key as NSString, cost: cost)
        return image
    }
}

struct ScoreActionButton: View {
    let title: String
    let symbol: String
    var prominent = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(MIMITheme.bodyFont(size: 12.5, weight: .medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(prominent ? MIMIPalette.ground : MIMIPalette.ink)
                .background(prominent ? MIMIPalette.ink : MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
                .overlay {
                    if !prominent {
                        RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMIPalette.rule, lineWidth: 1)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

struct PaperMenuOption<T: Hashable>: Identifiable {
    let id: T
    let title: String
    var icon: String? = nil

    init(_ id: T, _ title: String, icon: String? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
    }
}

struct PaperMenuPicker<T: Hashable>: View {
    let title: String
    var icon: String? = nil
    @Binding var selection: T
    let options: [PaperMenuOption<T>]
    var prefix: String = ""

    @State private var isHovered = false

    private var currentOption: PaperMenuOption<T>? {
        options.first { $0.id == selection }
    }

    var body: some View {
        Menu {
            ForEach(options) { opt in
                Button {
                    selection = opt.id
                } label: {
                    if selection == opt.id {
                        Label(opt.title, systemImage: "checkmark")
                    } else if let optIcon = opt.icon {
                        Label(opt.title, systemImage: optIcon)
                    } else {
                        Text(opt.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if let displayIcon = currentOption?.icon ?? icon {
                    Image(systemName: displayIcon)
                }
                Text("\(prefix)\(currentOption?.title ?? title)")
                    .font(MIMITheme.bodyFont(size: 12, weight: .medium))
            }
            .foregroundStyle(MIMIPalette.ink)
        }
        .menuStyle(.borderlessButton)
        .padding(.horizontal, 14)
        .frame(minHeight: 37)
        .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
        .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(isHovered ? MIMIPalette.ink : MIMIPalette.rule, lineWidth: 1))
        .contentShape(Rectangle())
        .fixedSize(horizontal: true, vertical: false)
        .onHover { isHovered = $0 }
    }
}

extension CatalogItem {
    var sheetFormLabel: String {
        switch sheetForm {
        case 1: return "弹唱谱"
        case 2: return "指弹谱"
        case 3: return "和弦谱"
        case 4, 7: return "六线谱"
        default: return "曲谱"
        }
    }

    var difficultyLabel: String {
        switch difficulty {
        case 1: return "零基础"
        case 2: return "初级"
        case 3: return "中级"
        case 4: return "高级"
        case 5...: return "专业"
        default: return "未标注"
        }
    }

    var displayHeat: String {
        heat >= 10_000 ? String(format: "%.1f万", Double(heat) / 10_000) : heat.formatted()
    }
}
