import AppKit
import SwiftUI

/// A "more" button whose menu is built only when it opens. A SwiftUI `Menu` creates a pop-up
/// button and its items for every row of a list up front.
struct ActionMenuButton: View {
    enum Entry {
        case action(String, isOn: Bool = false, isEnabled: Bool = true, perform: () -> Void)
        case divider
    }

    var label = "更多操作"
    let entries: () -> [Entry]
    @State private var anchor = AnchorView()

    var body: some View {
        Button(action: open) {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MIMIPalette.ink)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(AnchorRepresentable(view: anchor))
        .help(label)
        .accessibilityLabel(label)
    }

    private func open() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in entries() {
            switch entry {
            case .divider:
                menu.addItem(.separator())
            case .action(let title, let isOn, let isEnabled, let perform):
                let item = ClosureMenuItem(title: title, perform: perform)
                item.state = isOn ? .on : .off
                item.isEnabled = isEnabled
                menu.addItem(item)
            }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 4), in: anchor)
    }
}

private final class AnchorView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct AnchorRepresentable: NSViewRepresentable {
    let view: AnchorView
    func makeNSView(context: Context) -> AnchorView { view }
    func updateNSView(_ nsView: AnchorView, context: Context) {}
}

private final class ClosureMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func run() { perform() }
}
