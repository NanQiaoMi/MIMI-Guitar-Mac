import AppKit
import Foundation
import MIMICore

@MainActor
final class NativePlayerTerminationCoordinator: NSObject {
    static let shared = NativePlayerTerminationCoordinator()

    private struct WeakModel {
        weak var value: NativePlayerModel?
    }

    private var models: [ObjectIdentifier: WeakModel] = [:]

    override private init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleApplicationWillTerminate(_:)),
            name: NSApplication.willTerminateNotification,
            object: nil
        )
    }

    @objc private func handleApplicationWillTerminate(_ notification: Notification) {
        flushAllSynchronously()
    }

    func register(_ model: NativePlayerModel) {
        pruneReleasedModels()
        models[ObjectIdentifier(model)] = WeakModel(value: model)
    }

    func flushAllSynchronously() {
        pruneReleasedModels()
        let activeModels = models.values.compactMap(\.value)
        for model in activeModels {
            model.flushResumeCheckpointSynchronously()
        }
    }

    private func pruneReleasedModels() {
        models = models.filter { $0.value.value != nil }
    }
}

private final class ResumeSyncFlushResult: @unchecked Sendable {
    private let lock = NSLock()
    private var persisted = false

    func markPersisted() {
        lock.lock()
        persisted = true
        lock.unlock()
    }

    var isPersisted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return persisted
    }
}

extension NativePlayerModel {
    func restoreResume(_ value: PlayerResume) {
        guard value.scoreRevision == scoreRevision else {
            practiceOperationError = "最近断点来自旧谱面版本，已停用续练。"
            return
        }
        var normalized = value
        // 兼容旧断点：早期记录没有 instrumentOverride 字段，只比较 program 与当前原谱音色，
        // 避免用户保存过的音色在恢复时被静默丢弃。
        if !tracks.isEmpty, let mixes = value.trackMix {
            normalized.trackMix = mixes.map { mix in
                var next = mix
                guard let track = tracks.first(where: { $0.index == mix.index }) else { return next }
                if track.percussion {
                    next.program = 0
                    next.instrumentOverride = false
                } else if next.instrumentOverride == nil {
                    next.instrumentOverride = next.program != track.sourceProgram
                }
                return next
            }
        }
        guard let encoded = try? JSONEncoder().encode(normalized),
              let object = (try? JSONSerialization.jsonObject(with: encoded)) as? [String: Any] else {
            practiceOperationError = "断点资料无法安全读取。"
            return
        }
        hasExplicitTempoSelection = true
        send("restoreResume", arguments: ["resume": object])
        markResumeDirty()
    }

    func markResumeDirty() {
        resumeDirty = true
        scheduleResumeCheckpoint(explicit: true)
    }

    func scheduleResumeCheckpoint(explicit: Bool = false) {
        guard isEligibleForResumeCheckpoint else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !explicit, let lastResumeWriteUptime, now - lastResumeWriteUptime < 5 { return }
        let value = makeResumeCheckpointValue(at: now)
        enqueueResumeWrite(value)
    }

    private var isEligibleForResumeCheckpoint: Bool {
        mode == .practice && practiceJoined && practiceDataReady && scoreReady && scoreEndTick > 0 && scoreRevision.count == 64
    }

    private func makeResumeCheckpointValue(at uptime: TimeInterval) -> PlayerResume {
        let mixes = tracks.map { track in
            PlayerTrackMix(
                index: track.index,
                muted: track.muted,
                soloed: track.soloed,
                volume: min(1, max(0, track.volume)),
                // 打击乐的鼓组音色由谱面固定，program 只作占位；避免 128 越出校验域。
                program: track.percussion ? 0 : min(127, max(0, track.program)),
                instrumentOverride: track.percussion ? false : track.instrumentOverride
            )
        }
        let indexes = tracks.filter(\.show).map(\.index)
        let display = PlayerDisplaySettings(fontScale: zoom, chordMode: chordMode, scoreDisplayMode: displayMode, numberTab: numberTab, showFretboard: showFretboard)
        let rawTimeMs = isPlaying ? positionState.interpolatedTime(at: uptime) : currentTime
        let clampedTimeMs = max(0, endTime > 0 ? min(endTime, rawTimeMs) : rawTimeMs)
        return normalizedResume(PlayerResume(
            scoreId: scoreIdentity,
            scoreRevision: scoreRevision,
            tick: min(Double(scoreEndTick), max(0, currentTick)),
            timeMs: clampedTimeMs,
            speed: tempo,
            playbackRatio: sourceTempo > 0 ? tempo / sourceTempo : nil,
            trackMix: mixes,
            display: display,
            capo: capo,
            useSourceCapo: useSourceCapo,
            transpose: transpose,
            loop: loopRange,
            trackIndexes: indexes,
            metronome: metronome,
            countIn: countIn
        ))
    }

    private func normalizedResume(_ value: PlayerResume) -> PlayerResume {
        var normalized = value
        // 防御历史/异常数据：音量归一到 0...1，打击乐 program 不得越界（否则整份个人资料校验失败）。
        if let mixes = normalized.trackMix {
            normalized.trackMix = mixes.map { mix in
                var next = mix
                next.volume = min(1, max(0, mix.volume))
                if tracks.first(where: { $0.index == mix.index })?.percussion == true {
                    next.program = 0
                    next.instrumentOverride = false
                } else {
                    next.program = min(127, max(0, mix.program))
                }
                return next
            }
        }
        return normalized
    }

    private func enqueueResumeWrite(_ value: PlayerResume) {
        let normalized = normalizedResume(value)
        resumeWriteGeneration &+= 1
        let generation = resumeWriteGeneration
        pendingResumeValue = normalized
        pendingResumeSubmission = (normalized, generation)
        resumeWritePending = true
        if resumePersistTask == nil {
            resumePersistTask = Task { @MainActor [weak self] in
                await self?.drainResumePersistQueue()
            }
        }
    }

    private func drainResumePersistQueue() async {
        while let next = pendingResumeSubmission {
            pendingResumeSubmission = nil
            await persistResume(next.value, generation: next.generation)
        }
        resumePersistTask = nil
    }

    private func persistResume(_ value: PlayerResume, generation: UInt64) async {
        guard generation == resumeWriteGeneration else { return }
        do {
            for _ in 0..<4 {
                guard generation == resumeWriteGeneration else { return }
                var data = try await personalStore.snapshot()
                guard generation == resumeWriteGeneration else { return }
                guard scoreIdentity == value.scoreId, scoreRevision == value.scoreRevision else {
                    pendingResumeValue = nil
                    resumeWritePending = false
                    return
                }
                if let index = data.resumes.firstIndex(where: { $0.scoreId == value.scoreId }) { data.resumes[index] = value }
                else { data.resumes.append(value) }
                do {
                    _ = try await personalStore.commit(data, expectedRevision: data.revision)
                    guard generation == resumeWriteGeneration else { return }
                    resume = value
                    pendingResumeValue = nil
                    resumeDirty = false
                    lastResumeWriteUptime = ProcessInfo.processInfo.systemUptime
                    resumeWritePending = false
                    saveError = nil
                    onPersonalDataChanged()
                    return
                } catch PersonalStoreError.revisionConflict { continue }
            }
            throw PersonalStoreError.storage("断点保存遇到连续版本冲突，请重试。")
        } catch {
            guard generation == resumeWriteGeneration else { return }
            resumeWritePending = false
            saveError = error.localizedDescription
            lastSaveRetry = { [weak self] in
                self?.enqueueResumeWrite(value)
            }
        }
    }

    func flushResumeCheckpointSynchronously() {
        let now = ProcessInfo.processInfo.systemUptime
        let checkpoint: PlayerResume
        if isEligibleForResumeCheckpoint {
            let fresh = makeResumeCheckpointValue(at: now)
            guard resumeWritePending || resumeDirty || isPlaying || pendingResumeValue != nil || resume != fresh else {
                return
            }
            checkpoint = fresh
        } else if let pending = pendingResumeValue {
            checkpoint = normalizedResume(pending)
        } else {
            return
        }

        // Advance generation so any superseded async checkpoint write cannot overwrite this final flush.
        resumeWriteGeneration &+= 1
        pendingResumeSubmission = nil
        pendingResumeValue = checkpoint
        resumeWritePending = true

        let store = personalStore
        let resultBox = ResumeSyncFlushResult()
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            defer { semaphore.signal() }
            for _ in 0..<4 {
                do {
                    var data = try await store.snapshot()
                    if let index = data.resumes.firstIndex(where: { $0.scoreId == checkpoint.scoreId }) {
                        data.resumes[index] = checkpoint
                    } else {
                        data.resumes.append(checkpoint)
                    }
                    _ = try await store.commit(data, expectedRevision: data.revision)
                    resultBox.markPersisted()
                    return
                } catch PersonalStoreError.revisionConflict {
                    continue
                } catch {
                    NSLog("[MIMIPlayer] Synchronous checkpoint flush failed on termination: %@", error.localizedDescription)
                    return
                }
            }
        }

        let waitResult = semaphore.wait(timeout: .now() + 2.5)
        if waitResult == .success && resultBox.isPersisted {
            resume = checkpoint
            pendingResumeValue = nil
            resumeDirty = false
            lastResumeWriteUptime = ProcessInfo.processInfo.systemUptime
            resumeWritePending = false
            saveError = nil
        }
    }

    func retryLastSave() { lastSaveRetry?() }

    func refreshPracticeData() {
        guard !scoreIdentity.isEmpty else { return }
        practiceDataReady = false
        let identity = scoreIdentity
        let revision = scoreRevision
        Task { [weak self, personalStore] in
            do {
                let data = try await personalStore.snapshot()
                await MainActor.run {
                    guard let self, self.scoreIdentity == identity, self.scoreRevision == revision else { return }
                    self.practiceItem = data.practiceItems.first(where: { $0.scoreId == identity })
                    self.practiceFragments = data.practiceFragments.filter { $0.scoreId == identity }.sorted { $0.updatedAt > $1.updatedAt }
                    self.practiceSessions = data.sessions.filter { $0.scoreId == identity }.sorted { $0.startedAt > $1.startedAt }
                    self.resume = data.resumes.first(where: { $0.scoreId == identity && $0.scoreRevision == revision })
                    self.outdatedResume = data.resumes.first(where: { $0.scoreId == identity && $0.scoreRevision != revision })
                    self.activePracticeSession = self.practiceSessions.first(where: { $0.scoreRevision == revision && ["active", "paused", "interrupted"].contains($0.state) })
                    self.practiceJoined = self.practiceItem.map { $0.status != .archived } ?? false
                    self.practiceNoteDraft = self.activePracticeSession?.note ?? self.practiceItem?.note ?? ""
                    self.expectedNoteAtEdit = self.practiceNoteDraft
                    self.practiceSpeedPlan = self.activePracticeSession?.speedPlan
                    self.practiceDataReady = true
                    if let session = self.activePracticeSession, session.state == "active" {
                        self.updateSession(session.id) { latest in var next = latest; next.state = "interrupted"; return next }
                    }
                }
            } catch {
                await MainActor.run { self?.saveError = error.localizedDescription; self?.practiceDataReady = true }
            }
        }
    }

    private func updatePersonalData(_ update: (inout PersonalData) throws -> Void) async throws -> PersonalData {
        for _ in 0..<4 {
            var data = try await personalStore.snapshot()
            try update(&data)
            do { return try await personalStore.commit(data, expectedRevision: data.revision) }
            catch PersonalStoreError.revisionConflict { continue }
        }
        throw PersonalStoreError.storage("个人资料持续被其他窗口更新，请重新读取后重试。")
    }

    private func updateSession(_ id: String, transform: @escaping (PracticeSession) throws -> PracticeSession, completion: ((Result<PracticeSession, Error>) -> Void)? = nil) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await self.updatePersonalData { data in
                    guard let index = data.sessions.firstIndex(where: { $0.id == id }) else { throw PersonalStoreError.recordConflict("练习记录已被删除。") }
                    let latest = data.sessions[index]
                    guard latest.state != "completed" else { throw PersonalStoreError.recordConflict("练习记录已完成，不能继续修改。") }
                    var next = try transform(latest)
                    next.updatedAt = max(Date().timeIntervalSince1970 * 1000, latest.updatedAt + 1)
                    var slices = Dictionary(uniqueKeysWithValues: latest.slices.map { ($0.id, $0) })
                    for slice in next.slices { slices[slice.id] = slice }
                    next.slices = slices.values.sorted { $0.sequence < $1.sequence }
                    data.sessions[index] = next
                }
                self.practiceSessions = saved.sessions.filter { $0.scoreId == self.scoreIdentity }.sorted { $0.startedAt > $1.startedAt }
                let updated = saved.sessions.first(where: { $0.id == id })
                self.activePracticeSession = updated
                self.onPersonalDataChanged()
                if let updated { completion?(.success(updated)) }
            } catch {
                self.saveError = error.localizedDescription
                self.lastSaveRetry = { [weak self] in self?.updateSession(id, transform: transform, completion: completion) }
                completion?(.failure(error))
            }
        }
    }

    func updatePracticeActivity() {
        let eligible = mode == .practice && practiceJoined && practiceDataReady && scoreReady && isPlaying && audioReady && nativeViewVisible && appIsActive && audioFocusOwned
        if eligible {
            guard practiceTimer == nil else { return }
            if let session = activePracticeSession, session.scoreRevision == scoreRevision, session.state != "completed" {
                beginPracticeSlice(session)
            } else {
                beginPracticeSession()
            }
        } else if practiceTimer != nil || (activePracticeSession?.state == "active" && (!isPlaying || !audioFocusOwned || !nativeViewVisible || !appIsActive)) {
            endPracticeSlice(interrupted: !nativeViewVisible || !appIsActive || !audioFocusOwned)
        }
    }

    private func beginPracticeSession() {
        guard !practiceBusy, !scoreIdentity.isEmpty, scoreRevision.count == 64 else { return }
        practiceBusy = true
        let now = Date().timeIntervalSince1970 * 1_000
        var session = PracticeSession(id: UUID().uuidString.lowercased(), scoreId: scoreIdentity, scoreRevision: scoreRevision, state: "active", startedAt: now, updatedAt: now)
        session.timezone = TimeZone.current.identifier
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await self.updatePersonalData { $0.sessions.append(session) }
                self.practiceSessions = saved.sessions.filter { $0.scoreId == self.scoreIdentity }.sorted { $0.startedAt > $1.startedAt }
                self.activePracticeSession = saved.sessions.first(where: { $0.id == session.id })
                self.practiceEpoch = UUID().uuidString
                self.practiceSliceSequence = 0
                self.practiceBusy = false
                self.onPersonalDataChanged()
                self.beginPracticeSlice(self.activePracticeSession ?? session)
            } catch {
                self.practiceBusy = false
                self.saveError = error.localizedDescription
                self.lastSaveRetry = { [weak self] in self?.beginPracticeSession() }
            }
        }
    }

    private func beginPracticeSlice(_ session: PracticeSession) {
        guard practiceTimer == nil, session.scoreRevision == scoreRevision, session.state != "completed" else { return }
        if session.state != "active" { updateSession(session.id) { latest in var next = latest; next.state = "active"; return next } }
        practiceSliceStartUptime = ProcessInfo.processInfo.systemUptime
        practiceSliceStartWallMs = Date().timeIntervalSince1970 * 1_000
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.practiceTimerTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        practiceTimer = timer
    }

    private func practiceTimerTick() {
        guard let start = practiceSliceStartUptime else { return }
        if ProcessInfo.processInfo.systemUptime - start >= 5 {
            endPracticeSlice(interrupted: false, continueSession: true)
            if let session = activePracticeSession { beginPracticeSlice(session) }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if isResumeCheckpointDue(now: now, lastWrite: lastResumeWriteUptime, interval: 5) { scheduleResumeCheckpoint() }
    }

    private func isResumeCheckpointDue(now: TimeInterval, lastWrite: TimeInterval?, interval: TimeInterval) -> Bool {
        guard let lastWrite else { return true }
        return now < lastWrite || now - lastWrite >= interval
    }

    func endPracticeSlice(interrupted: Bool, continueSession: Bool = false) {
        practiceTimer?.invalidate()
        practiceTimer = nil
        guard let session = activePracticeSession else { practiceSliceStartUptime = nil; return }
        var addedSlice: PracticeSlice?
        if let start = practiceSliceStartUptime, let wallStart = practiceSliceStartWallMs {
            let duration = max(0, Int((ProcessInfo.processInfo.systemUptime - start) * 1_000))
            if duration > 0 {
                practiceSliceSequence += 1
                let slice = PracticeSlice(id: "\(session.id):\(practiceEpoch):\(practiceSliceSequence)", sequence: practiceSliceSequence, epoch: practiceEpoch, startedAt: wallStart, durationMs: Double(duration))
                if !session.slices.contains(where: { $0.id == slice.id }) { addedSlice = slice }
            }
        }
        practiceSliceStartUptime = nil
        practiceSliceStartWallMs = nil
        let nextState = continueSession ? "active" : (interrupted ? "interrupted" : "paused")
        let nextSpeedPlan = practiceSpeedPlan
        updateSession(session.id) { latest in
            var next = latest
            if let addedSlice, !next.slices.contains(where: { $0.id == addedSlice.id }) { next.slices.append(addedSlice) }
            next.state = nextState
            next.speedPlan = nextSpeedPlan
            return next
        }
    }

    func joinPractice() {
        guard !practiceBusy else { return }
        guard canJoinPractice else {
            saveError = isTemporaryLocalImport
                ? "临时打开的本地文件尚未保存到个人曲库，不能加入待练。"
                : "曲谱或音源尚未就绪，暂时不能加入待练。"
            return
        }
        practiceBusy = true
        let scoreID = scoreIdentity
        let score: PersonalScore
        if let personalScore {
            score = personalScore
        } else if let item {
            let now = Date().timeIntervalSince1970 * 1_000
            let category = ["guitar", "ukulele", "bass"].contains(item.category) ? item.category : "guitar"
            let rawFormat = item.format.lowercased()
            let format = rawFormat == "ibe" ? "ibe" : (rawFormat == "xhe" ? "xhe" : "gp")
            score = PersonalScore(
                id: scoreID,
                source: "catalog",
                sourceId: item.id,
                revision: scoreRevision,
                title: item.title,
                artist: item.artist ?? "",
                category: category,
                format: format,
                scoreUrl: item.scoreURL,
                createdAt: now,
                updatedAt: now
            )
        } else {
            practiceBusy = false
            saveError = "此曲谱没有可保存的个人曲谱记录。"
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await self.personalStore.joinPractice(score)
                self.practiceItem = saved.practiceItems.first(where: { $0.scoreId == scoreID })
                self.practiceJoined = true
                self.practiceBusy = false
                self.onPersonalDataChanged()
                self.markResumeDirty()
            } catch {
                self.practiceBusy = false
                self.saveError = error.localizedDescription
                self.lastSaveRetry = { [weak self] in self?.joinPractice() }
            }
        }
    }

    func setPracticeStatus(_ status: PracticeStatus) {
        guard let item = practiceItem else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await personalStore.setPracticeStatus(scoreID: item.scoreId, status: status)
                self.practiceItem = saved.practiceItems.first(where: { $0.scoreId == item.scoreId })
                self.practiceJoined = status != .archived
                self.onPersonalDataChanged()
            } catch { self.saveError = error.localizedDescription }
        }
    }

    func savePracticeNote() {
        let draft = practiceNoteDraft
        let current = activePracticeSession
        if let current {
            let expectedNote = expectedNoteAtEdit ?? current.note
            guard expectedNote == current.note else {
                practiceOperationError = "练习备注已在其他窗口修改；为避免覆盖，请先刷新后再编辑。"
                return
            }
            updateSession(current.id, transform: { latest in
                guard latest.note == expectedNote else {
                    throw PersonalStoreError.recordConflict("练习备注已在其他窗口更新，请重新载入后再试。")
                }
                var next = latest; next.note = draft; return next
            }, completion: { [weak self] result in
                guard let self else { return }
                switch result {
                case .success:
                    self.expectedNoteAtEdit = draft
                    self.saveError = nil
                    self.practiceOperationError = nil
                case .failure(let error):
                    self.practiceOperationError = error.localizedDescription
                }
            })
        } else {
            let base = practiceItem
            guard let base else {
                practiceOperationError = "待练条目已移除，请刷新后再保存备注。"
                return
            }
            let expectedNote = base.note
            Task { [weak self] in
                guard let self else { return }
                do {
                    let saved = try await personalStore.updatePracticeNote(scoreID: base.scoreId, note: draft, expectedNote: expectedNote)
                    self.practiceItem = saved.practiceItems.first(where: { $0.scoreId == base.scoreId })
                    self.expectedNoteAtEdit = draft
                    self.saveError = nil
                    self.practiceOperationError = nil
                    self.onPersonalDataChanged()
                } catch {
                    self.saveError = error.localizedDescription
                    self.practiceOperationError = error.localizedDescription
                }
            }
        }
    }

    func savePracticeFragment(name: String, note: String) {
        guard let range = loopRange, scoreRevision.count == 64, range.endTick <= scoreEndTick else {
            practiceOperationError = "请先设置当前曲谱内有效的 A-B 半开区间，再保存片段。"
            return
        }
        let now = Date().timeIntervalSince1970 * 1_000
        let speed = PracticeFragmentSpeed(nativeAnchorBpm: sourceTempo, startBpm: practiceSpeedPlan?.startBpm ?? practiceSpeedStart, targetBpm: practiceSpeedPlan?.targetBpm ?? practiceSpeedTarget, stepBpm: practiceSpeedPlan?.stepBpm ?? practiceSpeedStep, lapsPerLevel: practiceSpeedPlan?.lapsPerLevel ?? practiceLapsPerLevel)
        let fragment = PracticeFragment(id: UUID().uuidString.lowercased(), scoreId: scoreIdentity, scoreRevision: scoreRevision, name: name.trimmingCharacters(in: .whitespacesAndNewlines), note: note, range: range, speed: speed, createdAt: now, updatedAt: now)
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await personalStore.savePracticeFragment(fragment)
                self.practiceFragments = saved.practiceFragments.filter { $0.scoreId == self.scoreIdentity }.sorted { $0.updatedAt > $1.updatedAt }
                self.practiceOperationError = nil
                self.onPersonalDataChanged()
            } catch { self.practiceOperationError = error.localizedDescription }
        }
    }

    func updatePracticeFragment(_ fragment: PracticeFragment, name: String, note: String) {
        var updated = fragment
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.note = note
        updated.updatedAt = max(Date().timeIntervalSince1970 * 1_000, fragment.updatedAt + 1)
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await personalStore.savePracticeFragment(updated, expectedUpdatedAt: fragment.updatedAt)
                self.practiceFragments = saved.practiceFragments.filter { $0.scoreId == self.scoreIdentity }.sorted { $0.updatedAt > $1.updatedAt }
                self.onPersonalDataChanged()
            } catch { self.practiceOperationError = error.localizedDescription }
        }
    }

    func deletePracticeFragment(_ fragment: PracticeFragment) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await personalStore.deletePracticeFragment(id: fragment.id, expectedUpdatedAt: fragment.updatedAt)
                self.practiceFragments = saved.practiceFragments.filter { $0.scoreId == self.scoreIdentity }.sorted { $0.updatedAt > $1.updatedAt }
                self.onPersonalDataChanged()
            } catch { self.practiceOperationError = error.localizedDescription }
        }
    }

    func applyPracticeFragment(_ fragment: PracticeFragment) {
        guard fragment.deletedAt == nil, fragment.scoreId == scoreIdentity, fragment.scoreRevision == scoreRevision,
              fragment.range.startTick >= 0, fragment.range.endTick > fragment.range.startTick, fragment.range.endTick <= scoreEndTick else {
            practiceOperationError = "片段已删除、属于其他曲谱/版本或超出当前谱面；请重新选择 A-B。"
            return
        }
        pausePlayback()
        practiceOperationError = nil
        practiceSpeedPlan = PracticeSpeedPlan(revision: scoreRevision, nativeAnchorBpm: fragment.speed.nativeAnchorBpm, loopRange: fragment.range, startBpm: fragment.speed.startBpm, targetBpm: fragment.speed.targetBpm, stepBpm: fragment.speed.stepBpm, lapsPerLevel: fragment.speed.lapsPerLevel, currentBpm: fragment.speed.startBpm, completedLaps: 0)
        applyLoop(fragment.range)
        send("setSpeedPlan", arguments: ["plan": Self.dictionary(from: practiceSpeedPlan!)])
        tempo = fragment.speed.startBpm
        applyTempo()
        markResumeDirty()
    }

    func configureSpeedPlan(start: Double, target: Double, step: Double, laps: Int) {
        guard let loopRange else { practiceOperationError = "请先建立有效 A-B 区间。"; return }
        guard scoreRevision.count == 64, start >= 20, target >= start, target <= 300, step > 0, laps > 0,
              start / sourceTempo >= 0.125, target / sourceTempo <= 8 else {
            practiceOperationError = "提速计划参数超出可播放范围。"; return
        }
        practiceSpeedStart = start; practiceSpeedTarget = target; practiceSpeedStep = step; practiceLapsPerLevel = laps
        let plan = PracticeSpeedPlan(revision: scoreRevision, nativeAnchorBpm: sourceTempo, loopRange: loopRange, startBpm: start, targetBpm: target, stepBpm: step, lapsPerLevel: laps, currentBpm: start, completedLaps: 0)
        practiceSpeedPlan = plan
        send("createSpeedPlan", arguments: ["revision": scoreRevision, "startBpm": start, "targetBpm": target, "stepBpm": step, "lapsPerLevel": laps])
        tempo = start
        applyTempo()
        markResumeDirty()
    }

    func clearSpeedPlan() {
        practiceSpeedPlan = nil
        send("clearSpeedPlan")
        if let session = activePracticeSession {
            updateSession(session.id) { latest in
                var next = latest
                next.speedPlan = nil
                return next
            }
        }
        practiceOperationError = nil
        markResumeDirty()
    }

    private static func dictionary<T: Encodable>(from value: T) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(value), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return object
    }

    func handleLoopLap(_ lapID: String) {
        guard !lapID.isEmpty, lapID != lastSeenLapID, var plan = practiceSpeedPlan,
              plan.revision == scoreRevision, plan.loopRange?.startTick == loopRange?.startTick,
              plan.loopRange?.endTick == loopRange?.endTick else { return }
        positionFence = nil
        lastSeenLapID = lapID
        loopLapCount += 1
        plan.completedLaps += 1
        if plan.completedLaps >= plan.lapsPerLevel {
            plan.completedLaps = 0
            plan.currentBpm = min(plan.targetBpm, plan.currentBpm + plan.stepBpm)
            tempo = plan.currentBpm
            applyTempo()
        }
        practiceSpeedPlan = plan
        send("setSpeedPlan", arguments: ["plan": Self.dictionary(from: plan)])
        if let session = activePracticeSession { updateSession(session.id) { latest in var next = latest; next.speedPlan = plan; return next } }
        markResumeDirty()
    }

    func leavePlayerPane() {
        cancelWebContentRecoveryTask()
        if isPlaying { pausePlayback() } else { releaseAudioFocus() }
        endPracticeSlice(interrupted: true)
        scheduleResumeCheckpoint(explicit: true)
    }

    func finishPracticeSession() {
        if isPlaying { pausePlayback() }
        guard let session = activePracticeSession else { return }
        endPracticeSlice(interrupted: false)
        updateSession(session.id) { latest in var next = latest; next.state = "completed"; next.endedAt = Date().timeIntervalSince1970 * 1_000; return next }
        activePracticeSession = nil
    }
}
