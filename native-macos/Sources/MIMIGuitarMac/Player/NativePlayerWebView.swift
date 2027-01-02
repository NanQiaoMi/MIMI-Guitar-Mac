import AppKit
import Foundation
import SwiftUI
import WebKit

struct NativePlayerWebView: NSViewRepresentable {
    let model: NativePlayerModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> WKWebView {
        guard let playerRoot = PlayerBundleAssets.rootURL(), let source = model.source else {
            model.playerRootError = "播放器资源或谱面来源不存在。请重建应用资源包。"
            return FocusedPlayerWebView(frame: .zero, configuration: WKWebViewConfiguration())
        }

        do {
            let schemeHandler = try PlayerResourceSchemeHandler(
                playerRoot: playerRoot,
                contentRoot: model.contentRoot,
                source: source
            )
            context.coordinator.schemeHandler = schemeHandler
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .default()
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            configuration.mediaTypesRequiringUserActionForPlayback = []

            let prefs = configuration.preferences
            let antiThrottlingSelectors: [(String, Bool)] = [
                ("_setRequiresPageVisibilityToPlayAudio:", false),
                ("_setInterruptAudioOnPageVisibilityChangeEnabled:", false),
                ("_setInvisibleMediaAutoplayNotPermitted:", false),
                ("_setLowPowerVideoAudioBufferSizeEnabled:", false)
            ]
            for (selStr, val) in antiThrottlingSelectors {
                let sel = Selector((selStr))
                if prefs.responds(to: sel) {
                    _ = prefs.perform(sel, with: val as NSNumber)
                }
            }
#if MIMI_RUNTIME_DIAGNOSTICS
            if let diagnosticScript = ProcessInfo.processInfo.environment["MIMI_RUNTIME_AUDIO_SCRIPT"], !diagnosticScript.isEmpty {
                configuration.userContentController.addUserScript(WKUserScript(
                    source: diagnosticScript,
                    injectionTime: .atDocumentStart,
                    forMainFrameOnly: true
                ))
            }
#endif
            configuration.setURLSchemeHandler(schemeHandler, forURLScheme: "mimiplayer")
            configuration.userContentController.add(context.coordinator, name: "mimi")

            let webView = FocusedPlayerWebView(frame: .zero, configuration: configuration)
            webView.navigationDelegate = context.coordinator
            webView.uiDelegate = context.coordinator
            webView.allowsBackForwardNavigationGestures = false
            webView.onScoreSpace = { [weak model] in model?.togglePlayback() }
            webView.onViewportLayout = { [weak model, weak webView] in
                guard let model, let webView, let width = webView.effectiveViewportWidth else { return }
                model.setPageViewportWidth(Double(width))
            }
            webView.updateRecoveryOverlay(
                isVisible: model.webContentRecoveryRequired,
                message: model.playerError ?? "本地谱面渲染进程意外中断，请重新加载。",
                onReload: { [weak model] in model?.reloadAfterCrash() }
            )
            webView.underPageBackgroundColor = NSColor(calibratedWhite: 0.96, alpha: 1)
            context.coordinator.webView = webView
            model.connect(webView)

            guard let entryURL = URL(string: "mimiplayer://app/index.html") else {
                model.playerRootError = "无法建立本地谱面页面地址。"
                return webView
            }
            model.pageLoadStarted()
            webView.load(URLRequest(url: entryURL, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
            return webView
        } catch {
            model.playerRootError = error.localizedDescription
            return FocusedPlayerWebView(frame: .zero, configuration: WKWebViewConfiguration())
        }
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if let source = model.source {
            context.coordinator.schemeHandler?.updateSource(source)
        }
        if let focusedWebView = webView as? FocusedPlayerWebView {
            focusedWebView.updateRecoveryOverlay(
                isVisible: model.webContentRecoveryRequired,
                message: model.playerError ?? "本地谱面渲染进程意外中断，请重新加载。",
                onReload: { [weak model] in model?.reloadAfterCrash() }
            )
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.dismantle(webView)
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        @MainActor weak var model: NativePlayerModel?
        @MainActor weak var webView: WKWebView?
        @MainActor var schemeHandler: PlayerResourceSchemeHandler?

        @MainActor
        init(model: NativePlayerModel) {
            self.model = model
        }

        @MainActor
        func dismantle(_ webView: WKWebView) {
            webView.stopLoading()
            webView.callAsyncJavaScript(
                "window.NativePlayer && window.NativePlayer.dispose()",
                arguments: [:],
                in: nil,
                in: .page,
                completionHandler: { [self, weak webView] _ in
                    guard let webView else { return }
                    webView.stopLoading()
                    webView.configuration.userContentController.removeScriptMessageHandler(forName: "mimi")
                    webView.navigationDelegate = nil
                    webView.uiDelegate = nil
                    if model?.webView === webView { model?.webView = nil }
                    self.webView = nil
                    self.schemeHandler = nil
                }
            )
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "mimi",
                  message.frameInfo.isMainFrame,
                  let url = message.frameInfo.request.url,
                  url.scheme == "mimiplayer",
                  url.host == "app" else { return }
            let body = message.body
            DispatchQueue.main.async { [weak self] in
                guard let model = self?.model else { return }
                model.receive(body)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.targetFrame?.isMainFrame == true,
                  let url = navigationAction.request.url,
                  url.scheme == "mimiplayer",
                  url.host == "app",
                  url.path == "/index.html",
                  url.query == nil,
                  url.fragment == nil else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            let message = error.localizedDescription
            DispatchQueue.main.async { [weak self, weak webView] in
                guard let self, let webView, self.webView === webView else { return }
                self.model?.pageNavigationFailed(message)
            }
        }

        func webView(
            _ webView: WKWebView,
            didFail navigation: WKNavigation!,
            withError error: Error
        ) {
            let message = error.localizedDescription
            DispatchQueue.main.async { [weak self, weak webView] in
                guard let self, let webView, self.webView === webView else { return }
                self.model?.pageNavigationFailed(message)
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            NSLog("[MIMIPlayer] WKWebView WebContent process terminated unexpectedly")
            DispatchQueue.main.async { [weak self, weak webView] in
                guard let self, let webView, self.webView === webView else { return }
                self.model?.webContentProcessDidTerminate(webView: webView)
            }
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }
    }
}

final class FocusedPlayerWebView: WKWebView {
    var onScoreSpace: (() -> Void)?
    var onViewportLayout: (() -> Void)?
    private var lastRecordedWidth: CGFloat = 0
    private var recoveryOverlay: PlayerWebContentRecoveryOverlayView?

    override var acceptsFirstResponder: Bool { true }

    var effectiveViewportWidth: CGFloat? {
        if bounds.width.isFinite, bounds.width > 1 {
            return bounds.width
        }
        if let superviewWidth = superview?.bounds.width, superviewWidth.isFinite, superviewWidth > 1 {
            return superviewWidth
        }
        if let windowWidth = window?.contentView?.bounds.width, windowWidth.isFinite, windowWidth > 1 {
            return windowWidth
        }
        return nil
    }

    override func layout() {
        super.layout()
        notifyViewportWidthIfNeeded()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        notifyViewportWidthIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            self?.onViewportLayout?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let disallowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        if event.keyCode == 49 && event.modifierFlags.intersection(disallowedModifiers).isEmpty {
            if MIMISpaceShortcutGuard.isTextInputResponder(window?.firstResponder) {
                super.keyDown(with: event)
                return
            }
            MIMISpaceShortcutGuard.isEditableElementFocused(in: self) { [weak self] isEditable in
                guard let self else { return }
                if isEditable {
                    self.forwardKeyDownToSuper(event)
                } else {
                    self.onScoreSpace?()
                }
            }
            return
        }
        super.keyDown(with: event)
    }

    func forwardKeyDownToSuper(_ event: NSEvent) {
        super.keyDown(with: event)
    }

    func updateRecoveryOverlay(isVisible: Bool, message: String, onReload: @escaping () -> Void) {
        if !isVisible {
            recoveryOverlay?.removeFromSuperview()
            recoveryOverlay = nil
            return
        }
        let overlay: PlayerWebContentRecoveryOverlayView
        if let existing = recoveryOverlay {
            overlay = existing
        } else {
            overlay = PlayerWebContentRecoveryOverlayView()
            overlay.translatesAutoresizingMaskIntoConstraints = false
            addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: trailingAnchor),
                overlay.topAnchor.constraint(equalTo: topAnchor),
                overlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            recoveryOverlay = overlay
        }
        overlay.configure(message: message, onReload: onReload)
    }

    private func notifyViewportWidthIfNeeded() {
        guard let width = effectiveViewportWidth, abs(width - lastRecordedWidth) > 0.5 else { return }
        lastRecordedWidth = width
        DispatchQueue.main.async { [weak self] in
            self?.onViewportLayout?()
        }
    }
}

private final class PlayerWebContentRecoveryOverlayView: NSView {
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let reloadButton = NSButton(title: "重新加载谱面", target: nil, action: nil)
    private var onReload: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor

        let iconView = NSImageView()
        if let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil) {
            iconView.image = symbol
            iconView.symbolConfiguration = .init(pointSize: 28, weight: .regular)
            iconView.contentTintColor = .systemOrange
        }

        let titleLabel = NSTextField(labelWithString: "本地谱面渲染进程已中断")
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.alignment = .center

        messageLabel.font = .systemFont(ofSize: 13)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.alignment = .center
        messageLabel.maximumNumberOfLines = 4
        messageLabel.preferredMaxLayoutWidth = 420

        reloadButton.bezelStyle = .rounded
        reloadButton.controlSize = .large
        reloadButton.target = self
        reloadButton.action = #selector(handleReloadTapped)

        let stack = NSStackView(views: [iconView, titleLabel, messageLabel, reloadButton])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(message: String, onReload: @escaping () -> Void) {
        messageLabel.stringValue = message
        self.onReload = onReload
    }

    @objc private func handleReloadTapped() {
        onReload?()
    }
}
