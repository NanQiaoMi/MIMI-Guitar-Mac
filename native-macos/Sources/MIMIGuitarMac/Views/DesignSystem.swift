import AppKit
import CoreText
import SwiftUI

/// Design tokens shared with the web: keep in step with `design/tokens.json`
/// (`tools/check_design_tokens.py` compares them on every compile check).
enum MIMIPalette {
    /// Window background. Cool, so the cream score is the warmest thing on screen.
    static let ground = Color.dynamic(lightHex: 0xD9E3E1, darkHex: 0x10222A)
    /// Sheets, menus and fields that sit above the ground.
    static let surface = Color.dynamic(lightHex: 0xF3F7F5, darkHex: 0x1A303A)
    static let ink = Color.dynamic(lightHex: 0x17323B, darkHex: 0xE6ECEA)
    static let muted = Color.dynamic(lightHex: 0x4B6269, darkHex: 0xA9BBBD)
    static let rule = Color.dynamic(lightHex: 0xB7C6C5, darkHex: 0x2C464F)
    /// Wound bronze strings. Lines only; use `woundText` for words.
    static let wound = Color.dynamic(lightHex: 0x9A7033, darkHex: 0xD9B36A)
    static let woundText = Color.dynamic(lightHex: 0x6B4A17, darkHex: 0xD9B36A)
    /// Plain steel strings.
    static let plain = Color.dynamic(lightHex: 0x6F8287, darkHex: 0x8FA3A8)
    /// Something is sounding right now. Same red as the score cursor.
    static let sounding = Color.dynamic(lightHex: 0xC84B31, darkHex: 0xE06248)
    static let soundingText = Color.dynamic(lightHex: 0xA5341F, darkHex: 0xF08A73)
}

enum MIMITypeSize {
    static let title: CGFloat = 34
    static let heading: CGFloat = 24
    static let subheading: CGFloat = 18
    static let lead: CGFloat = 15
    static let body: CGFloat = 13
    static let caption: CGFloat = 11
}

enum MIMIRadius {
    static let none: CGFloat = 0
    static let control: CGFloat = 6
    static let sheet: CGFloat = 12
}

/// Names used by pages that are not redesigned yet, mapped onto the new palette.
/// New code uses `MIMIPalette`, `MIMITypeSize` and `MIMIRadius`.
enum MIMITheme {
    static let paper = MIMIPalette.ground
    static let paperWhite = MIMIPalette.surface
    static let card = MIMIPalette.surface
    static let navigationPaper = MIMIPalette.surface
    static let navigationSearch = MIMIPalette.surface
    static let navigationSegment = MIMIPalette.ground
    static let navigationOutline = MIMIPalette.rule
    static let navigationBorder = MIMIPalette.rule
    static let navigationInk = MIMIPalette.ink
    static let navigationBrown = MIMIPalette.muted
    static let navigationMuted = MIMIPalette.muted
    static let ink = MIMIPalette.ink
    static let bodyInk = MIMIPalette.ink
    static let mutedInk = MIMIPalette.muted
    static let softBorder = MIMIPalette.rule
    static let faintBorder = MIMIPalette.rule
    static let warmGold = MIMIPalette.wound
    static let darkGold = MIMIPalette.woundText
    static let terracotta = MIMIPalette.soundingText
    static let signalBlue = Color.dynamic(lightHex: 0x1F6484, darkHex: 0x7CC4E4)
    static let green = Color.dynamic(lightHex: 0x2A6434, darkHex: 0x86CB8C)
    static let cardRadius = MIMIRadius.sheet

    /// Songti for titles. Named explicitly: the system serif design picks New York for Latin
    /// text, which changes the typeface in the middle of a mixed title.
    static func displayFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let isRegular = weight == .regular || weight == .light
        return .custom(isRegular ? "STSongti-SC-Regular" : "STSongti-SC-Bold", fixedSize: size)
    }

    static func bodyFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: max(MIMITypeSize.caption, size), weight: weight)
    }

    static func uiFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        bodyFont(size: size, weight: weight)
    }

    static func proseFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom("Songti SC", size: size, relativeTo: .body).weight(weight)
    }
}

/// The player shell keeps the previous look until it is redesigned on its own, so that the
/// score and its controls change in one reviewed step.
enum MIMILegacyTheme {
    static let paper = Color.dynamic(lightHex: 0xFBFAF6, darkHex: 0x1E1B18)
    static let paperWhite = Color.dynamic(lightHex: 0xFEFFFC, darkHex: 0x282420)
    static let navigationSegment = Color.dynamic(lightHex: 0xF2ECE0, darkHex: 0x302B25)
    static let card = Color.dynamic(lightHex: 0xFFFFFF, darkHex: 0x26221D)
    static let ink = Color.dynamic(lightHex: 0x24201D, darkHex: 0xF5EFE6)
    static let bodyInk = Color.dynamic(lightHex: 0x584A3B, darkHex: 0xDCD0BF)
    static let mutedInk = Color.dynamic(lightHex: 0x8C7C6B, darkHex: 0x9E9182)
    static let softBorder = Color.dynamic(lightHex: 0xE5DDD0, darkHex: 0x3D362E)
    static let warmGold = Color.dynamic(lightHex: 0xC49A45, darkHex: 0xE0B65C)
    static let darkGold = Color.dynamic(lightHex: 0x8F6B28, darkHex: 0xCFA348)
    static let terracotta = Color.dynamic(lightHex: 0xC84B31, darkHex: 0xE06248)

    static func displayFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    static func bodyFont(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
}

enum MIMIFontRegistry {
    static let musicSymbolFontName = "Bravura"
    private static var didRegister = false
    static func registerBundledFonts(bundle: Bundle = .main) {
        guard !didRegister, let resourceRoot = bundle.resourceURL else { return }
        didRegister = true
        let designRoot = resourceRoot.appendingPathComponent("Design/Fonts", isDirectory: true)
        if let files = try? FileManager.default.contentsOfDirectory(at: designRoot, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension.lowercased() == "ttf" || file.pathExtension.lowercased() == "otf" {
                CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
            }
        }
        let musicFont = resourceRoot.appendingPathComponent("Player/font/Bravura.otf", isDirectory: false)
        if FileManager.default.fileExists(atPath: musicFont.path) {
            CTFontManagerRegisterFontsForURL(musicFont as CFURL, .process, nil)
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: CGFloat(alpha)
        )
    }

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static func dynamic(lightHex: UInt32, darkHex: UInt32) -> NSColor {
        dynamic(light: NSColor(hex: lightHex), dark: NSColor(hex: darkHex))
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    static func dynamic(lightHex: UInt32, darkHex: UInt32) -> Color {
        Color(nsColor: .dynamic(lightHex: lightHex, darkHex: darkHex))
    }
}

struct MIMICard: ViewModifier {
    var radius: CGFloat = MIMIRadius.sheet
    var fill: Color = MIMIPalette.surface
    var border: Color = MIMIPalette.rule

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(radius, MIMIRadius.sheet), style: .continuous)
        content
            .background(fill, in: shape)
            .overlay(shape.stroke(border, lineWidth: 1))
    }
}

extension View {
    /// `shadowOpacity` is ignored: only sheets and menus cast shadows, and the system draws those.
    func mimiCard(radius: CGFloat = MIMIRadius.sheet, fill: Color = MIMIPalette.surface, border: Color = MIMIPalette.rule, shadowOpacity: Double = 0) -> some View {
        modifier(MIMICard(radius: radius, fill: fill, border: border))
    }
}

enum MIMIMotionPreference: String, CaseIterable, Identifiable {
    case system
    case gentle
    case off

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .gentle: return "轻柔"
        case .off: return "静止"
        }
    }
    var detail: String {
        switch self {
        case .system: return "尊重 macOS 的减少动态效果设置。"
        case .gentle: return "保留轻微淡入与焦点反馈，关闭装饰性移动。"
        case .off: return "停用界面过渡和装饰动画。"
        }
    }
}

enum MIMIMotionPolicy: Equatable {
    case full
    case gentle
    case off

    var rawValue: String {
        switch self {
        case .full: return "full"
        case .gentle: return "gentle"
        case .off: return "off"
        }
    }

    static func resolve(preference: String, reduceMotion: Bool) -> MIMIMotionPolicy {
        switch preference {
        case MIMIMotionPreference.off.rawValue:
            return .off
        case MIMIMotionPreference.gentle.rawValue:
            return .gentle
        default:
            return reduceMotion ? .gentle : .full
        }
    }

    var pageAnimation: Animation? {
        switch self {
        case .full: return .easeInOut(duration: pageDuration)
        case .gentle: return .easeInOut(duration: pageDuration)
        case .off: return nil
        }
    }

    var panelAnimation: Animation? {
        switch self {
        case .full: return .easeInOut(duration: panelDuration)
        case .gentle: return .easeInOut(duration: panelDuration)
        case .off: return nil
        }
    }

    var controlAnimation: Animation? {
        switch self {
        case .full: return .easeInOut(duration: 0.12)
        case .gentle: return .easeInOut(duration: 0.12)
        case .off: return nil
        }
    }

    var navigationAnimation: Animation? {
        switch self {
        case .full: return .easeInOut(duration: 0.20)
        case .gentle: return .easeInOut(duration: 0.14)
        case .off: return nil
        }
    }

    var allowsSpatialMotion: Bool { self == .full }
    var pageDuration: Double { self == .full ? 0.28 : (self == .gentle ? 0.14 : 0) }
    var panelDuration: Double { self == .full ? 0.26 : (self == .gentle ? 0.14 : 0) }
    var pageOffset: CGFloat { allowsSpatialMotion ? 6 : 0 }

    var summary: String {
        switch self {
        case .full: return "完整页面与面板过渡，必要播放位置始终连续。"
        case .gentle: return "页面与面板使用短淡变，不做空间位移；必要播放位置仍连续。"
        case .off: return "关闭界面过渡；必要播放位置仍连续。"
        }
    }
}

final class MIMILogoCache {
    static let shared = MIMILogoCache()
    let image: NSImage?

    private init() {
        if let resourceURL = Bundle.main.resourceURL {
            let bundledLogo = resourceURL.appendingPathComponent("Design/logo.png", isDirectory: false)
            if let img = NSImage(contentsOf: bundledLogo) {
                self.image = img
                return
            }
            let rootLogo = resourceURL.appendingPathComponent("logo.png", isDirectory: false)
            if let img = NSImage(contentsOf: rootLogo) {
                self.image = img
                return
            }
        }

        if let appIcon = NSImage(named: NSImage.applicationIconName), appIcon.isValid {
            self.image = appIcon
            return
        }

        let candidates = [
            "Resources/Design/logo.png",
            "../Resources/Design/logo.png",
            "native-macos/Resources/Design/logo.png",
            "project/native-macos/Resources/Design/logo.png",
            "public/images/logo.png"
        ]
        let fileManager = FileManager.default
        let currentDir = URL(fileURLWithPath: fileManager.currentDirectoryPath)
        for rel in candidates {
            let candidateURL = currentDir.appendingPathComponent(rel)
            if fileManager.fileExists(atPath: candidateURL.path),
               let img = NSImage(contentsOf: candidateURL) {
                self.image = img
                return
            }
        }

        self.image = nil
    }
}

struct MIMILogoView: View {
    var size: CGFloat = 32
    var cornerRadius: CGFloat? = nil

    private var logoImage: NSImage? {
        MIMILogoCache.shared.image
    }

    var body: some View {
        ZStack {
            if let image = logoImage {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(1.16)
                    .frame(width: size, height: size)
                    .clipped()
                    .shadow(color: Color(hex: 0x483620).opacity(0.12), radius: 1.5, x: 0, y: 1)
            } else {
                Text("M")
                    .font(MIMITheme.displayFont(size: size * 0.45, weight: .bold))
                    .foregroundStyle(MIMITheme.paper)
                    .frame(width: size, height: size)
                    .background(MIMITheme.ink, in: Circle())
            }
        }
        .frame(width: size, height: size)
        .modify { view in
            if let cornerRadius {
                view.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                view
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func modify<Content: View>(@ViewBuilder _ transform: (Self) -> Content) -> Content {
        transform(self)
    }
}
