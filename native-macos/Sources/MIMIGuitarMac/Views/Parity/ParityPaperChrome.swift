import MIMICore
import SwiftUI

struct PaperPageHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(MIMITheme.displayFont(size: MIMITypeSize.title, weight: .bold)).foregroundStyle(MIMITheme.ink)
            Text(subtitle).font(MIMITheme.bodyFont(size: 15)).foregroundStyle(MIMITheme.mutedInk)
                .lineSpacing(5).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 760, alignment: .leading)
        }
    }
}

/// The heading of a major part of a page.
struct PaperPageTitle: View {
    let title: String
    var body: some View {
        Text(title)
            .font(MIMITheme.displayFont(size: MIMITypeSize.heading, weight: .bold))
            .foregroundStyle(MIMIPalette.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

struct PaperNotice: View {
    let text: String
    var error = false
    var body: some View {
        Label(text, systemImage: error ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(MIMITheme.bodyFont(size: 13, weight: .medium))
            .foregroundStyle(error ? MIMIPalette.soundingText : MIMITheme.green)
            .padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

struct PaperSectionTitle: View {
    let title: String
    var detail: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(MIMITheme.displayFont(size: MIMITypeSize.subheading, weight: .bold)).foregroundStyle(MIMITheme.ink)
            if let detail { Text(detail).font(MIMITheme.bodyFont(size: 12)).foregroundStyle(MIMITheme.mutedInk) }
        }
    }
}


struct PaperProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(MIMITheme.bodyFont(size: 12, weight: .semibold)).foregroundStyle(MIMIPalette.ground)
            .padding(.horizontal, 14).frame(minHeight: 37).background(MIMITheme.ink.opacity(configuration.isPressed ? 0.82 : 1), in: RoundedRectangle(cornerRadius: MIMIRadius.control))
    }
}

struct PaperSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(MIMITheme.bodyFont(size: 12, weight: .medium)).foregroundStyle(MIMITheme.bodyInk)
            .padding(.horizontal, 14).frame(minHeight: 37).background(MIMIPalette.surface, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
            .overlay(RoundedRectangle(cornerRadius: MIMIRadius.control).stroke(MIMITheme.softBorder, lineWidth: 1)).opacity(configuration.isPressed ? 0.7 : 1)
    }
}


struct PaperGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 12) { configuration.label; configuration.content }
            .padding(.vertical, 18).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(MIMIPalette.rule).frame(height: 1) }
    }
}


struct PaperPageTabStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(MIMITheme.bodyFont(size: 12, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? MIMIPalette.ground : MIMIPalette.ink).padding(.horizontal, 14).frame(height: 36)
            .background(selected ? MIMITheme.ink.opacity(configuration.isPressed ? 0.8 : 1) : .clear, in: RoundedRectangle(cornerRadius: MIMIRadius.control))
    }
}
