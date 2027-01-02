import AppKit
import Foundation
import MIMICore
import UniformTypeIdentifiers
import WebKit

extension NativeStudioModel {
    func loadInitial() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        didLoadInitialDataSuccessfully = false
        do {
            let snapshot = try await personalStore.snapshot()
            let savedLyricsDrafts = try await draftIO.loadLyricsDrafts()
            lyricDrafts = Dictionary(savedLyricsDrafts.map { (lyricsDraftKey(projectID: $0.projectID, trackID: $0.trackID), $0) }, uniquingKeysWith: { _, newer in newer })
            personalRevision = snapshot.revision
            savedProjects = snapshot.projects.sorted { $0.updatedAt > $1.updatedAt }
            projectVersions = Dictionary(snapshot.projects.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { _, newest in newest })
            try await reloadDraftIndex()
            didLoadInitialDataSuccessfully = true
            if let pendingImportURL {
                self.pendingImportURL = nil
                openStudioFile(pendingImportURL)
            } else if let pendingClone {
                self.pendingClone = nil
                await cloneFromCatalog(pendingClone)
            } else if let pendingCloneScore {
                self.pendingCloneScore = nil
                await cloneFromPersonalScore(pendingCloneScore)
            } else if let pendingOpenProject {
                self.pendingOpenProject = nil
                openSavedProject(pendingOpenProject)
            } else if let pendingProjectID,
                      let exact = savedProjects.first(where: { $0.id == pendingProjectID }) {
                self.pendingProjectID = nil
                openSavedProject(exact)
            } else if let missingProjectID = pendingProjectID {
                self.pendingProjectID = nil
                status = "找不到指定工程：\(missingProjectID)"
            } else if let first = savedProjects.first {
                openSavedProject(first)
            } else {
                status = "创建工程，或导入 Guitar Pro、MusicXML、AlphaTex、IBE 与工坊 JSON。"
            }
        } catch {
            didLoadInitialDataSuccessfully = false
            status = "读取本地工程失败：\(error.localizedDescription)"
        }
    }

    func createProject(instrument: String) {
        guard isBooted else { status = "工坊引擎正在启动。"; return }
        projectOpenRequestGeneration &+= 1
        let requestGeneration = projectOpenRequestGeneration
        let startingStudioGeneration = studioGeneration
        Task { @MainActor in
            guard await beginProjectReplacement(requestGeneration: requestGeneration) else { return }
            callJavaScript("return JSON.stringify(window.NativeStudioCore.createBlank(instrument))", arguments: ["instrument": instrument]) { [weak self] result in
                guard let self else { return }
                Task { @MainActor in
                    defer { self.finishProjectReplacement(requestGeneration: requestGeneration) }
                    guard requestGeneration == self.projectOpenRequestGeneration,
                          startingStudioGeneration == self.studioGeneration else { return }
                    guard case .success(let value) = result, let json = value as? String,
                          let project = Self.decodeProject(json) else {
                        self.status = "无法建立空白工程。"
                        return
                    }
                    self.install(project, sourceBytes: nil, fileName: "", linkedScoreID: nil, warnings: [])
                    if let installed = self.project { self.enqueueProjectSave(installed, revision: self.contentRevision) }
                    self.status = "已建立\(Self.instrumentLabel(instrument))工程。输入 0–24 品位，使用原谱拍号、时值和技巧工具完成编曲。"
                }
            }
        }
    }

    func cloneFromCatalog(_ item: CatalogItem) async {
        guard await waitForEngine() else { status = "工坊引擎未启动，未替换当前工程。"; return }
        guard let reference = item.scoreURL else { status = "这首曲目没有可改编的原谱文件。"; return }
        do {
            let url = try AppPaths.resolve(reference: reference, contentRoot: contentRoot)
            let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
            let sourceID = "library:\(item.id):\(Self.sha256(bytes))"
            let actualExt = url.pathExtension.lowercased()
            let resolvedFormat = actualExt.isEmpty ? item.format.lowercased() : actualExt
            let resolvedName = "\(item.title).\(resolvedFormat)"
            await importBytes(bytes, fileName: resolvedName, sourceID: sourceID, sourceKind: "library", sourceTitle: item.title, sourceFormat: resolvedFormat, persistAsOriginal: true)
        } catch {
            status = "无法从曲库读取原谱：\(error.localizedDescription)"
        }
    }

    func cloneFromPersonalScore(_ score: PersonalScore) async {
        guard await waitForEngine() else { status = "工坊引擎未启动，未替换当前工程。"; return }
        do {
            let snapshot = try await personalStore.snapshot()
            let storedOriginal = score.originalAssetId.flatMap { assetID in
                snapshot.originals.first(where: { $0.assetId == assetID })
            }
            let sourceBytes: Data
            let sourceName: String
            let sourceFormat: String
            let sourceID: String
            let persistAsOriginal: Bool
            if let storedOriginal,
               let asset = try await personalStore.asset(id: storedOriginal.assetId) {
                let namedFormat = URL(fileURLWithPath: storedOriginal.fileName).pathExtension.lowercased()
                sourceBytes = asset.bytes
                sourceName = storedOriginal.fileName
                sourceFormat = namedFormat.isEmpty
                    ? (UTType(mimeType: storedOriginal.mimeType)?.preferredFilenameExtension ?? score.format)
                    : namedFormat
                sourceID = storedOriginal.id
                persistAsOriginal = false
            } else if let assetID = score.assetId,
                      let playableAsset = try await personalStore.asset(id: assetID) {
                // Without a named original reference, use the score's playable asset and give it a
                // distinct reference ID so a missing/stale original link is never overwritten.
                let detectedFormat: String
                if playableAsset.bytes.starts(with: [0x4D, 0x49, 0x4D, 0x49]) || playableAsset.mimeType.contains("ibe") {
                    detectedFormat = "ibe"
                } else {
                    detectedFormat = score.format.lowercased().isEmpty ? "ibe" : score.format.lowercased()
                }
                sourceBytes = playableAsset.bytes
                sourceName = score.title + "." + detectedFormat
                sourceFormat = detectedFormat
                sourceID = "studio-playable-import:\(UUID().uuidString)"
                persistAsOriginal = true
            } else {
                status = "个人原谱与可播放附件均缺失，无法建立改编副本。"; return
            }
            let importedAssetID = Self.sha256(sourceBytes)
            let revisionBeforeImport = contentRevision
            await importBytes(sourceBytes, fileName: sourceName, sourceID: sourceID, sourceKind: "file", sourceTitle: score.title, sourceFormat: sourceFormat, persistAsOriginal: persistAsOriginal) { [weak self] in
                guard let self, self.contentRevision > revisionBeforeImport,
                      var project = self.project, project.source?.id == sourceID else { return }
                let revisionNote = "来源曲谱 revision：\(score.revision)；来源 ID：\(score.id)；原件资产：\(importedAssetID)。"
                project.importWarnings = Array(Set((project.importWarnings ?? []) + [revisionNote])).sorted()
                self.conversionWarnings = project.importWarnings ?? []
                self.recordProjectMutation(project, status: "已加入来源记录 · 正在自动保存")
            }
        } catch { status = "载入个人原谱失败：\(error.localizedDescription)" }
    }

    func importFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["ibe", "gp", "gp3", "gp4", "gp5", "gp6", "gp7", "gp8", "gpx", "musicxml", "xml", "tex", "alphatex", "json"].compactMap { UTType(filenameExtension: $0) }
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in self?.openStudioFile(url) }
        }
    }

    func openStudioFile(_ url: URL) {
        Task { @MainActor in
            do {
                guard await waitForEngine() else { status = "工坊引擎未启动；原件未导入。"; onStudioFileConsumed(); return }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, (values.fileSize ?? 0) > 0, (values.fileSize ?? 0) <= 30 * 1_024 * 1_024 else {
                    status = "原件为空或超过 30 MiB，未导入。"; onStudioFileConsumed(); return
                }
                let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
                await importBytes(bytes, fileName: url.lastPathComponent, sourceID: UUID().uuidString, sourceKind: "file", sourceTitle: url.deletingPathExtension().lastPathComponent, sourceFormat: url.pathExtension.lowercased(), persistAsOriginal: true) { [weak self] in self?.onStudioFileConsumed() }
            } catch { status = "读取原件失败：\(error.localizedDescription)"; onStudioFileConsumed() }
        }
    }

    private func importBytes(_ bytes: Data, fileName: String, sourceID: String, sourceKind: String, sourceTitle: String, sourceFormat: String, persistAsOriginal: Bool, onComplete: (() -> Void)? = nil) async {
        guard isBooted else { status = "工坊引擎尚未就绪。"; onComplete?(); return }
        projectOpenRequestGeneration &+= 1
        let requestGeneration = projectOpenRequestGeneration
        guard await beginProjectReplacement(requestGeneration: requestGeneration) else {
            onComplete?()
            return
        }
        let completeRequest: () -> Void = { [weak self] in
            self?.finishProjectReplacement(requestGeneration: requestGeneration)
            onComplete?()
        }
        isBusy = true
        status = "正在解码原件并建立可编辑副本…"
        let base64 = bytes.base64EncodedString()
        callJavaScript("return await window.NativeStudio.importBytes(base64, fileName, sourceId)", arguments: ["base64": base64, "fileName": fileName, "sourceId": sourceID]) { [weak self] result in
            guard let self else { return }
            Task { @MainActor in
                guard case .success(let value) = result, let json = value as? String,
                      let data = json.data(using: .utf8),
                      let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.isBusy = false
                    self.status = Self.messageFromImport(result) ?? "导入解析失败，原有工程仍保留。"
                    completeRequest()
                    return
                }
                if let importError = root["__studioImportError"] as? String, !importError.isEmpty {
                    self.isBusy = false
                    self.status = "导入失败：\(importError)"
                    completeRequest()
                    return
                }
                guard let projectJSON = try? JSONSerialization.data(withJSONObject: (root["project"] as? [String: Any]) ?? [:]),
                      var imported = try? JSONDecoder().decode(StudioProject.self, from: projectJSON) else {
                    self.isBusy = false
                    self.status = "导入解析失败，原有工程仍保留。"
                    completeRequest()
                    return
                }
                let warnings = root["warnings"] as? [String] ?? imported.importWarnings ?? []
                imported.source = StudioSource(kind: sourceKind, id: sourceID, fileName: fileName, format: sourceFormat, title: sourceTitle)
                imported.importWarnings = warnings
                imported.updatedAt = Self.nowMilliseconds()
                if persistAsOriginal {
                    self.persistImportedOriginalProject(imported, sourceBytes: bytes, fileName: fileName, sourceFormat: sourceFormat, warnings: warnings, requestGeneration: requestGeneration, onComplete: completeRequest)
                } else {
                    await self.waitForProjectSaves()
                    guard requestGeneration == self.projectOpenRequestGeneration else {
                        self.isBusy = false
                        completeRequest()
                        return
                    }
                    self.isBusy = false
                    self.install(imported, sourceBytes: nil, fileName: "", linkedScoreID: nil, warnings: warnings)
                    self.status = warnings.isEmpty ? "已载入个人原谱的可编辑副本。" : "已载入可编辑副本。请检查下方 \(warnings.count) 条转换说明。"
                    completeRequest()
                }
            }
        }
    }

    private func persistImportedOriginalProject(_ imported: StudioProject, sourceBytes: Data, fileName: String, sourceFormat: String, warnings: [String], requestGeneration: UInt64, onComplete: (() -> Void)?) {
        status = "正在把原文件和可编辑工程保存到个人资料…"
        Task { @MainActor in
            do {
                await waitForProjectSaves()
                guard requestGeneration == projectOpenRequestGeneration else {
                    status = "工程已变化，导入结果未替换当前工程。"
                    isBusy = false
                    onComplete?()
                    return
                }
                let before = try await personalStore.snapshot()
                let mimeType = UTType(filenameExtension: sourceFormat)?.preferredMIMEType ?? "application/octet-stream"
                let assetID = Self.sha256(sourceBytes)
                let original = OriginalReference(id: imported.source?.id ?? UUID().uuidString, fileName: fileName, mimeType: mimeType, assetId: assetID, savedAt: Self.nowMilliseconds())
                let expectedProjectVersion = before.projects.first(where: { $0.id == imported.id })?.updatedAt
                let saved = try await personalStore.saveStudioProject(
                    imported,
                    expectedUpdatedAt: expectedProjectVersion,
                    original: original,
                    originalAsset: PersonalAsset(id: assetID, bytes: sourceBytes, mimeType: mimeType)
                )
                guard requestGeneration == projectOpenRequestGeneration else {
                    status = "导入数据已保存，但当前工程已变化；未替换当前编辑内容。"
                    isBusy = false
                    onComplete?()
                    return
                }
                personalRevision = saved.revision
                savedProjects = saved.projects.sorted { $0.updatedAt > $1.updatedAt }
                let linkedScoreID = Self.linkedProjectScore(in: saved, projectID: imported.id)?.id
                install(imported, sourceBytes: sourceBytes, fileName: fileName, linkedScoreID: linkedScoreID, warnings: warnings)
                isDirty = false
                persistedContentRevisions[imported.id] = contentRevision
                removeDraftFile(id: imported.id)
                status = warnings.isEmpty
                    ? "原件与工坊工程已保存；点击“更新练习副本”后才会生成可播放版本。"
                    : "原件与工坊工程已保存。请核对 \(warnings.count) 条转换说明。"
                onPersonalDataChanged()
            } catch {
                status = "导入保存失败，当前工程未被替换；原文件仍在原位置，可重试：\(error.localizedDescription)"
            }
            isBusy = false
            onComplete?()
        }
    }

    func openSavedProject(_ value: StudioProject) {
        projectOpenRequestGeneration &+= 1
        let requestGeneration = projectOpenRequestGeneration
        Task { @MainActor in
            guard await beginProjectReplacement(requestGeneration: requestGeneration) else { return }
            defer { finishProjectReplacement(requestGeneration: requestGeneration) }
            do {
                guard requestGeneration == projectOpenRequestGeneration else { return }
                let snapshot = try await personalStore.snapshot()
                guard requestGeneration == projectOpenRequestGeneration else { return }
                guard let fresh = snapshot.projects.first(where: { $0.id == value.id }) else { status = "这个工程已被删除。"; return }
                personalRevision = snapshot.revision
                savedUpdatedAt = fresh.updatedAt
                projectVersions[fresh.id] = fresh.updatedAt
                linkedPracticeScoreID = Self.linkedProjectScore(in: snapshot, projectID: fresh.id)?.id
                install(fresh, sourceBytes: nil, fileName: fresh.source?.fileName ?? "", linkedScoreID: linkedPracticeScoreID, warnings: fresh.importWarnings ?? [])
                isDirty = false
                persistedContentRevisions[fresh.id] = contentRevision
                status = "已载入草稿箱工程：\(fresh.title)"
            } catch { status = "载入工程失败：\(error.localizedDescription)" }
        }
    }

    func openProject(id: String) {
        projectOpenRequestGeneration &+= 1
        let requestGeneration = projectOpenRequestGeneration
        Task { @MainActor in
            do {
                let snapshot = try await personalStore.snapshot()
                guard requestGeneration == projectOpenRequestGeneration else { return }
                guard let exact = snapshot.projects.first(where: { $0.id == id }) else {
                    status = "找不到指定工程：\(id)"; return
                }
                personalRevision = snapshot.revision
                savedProjects = snapshot.projects.sorted { $0.updatedAt > $1.updatedAt }
                openSavedProject(exact)
            } catch { status = "读取指定工程失败：\(error.localizedDescription)" }
        }
    }

    func openDraft(_ draft: StudioProject) {
        projectOpenRequestGeneration &+= 1
        let requestGeneration = projectOpenRequestGeneration
        let startingDraftGeneration = draftGenerationByProject[draft.id] ?? 0
        Task { @MainActor in
            guard await beginProjectReplacement(requestGeneration: requestGeneration) else { return }
            defer { finishProjectReplacement(requestGeneration: requestGeneration) }
            guard requestGeneration == projectOpenRequestGeneration,
                  startingDraftGeneration == (draftGenerationByProject[draft.id] ?? 0) else { return }
            guard let diskDraft = await draftIO.loadProjectDraft(id: draft.id) else {
                guard requestGeneration == projectOpenRequestGeneration,
                      startingDraftGeneration == (draftGenerationByProject[draft.id] ?? 0) else { return }
                status = "草稿已删除或损坏，未替换当前工程。"
                return
            }
            guard requestGeneration == projectOpenRequestGeneration,
                  startingDraftGeneration == (draftGenerationByProject[draft.id] ?? 0) else { return }
            var latestDraft = diskDraft.updatedAt >= draft.updatedAt ? diskDraft : draft
            if let current = project, current.id == draft.id, current.updatedAt >= latestDraft.updatedAt {
                latestDraft = current
            }
            install(latestDraft, sourceBytes: nil, fileName: latestDraft.source?.fileName ?? "", linkedScoreID: nil, warnings: latestDraft.importWarnings ?? [])
            isDirty = true
            status = "已从本地草稿箱恢复；保存时会做版本比较。"
        }
    }

    func openDraftFile(_ url: URL) {
        projectOpenRequestGeneration &+= 1
        let requestGeneration = projectOpenRequestGeneration
        Task { @MainActor in
            guard await beginProjectReplacement(requestGeneration: requestGeneration) else { return }
            defer { finishProjectReplacement(requestGeneration: requestGeneration) }
            guard let draft = await draftIO.loadProject(at: url) else {
                guard requestGeneration == projectOpenRequestGeneration else { return }
                status = "草稿损坏，未替换当前工程。"
                return
            }
            guard requestGeneration == projectOpenRequestGeneration else { return }
            install(draft, sourceBytes: nil, fileName: draft.source?.fileName ?? "", linkedScoreID: nil, warnings: draft.importWarnings ?? [])
            isDirty = true
            status = "已从本地草稿箱恢复；保存时会做版本比较。"
        }
    }

    private func install(_ value: StudioProject, sourceBytes: Data?, fileName: String, linkedScoreID: String?, warnings: [String]) {
        pausePlayback()
        invalidatePendingOperations()
        studioGeneration &+= 1
        draftGenerationByProject[value.id, default: 0] &+= 1
        project = value
        sourceOriginalBytes = sourceBytes
        sourceFileName = fileName
        linkedPracticeScoreID = linkedScoreID
        savedUpdatedAt = savedProjects.first(where: { $0.id == value.id })?.updatedAt
        if let savedUpdatedAt { projectVersions[value.id] = savedUpdatedAt }
        else { projectVersions.removeValue(forKey: value.id) }
        conversionWarnings = warnings
        selectedTrack = 0
        cursor = StudioCursorPosition(trackIndex: 0, barIndex: 0, beatIndex: 0, stringIndex: 1)
        undoStack.removeAll(); redoStack.removeAll(); pendingOperations.removeAll()
        isDirty = true
        contentRevision += 1
        sendProjectToCanvas(value)
        persistLocalDraft(value)
        lyricDraft = ""
    }

    func reloadLatestAfterSavingDraft() async {
        guard let project else { return }
        let expectedProjectID = project.id
        let expectedGeneration = studioGeneration
        guard await waitForEditorIdle(),
              studioGeneration == expectedGeneration,
              let latest = self.project, latest.id == expectedProjectID else {
            status = "编辑仍在应用或工程已切换；草稿仍保留。"
            return
        }
        if isDirty {
            let result = await persistLocalDraftAndWait(latest)
            guard case .success = result else {
                status = "当前草稿未能写入，未重新载入工程。"
                return
            }
        }
        do {
            await waitForProjectSaves()
            guard studioGeneration == expectedGeneration, self.project?.id == expectedProjectID else {
                status = "工程已切换；草稿仍保留。"
                return
            }
            let snapshot = try await personalStore.snapshot()
            personalRevision = snapshot.revision
            savedProjects = snapshot.projects.sorted { $0.updatedAt > $1.updatedAt }
            if let saved = snapshot.projects.first(where: { $0.id == expectedProjectID }) { openSavedProject(saved) }
            else { status = "最新快照中没有此工程。草稿仍保留。" }
        } catch { status = "重新读取失败：\(error.localizedDescription)；草稿仍保留。" }
    }

    func requestDeleteProject(_ id: String) { pendingDeleteID = id; showingDeleteAlert = true }

    func deleteProjectConfirmed() {
        guard let id = pendingDeleteID else { return }
        Task { @MainActor in
            do {
                await waitForProjectSaves()
                let snapshot = try await personalStore.snapshot()
                let selected = snapshot.projects.first(where: { $0.id == id })
                let result = try await personalStore.deleteProject(id: id, expectedUpdatedAt: selected?.updatedAt, expectedRevision: snapshot.revision)
                personalRevision = result.revision
                savedProjects = result.projects.sorted { $0.updatedAt > $1.updatedAt }
                projectVersions.removeValue(forKey: id)
                persistedContentRevisions.removeValue(forKey: id)
                if project?.id == id { project = nil; isDirty = false; linkedPracticeScoreID = nil; status = "工程已删除。" }
                onPersonalDataChanged()
            } catch { status = "删除失败：\(error.localizedDescription)" }
        }
    }

    func deleteLocalDraft(_ id: String) {
        removeDraftFile(id: id)
        if project?.id == id { isDirty = false }
        status = "已删除本地草稿文件。"
    }

    func waitForEditorIdle() async -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds + 15_000_000_000
        while isPreparingForProjectReplacement || isPreparingForWebViewTeardown ||
              applyingOperation || !pendingOperations.isEmpty || !pendingEditorCommandIDs.isEmpty {
            if Task.isCancelled || DispatchTime.now().uptimeNanoseconds >= deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    private func waitForPendingEditorCommands() async -> Bool {
        await waitForEditorWork(until: DispatchTime.now().uptimeNanoseconds + 15_000_000_000)
    }

    private func waitForEditorWork(until deadline: UInt64) async -> Bool {
        while applyingOperation || !pendingOperations.isEmpty || !pendingEditorCommandIDs.isEmpty {
            if Task.isCancelled || DispatchTime.now().uptimeNanoseconds >= deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    func waitForEditorWorkDuringDeparture(until deadline: UInt64) async -> Bool {
        while isPreparingForProjectReplacement || applyingOperation || !pendingOperations.isEmpty || !pendingEditorCommandIDs.isEmpty {
            if Task.isCancelled || DispatchTime.now().uptimeNanoseconds >= deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    private func beginProjectReplacement(requestGeneration: UInt64) async -> Bool {
        guard requestGeneration == projectOpenRequestGeneration else { return false }
        guard !isPreparingForWebViewTeardown else {
            status = "工坊正在关闭；当前没有切换工程。"
            return false
        }
        isPreparingForProjectReplacement = true
        let expectedStudioGeneration = studioGeneration
        let expectedProjectID = project?.id

        guard await waitForPendingEditorCommands() else {
            cancelProjectReplacement(requestGeneration: requestGeneration, status: "编辑仍在应用；工程未切换，请稍后重试。")
            return false
        }
        guard projectReplacementIsCurrent(requestGeneration, generation: expectedStudioGeneration, projectID: expectedProjectID) else {
            cancelProjectReplacement(requestGeneration: requestGeneration, status: "工程已变化；未执行这次切换。")
            return false
        }

        if let latest = project, isDirty {
            let revision = contentRevision
            let result = await persistLocalDraftAndWait(latest)
            guard projectReplacementIsCurrent(requestGeneration, generation: expectedStudioGeneration, projectID: expectedProjectID),
                  contentRevision == revision else {
                cancelProjectReplacement(requestGeneration: requestGeneration, status: "工程已变化；未执行这次切换。")
                return false
            }
            guard case .success = result else {
                cancelProjectReplacement(requestGeneration: requestGeneration, status: "当前草稿未能写入，工程未切换。")
                return false
            }
        }

        flushPendingAutomaticSaves()
        await waitForProjectSaves()
        guard projectReplacementIsCurrent(requestGeneration, generation: expectedStudioGeneration, projectID: expectedProjectID) else {
            cancelProjectReplacement(requestGeneration: requestGeneration, status: "工程已变化；未执行这次切换。")
            return false
        }

        if let latest = project, isDirty {
            let revision = contentRevision
            let result = await persistLocalDraftAndWait(latest)
            guard projectReplacementIsCurrent(requestGeneration, generation: expectedStudioGeneration, projectID: expectedProjectID),
                  contentRevision == revision else {
                cancelProjectReplacement(requestGeneration: requestGeneration, status: "工程已变化；未执行这次切换。")
                return false
            }
            guard case .success = result else {
                cancelProjectReplacement(requestGeneration: requestGeneration, status: "最新草稿未能写入，工程未切换。")
                return false
            }
        }
        return requestGeneration == projectOpenRequestGeneration
    }

    private func projectReplacementIsCurrent(_ requestGeneration: UInt64, generation: UInt64, projectID: String?) -> Bool {
        requestGeneration == projectOpenRequestGeneration &&
        generation == studioGeneration &&
        project?.id == projectID
    }

    private func cancelProjectReplacement(requestGeneration: UInt64, status message: String) {
        guard requestGeneration == projectOpenRequestGeneration else { return }
        isPreparingForProjectReplacement = false
        status = message
    }

    private func finishProjectReplacement(requestGeneration: UInt64) {
        guard requestGeneration == projectOpenRequestGeneration else { return }
        isPreparingForProjectReplacement = false
    }

    func awaitTask(_ task: Task<Bool, Never>, until deadline: UInt64) async -> Bool? {
        let now = DispatchTime.now().uptimeNanoseconds
        guard deadline > now else { task.cancel(); return nil }
        return await withCheckedContinuation { continuation in
            let gate = NativeStudioAsyncGate<Bool?>(continuation)
            gate.timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: deadline - now)
                guard !Task.isCancelled else { return }
                task.cancel()
                gate.resume(returning: nil)
            }
            Task { @MainActor in
                gate.resume(returning: await task.value)
            }
        }
    }

    func persistLastConfirmedDraft(until deadline: UInt64) async -> Result<Void, Error> {
        guard let latest = project, isDirty else { return .success(()) }
        let remaining = deadline > DispatchTime.now().uptimeNanoseconds
            ? deadline - DispatchTime.now().uptimeNanoseconds
            : 0
        guard remaining > 0 else { return .failure(NativeStudioWaitError.timedOut) }
        return await persistLocalDraftAndWait(latest, timeoutNanoseconds: remaining)
    }

    func leave() {
        flushPendingAutomaticSaves()
        pausePlayback()
        guard isDirty, let project else { return }
        showingLeaveAlert = false
        let record: (id: UUID, webViewID: ObjectIdentifier?, projectID: String?, studioGeneration: UInt64, task: Task<Bool, Never>)
        if let pending = departureDraftFlush,
           pending.webViewID == webView.map(ObjectIdentifier.init),
           pending.projectID == project.id,
           pending.studioGeneration == studioGeneration {
            record = pending
        } else {
            departureDraftFlush?.task.cancel()
            record = startDepartureDraftFlush(
                webView: webView,
                deadline: DispatchTime.now().uptimeNanoseconds + 20_000_000_000
            )
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let succeeded = await record.task.value
            guard self.departureDraftFlush?.id == record.id else { return }
            if succeeded {
                if !self.isPreparingForWebViewTeardown { self.showingLeaveAlert = true }
            } else {
                self.status = "编辑仍在应用或本地草稿写入失败；离开前请重试。"
            }
        }
    }

    func persistDraftBeforeLeave(_ value: StudioProject) {
        flushPendingAutomaticSaves()
        guard let current = project, current.id == value.id else {
            status = "工程已切换；原工程草稿仍保留。"
            return
        }
        let record: (id: UUID, webViewID: ObjectIdentifier?, projectID: String?, studioGeneration: UInt64, task: Task<Bool, Never>)
        if let pending = departureDraftFlush,
           pending.webViewID == webView.map(ObjectIdentifier.init),
           pending.projectID == current.id,
           pending.studioGeneration == studioGeneration {
            record = pending
        } else {
            departureDraftFlush?.task.cancel()
            record = startDepartureDraftFlush(
                webView: webView,
                deadline: DispatchTime.now().uptimeNanoseconds + 20_000_000_000
            )
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let succeeded = await record.task.value
            guard self.departureDraftFlush?.id == record.id else { return }
            if succeeded {
                self.showingLeaveAlert = false
                self.status = "已将未保存更改保留在本地草稿箱。"
            } else {
                self.status = "编辑仍在应用或本地草稿写入失败；当前文本仍留在窗口。"
            }
        }
    }

    func startDepartureDraftFlush(webView: WKWebView?, deadline: UInt64) -> (id: UUID, webViewID: ObjectIdentifier?, projectID: String?, studioGeneration: UInt64, task: Task<Bool, Never>) {
        let id = UUID()
        let webViewID = webView.map(ObjectIdentifier.init)
        let initialProjectID = project?.id
        let initialStudioGeneration = studioGeneration
        let task = Task { @MainActor [weak self, weak webView] () -> Bool in
            guard let self else { return false }
            guard self.departureDraftFlush?.id == id,
                  !Task.isCancelled else { return false }
            if let webViewID {
                guard let expectedWebView = webView, self.webView === expectedWebView,
                      ObjectIdentifier(expectedWebView) == webViewID else { return false }
            }

            guard await self.waitForEditorWorkDuringDeparture(until: min(deadline, DispatchTime.now().uptimeNanoseconds + 15_000_000_000)) else {
                self.status = "编辑排空超时；当前文本仍留在窗口。"
                return false
            }
            guard self.departureDraftFlush?.id == id,
                  !Task.isCancelled else { return false }
            if let webViewID {
                guard let expectedWebView = webView, self.webView === expectedWebView,
                      ObjectIdentifier(expectedWebView) == webViewID else { return false }
            }

            for attempt in 0..<2 {
                guard let latest = self.project else { return true }
                guard self.isDirty else { return true }
                let expectedGeneration = self.studioGeneration
                let expectedProjectID = latest.id
                let revision = self.contentRevision
                let remaining = deadline > DispatchTime.now().uptimeNanoseconds
                    ? deadline - DispatchTime.now().uptimeNanoseconds
                    : 0
                guard remaining > 0 else {
                    self.status = "本地草稿写入超时；当前文本仍留在窗口。"
                    return false
                }
                let result = await self.persistLocalDraftAndWait(latest, timeoutNanoseconds: min(5_000_000_000, remaining))
                guard self.departureDraftFlush?.id == id,
                      !Task.isCancelled else { return false }
                guard self.studioGeneration == expectedGeneration,
                      self.project?.id == expectedProjectID else {
                    self.status = "工程已变化；草稿仍保留在当前窗口。"
                    return false
                }
                guard case .success = result else {
                    if case .failure(let error) = result {
                        self.status = "本地草稿尚未写入：\(error.localizedDescription)"
                    }
                    return false
                }
                if self.contentRevision == revision { return true }
                if attempt == 1 {
                    self.status = "写入期间工程又有变化；较早草稿已保留，离开前请再次保存。"
                    return false
                }
            }
            return false
        }
        let record = (
            id: id,
            webViewID: webViewID,
            projectID: initialProjectID,
            studioGeneration: initialStudioGeneration,
            task: task
        )
        departureDraftFlush = record
        return record
    }

    private func handleImportFailure(_ error: Error) { isBusy = false; status = "导入失败；原有工程和草稿未替换：\(error.localizedDescription)" }
}
