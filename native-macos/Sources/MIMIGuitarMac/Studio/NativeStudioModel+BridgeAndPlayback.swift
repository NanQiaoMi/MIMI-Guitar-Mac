import CryptoKit
import Foundation
import MIMICore
import WebKit

extension NativeStudioModel {
    func connect(_ webView: WKWebView) {
        guard self.webView !== webView else { return }
        if self.webView != nil {
            // A replaced view may never call back. Retire its queue and command IDs so
            // the new view cannot inherit an indefinitely busy editor state.
            let wasReplacingProject = isPreparingForProjectReplacement
            invalidatePendingOperations()
            pendingEditorCommandIDs.removeAll()
            projectOpenRequestGeneration &+= 1
            isPreparingForProjectReplacement = false
            if wasReplacingProject { isBusy = false }
        }
        invalidatePreview(releaseAudioFocus: true)
        if let pending = departureDraftFlush {
            pending.task.cancel()
            departureDraftFlush = nil
        }
        self.webView = webView
        isPreparingForWebViewTeardown = false
        discardPendingEditsForTeardown = false
        isBooted = false
    }

    func disconnect(_ webView: WKWebView, forceDiscardPending: Bool = false) -> Bool {
        let webViewID = ObjectIdentifier(webView)
        if departureDraftFlush?.webViewID == webViewID {
            departureDraftFlush?.task.cancel()
            departureDraftFlush = nil
        }
        guard self.webView === webView else { return true }
        let hasPendingEdits = applyingOperation || !pendingOperations.isEmpty || !pendingEditorCommandIDs.isEmpty
        guard !hasPendingEdits || forceDiscardPending || discardPendingEditsForTeardown else {
            status = "工坊仍有编辑请求未完成；页面继续保留。"
            return false
        }
        if hasPendingEdits {
            invalidatePendingOperations()
            pendingEditorCommandIDs.removeAll()
            if !discardPendingEditsForTeardown {
                status = "关闭等待超时；未确认的编辑请求已结束。"
            }
        }
        if isPreparingForProjectReplacement {
            projectOpenRequestGeneration &+= 1
            isPreparingForProjectReplacement = false
            isBusy = false
            if !discardPendingEditsForTeardown {
                status = "关闭时已取消尚未完成的工程切换；已保留当前草稿。"
            }
        }
        invalidatePreview(releaseAudioFocus: false)
        isPlaying = false
        NativePlayerAudioFocus.release(self)
        isPreparingForWebViewTeardown = false
        discardPendingEditsForTeardown = false
        self.webView = nil
        isBooted = false
        return true
    }

    func prepareForWebViewTeardown(_ webView: WKWebView) async -> Bool {
        guard self.webView === webView else { return true }
        isPreparingForWebViewTeardown = true
        pausePlayback()

        let webViewID = ObjectIdentifier(webView)
        let deadline = DispatchTime.now().uptimeNanoseconds + 20_000_000_000
        let task: Task<Bool, Never>
        if let pending = departureDraftFlush,
           pending.webViewID == webViewID,
           pending.projectID == project?.id,
           pending.studioGeneration == studioGeneration {
            task = pending.task
        } else {
            if let pending = departureDraftFlush { pending.task.cancel() }
            task = startDepartureDraftFlush(webView: webView, deadline: deadline).task
        }

        let result = await awaitTask(task, until: deadline)
        guard self.webView === webView else { return true }
        if result == true { return true }

        task.cancel()
        let fallback = await persistLastConfirmedDraft(until: deadline)
        guard self.webView === webView else { return true }
        discardPendingEditsForTeardown = true
        if let record = departureDraftFlush, record.webViewID == webViewID {
            departureDraftFlush = nil
        }
        switch fallback {
        case .success:
            status = "编辑排空超时；最后确认的草稿已保留，未确认的编辑请求不会继续应用。"
        case .failure(let error):
            status = "编辑排空超时，且最后确认的草稿写入失败：\(error.localizedDescription)；将结束未确认的编辑请求。"
        }
        return true
    }

    func receive(_ message: [String: Any], from webView: WKWebView) {
        guard self.webView === webView else { return }
        guard let type = message["type"] as? String else { return }
        switch type {
        case "booted":
            isBooted = true
            searchShortcuts()
            if let project { sendProjectToCanvas(project) }
        case "ready", "loaded":
            engineError = nil
            if let tick = message["endTime"] as? NSNumber { playbackPosition.update(endTick: tick.doubleValue) }
            if let project { status = "\(project.bars.count) 小节 · \(project.tracks.count) 音轨 · \(isDirty ? "未保存草稿" : "已加载")" }
        case "renderError": engineError = message["message"] as? String
        case "cursor":
            if let value = message["cursor"] as? [String: Any], let decoded = decodeCursor(value) {
                let track = min(decoded.trackIndex, max(0, (project?.tracks.count ?? 1) - 1))
                if cursor != decoded { cursor = decoded }
                if selectedTrack != track { selectedTrack = track }
            }
        case "playedBeat":
            if let bar = message["barIndex"] as? Int, let beat = message["beatIndex"] as? Int {
                var nextCursor = cursor
                nextCursor.barIndex = min(max(0, bar), max(0, (project?.bars.count ?? 1) - 1))
                nextCursor.beatIndex = max(0, beat)
                if cursor != nextCursor { cursor = nextCursor }
            }
        case "playback":
            let nextIsPlaying = (message["isPlaying"] as? Bool) == true
            if isPlaying != nextIsPlaying { isPlaying = nextIsPlaying }
            if !nextIsPlaying, activePreviewToken == nil { NativePlayerAudioFocus.release(self) }
        case "position":
            playbackPosition.update(
                currentTick: (message["currentTime"] as? NSNumber)?.doubleValue,
                endTick: (message["endTime"] as? NSNumber)?.doubleValue
            )
        case "shortcut": handleShortcut(message)
        default: break
        }
    }

    func waitForEngine() async -> Bool {
        for _ in 0..<200 {
            if isBooted { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return isBooted
    }

    func togglePlayback() {
        if isPlaying { pausePlayback(); return }
        invalidatePreview(releaseAudioFocus: false)
        NativePlayerAudioFocus.claim(self) { [weak self] in self?.handleAudioFocusLoss() }
        callJavaScript("window.NativeStudio.playback('play')")
    }

    func pausePlayback() {
        invalidatePreview(releaseAudioFocus: false)
        callJavaScript("window.NativeStudio.playback('pause')")
        isPlaying = false
        NativePlayerAudioFocus.release(self)
    }

    func stopPlayback() {
        invalidatePreview(releaseAudioFocus: true)
        callJavaScript("window.NativeStudio.playback('stop')")
        playbackPosition.update(currentTick: 0)
        isPlaying = false
        NativePlayerAudioFocus.release(self)
        setCursor(bar: 0, beat: 0)
    }

    func seekToCursor() {
        callJavaScript("window.NativeStudio.seek(barIndex, beatIndex)", arguments: ["barIndex": cursor.barIndex, "beatIndex": cursor.beatIndex])
    }

    func searchShortcuts() {
        guard isBooted else { return }
        callJavaScript("return JSON.stringify(window.NativeStudioCore.searchShortcuts(query, category))", arguments: [
            "query": shortcutQuery,
            "category": shortcutCategory,
        ]) { [weak self] result in
            guard let self, case .success(let value) = result, let json = value as? String,
                  let data = json.data(using: .utf8),
                  let entries = try? JSONDecoder().decode([NativeStudioShortcutInfo].self, from: data) else { return }
            self.shortcutResults = entries
        }
    }

    func previewSelectedNote() {
        guard let track = currentTrack else { return }
        startPreview(
            "return window.NativeStudio.previewNote(track, stringIndex, fret)",
            arguments: ["track": Self.jsObject(track) ?? [:], "stringIndex": cursor.stringIndex, "fret": selectedFret],
            failureLabel: "音符试听"
        )
    }

    func previewChord(_ notes: [[String: Int]], program: Int? = nil) {
        guard let track = currentTrack, !notes.isEmpty else { return }
        var trackObject = Self.jsObject(track) ?? [:]
        if let program { trackObject["program"] = program }
        startPreview(
            "return window.NativeStudio.previewChord(track, notes, program)",
            arguments: ["track": trackObject, "notes": notes, "program": program as Any? ?? NSNull()],
            failureLabel: "和弦试听"
        )
    }

    private func startPreview(_ script: String, arguments: [String: Any], failureLabel: String) {
        guard webView != nil else {
            status = "\(failureLabel)失败：工坊页面尚未就绪。"
            return
        }
        if isPlaying { pausePlayback() }
        else { invalidatePreview(releaseAudioFocus: false) }

        let token = UUID()
        activePreviewToken = token
        NativePlayerAudioFocus.claim(self) { [weak self] in self?.handleAudioFocusLoss() }
        let pendingStatus = "正在\(failureLabel)…"
        status = pendingStatus
        callJavaScript(script, arguments: arguments) { [weak self] result in
            guard let self, self.activePreviewToken == token else { return }
            self.activePreviewToken = nil
            if self.status == pendingStatus {
                switch result {
                case .success:
                    self.status = "试听完成。"
                case .failure(let error):
                    self.status = "\(failureLabel)失败：\(error.localizedDescription)"
                }
            }
            NativePlayerAudioFocus.release(self)
        }
    }

    func invalidatePreview(releaseAudioFocus: Bool) {
        activePreviewToken = nil
        callJavaScript("window.NativeGuitarAudio && window.NativeGuitarAudio.cancel()")
        if releaseAudioFocus { NativePlayerAudioFocus.release(self) }
    }

    private func handleAudioFocusLoss() {
        invalidatePreview(releaseAudioFocus: false)
        callJavaScript("window.NativeStudio && window.NativeStudio.playback('pause')")
        isPlaying = false
    }

    func handlePreviewFromCanvas() {
        guard let beat = currentBeat, !beat.isRest, !beat.notes.isEmpty else { return }
        togglePlayback()
    }

    func sendCursor() {
        callJavaScript("window.NativeStudio.setCursor(cursor)", arguments: ["cursor": ["trackIndex": cursor.trackIndex, "barIndex": cursor.barIndex, "beatIndex": cursor.beatIndex, "stringIndex": cursor.stringIndex]])
    }

    func sendProjectToCanvas(_ value: StudioProject) {
        guard isBooted, let target = webView else { return }
        guard let object = Self.jsObject(value) else { return }
        canvasSubmissionGeneration &+= 1
        let targetID = ObjectIdentifier(target)
        let expectedSubmission = canvasSubmissionGeneration
        let expectedGeneration = studioGeneration
        let expectedProjectID = value.id
        callJavaScript(
            "const studio = window.NativeStudio; if (!studio || typeof studio.setProject !== 'function') throw new Error('工坊谱面接口尚未就绪。'); const result = studio.setProject(project); if (!result || result.accepted !== true) throw new Error('工坊未接受当前工程。'); return result;",
            arguments: ["project": object]
        ) { [weak self] result in
            guard let self,
                  let currentWebView = self.webView,
                  ObjectIdentifier(currentWebView) == targetID,
                  self.canvasSubmissionGeneration == expectedSubmission,
                  self.studioGeneration == expectedGeneration,
                  self.project?.id == expectedProjectID else { return }
            switch result {
            case .success(let value):
                guard (value as? [String: Any])?["accepted"] as? Bool == true else {
                    let message = "工坊谱面提交失败：引擎未确认接收当前工程。"
                    if self.engineError != message { self.engineError = message }
                    return
                }
            case .failure(let error):
                let message = "工坊谱面提交失败：\(error.localizedDescription)"
                if self.engineError != message { self.engineError = message }
            }
        }
    }

    func callJavaScript(_ script: String, arguments: [String: Any] = [:], completion: ((Result<Any, Error>) -> Void)? = nil) {
        guard let webView else { completion?(.failure(StudioBridgeError.notReady)); return }
        webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page, completionHandler: { result in
            DispatchQueue.main.async { completion?(result) }
        })
    }

    static func jsObject<T: Encodable>(_ value: T) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(value), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    static func decodeProject(_ json: String) -> StudioProject? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(StudioProject.self, from: data)
    }

    func decodeCursor(_ object: [String: Any]) -> StudioCursorPosition? {
        guard let t = object["trackIndex"] as? Int, let b = object["barIndex"] as? Int, let beat = object["beatIndex"] as? Int, let string = object["stringIndex"] as? Int else { return nil }
        return StudioCursorPosition(trackIndex: t, barIndex: b, beatIndex: beat, stringIndex: string)
    }

    static func messageFromImport(_ result: Result<Any, Error>) -> String? {
        if case .failure(let error) = result {
            return "导入失败：\(javascriptExceptionMessage(error) ?? error.localizedDescription)"
        }
        return nil
    }

    private static func javascriptExceptionMessage(_ error: Error) -> String? {
        let cocoaError = error as NSError
        for key in ["WKJavaScriptExceptionMessage", "JavaScriptExceptionMessage"] {
            if let message = cocoaError.userInfo[key] as? String,
               !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let line = (cocoaError.userInfo["WKJavaScriptExceptionLineNumber"] as? NSNumber)?.intValue
                let column = (cocoaError.userInfo["WKJavaScriptExceptionColumnNumber"] as? NSNumber)?.intValue
                if let line, let column { return "\(message) (第 \(line) 行，第 \(column) 列)" }
                if let line { return "\(message) (第 \(line) 行)" }
                return message
            }
        }
        if let underlying = cocoaError.userInfo[NSUnderlyingErrorKey] as? Error,
           let message = javascriptExceptionMessage(underlying) {
            return message
        }
        return nil
    }

    static func resultMessage(_ result: Result<Any, Error>) -> String {
        if case .failure(let error) = result { return error.localizedDescription }
        return "本地序列化器未返回内容。"
    }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    static func nowMilliseconds() -> Double { Date().timeIntervalSince1970 * 1000 }
    static func instrumentLabel(_ value: String) -> String { ["guitar": "吉他", "ukulele": "尤克里里", "bass": "贝斯", "band": "乐队"].first(where: { $0.key == value })?.value ?? "吉他" }
    static func personalFormatForImport(_ value: String) -> String {
        let format = value.lowercased()
        if format == "ibe" { return "ibe" }
        if format == "xhe" { return "xhe" }
        if format.hasPrefix("gp") { return "gp" }
        return "ibe"
    }
    static func categoryForTracks(_ project: StudioProject) -> String {
        let name = project.tracks.first?.name.lowercased() ?? ""
        if name.contains("贝斯") || name.contains("bass") { return "bass" }
        if name.contains("尤克里里") || name.contains("ukulele") { return "ukulele" }
        return "guitar"
    }
}
