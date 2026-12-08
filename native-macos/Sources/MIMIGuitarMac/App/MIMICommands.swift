import AppKit
import SwiftUI
import WebKit

@MainActor
enum MIMISpaceShortcutGuard {
    private static let editableFocusCheckScript = """
    (() => {
        let el = document.activeElement;
        while (el && el.shadowRoot && el.shadowRoot.activeElement) {
            el = el.shadowRoot.activeElement;
        }
        if (!el) return false;
        if (el.isContentEditable) return true;
        const tag = (el.tagName || '').toUpperCase();
        if (tag === 'TEXTAREA' || tag === 'SELECT') return true;
        if (tag === 'INPUT') {
            const type = (el.type || 'text').toLowerCase();
            const nonTextTypes = ['button', 'submit', 'reset', 'checkbox', 'radio', 'range', 'color', 'file', 'image'];
            return !nonTextTypes.includes(type);
        }
        return !!(el.getAttribute && el.getAttribute('role') === 'textbox');
    })()
    """

    static func isTextInputResponder(_ responder: NSResponder?) -> Bool {
        guard let responder else { return false }
        if let textView = responder as? NSTextView {
            return textView.isEditable
        }
        if let searchField = responder as? NSSearchField {
            return searchField.isEditable && searchField.isEnabled
        }
        if let textField = responder as? NSTextField {
            return textField.isEditable && textField.isEnabled
        }
        if responder is NSText {
            return true
        }
        return false
    }

    static func enclosingWebView(for responder: NSResponder?) -> WKWebView? {
        if let webView = responder as? WKWebView {
            return webView
        }
        var view = responder as? NSView
        while let current = view {
            if let webView = current as? WKWebView {
                return webView
            }
            view = current.superview
        }
        return nil
    }

    static func isEditableElementFocused(in webView: WKWebView, completion: @escaping @MainActor (Bool) -> Void) {
        webView.evaluateJavaScript(editableFocusCheckScript) { result, _ in
            let isEditable = (result as? Bool) ?? ((result as? NSNumber)?.boolValue ?? false)
            DispatchQueue.main.async {
                completion(isEditable)
            }
        }
    }

    static func handleTogglePlaybackCommand() {
        let disallowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        if let event = NSApp.currentEvent,
           event.type == .keyDown,
           event.keyCode == 49,
           event.modifierFlags.intersection(disallowedModifiers).isEmpty {
            let firstResponder = NSApp.keyWindow?.firstResponder
            if isTextInputResponder(firstResponder) {
                firstResponder?.keyDown(with: event)
                return
            }
            if let webView = enclosingWebView(for: firstResponder) {
                isEditableElementFocused(in: webView) { isEditable in
                    if isEditable {
                        if let focusedWebView = webView as? FocusedPlayerWebView {
                            focusedWebView.forwardKeyDownToSuper(event)
                        } else {
                            firstResponder?.keyDown(with: event)
                        }
                    } else {
                        NotificationCenter.default.post(name: Notification.Name("MIMI.TogglePlayback"), object: nil)
                    }
                }
                return
            }
        }
        NotificationCenter.default.post(name: Notification.Name("MIMI.TogglePlayback"), object: nil)
    }
}

struct MIMICommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("导入曲谱…") {
                model.openImportPanel()
            }
            .keyboardShortcut("o", modifiers: [.command])
            .disabled(model.isImporting)

            Menu("最近打开曲谱") {
                if model.recentEntries.isEmpty {
                    Text("暂无最近记录")
                } else {
                    ForEach(Array(model.recentEntries.prefix(10))) { entry in
                        Button {
                            model.openRecentEntry(entry)
                        } label: {
                            if let artist = entry.artist, !artist.isEmpty {
                                Text("\(entry.title) - \(artist)")
                            } else {
                                Text(entry.title)
                            }
                        }
                    }
                    Divider()
                    Button("清空最近记录") {
                        model.clearRecentHistory()
                    }
                }
            }
        }

        CommandGroup(after: .textEditing) {
            Button("全站搜索与跳转…") {
                model.presentCommandPalette()
            }
            .keyboardShortcut("f", modifiers: [.command])
        }

        CommandMenu("播放") {
            Section {
                Button(model.isScoreFocused ? "退出全屏阅谱" : "全屏阅谱") {
                    model.toggleScoreFullscreen()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(!model.canToggleScoreFullscreen)

                Button("播放或暂停") {
                    MIMISpaceShortcutGuard.handleTogglePlaybackCommand()
                }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!model.canToggleScoreFullscreen && model.auditionController.activeItem == nil)

                Button("停止") {
                    NotificationCenter.default.post(name: Notification.Name("MIMI.StopPlayback"), object: nil)
                }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(!model.canToggleScoreFullscreen && model.auditionController.activeItem == nil)
            }

            Section {
                Button("快退 5 秒") {
                    NotificationCenter.default.post(name: Notification.Name("MIMI.Player.SeekBackward"), object: nil)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                .disabled(!model.canToggleScoreFullscreen)

                Button("快进 5 秒") {
                    NotificationCenter.default.post(name: Notification.Name("MIMI.Player.SeekForward"), object: nil)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                .disabled(!model.canToggleScoreFullscreen)

                Button("上一小节") {
                    NotificationCenter.default.post(name: Notification.Name("MIMI.Player.PreviousBar"), object: nil)
                }
                .keyboardShortcut(.leftArrow, modifiers: [.option])
                .disabled(!model.canToggleScoreFullscreen)

                Button("下一小节") {
                    NotificationCenter.default.post(name: Notification.Name("MIMI.Player.NextBar"), object: nil)
                }
                .keyboardShortcut(.rightArrow, modifiers: [.option])
                .disabled(!model.canToggleScoreFullscreen)
            }
        }

        CommandMenu("显示") {
            Button("放大曲谱") {
                NotificationCenter.default.post(name: Notification.Name("MIMI.Player.ZoomIn"), object: nil)
            }
            .keyboardShortcut("+", modifiers: [.command])
            .disabled(!model.canToggleScoreFullscreen)

            Button("缩小曲谱") {
                NotificationCenter.default.post(name: Notification.Name("MIMI.Player.ZoomOut"), object: nil)
            }
            .keyboardShortcut("-", modifiers: [.command])
            .disabled(!model.canToggleScoreFullscreen)

            Button("实际大小 (100%)") {
                NotificationCenter.default.post(name: Notification.Name("MIMI.Player.ZoomReset"), object: nil)
            }
            .keyboardShortcut("0", modifiers: [.command, .option])
            .disabled(!model.canToggleScoreFullscreen)
        }

        CommandMenu("导航") {
            Button("返回上一页") { model.navigateBack() }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(!model.canNavigateBack)
            Button("前往下一页") { model.navigateForward() }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!model.canNavigateForward)
            Divider()
            Group {
                Button("首页") { model.navigate(.home) }
                    .keyboardShortcut("0", modifiers: [.command])
                Button("吉他谱") { model.navigate(.catalog(.guitar)) }
                    .keyboardShortcut("1", modifiers: [.command])
                Button("尤克里里") { model.navigate(.catalog(.ukulele)) }
                    .keyboardShortcut("2", modifiers: [.command])
                Button("制谱工坊 PRO") { model.navigate(.studio) }
                    .keyboardShortcut("3", modifiers: [.command])
                Button("专栏文章") { model.navigate(.articles) }
                    .keyboardShortcut("4", modifiers: [.command])
            }
            Group {
                Button("我的练习") { model.navigate(.practice(scoreID: nil)) }
                    .keyboardShortcut("5", modifiers: [.command])
                Button("我的谱") { model.navigate(.library) }
                    .keyboardShortcut("6", modifiers: [.command])
                Button("备份") { model.navigate(.dataSettings) }
                    .keyboardShortcut("7", modifiers: [.command])
            }
            Divider()
            Button("跳转到乐理天梯") {
                if model.route != .home { model.navigate(.home) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    NotificationCenter.default.post(name: Notification.Name("MIMI.ScrollToTheory"), object: nil)
                }
            }
            Button("跳转到页脚") {
                if model.route != .home { model.navigate(.home) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    NotificationCenter.default.post(name: Notification.Name("MIMI.ScrollToFooter"), object: nil)
                }
            }
        }
    }
}
