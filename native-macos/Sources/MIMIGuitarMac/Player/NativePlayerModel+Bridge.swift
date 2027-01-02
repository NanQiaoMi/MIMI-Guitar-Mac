import Foundation
import MIMICore
import WebKit

extension NativePlayerModel {
    func connect(_ webView: WKWebView) {
        self.webView = webView
    }

    func setPageViewportWidth(_ width: Double) {
        guard width.isFinite, width > 0 else { return }
        let threshold: Double = isPlaying ? 16.0 : 2.0
        if let pageViewportWidth, abs(pageViewportWidth - width) <= threshold { return }
        pageViewportWidth = width
        guard playerPageReady else { return }
        send("setViewportWidth", arguments: ["width": width])
    }

    func setMotionPreference(_ value: String) {
        guard ["full", "gentle", "off"].contains(value) else { return }
        guard motionPreference != value else { return }
        motionPreference = value
        if playerPageReady { send("setMotionPreference", arguments: ["mode": value]) }
    }

    func pageLoadStarted() {
        playerPageReady = false
        isLoading = true
        statusMessage = "启动本地谱面引擎…"
        startReadinessTimeout()
    }

    func pageNavigationFailed(_ message: String) {
        isLoading = false
        isLoadingSound = false
        playerError = "本地谱面页面加载失败：\(message)"
        statusMessage = "本地谱面页面加载失败"
        cancelReadinessTimeout()
    }

    func cancelWebContentRecoveryTask() {
        webContentRecoveryTask?.cancel()
        webContentRecoveryTask = nil
    }

    func resetWebContentCrashRecoveryState() {
        cancelWebContentRecoveryTask()
        webContentCrashRetryCount = 0
        webContentRecoveryRequired = false
    }

    func webContentProcessDidTerminate(webView terminatedWebView: WKWebView) {
        guard webView == nil || webView === terminatedWebView else { return }
        cancelReadinessTimeout()
        cancelWebContentRecoveryTask()
        isPlaying = false
        if audioFocusOwned {
            audioFocusOwned = false
            NativePlayerAudioFocus.release(self)
        }
        updatePracticeActivity()
        playerPageReady = false
        scoreReady = false
        audioReady = false
        isLoadingSound = false
        currentLoadID = nil

        guard source != nil else {
            isLoading = false
            webContentRecoveryRequired = true
            playerError = "本地谱面渲染进程意外中断，请重新打开曲谱。"
            statusMessage = playerError ?? "本地谱面渲染进程已中断"
            return
        }

        if webContentCrashRetryCount < Self.maxWebContentRecoveryAttempts {
            webContentCrashRetryCount += 1
            let attempt = webContentCrashRetryCount
            let backoffSeconds = Double(attempt) * 0.6
            webContentRecoveryRequired = false
            isLoading = true
            playerError = nil
            statusMessage = "本地谱面渲染进程意外中断，正在自动恢复（第 \(attempt)/\(Self.maxWebContentRecoveryAttempts) 次）…"
            NSLog("[MIMIPlayer] Scheduling WebContent recovery attempt %d/%d in %.1fs", attempt, Self.maxWebContentRecoveryAttempts, backoffSeconds)
            webContentRecoveryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(backoffSeconds * 1_000_000_000))
                guard !Task.isCancelled, let self, self.source != nil else { return }
                self.webContentRecoveryTask = nil
                self.reloadPlayerWebView()
            }
        } else {
            isLoading = false
            webContentRecoveryRequired = true
            playerError = "本地谱面渲染进程多次意外中断，自动恢复未成功。请点击重新加载恢复谱面。"
            statusMessage = playerError ?? "本地谱面渲染进程已中断"
            NSLog("[MIMIPlayer] WebContent recovery exhausted after %d attempts; waiting for manual reload", Self.maxWebContentRecoveryAttempts)
        }
    }

    func reloadAfterCrash() {
        guard source != nil else { return }
        resetWebContentCrashRecoveryState()
        playerError = nil
        statusMessage = "正在重新加载本地谱面引擎…"
        reloadPlayerWebView()
    }

    private func reloadPlayerWebView() {
        cancelReadinessTimeout()
        playerPageReady = false
        scoreReady = false
        audioReady = false
        isPlaying = false
        isLoading = true
        isLoadingSound = false
        currentLoadID = nil
        webViewIdentity = UUID()
    }

    func pageDidBecomeReady() {
        guard let source else { return }
        playerPageReady = true
        resetPositionSample()
        let loadID = UUID().uuidString
        currentLoadID = loadID
        startReadinessTimeout()
        webContentRecoveryRequired = false
        playerError = nil
        isLoading = true
        isLoadingSound = false
        scoreReady = false
        currentPage = 1
        pageCount = 1
        barCount = 1
        audioReady = false
        isPlaying = false
        tracks = []
        lastTrackMixSignature = []
        statusMessage = "读取本地谱面…"
        if let pageViewportWidth {
            send("setViewportWidth", arguments: ["width": pageViewportWidth])
        }
        send("load", arguments: [
            "loadID": loadID,
            "kind": source.kind.rawValue,
            "title": metadataTitle,
            "artist": metadataArtist,
            "bpm": Int(sourceTempo),
            "category": scoreCategory,
        ])
        send("setMotionPreference", arguments: ["mode": motionPreference])
    }

    func receive(_ body: Any) {
        guard let event = body as? [String: Any], let type = event["type"] as? String else { return }
        if type != "ready" {
            guard let loadID = event["loadID"] as? String, loadID == currentLoadID else { return }
        }
        switch type {
        case "ready":
            pageDidBecomeReady()
        case "stage":
            if let value = event["value"] as? String { statusMessage = value }
        case "fileProgress":
            guard let loaded = event["loaded"] as? Double, let total = event["total"] as? Double,
                  loaded >= 0, total > 0 else { return }
            statusMessage = "读取谱面 \(Int((loaded / total * 100).rounded()))%"
        case "scoreMetadata":
            if let value = event["title"] as? String, !value.isEmpty { metadataTitle = value }
            if let value = event["artist"] as? String, !value.isEmpty { metadataArtist = value }
            if let value = event["album"] as? String { metadataAlbum = value }
            if let value = event["key"] as? String { metadataKey = value }
            if let value = event["tuning"] as? String { metadataTuning = value }
            if let value = event["sourceTempo"] as? Double, value > 0 {
                sourceTempo = value
                if !didReceiveInitialSourceTempo {
                    didReceiveInitialSourceTempo = true
                    if !hasExplicitTempoSelection {
                        let preferredTempo = Double(item?.bpm ?? Int(value))
                        tempo = min(tempoRange.upperBound, max(tempoRange.lowerBound, preferredTempo))
                    }
                }
            }
            if let value = event["barCount"] as? Int { barCount = max(1, value) }
        case "tempo":
            let now = ProcessInfo.processInfo.systemUptime
            let originalTempo = Self.eventNumber(event, "originalTempo")
            let modifiedTempo = Self.eventNumber(event, "modifiedTempo")
            let actualTempo = Self.eventNumber(event, "actual")
            let acknowledgedTempo = modifiedTempo ?? actualTempo
            let originalForRatio = originalTempo ?? sourceTempo
            let targetForRatio = acknowledgedTempo ?? tempo
            let speedRatio = Self.eventSpeedRatio(event) ?? (originalForRatio > 0 ? targetForRatio / originalForRatio : playbackSpeedRatio)
            let eventTime = Self.eventNumber(event, "timeMs") ?? Self.eventNumber(event, "currentTime")
            let eventDuration = Self.eventNumber(event, "durationMs") ?? Self.eventNumber(event, "endTime")
            let eventTick = Self.eventNumber(event, "tick")
            guard acceptsTempoAcknowledgement(tempo: acknowledgedTempo, speedRatio: speedRatio, now: now) else {
                rejectedTempoAnchor = (eventTime, eventDuration, speedRatio, eventTick, now)
                break
            }
            rejectedTempoAnchor = nil
            if let originalTempo, originalTempo > 0 { sourceTempo = originalTempo }
            if let acknowledgedTempo, acknowledgedTempo > 0 {
                tempo = acknowledgedTempo
                let initialTarget = Double(item?.bpm ?? Int(sourceTempo))
                if abs(acknowledgedTempo - initialTarget) > 0.5 { hasExplicitTempoSelection = true }
            }
            let resolvedTime: Double?
            if pendingSeek != nil {
                resolvedTime = resolvePendingPosition(timeMs: eventTime, tick: eventTick, isSeek: false, now: now)
            } else {
                positionFence = nil
                resolvedTime = eventTime ?? positionState.interpolatedTime(at: now)
            }
            playbackSpeedRatio = speedRatio
            if let resolvedTime {
                positionFence = nil
                reanchorPosition(timeMs: resolvedTime, durationMs: Self.eventNumber(event, "durationMs"), speedRatio: speedRatio, tick: eventTick, isPlaying: isPlaying, receivedAtUptime: now)
            }
            if eventTime != nil || eventTick != nil {
                tempoPositionFence = (speedRatio, eventTick, now + 1.25, isPlaying)
            }
        case "tempoSyncFailed":
            let now = ProcessInfo.processInfo.systemUptime
            let actualTempo = Self.eventNumber(event, "actualTempo")
            let fallbackRatio = actualTempo.flatMap { sourceTempo > 0 ? $0 / sourceTempo : nil }
            let speedRatio = Self.eventSpeedRatio(event) ?? fallbackRatio ?? playbackSpeedRatio
            let eventTime = Self.eventNumber(event, "timeMs") ?? Self.eventNumber(event, "currentTime")
            let eventDuration = Self.eventNumber(event, "durationMs") ?? Self.eventNumber(event, "endTime")
            let eventTick = Self.eventNumber(event, "tick")
            let failedAnchor = rejectedTempoAnchor.flatMap { anchor in
                abs(anchor.speedRatio - speedRatio) <= 0.01 ? anchor : nil
            }
            pendingTempoRequest = nil
            rejectedTempoAnchor = nil
            positionFence = nil
            tempoPositionFence = nil
            playbackSpeedRatio = speedRatio
            if let actualTempo, actualTempo > 0 {
                tempo = actualTempo
                hasExplicitTempoSelection = true
            }
            isPlaying = false
            releaseAudioFocus()
            if let timeMs = eventTime ?? failedAnchor?.timeMs {
                let tick = eventTick ?? failedAnchor?.tick
                let resolvedTime = resolvePendingPosition(timeMs: timeMs, tick: tick, isSeek: false, now: now)
                reanchorPosition(
                    timeMs: resolvedTime ?? positionState.interpolatedTime(at: now),
                    durationMs: eventDuration ?? failedAnchor?.durationMs,
                    speedRatio: speedRatio,
                    tick: resolvedTime == nil ? nil : tick,
                    isPlaying: false,
                    receivedAtUptime: failedAnchor?.receivedAtUptime ?? now
                )
                if pendingSeek == nil { setPositionFence(timeMs: currentTime, tick: currentTick, isPlaying: false, now: now) }
            } else {
                let localTime = positionState.interpolatedTime(at: now)
                reanchorPosition(timeMs: localTime, durationMs: endTime, speedRatio: speedRatio, tick: nil, isPlaying: false, receivedAtUptime: now)
                if pendingSeek == nil { setPositionFence(timeMs: currentTime, tick: currentTick, isPlaying: false, now: now) }
            }
            let detail = event["message"] as? String
            statusMessage = detail.map { "播放速度同步失败：\($0)" } ?? "播放速度同步失败，已按实际速度暂停。"
        case "seekSyncFailed":
            statusMessage = event["message"] as? String ?? "定位未能同步，请重试。"
        case "scoreReady":
            resetWebContentCrashRecoveryState()
            scoreReady = true
            isLoading = false
            playerError = nil
            isLoadingSound = !audioReady
            statusMessage = audioReady ? "谱面与音源已就绪" : "谱面已载入，等待音源…"
            if audioReady { cancelReadinessTimeout() }
            notifyReadyIfPossible()
        case "xheReady":
            resetWebContentCrashRecoveryState()
            isLoading = false
            isLoadingSound = false
            scoreReady = false
            statusMessage = "文本和弦谱已载入；此格式不含音频播放。"
            cancelReadinessTimeout()
        case "playerReady":
            isLoadingSound = !audioReady
            statusMessage = audioReady ? "渲染器与音源已就绪" : "渲染器就绪，等待音源加载…"
        case "soundProgress":
            guard let loaded = event["loaded"] as? Double, let total = event["total"] as? Double,
                  total > 0 else { return }
            isLoadingSound = true
            soundProgress = min(1, max(0, loaded / total))
            statusMessage = "加载音源 \(Int((loaded / total * 100).rounded()))%"
        case "soundReady":
            audioReady = true
            isLoadingSound = false
            soundProgress = 1
            if scoreReady {
                statusMessage = "谱面与音源已就绪"
                cancelReadinessTimeout()
                notifyReadyIfPossible()
            } else {
                statusMessage = "音源就绪，正在载入谱面…"
            }
        case "soundfontConflict":
            // 同一 MIDI program 同时被要求使用 GM 与尤克里里音源时，无法安全混音。
            // 保持谱面可用，但暂时禁用播放，等用户恢复冲突音轨后重新就绪。
            audioReady = false
            isPlaying = false
            isLoadingSound = false
            playerError = nil
            let message = event["message"] as? String ?? "音轨音色冲突，暂时无法播放。"
            statusMessage = message
            cancelReadinessTimeout()
        case "soundError":
            isLoadingSound = false
            let message = event["message"] as? String ?? "音源加载失败。"
            playerError = message
            statusMessage = "音源加载失败：\(message)"
            cancelReadinessTimeout()
        case "playbackState":
            let state = event["state"] as? Int ?? 0
            let nextIsPlaying = event["isPlaying"] as? Bool ?? (state == 1)
            let preserveAudioFocus = event["preserveAudioFocus"] as? Bool ?? false
            let wasPlaying = isPlaying
            let now = ProcessInfo.processInfo.systemUptime
            let eventTime = Self.eventNumber(event, "timeMs") ?? Self.eventNumber(event, "currentTime")
            let eventTick = Self.eventNumber(event, "tick")
            let duration = Self.eventNumber(event, "durationMs") ?? endTime
            let speedRatio = Self.eventSpeedRatio(event) ?? playbackSpeedRatio
            let stopped = state == 2
            let resolvedTime: Double?
            if stopped {
                pendingSeek = nil
                positionFence = nil
                tempoPositionFence = nil
                currentTick = 0
                currentBar = 0
                currentBeat = 0
                currentBeatEndTick = 0
                resolvedTime = 0
            } else {
                let acceptAnchor = acceptsTempoCoordinate(speedRatio: Self.eventSpeedRatio(event), tick: eventTick, now: now, hasPendingSeek: pendingSeek != nil, isPlaying: nextIsPlaying)
                resolvedTime = acceptAnchor ? resolvePendingPosition(timeMs: eventTime, tick: eventTick, isSeek: false, now: now) : nil
            }
            isPlaying = nextIsPlaying
            if isPlaying {
                NativePlayerAudioFocus.claim(self) { [weak self] in self?.pausePlayback() }
                updateAudioFocusOwned(true)
            } else if preserveAudioFocus {
                updatePracticeActivity()
            } else {
                releaseAudioFocus()
            }
            if let resolvedTime {
                reanchorPosition(timeMs: resolvedTime, durationMs: duration, speedRatio: speedRatio, tick: stopped ? 0 : eventTick, isPlaying: isPlaying, receivedAtUptime: now)
            } else {
                let localTime = positionState.interpolatedTime(at: now)
                reanchorPosition(timeMs: localTime, durationMs: endTime, speedRatio: playbackSpeedRatio, tick: nil, isPlaying: isPlaying, receivedAtUptime: now)
            }
            if stopped || (wasPlaying && !isPlaying) {
                setPositionFence(timeMs: currentTime, tick: currentTick, isPlaying: false, now: now)
            }
        case "playbackFinished":
            isPlaying = false
            releaseAudioFocus()
            pendingSeek = nil
            positionFence = nil
            tempoPositionFence = nil
            let now = ProcessInfo.processInfo.systemUptime
            let duration = Self.eventNumber(event, "durationMs") ?? endTime
            let finishedTime = Self.eventNumber(event, "timeMs") ?? (duration > 0 ? duration : positionState.interpolatedTime(at: now))
            reanchorPosition(timeMs: finishedTime, durationMs: duration, speedRatio: Self.eventSpeedRatio(event) ?? playbackSpeedRatio, tick: Self.eventNumber(event, "tick"), isPlaying: false, receivedAtUptime: now)
            setPositionFence(timeMs: currentTime, tick: currentTick, isPlaying: false, now: now)
        case "position":
            let now = ProcessInfo.processInfo.systemUptime
            let eventTime = Self.eventNumber(event, "timeMs") ?? Self.eventNumber(event, "currentTime")
            let eventDuration = Self.eventNumber(event, "durationMs") ?? Self.eventNumber(event, "endTime")
            let eventTick = Self.eventNumber(event, "tick")
            let isSeek = event["isSeek"] as? Bool ?? false
            let speedRatio = Self.eventSpeedRatio(event)
            guard acceptsTempoCoordinate(speedRatio: speedRatio, tick: eventTick, now: now, hasPendingSeek: pendingSeek != nil, isPlaying: isPlaying) else { return }
            guard let resolvedTime = resolvePendingPosition(timeMs: eventTime, tick: eventTick, isSeek: isSeek, now: now) else { return }
            let nextDuration = eventDuration ?? endTime
            reanchorPosition(timeMs: resolvedTime, durationMs: nextDuration, speedRatio: speedRatio ?? playbackSpeedRatio, tick: eventTick, isPlaying: isPlaying, receivedAtUptime: now, resetAnimation: isSeek)

            if let value = eventTick {
                let next = max(0, value)
                if currentTick != next { currentTick = next }
            }
            if let value = Self.eventNumber(event, "endTick") {
                let next = max(0, Int(value))
                if scoreEndTick != next { scoreEndTick = next }
            }
            if currentTickIsSeek != isSeek { currentTickIsSeek = isSeek }
            if let beat = event["beat"] as? [String: Any] {
                let bar = Self.eventInt(beat, "bar").flatMap { $0 > 0 ? $0 : nil }
                let beatNumber = Self.eventInt(beat, "beat").flatMap { $0 > 0 ? $0 : nil }
                if let nextBar = bar {
                    if currentBar != nextBar { currentBar = nextBar }
                }
                if let nextBeat = beatNumber {
                    if currentBeat != nextBeat { currentBeat = nextBeat }
                }
                if let value = Self.eventInt(beat, "endTick"), currentBeatEndTick != value { currentBeatEndTick = value }
                let notes: [NativeFretNote] = (beat["notes"] as? [[String: Any]] ?? []).compactMap { note -> NativeFretNote? in
                    guard let string = note["string"] as? Int, let fret = note["fret"] as? Int else { return nil }
                    return NativeFretNote(string: string, fret: fret, midi: note["midi"] as? Int ?? 0, finger: note["finger"] as? Int)
                }
                if !notes.isEmpty || !isPlaying {
                    if currentBeatNotes != notes { currentBeatNotes = notes }
                }
                if let chord = beat["chord"] as? String {
                    if currentBeatChord != chord { currentBeatChord = chord }
                }
                positionState.updateBeat(bar: bar, beat: beatNumber, replacingUnknowns: !isPlaying)
            } else {
                if !isPlaying {
                    currentBar = 0
                    currentBeat = 0
                    currentBeatEndTick = 0
                    positionState.updateBeat(bar: nil, beat: nil, replacingUnknowns: true)
                }
            }
            updatePracticeActivity()
        case "playedBeat":
            let bar = Self.eventInt(event, "bar").flatMap { $0 > 0 ? $0 : nil }
            let beat = (Self.eventInt(event, "beat") ?? Self.eventInt(event, "beatNumber"))
                .flatMap { $0 > 0 ? $0 : nil }
            if currentBar != (bar ?? 0) { currentBar = bar ?? 0 }
            if currentBeat != (beat ?? 0) { currentBeat = beat ?? 0 }
            positionState.updateBeat(bar: bar, beat: beat, replacingUnknowns: true)
            let notes: [NativeFretNote] = (event["notes"] as? [[String: Any]] ?? []).compactMap { note -> NativeFretNote? in
                guard let string = note["string"] as? Int, let fret = note["fret"] as? Int else { return nil }
                return NativeFretNote(string: string, fret: fret, midi: note["midi"] as? Int ?? 0, finger: note["finger"] as? Int)
            }
            if currentBeatNotes != notes { currentBeatNotes = notes }
            let chord = event["chord"] as? String ?? ""
            if currentBeatChord != chord { currentBeatChord = chord }
            playedBeatSequence += 1
        case "manuscript":
            pageCount = max(1, event["pageCount"] as? Int ?? pageCount)
            currentPage = min(pageCount, max(1, event["currentPage"] as? Int ?? currentPage))
        case "barSeek":
            if event["ok"] as? Bool == true {
                let bar = (event["barIndex"] as? Int ?? 0) + 1
                currentBar = bar
                manuscriptMessage = "已定位至第 \(bar) 小节。"
            } else {
                manuscriptMessage = event["message"] as? String ?? "无法定位到该小节。"
            }
        case "playerSnapshot", "tracks":
            receivePlayerSnapshot(event)
        case "loop":
            if let range = event["range"] as? [String: Any],
               let start = range["startTick"] as? Int, let end = range["endTick"] as? Int {
                loopRange = PracticeTickRange(startTick: start, endTick: end)
                let startBar = range["startBar"] as? Int
                let endBar = range["endBar"] as? Int
                let startRatio = range["startRatio"] as? Double
                let endRatio = range["endRatio"] as? Double
                loopDetails = NativePlayerLoopDetails(
                    startTick: start,
                    endTick: end,
                    startBar: startBar,
                    endBar: endBar,
                    startRatio: startRatio,
                    endRatio: endRatio,
                    lapCount: loopLapCount
                )
            } else {
                loopRange = nil
                loopDetails = nil
            }
            if let point = event["pointA"] as? [String: Any],
               let tick = point["tick"] as? Int {
                let beatEnd = point["beatEndTick"] as? Int ?? tick
                loopPointA = (tick, beatEnd)
                let bar = point["bar"] as? Int
                let beat = point["beat"] as? Int
                let timeMs = point["timeMs"] as? Double
                let ratio = point["ratio"] as? Double
                loopPointADetails = NativePlayerPointADetails(
                    tick: tick,
                    bar: bar,
                    beat: beat,
                    timeMs: timeMs,
                    ratio: ratio
                )
            } else {
                loopPointA = nil
                loopPointADetails = nil
            }
            practiceSpeedPlan = practiceSpeedPlan.flatMap { plan in
                guard let range = loopRange,
                      plan.loopRange?.startTick == range.startTick,
                      plan.loopRange?.endTick == range.endTick else { return nil }
                return plan
            }
        case "loopLap":
            if let lapID = event["lapId"] as? String {
                handleLoopLap(lapID)
                if let loop = loopDetails {
                    loopDetails = NativePlayerLoopDetails(
                        startTick: loop.startTick,
                        endTick: loop.endTick,
                        startBar: loop.startBar,
                        endBar: loop.endBar,
                        startRatio: loop.startRatio,
                        endRatio: loop.endRatio,
                        lapCount: loopLapCount
                    )
                }
            }
        case "loopToast":
            if let message = event["message"] as? String, !message.isEmpty {
                showLoopToast(message: message)
            }
        case "error":
            let message = event["message"] as? String ?? "谱面载入失败。"
            // JS 现在区分致命与非致命错误：音色切换/重排期间“音频焦点未就绪、重排超时”
            // 属于可恢复错误，不能把整个播放器打成永久失败态。
            let fatal = event["fatal"] as? Bool ?? (!scoreReady || !playerPageReady)
            isPlaying = false
            isLoading = false
            isLoadingSound = false
            if fatal {
                scoreReady = false
                audioReady = false
                tracks = []
                resetPositionSample()
                playerError = message
                statusMessage = message
                cancelReadinessTimeout()
            } else {
                // 保留已取得的谱面/音源状态与可播能力，仅提示，并允许用户重试或再次切音色。
                statusMessage = message
                playerError = nil
                cancelReadinessTimeout()
            }
        case "notice":
            if let message = event["message"] as? String, !message.isEmpty {
                statusMessage = message
                playerError = nil
            }
        default:
            break
        }
    }

    private static func eventNumber(_ event: [String: Any], _ key: String) -> Double? {
        guard let number = event[key] as? NSNumber else { return nil }
        let value = number.doubleValue
        return value.isFinite ? value : nil
    }

    private static func eventInt(_ event: [String: Any], _ key: String) -> Int? {
        guard let value = eventNumber(event, key), value >= Double(Int.min), value <= Double(Int.max) else { return nil }
        return Int(value.rounded(.towardZero))
    }

    private static func eventSpeedRatio(_ event: [String: Any]) -> Double? {
        if let ratio = eventNumber(event, "speedRatio"), ratio.isFinite, ratio > 0 { return ratio }
        guard let modified = eventNumber(event, "modifiedTempo"), modified > 0,
              let original = eventNumber(event, "originalTempo"), original > 0 else { return nil }
        return modified / original
    }

    func send(_ method: String, arguments: [String: Any] = [:]) {
        guard let webView else { return }
        let body: String
        switch method {
        case "load": body = "window.NativePlayer && window.NativePlayer.load(payload)"
        case "setViewportWidth": body = "window.NativePlayer && window.NativePlayer.setViewportWidth(payload.width)"
        case "setMotionPreference": body = "window.NativePlayer && window.NativePlayer.setMotionPreference(payload.mode)"
        case "playPause": body = "window.NativePlayer && window.NativePlayer.playPause()"
        case "play": body = "window.NativePlayer && window.NativePlayer.play()"
        case "pause": body = "window.NativePlayer && window.NativePlayer.pause()"
        case "stop": body = "window.NativePlayer && window.NativePlayer.stop()"
        case "seek": body = "window.NativePlayer && window.NativePlayer.seek(payload.tick)"
        case "setTempo": body = "window.NativePlayer && window.NativePlayer.setTempo(payload.targetBpm)"
        case "setZoom": body = "window.NativePlayer && window.NativePlayer.setZoom(payload.value)"
        case "setMetronome": body = "window.NativePlayer && window.NativePlayer.toggleMetronome(payload.enabled)"
        case "setCountIn": body = "window.NativePlayer && window.NativePlayer.toggleCountIn(payload.enabled)"
        case "setLoopPoint": body = "window.NativePlayer && window.NativePlayer.setLoopPoint(payload.which)"
        case "applyLoop": body = "window.NativePlayer && window.NativePlayer.applyLoop(payload.startTick, payload.endTick)"
        case "clearLoop": body = "window.NativePlayer && window.NativePlayer.clearLoop()"
        case "setTrack": body = "window.NativePlayer && window.NativePlayer.setTrack(payload.index, payload.field, payload.value)"
        case "setCapo": body = "window.NativePlayer && window.NativePlayer.setCapo(payload.value, payload.useSource)"
        case "setTranspose": body = "window.NativePlayer && window.NativePlayer.setTranspose(payload.value)"
        case "setDisplayMode": body = "window.NativePlayer && window.NativePlayer.setDisplayMode(payload.mode)"
        case "setNumberTab": body = "window.NativePlayer && window.NativePlayer.setNumberTab(payload.enabled)"
        case "setChordMode": body = "window.NativePlayer && window.NativePlayer.setChordMode(payload.mode)"
        case "setAudioFocus": body = "window.NativePlayer && window.NativePlayer.setAudioFocus(payload.enabled)"
        case "setNativeViewVisible": body = "window.NativePlayer && window.NativePlayer.setNativeViewVisible(payload.enabled)"
        case "restoreDefaults": body = "window.NativePlayer && window.NativePlayer.restoreDefaults()"
        case "restoreResume": body = "window.NativePlayer && window.NativePlayer.restoreResume(payload.resume)"
        case "createSpeedPlan": body = "window.NativePlayer && window.NativePlayer.createSpeedPlan(payload)"
        case "setSpeedPlan": body = "window.NativePlayer && window.NativePlayer.setSpeedPlan(payload.plan)"
        case "clearSpeedPlan": body = "window.NativePlayer && window.NativePlayer.clearSpeedPlan()"
        case "setStaticExport": body = "window.NativePlayer && window.NativePlayer.setStaticExport(payload.enabled)"
        case "seekBar": body = "window.NativePlayer && window.NativePlayer.seekBar(payload.barIndex)"
        case "scrollToPage": body = "window.NativePlayer && window.NativePlayer.scrollManuscriptToPage(payload.page)"
        case "previewFret": body = "window.NativeGuitarAudio && window.NativeGuitarAudio.previewFret(payload)"
        case "previewChord": body = "window.NativeGuitarAudio && window.NativeGuitarAudio.previewChord(payload)"
        case "cancelFretboardPreview": body = "window.NativeGuitarAudio && window.NativeGuitarAudio.cancel()"
        case "dispose": body = "window.NativePlayer && window.NativePlayer.dispose()"
        default: return
        }
        webView.callAsyncJavaScript(
            body,
            arguments: ["payload": arguments],
            in: nil,
            in: .page,
            completionHandler: { [weak self] result in
                if case .failure(let error) = result {
                    // 页面销毁/切页瞬间的桥调用失败属于暂时状态，不能把播放器打成永久错误。
                    guard let self else { return }
                    self.statusMessage = "播放器通讯失败：\(error.localizedDescription)"
                    if !self.scoreReady {
                        self.playerError = error.localizedDescription
                        self.isLoading = false
                        self.isLoadingSound = false
                        self.readinessTimeout?.cancel()
                        self.readinessTimeout = nil
                    }
                }
            }
        )
    }

    func startReadinessTimeout() {
        cancelReadinessTimeout()
        guard nativeViewVisible else { return }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.nativeViewVisible, self.isLoading || self.isLoadingSound else { return }
            self.isLoading = false
            self.isLoadingSound = false
            self.audioReady = false
            self.currentLoadID = nil
            self.playerError = "本地谱面或音源加载超过 60 秒。"
            self.statusMessage = self.playerError ?? "本地谱面加载超时。"
            self.send("dispose")
        }
        readinessTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: timeout)
    }

    func cancelReadinessTimeout() {
        readinessTimeout?.cancel()
        readinessTimeout = nil
    }

    private func receivePlayerSnapshot(_ event: [String: Any]) {
        if let end = event["scoreEndTick"] as? NSNumber { scoreEndTick = max(0, end.intValue) }
        if let values = event["tracks"] as? [[String: Any]] {
            tracks = values.compactMap { value in
                guard let index = (value["index"] as? NSNumber)?.intValue else { return nil }
                let tuning = (value["tuning"] as? [NSNumber] ?? []).map(\.intValue)
                return NativePlayerTrack(
                    index: index,
                    name: value["name"] as? String ?? "音轨 \(index + 1)",
                    program: (value["program"] as? NSNumber)?.intValue ?? 0,
                    sourceProgram: (value["sourceProgram"] as? NSNumber)?.intValue ?? 0,
                    sourceCapo: (value["sourceCapo"] as? NSNumber)?.intValue ?? 0,
                    percussion: value["percussion"] as? Bool ?? false,
                    show: value["show"] as? Bool ?? true,
                    muted: value["muted"] as? Bool ?? false,
                    soloed: value["soloed"] as? Bool ?? false,
                    volume: (value["volume"] as? NSNumber)?.doubleValue ?? 1,
                    instrumentOverride: value["instrumentOverride"] as? Bool ?? false,
                    tuning: tuning,
                    sourceFlavor: value["sourceFlavor"] as? String ?? "gm",
                    sourceName: value["sourceName"] as? String ?? ""
                )
            }
        }
        if let values = event["gmInstruments"] as? [[Any]] {
            gmInstruments = values.compactMap { pair in
                guard pair.count >= 2, let program = pair[0] as? NSNumber else { return nil }
                return NativeGMInstrument(program: program.intValue, name: String(describing: pair[1]))
            }
        }
        if let value = event["displayMode"] as? String { displayMode = value }
        if let value = event["numberTab"] as? Bool { numberTab = value }
        if let value = event["chordMode"] as? String { chordMode = value }
        if let value = event["capo"] as? NSNumber { capo = value.intValue }
        if let value = event["useSourceCapo"] as? Bool { useSourceCapo = value }
        if let value = event["transpose"] as? NSNumber { transpose = value.intValue }
        if let value = event["metronome"] as? Bool { metronome = value }
        if let value = event["countIn"] as? Bool { countIn = value }
        if let range = event["loop"] as? [String: Any],
           let start = (range["startTick"] as? NSNumber)?.intValue,
           let end = (range["endTick"] as? NSNumber)?.intValue {
            loopRange = PracticeTickRange(startTick: start, endTick: end)
        } else {
            loopRange = nil
        }
        if scoreReady { playerError = nil }
        persistTrackMixIfChanged()
    }

    /// 音轨混音/音色变化后按签名合并落盘：滑块拖动只写一次节流检查，不再每 tick 整份提交。
    private func persistTrackMixIfChanged() {
        let signature = tracks.map { track in
            "\(track.index)|\(track.show)|\(track.muted)|\(track.soloed)|\(String(format: "%.3f", track.volume))|\(track.program)|\(track.instrumentOverride)"
        }
        guard signature != lastTrackMixSignature else { return }
        lastTrackMixSignature = signature
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastTrackMixWriteUptime, now - last < 0.4 {
            scheduleResumeCheckpoint()
        } else {
            lastTrackMixWriteUptime = now
            markResumeDirty()
        }
    }

    func notifyReadyIfPossible() {
        guard canPlay else { return }
        cancelReadinessTimeout()
        statusMessage = "谱面与音源已就绪"
        if let callback = onReady {
            onReady = nil
            callback()
        } else if pendingAuditionPlay {
            pendingAuditionPlay = false
            NativePlayerAudioFocus.claim(self) { [weak self] in self?.pausePlayback() }
            updateAudioFocusOwned(true)
            send("play")
        }
    }
}
