import Foundation
import MIMICore

extension NativeStudioModel {
    func apply(_ operation: String, arguments: [String: Any] = [:]) {
        enqueueOperation(operation, arguments: arguments)
    }

    func insertBarAtCursorAndAdvance() {
        guard let project, project.bars.indices.contains(cursor.barIndex) else {
            status = "请先选择有效的小节。"
            return
        }
        let origin = cursor
        enqueueOperation(
            "insertBar",
            arguments: ["afterBarIndex": origin.barIndex],
            cursorAdvance: NativeStudioCursorAdvance(
                projectID: project.id,
                operationGeneration: operationGeneration,
                origin: origin,
                targetBarIndex: origin.barIndex + 1
            )
        )
    }

    private func enqueueOperation(
        _ operation: String,
        arguments: [String: Any] = [:],
        cursorAdvance: NativeStudioCursorAdvance? = nil
    ) {
        guard !isPreparingForWebViewTeardown, !isPreparingForProjectReplacement else {
            status = isPreparingForWebViewTeardown ? "工坊正在关闭；当前编辑队列已锁定。" : "工程切换正在完成；当前编辑队列已锁定。"
            return
        }
        guard project != nil else { status = "请先新建或导入工程。"; return }
        let defaults: [String: Any] = [
            "trackIndex": selectedTrack,
            "barIndex": cursor.barIndex,
            "beatIndex": cursor.beatIndex,
            "stringIndex": cursor.stringIndex,
        ]
        pendingOperations.append(NativeStudioPendingOperation(
            operation: operation,
            arguments: arguments.merging(defaults) { existing, _ in existing },
            cursorAdvance: cursorAdvance
        ))
        drainOperations()
    }

    private func drainOperations() {
        guard !applyingOperation, let sourceWebView = webView,
              let pending = pendingOperations.first,
              let project, let object = Self.jsObject(project) else { return }
        applyingOperation = true
        let generation = operationGeneration
        let sourceWebViewID = ObjectIdentifier(sourceWebView)
        let expectedStudioGeneration = studioGeneration
        let projectID = project.id
        callJavaScript("return JSON.stringify(window.NativeStudioCore.applyOperation(project, operation, args))", arguments: ["project": object, "operation": pending.operation, "args": pending.arguments]) { [weak self] result in
            guard let self else { return }
            guard self.webView.map(ObjectIdentifier.init) == sourceWebViewID,
                  self.studioGeneration == expectedStudioGeneration,
                  self.operationGeneration == generation,
                  self.project?.id == projectID else { return }
            guard !self.pendingOperations.isEmpty else { self.applyingOperation = false; return }
            self.applyingOperation = false
            self.pendingOperations.removeFirst()
            guard case .success(let value) = result, let json = value as? String, let next = Self.decodeProject(json) else {
                self.status = "编辑未应用；当前谱面与本地草稿仍保留。"
                self.drainOperations(); return
            }
            if next != project {
                self.undoStack = Array((self.undoStack + [project]).suffix(100))
                self.redoStack.removeAll()
                self.recordProjectMutation(next, status: "未保存更改 · \(next.title)")
                if let advance = pending.cursorAdvance,
                   self.operationGeneration == advance.operationGeneration,
                   self.project?.id == advance.projectID,
                   self.cursor == advance.origin,
                   self.project?.bars.indices.contains(advance.targetBarIndex) == true {
                    self.setCursor(bar: advance.targetBarIndex, beat: 0)
                }
            }
            self.drainOperations()
        }
    }

    func undo() {
        guard !isPreparingForWebViewTeardown, !isPreparingForProjectReplacement else { return }
        guard let previous = undoStack.popLast(), let current = project else { return }
        invalidatePendingOperations()
        redoStack = Array((redoStack + [current]).suffix(100))
        recordProjectMutation(previous, status: "已撤销 · 正在自动保存")
    }

    func redo() {
        guard !isPreparingForWebViewTeardown, !isPreparingForProjectReplacement else { return }
        guard let next = redoStack.popLast(), let current = project else { return }
        invalidatePendingOperations()
        undoStack = Array((undoStack + [current]).suffix(100))
        recordProjectMutation(next, status: "已重做 · 正在自动保存")
    }

    func recordProjectMutation(_ value: StudioProject, status: String) {
        var next = value
        let priorVersion = max(max(value.updatedAt, project?.id == value.id ? (project?.updatedAt ?? value.updatedAt) : value.updatedAt), projectVersions[value.id] ?? -1)
        next.updatedAt = max(Self.nowMilliseconds(), priorVersion + 1)
        project = next
        contentRevision += 1
        if !isDirty { isDirty = true }
        if self.status != status { self.status = status }
        persistLocalDraft(next)
        sendProjectToCanvas(next)
        enqueueProjectSave(next, revision: contentRevision)
    }

    func invalidatePendingOperations() {
        operationGeneration &+= 1
        pendingOperations.removeAll()
        applyingOperation = false
    }

    func chooseTrack(_ index: Int) {
        guard let project, project.tracks.indices.contains(index) else { return }
        selectedTrack = index
        cursor.trackIndex = index
        cursor.stringIndex = min(cursor.stringIndex, max(1, project.tracks[index].tuning.count))
        sendCursor()
    }

    func setCursor(bar: Int? = nil, beat: Int? = nil, string: Int? = nil) {
        guard let project else { return }
        if let bar { cursor.barIndex = min(max(0, bar), max(0, project.bars.count - 1)) }
        if let beat {
            let beats = project.bars[cursor.barIndex].trackBeats[project.tracks[selectedTrack].id] ?? []
            cursor.beatIndex = min(max(0, beat), max(0, beats.count - 1))
        }
        if let string { cursor.stringIndex = min(max(1, string), max(1, currentTrack?.tuning.count ?? 6)) }
        sendCursor()
    }

    func enterFret(_ fret: Int, string: Int) {
        guard let track = currentTrack else { return }
        selectedFret = min(24, max(0, fret))
        setCursor(string: min(max(1, string), max(1, track.tuning.count)))
        apply("fret", arguments: ["stringIndex": cursor.stringIndex, "fret": selectedFret])
        previewSelectedNote()
        if !chordMode { advanceCursor() }
    }

    func handleShortcut(_ message: [String: Any]) {
        guard let action = message["action"] as? String else { return }
        if let value = message["cursor"] as? [String: Any], let decoded = decodeCursor(value) {
            cursor = decoded; selectedTrack = min(decoded.trackIndex, max(0, (project?.tracks.count ?? 1) - 1))
        }
        switch action {
        case "save": save()
        case "undo": undo()
        case "redo": redo()
        case "playPause": togglePlayback()
        case "fret": selectedFret = message["fret"] as? Int ?? 0; apply("fret", arguments: ["fret": selectedFret]); previewSelectedNote(); if !chordMode { advanceCursor() }
        case "duration": apply("duration", arguments: ["duration": message["duration"] as? Int ?? 4])
        case "insertBar": insertBarAtCursorAndAdvance()
        case "insertBeat": apply("insertBeat")
        case "deleteBeat": apply("deleteBeat")
        case "deleteNote": apply("deleteNote")
        case "dot": apply("dot")
        case "triplet": apply("triplet")
        case "rest": apply("rest")
        case "technique": apply("technique", arguments: ["technique": message["technique"] as? String ?? "tie"])
        default: break
        }
    }

    func beginLyricsSession() {
        guard let project, project.tracks.indices.contains(selectedTrack) else { return }
        loadLyricsTarget(project: project, track: project.tracks[selectedTrack])
    }

    func updateLyricsDraft(_ value: String) {
        lyricDraft = value
        persistCurrentLyricsDraft()
    }

    func persistCurrentLyricsDraft() {
        guard let project, let lyricTargetProjectID, let lyricTargetTrackID,
              project.id == lyricTargetProjectID,
              project.tracks.contains(where: { $0.id == lyricTargetTrackID }) else { return }
        let key = lyricsDraftKey(projectID: lyricTargetProjectID, trackID: lyricTargetTrackID)
        lyricDrafts[key] = NativeStudioLyricsDraftEntry(
            projectID: lyricTargetProjectID,
            trackID: lyricTargetTrackID,
            text: lyricDraft,
            expectedRevision: lyricExpectedRevision,
            expectedProjectUpdatedAt: lyricExpectedProjectUpdatedAt,
            updatedAt: Self.nowMilliseconds()
        )
        saveLyricsDrafts()
    }

    func switchLyricsTarget(to trackIndex: Int) {
        guard let project, project.tracks.indices.contains(trackIndex) else { return }
        persistCurrentLyricsDraft()
        selectedTrack = trackIndex
        cursor.trackIndex = trackIndex
        cursor.stringIndex = min(cursor.stringIndex, max(1, project.tracks[trackIndex].tuning.count))
        sendCursor()
        loadLyricsTarget(project: project, track: project.tracks[trackIndex])
    }

    func discardCurrentLyricsDraftAndReload() {
        guard let project, let lyricTargetProjectID, let lyricTargetTrackID else { return }
        lyricDrafts.removeValue(forKey: lyricsDraftKey(projectID: lyricTargetProjectID, trackID: lyricTargetTrackID))
        saveLyricsDrafts()
        if project.id == lyricTargetProjectID,
           let track = project.tracks.first(where: { $0.id == lyricTargetTrackID }) {
            lyricExpectedRevision = contentRevision
            lyricExpectedProjectUpdatedAt = project.updatedAt
            lyricDraft = collectLyrics(in: project, trackID: track.id)
        } else if project.tracks.indices.contains(selectedTrack) {
            loadLyricsTarget(project: project, track: project.tracks[selectedTrack])
        }
        status = "已丢弃该目标的未应用歌词草稿，并重新载入工程歌词。"
    }

    func alignLyrics() { applyLyrics(kind: "align") }

    func clearLyricsConfirmed() {
        showingClearLyricsAlert = false
        applyLyrics(kind: "clear")
    }

    private func applyLyrics(kind: String) {
        guard !isPreparingForWebViewTeardown, !isPreparingForProjectReplacement else {
            persistCurrentLyricsDraft()
            status = "工程正在切换或关闭；歌词文本已保留。"
            return
        }
        guard let project, let projectID = lyricTargetProjectID, let trackID = lyricTargetTrackID else {
            status = "请选择歌词目标音轨。"; return
        }
        guard project.id == projectID, project.tracks.contains(where: { $0.id == trackID }) else {
            persistCurrentLyricsDraft()
            status = "歌词目标工程或音轨已变化；草稿仍按原目标保留。"; return
        }
        guard lyricExpectedRevision == contentRevision else {
            persistCurrentLyricsDraft()
            status = "工程在歌词编辑期间发生变化。草稿已保留，请重载歌词后再应用。"; return
        }
        if kind == "align", lyricWordCount == 0 { status = "请输入至少一个有效歌词字词。"; return }
        if kind == "align", lyricWordCount > lyricAvailablePositions {
            status = "歌词有 \(lyricWordCount) 个字词，但当前音轨只有 \(lyricAvailablePositions) 个可用发声音符拍位。"; return
        }
        guard let sourceWebView = webView,
              let object = Self.jsObject(project) else { status = "无法读取当前工程。"; return }
        let sourceWebViewID = ObjectIdentifier(sourceWebView)
        let expectedGeneration = studioGeneration
        let expectedProjectID = project.id
        let command: [String: Any] = [
            "kind": kind,
            "projectId": projectID,
            "trackId": trackID,
            "expectedRevision": lyricExpectedRevision,
            "text": lyricDraft,
        ]
        let commandID = UUID()
        pendingEditorCommandIDs.insert(commandID)
        callJavaScript("return JSON.stringify(window.NativeStudioCore.applyLyricsCommand(project, revision, command))", arguments: [
            "project": object,
            "revision": contentRevision,
            "command": command,
        ]) { [weak self] result in
            guard let self else { return }
            self.pendingEditorCommandIDs.remove(commandID)
            guard self.webView.map(ObjectIdentifier.init) == sourceWebViewID,
                  self.studioGeneration == expectedGeneration,
                  self.project?.id == expectedProjectID else { return }
            guard case .success(let value) = result, let json = value as? String,
                  let next = Self.decodeProject(json) else {
                if case .failure(let error) = result { self.status = "歌词未应用：\(error.localizedDescription)；草稿已保留。" }
                else { self.status = "歌词未应用；草稿已保留。" }
                self.persistCurrentLyricsDraft()
                return
            }
            self.undoStack = Array((self.undoStack + [project]).suffix(100))
            self.redoStack.removeAll()
            self.recordProjectMutation(next, status: "歌词已修改 · 正在自动保存")
            self.lyricExpectedRevision = self.contentRevision
            self.lyricExpectedProjectUpdatedAt = self.project?.updatedAt
            if kind == "align" {
                self.lyricDrafts.removeValue(forKey: self.lyricsDraftKey(projectID: projectID, trackID: trackID))
                self.lyricDraft = ""
                self.status = "歌词已按中文单字与英文词吸附到发声音符。"
            } else {
                self.persistCurrentLyricsDraft()
                self.status = "已清空目标音轨已写入歌词；文本草稿仍保留。"
            }
            self.saveLyricsDrafts()
        }
    }

    private func loadLyricsTarget(project: StudioProject, track: StudioTrack) {
        let key = lyricsDraftKey(projectID: project.id, trackID: track.id)
        lyricTargetProjectID = project.id
        lyricTargetTrackID = track.id
        if let draft = lyricDrafts[key] {
            lyricExpectedProjectUpdatedAt = draft.expectedProjectUpdatedAt ?? project.updatedAt
            lyricExpectedRevision = lyricExpectedProjectUpdatedAt == project.updatedAt ? contentRevision : draft.expectedRevision
            lyricDraft = draft.text
        } else {
            lyricExpectedRevision = contentRevision
            lyricExpectedProjectUpdatedAt = project.updatedAt
            lyricDraft = collectLyrics(in: project, trackID: track.id)
        }
    }

    private func collectLyrics(in project: StudioProject, trackID: String) -> String {
        project.bars.flatMap { $0.trackBeats[trackID] ?? [] }
            .compactMap { beat in
                guard let lyrics = beat.lyrics, !lyrics.isEmpty else { return nil }
                return lyrics
            }.joined(separator: " ")
    }

    func lyricsDraftKey(projectID: String, trackID: String) -> String { "\(projectID)\u{1f}\(trackID)" }

    private func saveLyricsDrafts() {
        lyricsDraftSequence &+= 1
        let requestedSequence = lyricsDraftSequence
        let token = NativeStudioDraftToken(
            projectID: "__studio_lyrics_drafts__",
            generation: 0,
            contentRevision: Int(truncatingIfNeeded: requestedSequence),
            operationSequence: NativeStudioDraftIO.nextOperationSequence()
        )
        draftIO.enqueueLyricsDrafts(Array(lyricDrafts.values), token: token) { [weak self] result, _ in
            guard let self, self.lyricsDraftSequence == requestedSequence,
                  case .failure(let error) = result else { return }
            self.status = "歌词草稿写入失败：\(error.localizedDescription)；当前文本仍留在窗口。"
        }
    }

    private func advanceCursor() {
        guard let project, let track = currentTrack else { return }
        let beatCount = project.bars[cursor.barIndex].trackBeats[track.id]?.count ?? 0
        if cursor.beatIndex + 1 < beatCount { setCursor(beat: cursor.beatIndex + 1) }
        else if cursor.barIndex + 1 < project.bars.count { setCursor(bar: cursor.barIndex + 1, beat: 0) }
        else { insertBarAtCursorAndAdvance() }
    }
}
