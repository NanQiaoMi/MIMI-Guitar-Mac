import Foundation
import MIMICore
import SwiftUI
import WebKit

extension NativePlayerModel {
    func resetPositionSample() {
        pendingSeek = nil
        positionFence = nil
        pendingTempoRequest = nil
        tempoPositionFence = nil
        rejectedTempoAnchor = nil
        currentTime = 0
        endTime = 0
        seekRatio = 0
        currentTick = 0
        scoreEndTick = 0
        currentBar = 0
        currentBeat = 0
        currentBeatEndTick = 0
        currentTickIsSeek = false
        playbackSpeedRatio = 1
        isPlaying = false
        positionState.clear()
    }

    func reanchorPosition(
        timeMs: Double,
        durationMs: Double?,
        speedRatio: Double,
        tick: Double?,
        isPlaying: Bool,
        receivedAtUptime: TimeInterval,
        resetAnimation: Bool = false
    ) {
        guard timeMs.isFinite else { return }
        let knownDuration = durationMs.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? endTime
        let boundedTime = max(0, knownDuration > 0 ? min(knownDuration, timeMs) : timeMs)
        let safeSpeedRatio = speedRatio.isFinite && speedRatio > 0 ? speedRatio : playbackSpeedRatio
        currentTime = boundedTime
        if knownDuration > 0 { endTime = knownDuration }
        if let tick, tick.isFinite { currentTick = max(0, tick) }
        playbackSpeedRatio = safeSpeedRatio
        seekRatio = endTime > 0 ? min(1, max(0, boundedTime / endTime)) : 0
        positionState.reanchor(
            timeMs: boundedTime,
            durationMs: endTime,
            speedRatio: safeSpeedRatio,
            isPlaying: isPlaying,
            tick: tick ?? (currentTick > 0 ? currentTick : nil),
            bar: currentBar > 0 ? currentBar : nil,
            beat: currentBeat > 0 ? currentBeat : nil,
            receivedAtUptime: receivedAtUptime,
            resetAnimation: resetAnimation
        )
    }

    func resolvePendingPosition(
        timeMs: Double?,
        tick: Double?,
        isSeek: Bool,
        now: TimeInterval
    ) -> Double? {
        if let pendingSeek {
            if isSeek {
                self.pendingSeek = nil
                return timeMs ?? pendingSeek.targetTimeMs
            }
            let age = max(0, now - pendingSeek.requestedAtUptime)
            let tickMatches = tick.map { abs($0 - pendingSeek.targetTick) <= 192 } ?? false
            let timeMatches = timeMs.map { abs($0 - pendingSeek.targetTimeMs) <= 1_500 } ?? false
            if tickMatches || timeMatches {
                self.pendingSeek = nil
                return timeMs ?? pendingSeek.targetTimeMs
            }
            guard age >= 1.5 else { return nil }
            self.pendingSeek = nil
        }

        guard let positionFence else { return timeMs ?? positionState.interpolatedTime(at: now) }
        if now >= positionFence.expiresAtUptime {
            self.positionFence = nil
            return timeMs ?? positionState.interpolatedTime(at: now)
        }
        if let range = loopRange, let tick, let previousTick = positionFence.tick,
           previousTick >= Double(range.endTick - 192), tick <= Double(range.startTick + 192) {
            self.positionFence = nil
            return timeMs ?? positionState.interpolatedTime(at: now)
        }
        guard let timeMs else { return positionState.interpolatedTime(at: now) }
        if timeMs < positionFence.timeMs || !positionFence.isPlaying {
            return positionFence.timeMs
        }
        self.positionFence = nil
        return timeMs
    }

    func acceptsTempoAcknowledgement(tempo: Double?, speedRatio: Double?, now: TimeInterval) -> Bool {
        guard let request = pendingTempoRequest else { return true }
        if max(0, now - request.requestedAtUptime) >= 3 {
            pendingTempoRequest = nil
            return true
        }

        let tempoMatches = tempo.map { abs($0 - request.targetBpm) <= 0.5 } ?? false
        let ratioMatches = speedRatio.map { abs($0 - request.speedRatio) <= 0.01 } ?? false
        let tempoIsCompatible = tempo == nil || tempoMatches
        let ratioIsCompatible = speedRatio == nil || ratioMatches
        guard (tempo != nil || speedRatio != nil), tempoIsCompatible, ratioIsCompatible else { return false }
        pendingTempoRequest = nil
        return true
    }

    func acceptsTempoCoordinate(
        speedRatio: Double?,
        tick: Double?,
        now: TimeInterval,
        hasPendingSeek: Bool,
        isPlaying: Bool
    ) -> Bool {
        if let request = pendingTempoRequest {
            if max(0, now - request.requestedAtUptime) >= 3 {
                pendingTempoRequest = nil
            } else {
                guard let speedRatio, abs(speedRatio - request.speedRatio) <= 0.01 else { return false }
                pendingTempoRequest = nil
                tempoPositionFence = (request.speedRatio, tick, now + 1.25, isPlaying)
                return true
            }
        }

        guard let fence = tempoPositionFence else { return true }
        if now >= fence.expiresAtUptime {
            tempoPositionFence = nil
            return true
        }
        if let speedRatio, abs(speedRatio - fence.speedRatio) > 0.01 { return false }
        if fence.isPlaying, isPlaying, !hasPendingSeek, let tick, let anchorTick = fence.tick, tick < anchorTick { return false }
        tempoPositionFence = nil
        return true
    }

    func setPositionFence(timeMs: Double, tick: Double?, isPlaying: Bool, now: TimeInterval) {
        guard timeMs.isFinite else { return }
        positionFence = (max(0, timeMs), tick, now + 0.55, isPlaying)
    }

    func tempoEditingChanged(_ editing: Bool) {
        if editing {
            hasExplicitTempoSelection = true
        } else {
            applyTempo()
        }
    }

    func togglePlayback() {
        guard canPlay else { return }
        if isPlaying {
            pausePlayback()
        } else {
            cancelFretboardPreview()
            NativePlayerAudioFocus.claim(self) { [weak self] in self?.pausePlayback() }
            updateAudioFocusOwned(true)
            send("play")
        }
    }

    func stopPlayback() {
        guard canPlay else { return }
        cancelFretboardPreview()
        pendingSeek = nil
        positionFence = nil
        tempoPositionFence = nil
        send("stop")
        isPlaying = false
        releaseAudioFocus()
        currentTime = 0
        currentTick = 0
        currentBar = 0
        currentBeat = 0
        positionState.reanchor(timeMs: 0, durationMs: endTime, speedRatio: playbackSpeedRatio, isPlaying: false, tick: 0)
        seekRatio = 0
        setPositionFence(timeMs: 0, tick: 0, isPlaying: false, now: ProcessInfo.processInfo.systemUptime)
        updatePracticeActivity()
    }

    func pausePlayback() {
        let now = ProcessInfo.processInfo.systemUptime
        let currentPosition = positionState.interpolatedTime(at: now)
        send("pause")
        isPlaying = false
        reanchorPosition(timeMs: currentPosition, durationMs: endTime, speedRatio: playbackSpeedRatio, tick: currentTick, isPlaying: false, receivedAtUptime: now)
        setPositionFence(timeMs: currentPosition, tick: currentTick, isPlaying: false, now: now)
        releaseAudioFocus()
        updatePracticeActivity()
    }

    func seek(toRatio ratio: Double) {
        guard canPlay, scoreEndTick > 0, ratio.isFinite else { return }
        let next = min(1, max(0, ratio))
        let now = ProcessInfo.processInfo.systemUptime
        let targetTick = (Double(scoreEndTick) * next).rounded(.down)
        let targetTimeMs = max(0, endTime * next)
        pendingSeek = (targetTick, targetTimeMs, now)
        positionFence = nil
        currentTick = targetTick
        currentBar = 0
        currentBeat = 0
        reanchorPosition(timeMs: targetTimeMs, durationMs: endTime, speedRatio: playbackSpeedRatio, tick: targetTick, isPlaying: isPlaying, receivedAtUptime: now, resetAnimation: true)
        seekRatio = next
        send("seek", arguments: ["tick": Int(targetTick)])
    }

    func applyTempo() {
        guard canPlay else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let ratio = sourceTempo > 0 ? tempo / sourceTempo : playbackSpeedRatio
        hasExplicitTempoSelection = true
        pendingTempoRequest = (tempo, ratio, now)
        positionFence = nil
        tempoPositionFence = nil
        rejectedTempoAnchor = nil
        send("setTempo", arguments: ["targetBpm": tempo])
    }

    func applyZoom() {
        guard isScoreSource && scoreReady else { return }
        send("setZoom", arguments: ["value": zoom])
    }

    func zoomIn() {
        let next = min(1.6, ((zoom + 0.1) * 100).rounded() / 100)
        zoom = next
        applyZoom()
        markResumeDirty()
    }

    func zoomOut() {
        let next = max(0.6, ((zoom - 0.1) * 100).rounded() / 100)
        zoom = next
        applyZoom()
        markResumeDirty()
    }

    func resetZoom() {
        zoom = 1.0
        applyZoom()
        markResumeDirty()
    }

    func setMetronome(_ enabled: Bool) { metronome = enabled; send("setMetronome", arguments: ["enabled": enabled]); markResumeDirty() }
    func setCountIn(_ enabled: Bool) { countIn = enabled; send("setCountIn", arguments: ["enabled": enabled]); markResumeDirty() }
    func setCapo(_ value: Int, useSource: Bool) {
        capo = min(12, max(0, value)); useSourceCapo = useSource
        send("setCapo", arguments: ["value": capo, "useSource": useSource]); markResumeDirty()
    }
    func setTranspose(_ value: Int) {
        transpose = min(24, max(-24, value)); send("setTranspose", arguments: ["value": transpose]); markResumeDirty()
    }
    func setDisplayMode(_ value: String) { guard ["mixed", "tab"].contains(value) else { return }; displayMode = value; send("setDisplayMode", arguments: ["mode": value]); markResumeDirty() }
    func setNumberTab(_ value: Bool) { numberTab = value; send("setNumberTab", arguments: ["enabled": value]); markResumeDirty() }
    func setChordMode(_ value: String) { guard ["name", "diagram"].contains(value) else { return }; chordMode = value; send("setChordMode", arguments: ["mode": value]); markResumeDirty() }
    func setShowFretboard(_ value: Bool) { showFretboard = value; markResumeDirty() }

    func previewFret(string: Int, fret: Int) {
        guard scoreReady, let track = primaryTrack, !track.percussion else { return }
        if isPlaying { pausePlayback() }
        cancelFretboardPreview()
        NativePlayerAudioFocus.claim(self) { [weak self] in self?.cancelFretboardPreview() }
        currentBeatNotes = [NativeFretNote(string: string, fret: fret, midi: 0)]
        startFretboardPreview("previewFret", arguments: [
            "string": string, "fret": fret, "tuning": track.tuning,
            "capo": activeCapo, "transpose": transpose, "program": track.program,
            "flavor": track.tuning.count == 4 || track.program == 24 ? "ukulele" : "gm",
        ])
    }

    func previewChordNotes(_ notes: [NativeFretNote]) {
        guard scoreReady, let track = primaryTrack, !track.percussion, !notes.isEmpty else { return }
        if isPlaying { pausePlayback() }
        cancelFretboardPreview()
        NativePlayerAudioFocus.claim(self) { [weak self] in self?.cancelFretboardPreview() }
        currentBeatNotes = notes
        let values = notes.map { note -> [String: Any] in
            if note.midi > 0 { return ["midi": note.midi + transpose] }
            return ["string": note.string, "fret": note.fret]
        }
        startFretboardPreview("previewChord", arguments: [
            "notes": values, "tuning": track.tuning, "capo": activeCapo,
            "transpose": transpose, "program": track.program,
            "flavor": track.tuning.count == 4 || track.program == 24 ? "ukulele" : "gm",
            "direction": "down",
        ])
    }

    func cancelFretboardPreview() {
        fretboardPreviewToken = UUID()
        send("cancelFretboardPreview")
        NativePlayerAudioFocus.release(self)
    }

    private func startFretboardPreview(_ method: String, arguments: [String: Any]) {
        guard let webView else { NativePlayerAudioFocus.release(self); return }
        let token = UUID()
        fretboardPreviewToken = token
        let script = method == "previewFret"
            ? "window.NativeGuitarAudio && window.NativeGuitarAudio.previewFret(payload)"
            : "window.NativeGuitarAudio && window.NativeGuitarAudio.previewChord(payload)"
        statusMessage = "正在载入音色并试听指板…"
        webView.callAsyncJavaScript(script, arguments: ["payload": arguments], in: nil, in: .page) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.fretboardPreviewToken == token else { return }
                switch result {
                case .success:
                    self.statusMessage = "指板音符试听完成"
                case .failure(let error):
                    self.statusMessage = "指板试听失败：\(error.localizedDescription)"
                }
                NativePlayerAudioFocus.release(self)
            }
        }
    }

    func seekToBar(_ barIndex: Int) {
        guard canPlay, barIndex >= 0, barIndex < barCount else { return }
        send("seekBar", arguments: ["barIndex": barIndex])
    }

    func seekBySeconds(_ seconds: Double) {
        guard canPlay, endTime > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let currentMs = positionState.interpolatedTime(at: now)
        let targetMs = max(0, min(endTime, currentMs + seconds * 1000))
        let ratio = targetMs / endTime
        seek(toRatio: ratio)
    }

    func seekPreviousBar() {
        guard canPlay, barCount > 0 else { return }
        let target = max(0, currentBar - 1)
        seekToBar(target)
    }

    func seekNextBar() {
        guard canPlay, barCount > 0 else { return }
        let target = min(barCount - 1, currentBar + 1)
        seekToBar(target)
    }

    func scrollToPage(_ page: Int) {
        guard scoreReady else { return }
        let next = min(pageCount, max(1, page))
        currentPage = next
        send("scrollToPage", arguments: ["page": next])
    }

    func setTrack(_ track: NativePlayerTrack, field: String, value: Any) {
        // 只允许操作当前谱面已载入的音轨，避免切换曲目后旧面板行误作用到新谱。
        guard playerPageReady,
              !isLoading,
              tracks.contains(where: { $0.index == track.index }) else { return }
        // 打击乐轨的鼓组音色由谱面固定；除混音外的音色操作在播放器内无效，不发无意义请求。
        if track.percussion && (field == "program" || field == "restoreProgram") { return }
        send("setTrack", arguments: ["index": track.index, "field": field, "value": value])
        // 不在这里立即落盘：等待播放器回显 tracks（mix 签名变化时才写入），避免先写旧值。
    }

    func setLoopPoint(_ point: String) { send("setLoopPoint", arguments: ["which": point]) }

    func clearLoop() {
        send("clearLoop")
        loopRange = nil
        loopPointA = nil
        loopDetails = nil
        loopPointADetails = nil
        practiceSpeedPlan = nil
        markResumeDirty()
    }

    func showLoopToast(message: String) {
        loopToastTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            loopToastMessage = message
        }
        loopToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.3)) {
                    if self.loopToastMessage == message {
                        self.loopToastMessage = nil
                    }
                }
            }
        }
    }

    func applyLoop(_ range: PracticeTickRange) {
        send("applyLoop", arguments: ["startTick": range.startTick, "endTick": range.endTick])
        markResumeDirty()
    }

    func restoreDefaults() { chordMode = "diagram"; send("restoreDefaults"); markResumeDirty() }

    func setNativeViewVisible(_ visible: Bool) {
        let wasVisible = nativeViewVisible
        nativeViewVisible = visible
        if !visible {
            cancelReadinessTimeout()
        } else if !wasVisible && (isLoading || isLoadingSound) {
            startReadinessTimeout()
        }
        if visible {
            NativePlayerAudioFocus.pauseCurrent(except: self)
        } else if isPlaying {
            pausePlayback()
        }
        if !visible { cancelFretboardPreview() }
        send("setNativeViewVisible", arguments: ["enabled": visible])
        if !visible { releaseAudioFocus() }
        updatePracticeActivity()
    }

    func setApplicationActive(_ active: Bool) {
        appIsActive = active
        if !active && isPlaying { pausePlayback() }
        updatePracticeActivity()
    }

    func setReadyHandler(_ handler: (() -> Void)?) { onReady = handler; notifyReadyIfPossible() }

    func playAudition() { pendingAuditionPlay = true; notifyReadyIfPossible() }
    func closeAudition() { pendingAuditionPlay = false; pausePlayback(); stopPlayback() }

    func releaseAudioFocus() {
        if audioFocusOwned {
            audioFocusOwned = false
            send("setAudioFocus", arguments: ["enabled": false])
            NativePlayerAudioFocus.release(self)
        }
    }

    func updateAudioFocusOwned(_ owned: Bool) {
        audioFocusOwned = owned
        send("setAudioFocus", arguments: ["enabled": owned])
        updatePracticeActivity()
    }
}
