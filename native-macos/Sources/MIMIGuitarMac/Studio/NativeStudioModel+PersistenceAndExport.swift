import AppKit
import Foundation
import ImageIO
import MIMICore
import UniformTypeIdentifiers
import WebKit

extension NativeStudioModel {
    func save() {
        guard let project else { status = "没有可保存的工程。"; return }
        let expectedProjectID = project.id
        let expectedGeneration = studioGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await self.waitForEditorIdle() else {
                self.status = "编辑仍在应用；当前没有启动手动保存，请稍后重试。"
                return
            }
            guard self.studioGeneration == expectedGeneration,
                  let latest = self.project, latest.id == expectedProjectID else {
                self.status = "工程已切换；当前没有启动手动保存。"
                return
            }
            self.enqueueProjectSave(latest, revision: self.contentRevision, manual: true)
        }
    }

    func export(format: String) {
        guard let project, isBooted else { status = "谱面尚未准备好导出。"; return }
        let projectID = project.id
        let generation = studioGeneration
        isBusy = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await self.waitForEditorIdle(),
                  self.studioGeneration == generation,
                  let latest = self.project, latest.id == projectID,
                  let object = Self.jsObject(latest) else {
                self.isBusy = false
                self.status = "编辑仍在应用，或工程已切换；请等待后重新导出。"
                return
            }
            self.callJavaScript("return await window.NativeStudio.exportBytes(project, format)", arguments: ["project": object, "format": format]) { [weak self] result in
                guard let self else { return }
                self.isBusy = false
                guard self.studioGeneration == generation, self.project?.id == projectID else {
                    self.status = "工程已切换；导出结果未打开。"
                    return
                }
                guard case .success(let value) = result, let base64 = value as? String, let bytes = Data(base64Encoded: base64) else {
                    self.status = "导出失败：\(Self.resultMessage(result))"; return
                }
                let ext: String = format == "tex" ? "tex" : format
                self.saveDataPanel(bytes, extension: ext, mime: format == "json" ? .json : (format == "tex" ? .plainText : .data))
            }
        }
    }

    func exportPDF() {
        guard webView != nil, let project, isBooted, !isBusy else { return }
        let projectID = project.id
        let expectedGeneration = studioGeneration
        isBusy = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await self.waitForEditorIdle(), self.studioGeneration == expectedGeneration,
                  let latest = self.project, latest.id == projectID,
                  let object = Self.jsObject(latest) else {
                self.isBusy = false
                self.status = "编辑仍在应用，或工程已切换；请等待后重新导出。"
                return
            }
            self.callJavaScript("return await window.NativeStudio.exportPdfPages(project)", arguments: ["project": object]) { [weak self] result in
                guard let self else { return }
                guard self.studioGeneration == expectedGeneration, self.project?.id == projectID else {
                    self.isBusy = false
                    self.status = "工程已切换；PDF 导出结果未打开。"
                    return
                }
                guard case .success(let value) = result,
                      let json = value as? String,
                      let jsonData = json.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                      let pages = object["pages"] as? [String],
                      let width = object["widthPoints"] as? Double,
                      let height = object["heightPoints"] as? Double else {
                    self.isBusy = false
                    self.status = "分页 PDF 导出失败：\(Self.resultMessage(result))"
                    return
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let data = Self.makePDF(pageImages: pages, width: width, height: height)
                    DispatchQueue.main.async {
                        self.isBusy = false
                        guard self.studioGeneration == expectedGeneration, self.project?.id == projectID else {
                            self.status = "工程已切换；PDF 导出结果未打开。"
                            return
                        }
                        guard let data else { self.status = "分页 PDF 页面图像无效，未生成文件。"; return }
                        self.saveDataPanel(data, extension: "pdf", mime: .pdf)
                    }
                }
            }
        }
    }

    func exportPNG() {
        guard webView != nil, let project, isBooted, !isBusy else { return }
        let projectID = project.id
        let expectedGeneration = studioGeneration
        isBusy = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await self.waitForEditorIdle(), self.studioGeneration == expectedGeneration,
                  let latest = self.project, latest.id == projectID,
                  let object = Self.jsObject(latest) else {
                self.isBusy = false
                self.status = "编辑仍在应用，或工程已切换；请等待后重新导出。"
                return
            }
            self.callJavaScript("return await window.NativeStudio.exportPngData(project)", arguments: ["project": object]) { [weak self] result in
                guard let self else { return }
                self.isBusy = false
                guard self.studioGeneration == expectedGeneration, self.project?.id == projectID else {
                    self.status = "工程已切换；PNG 导出结果未打开。"
                    return
                }
                guard case .success(let value) = result,
                      let base64 = value as? String,
                      let data = Data(base64Encoded: base64),
                      data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else {
                    self.status = "PNG 导出失败：\(Self.resultMessage(result))"
                    return
                }
                self.saveDataPanel(data, extension: "png", mime: .data)
            }
        }
    }

    func persistLocalDraftAndWait(_ value: StudioProject, timeoutNanoseconds: UInt64 = 5_000_000_000) async -> Result<Void, Error> {
        await withCheckedContinuation { continuation in
            let gate = NativeStudioAsyncGate<Result<Void, Error>>(continuation)
            gate.timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                guard !Task.isCancelled else { return }
                gate.resume(returning: .failure(NativeStudioWaitError.timedOut))
            }
            persistLocalDraft(value) { result, _ in
                Task { @MainActor in gate.resume(returning: result) }
            }
        }
    }

    private nonisolated static func makePDF(pageImages: [String], width: Double, height: Double) -> Data? {
        guard !pageImages.isEmpty, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        let output = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: width, height: height)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
        for encoded in pageImages {
            guard let bytes = Data(base64Encoded: encoded),
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                context.closePDF()
                return nil
            }
            context.beginPDFPage(nil)
            context.draw(image, in: mediaBox)
            context.endPDFPage()
        }
        context.closePDF()
        return output as Data
    }

    func printScore() {
        guard let webView else { return }
        webView.evaluateJavaScript("document.body.classList.add('print-mode')")
        let operation = webView.printOperation(with: NSPrintInfo.shared)
        operation.run()
        webView.evaluateJavaScript("document.body.classList.remove('print-mode')")
    }

    func saveAsPracticeCopy() {
        guard let project else { status = "请先选择工程。"; return }
        guard isBooted else { status = "工程还不能生成可播放副本。"; return }
        let projectID = project.id
        let expectedGeneration = studioGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await self.waitForEditorIdle(),
                  self.studioGeneration == expectedGeneration,
                  let latest = self.project, latest.id == projectID else {
                self.status = "编辑仍在应用，或工程已切换；练习副本未生成。"
                return
            }
            let expectedContentRevision = self.contentRevision
            let originalBytes = self.sourceOriginalBytes
            let originalName = self.sourceFileName
            let warnings = self.conversionWarnings
            self.isBusy = true
            self.enqueueSerialProjectOperation { [weak self] in
                guard let self else { return }
                let expectedProjectUpdatedAt = self.projectVersions[projectID]
                do {
                    let playable = try await self.exportPlayableBytes(latest)
                    await self.persistPracticeCopy(
                        latest,
                        playableBytes: playable,
                        expectedContentRevision: expectedContentRevision,
                        expectedProjectUpdatedAt: expectedProjectUpdatedAt,
                        originalBytes: originalBytes,
                        originalName: originalName,
                        warnings: warnings
                    )
                } catch {
                    self.isBusy = false
                    self.status = "生成可播放 IBE 失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func persistPracticeCopy(
        _ value: StudioProject,
        playableBytes: Data,
        expectedContentRevision: Int,
        expectedProjectUpdatedAt: Double?,
        originalBytes sourceBytes: Data?,
        originalName sourceName: String,
        warnings: [String]
    ) async {
        do {
            let snapshot = try await personalStore.snapshot()
            guard snapshot.projects.first(where: { $0.id == value.id })?.updatedAt == expectedProjectUpdatedAt else {
                throw PersonalStoreError.recordConflict("工坊工程已在其他页面更新；练习副本未保存，请重新载入后再试。")
            }
            let playableID = Self.sha256(playableBytes)
            let now = Self.nowMilliseconds()
            var persistedProject = value
            persistedProject.updatedAt = max(now, max(value.updatedAt + 1, (expectedProjectUpdatedAt ?? -1) + 1))
            let originalScore = snapshot.scores.first(where: {
                $0.id == value.source?.id || $0.projectId == value.id || ($0.source == "project" && $0.sourceId == value.id)
            })
            let sourceAssetID = originalScore?.originalAssetId ?? originalScore?.assetId
            let existingOriginal = snapshot.originals.first(where: { $0.id == value.source?.id })
                ?? snapshot.originals.first(where: { $0.assetId == sourceAssetID })

            let originalReference: OriginalReference
            let originalAsset: PersonalAsset
            if let sourceBytes {
                let hash = Self.sha256(sourceBytes)
                if let existingOriginal, existingOriginal.assetId == hash {
                    originalReference = existingOriginal
                    originalAsset = PersonalAsset(id: hash, bytes: sourceBytes, mimeType: existingOriginal.mimeType)
                } else {
                    if existingOriginal != nil {
                        throw PersonalStoreError.recordConflict("原件引用已指向其他内容；为避免覆盖原始文件，练习副本未保存。")
                    }
                    let fileName = sourceName.isEmpty ? (value.source?.fileName ?? "\(value.title).json") : sourceName
                    let extensionName = URL(fileURLWithPath: fileName).pathExtension.lowercased()
                    let mimeType = UTType(filenameExtension: extensionName)?.preferredMIMEType ?? "application/octet-stream"
                    let referenceID = value.source?.id ?? "studio-original:\(value.id)"
                    originalReference = OriginalReference(id: referenceID, fileName: fileName, mimeType: mimeType, assetId: hash, savedAt: now)
                    originalAsset = PersonalAsset(id: hash, bytes: sourceBytes, mimeType: mimeType)
                }
            } else if let existingOriginal {
                guard let storedAsset = try await personalStore.asset(id: existingOriginal.assetId) else {
                    throw PersonalStoreError.assetMissing(existingOriginal.assetId)
                }
                originalReference = existingOriginal
                originalAsset = storedAsset
            } else if let sourceAssetID {
                guard let storedAsset = try await personalStore.asset(id: sourceAssetID) else {
                    throw PersonalStoreError.assetMissing(sourceAssetID)
                }
                let fileName = value.source?.fileName ?? "\(value.title).\(originalScore?.format ?? "ibe")"
                let extensionName = URL(fileURLWithPath: fileName).pathExtension.lowercased()
                let mimeType = UTType(filenameExtension: extensionName)?.preferredMIMEType ?? "application/octet-stream"
                originalReference = OriginalReference(
                    id: value.source?.id ?? "studio-original:\(value.id)",
                    fileName: fileName,
                    mimeType: mimeType,
                    assetId: storedAsset.id,
                    savedAt: now
                )
                originalAsset = storedAsset
            } else {
                let bytes = try JSONEncoder().encode(value)
                let hash = Self.sha256(bytes)
                let fileName = "\(value.title).json"
                originalReference = OriginalReference(
                    id: value.source?.id ?? "studio-original:\(value.id)",
                    fileName: fileName,
                    mimeType: "application/json",
                    assetId: hash,
                    savedAt: now
                )
                originalAsset = PersonalAsset(id: hash, bytes: bytes, mimeType: "application/json")
            }

            let practiceScore = PersonalScore(
                id: "project:\(value.id)",
                source: "project",
                sourceId: value.id,
                revision: playableID,
                title: value.title,
                artist: value.artist,
                category: Self.categoryForTracks(value),
                format: "ibe",
                assetId: playableID,
                originalAssetId: originalReference.assetId,
                projectId: value.id,
                warnings: warnings.isEmpty ? nil : warnings,
                createdAt: now,
                updatedAt: persistedProject.updatedAt
            )
            let saved = try await personalStore.saveStudioProject(
                persistedProject,
                expectedUpdatedAt: expectedProjectUpdatedAt,
                original: originalReference,
                originalAsset: originalAsset,
                practiceScore: practiceScore,
                practiceAsset: PersonalAsset(id: playableID, bytes: playableBytes, mimeType: "application/octet-stream"),
                addToPractice: true
            )
            guard let savedPracticeScore = saved.scores.first(where: { $0.projectId == value.id || ($0.source == "project" && $0.sourceId == value.id) }) else {
                throw PersonalStoreError.recordConflict("练习副本已提交，但没有找到关联曲谱记录。")
            }
            personalRevision = saved.revision
            savedProjects = saved.projects.sorted { $0.updatedAt > $1.updatedAt }
            let savedProject = saved.projects.first(where: { $0.id == value.id }) ?? persistedProject
            if let storedVersion = saved.projects.first(where: { $0.id == value.id })?.updatedAt {
                projectVersions[value.id] = storedVersion
                if project?.id == value.id { savedUpdatedAt = storedVersion }
            }
            persistedContentRevisions[value.id] = max(persistedContentRevisions[value.id] ?? Int.min, expectedContentRevision)
            if project?.id == value.id { linkedPracticeScoreID = savedPracticeScore.id }
            isBusy = false
            onPersonalDataChanged()

            if contentRevision == expectedContentRevision, project?.id == value.id {
                project = savedProject
                status = "已更新练习副本；原件保存在个人原件库，可打开播放页开始练习。"
                isDirty = false
                removeDraftFile(id: value.id)
                onOpenPractice(savedPracticeScore.id)
            } else if let latest = project, latest.id == value.id {
                status = "练习副本已更新到提交版本；期间新增的编辑仍保留在本地草稿中。"
                isDirty = true
                persistLocalDraft(latest)
            }
        } catch {
            isBusy = false
            status = "练习副本未完成，原工程和本地草稿均保留：\(error.localizedDescription)"
        }
    }

    func enqueueProjectSave(_ value: StudioProject, revision: Int, manual: Bool = false) {
        let request = NativeStudioProjectSaveRequest(
            project: value,
            revision: revision,
            manual: manual,
            generation: studioGeneration
        )

        if manual {
            flushPendingAutomaticSaves(startWorker: false)
            if let lastIndex = projectSaveQueue.indices.last,
               case .project(let previous, _) = projectSaveQueue[lastIndex],
               previous.project.id == value.id,
               previous.generation == request.generation,
               !previous.manual,
               previous.revision <= revision {
                projectSaveQueue[lastIndex] = .project(request, deferred: false)
            } else {
                projectSaveQueue.append(.project(request, deferred: false))
            }
        } else {
            let now = DispatchTime.now().uptimeNanoseconds
            var canCoalesce = false
            if let lastIndex = projectSaveQueue.indices.last,
               case .project(let previous, let wasDeferred) = projectSaveQueue[lastIndex],
               !previous.manual,
               previous.project.id == value.id,
               previous.generation == request.generation {
                projectSaveQueue[lastIndex] = .project(request, deferred: wasDeferred)
                canCoalesce = true
                if wasDeferred {
                    automaticSaveFirstQueuedAt = automaticSaveFirstQueuedAt ?? now
                    automaticSaveLastQueuedAt = now
                    scheduleAutomaticSaveFlush()
                }
            }
            if !canCoalesce {
                projectSaveQueue.append(.project(request, deferred: true))
                automaticSaveFirstQueuedAt = automaticSaveFirstQueuedAt ?? now
                automaticSaveLastQueuedAt = now
                scheduleAutomaticSaveFlush()
            }
        }
        startProjectSaveWorkerIfNeeded()
    }

    private func enqueueSerialProjectOperation(_ operation: @escaping @MainActor () async -> Void) {
        flushPendingAutomaticSaves(startWorker: false)
        projectSaveQueue.append(.operation(operation))
        startProjectSaveWorkerIfNeeded()
    }

    private func scheduleAutomaticSaveFlush() {
        guard let firstQueuedAt = automaticSaveFirstQueuedAt,
              let lastQueuedAt = automaticSaveLastQueuedAt else { return }
        automaticSaveDebounceGeneration &+= 1
        let debounceGeneration = automaticSaveDebounceGeneration
        let idleDeadline = lastQueuedAt &+ Self.automaticSaveIdleDelayNanoseconds
        let maximumDeadline = firstQueuedAt &+ Self.automaticSaveMaximumDelayNanoseconds
        let deadline = min(idleDeadline, maximumDeadline)
        let now = DispatchTime.now().uptimeNanoseconds
        let delay = deadline > now ? deadline - now : 0
        automaticSaveDebounceTask?.cancel()
        automaticSaveDebounceTask = Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard let self, !Task.isCancelled,
                  debounceGeneration == self.automaticSaveDebounceGeneration else { return }
            self.flushPendingAutomaticSaves()
        }
    }

    func flushPendingAutomaticSaves(startWorker: Bool = true) {
        automaticSaveDebounceGeneration &+= 1
        automaticSaveDebounceTask?.cancel()
        automaticSaveDebounceTask = nil
        automaticSaveFirstQueuedAt = nil
        automaticSaveLastQueuedAt = nil

        for index in projectSaveQueue.indices {
            if case .project(let request, true) = projectSaveQueue[index] {
                projectSaveQueue[index] = .project(request, deferred: false)
            }
        }
        if startWorker { startProjectSaveWorkerIfNeeded() }
    }

    private func startProjectSaveWorkerIfNeeded() {
        guard projectSaveTail == nil, canStartProjectSaveWorker else { return }
        projectSaveWorkerGeneration &+= 1
        let workerGeneration = projectSaveWorkerGeneration
        projectSaveTail = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.drainProjectSaveQueue(workerGeneration: workerGeneration)
        }
    }

    private func drainProjectSaveQueue(workerGeneration: UInt64) async {
        while let first = projectSaveQueue.first {
            if case .project(_, true) = first { break }
            let next = projectSaveQueue.removeFirst()
            switch next {
            case .project(let request, _):
                await persistEditedProject(request)
            case .operation(let operation):
                await operation()
            }
        }
        guard workerGeneration == projectSaveWorkerGeneration else { return }
        projectSaveTail = nil
        if canStartProjectSaveWorker { startProjectSaveWorkerIfNeeded() }
    }

    private var canStartProjectSaveWorker: Bool {
        guard let first = projectSaveQueue.first else { return false }
        if case .project(_, true) = first { return false }
        return true
    }

    func waitForProjectSaves() async {
        while true {
            flushPendingAutomaticSaves()
            guard let worker = projectSaveTail else {
                if projectSaveQueue.isEmpty { return }
                startProjectSaveWorkerIfNeeded()
                continue
            }
            await worker.value
        }
    }

    private func persistEditedProject(_ request: NativeStudioProjectSaveRequest) async {
        let value = request.project
        let revision = request.revision
        let manual = request.manual
        guard request.generation == studioGeneration, project?.id == value.id else { return }
        if (persistedContentRevisions[value.id] ?? Int.min) >= revision {
            if manual, project?.id == value.id, contentRevision == revision {
                isDirty = false
                status = "已保存到本地草稿箱：\(value.title)"
            }
            return
        }

        let expectedUpdatedAt = projectVersions[value.id]
        do {
            let snapshot = try await personalStore.snapshot()
            guard request.generation == studioGeneration, project?.id == value.id else { return }
            guard manual || contentRevision == revision else { return }
            guard snapshot.projects.first(where: { $0.id == value.id })?.updatedAt == expectedUpdatedAt else {
                throw PersonalStoreError.recordConflict("工坊工程已在其他页面更新；本次自动保存未覆盖该版本，请重新载入后再编辑。")
            }
            let linkedScore = Self.linkedProjectScore(in: snapshot, projectID: value.id)
            var persistedProject = value
            persistedProject.updatedAt = max(Self.nowMilliseconds(), max(value.updatedAt + 1, (expectedUpdatedAt ?? -1) + 1))

            let saved: PersonalData
            if let linkedScore {
                let bytes = try await exportPlayableBytes(persistedProject)
                guard request.generation == studioGeneration, project?.id == value.id else { return }
                guard manual || contentRevision == revision else { return }
                let assetID = Self.sha256(bytes)
                let warnings = value.importWarnings.flatMap { $0.isEmpty ? nil : $0 } ?? linkedScore.warnings
                let practiceScore = PersonalScore(
                    id: "project:\(value.id)",
                    source: "project",
                    sourceId: value.id,
                    revision: assetID,
                    title: value.title,
                    artist: value.artist,
                    category: Self.categoryForTracks(value),
                    format: "ibe",
                    assetId: assetID,
                    originalAssetId: linkedScore.originalAssetId,
                    projectId: value.id,
                    warnings: warnings,
                    createdAt: linkedScore.createdAt,
                    updatedAt: persistedProject.updatedAt
                )
                saved = try await personalStore.saveStudioProject(
                    persistedProject,
                    expectedUpdatedAt: expectedUpdatedAt,
                    practiceScore: practiceScore,
                    practiceAsset: PersonalAsset(id: assetID, bytes: bytes, mimeType: "application/octet-stream")
                )
            } else {
                guard request.generation == studioGeneration, project?.id == value.id else { return }
                saved = try await personalStore.saveStudioProject(persistedProject, expectedUpdatedAt: expectedUpdatedAt)
            }

            personalRevision = saved.revision
            savedProjects = saved.projects.sorted { $0.updatedAt > $1.updatedAt }
            let savedValue = saved.projects.first(where: { $0.id == value.id }) ?? persistedProject
            projectVersions[value.id] = savedValue.updatedAt
            savedUpdatedAt = project?.id == value.id ? savedValue.updatedAt : savedUpdatedAt
            persistedContentRevisions[value.id] = max(persistedContentRevisions[value.id] ?? Int.min, revision)
            if project?.id == value.id { linkedPracticeScoreID = Self.linkedProjectScore(in: saved, projectID: value.id)?.id }

            if project?.id == value.id, contentRevision == revision {
                project = savedValue
                if isDirty { isDirty = false }
                removeDraftFile(id: value.id)
                if manual { status = "已保存到本地草稿箱：\(value.title)" }
                else { status = "已自动保存：\(value.title)" }
            } else if project?.id == value.id {
                if !isDirty { isDirty = true }
                if let latest = project { persistLocalDraft(latest) }
                if manual { status = "已保存提交版本；期间新增的修改仍保留在本地草稿中。" }
            }
            onPersonalDataChanged()
        } catch {
            if project?.id == value.id {
                if !isDirty { isDirty = true }
                if let latest = project { persistLocalDraft(latest) }
                let failureStatus = manual ? "手动保存失败" : "自动保存失败"
                status = "\(failureStatus)，修改仍在本地草稿中：\(error.localizedDescription)"
            }
        }
    }

    private func exportPlayableBytes(_ value: StudioProject) async throws -> Data {
        guard let object = Self.jsObject(value) else { throw StudioBridgeError.invalidProject }
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<Data, Error>, Never>) in
            let gate = NativeStudioAsyncGate<Result<Data, Error>>(continuation)
            gate.timeoutTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled else { return }
                gate.resume(returning: .failure(NativeStudioWaitError.javascriptTimedOut))
            }
            callJavaScript("return await window.NativeStudio.exportBytes(project, 'ibe')", arguments: ["project": object]) { result in
                guard case .success(let value) = result,
                      let encoded = value as? String,
                      let bytes = Data(base64Encoded: encoded) else {
                    Task { @MainActor in
                        gate.resume(returning: .failure(StudioBridgeError.exportFailed(Self.resultMessage(result))))
                    }
                    return
                }
                Task { @MainActor in gate.resume(returning: .success(bytes)) }
            }
        }
        return try result.get()
    }

    static func linkedProjectScore(in data: PersonalData, projectID: String) -> PersonalScore? {
        data.scores.first(where: { $0.id == "project:\(projectID)" })
            ?? data.scores.first(where: { ($0.source == "project" && $0.sourceId == projectID) || $0.projectId == projectID })
    }

    func downloadOriginalSource() {
        guard let currentProject = project, let source = currentProject.source else {
            status = "当前工程没有导入原始文件。"
            return
        }
        isBusy = true
        Task { @MainActor in
            do {
                let snapshot = try await personalStore.snapshot()
                let linkedScore = snapshot.scores.first(where: { $0.id == source.id })
                    ?? snapshot.scores.first(where: { $0.projectId == currentProject.id })
                let storedOriginal = snapshot.originals.first(where: { $0.id == source.id })
                guard let assetID = storedOriginal?.assetId ?? linkedScore?.originalAssetId,
                      let asset = try await personalStore.asset(id: assetID) else {
                    throw PersonalStoreError.assetMissing(source.id)
                }
                isBusy = false
                saveDataPanel(asset.bytes, extension: URL(fileURLWithPath: source.fileName).pathExtension, mime: .data, suggestedName: source.fileName)
            } catch {
                isBusy = false
                status = "下载原始文件失败：\(error.localizedDescription)"
            }
        }
    }

    func persistLocalDraft(_ value: StudioProject, completion: ((Result<Void, Error>, NativeStudioDraftToken) -> Void)? = nil) {
        let token = nextDraftToken(projectID: value.id, contentRevision: contentRevision)
        latestDraftTokenByProject[value.id] = token
        let barrier: ((Result<Void, Error>, NativeStudioDraftToken) -> Void)?
        if let completion {
            barrier = { result, persistedToken in completion(result, persistedToken) }
        } else {
            barrier = nil
        }
        draftIO.enqueueProjectDraft(value, token: token, onPersist: { [weak self] result, writtenToken in
            guard let self, self.latestDraftTokenByProject[writtenToken.projectID] == writtenToken else { return }
            switch result {
            case .success(.project(let savedProject)):
                self.upsertDraftProject(savedProject)
            case .failure(let error):
                self.status = "本地自动草稿写入失败：\(error.localizedDescription)"
            case .success(.lyrics(_)), .success(.removed):
                break
            }
        }, onBarrier: barrier)
    }

    func removeDraftFile(id: String) {
        draftGenerationByProject[id, default: 0] &+= 1
        let token = nextDraftToken(projectID: id, contentRevision: contentRevision)
        latestDraftTokenByProject[id] = token
        draftIO.enqueueRemoveProjectDraft(id: id, token: token) { [weak self] result, writtenToken in
            guard let self, self.latestDraftTokenByProject[writtenToken.projectID] == writtenToken else { return }
            switch result {
            case .success:
                let remainingDrafts = self.draftProjects.filter { $0.id != id }
                if self.draftProjects != remainingDrafts { self.draftProjects = remainingDrafts }
            case .failure(let error):
                self.status = "删除本地草稿失败：\(error.localizedDescription)"
            }
        }
    }

    func reloadDraftIndex() async throws {
        let requestedGeneration = draftIndexGeneration
        let loadedDrafts = try await draftIO.loadAllProjectDrafts()
        let loaded = loadedDrafts.sorted { $0.updatedAt > $1.updatedAt }
        guard requestedGeneration == draftIndexGeneration else { return }
        if draftProjects != loaded { draftProjects = loaded }
    }

    private func nextDraftToken(projectID: String, contentRevision: Int) -> NativeStudioDraftToken {
        draftIndexGeneration &+= 1
        return NativeStudioDraftToken(
            projectID: projectID,
            generation: draftGenerationByProject[projectID] ?? 0,
            contentRevision: contentRevision,
            operationSequence: NativeStudioDraftIO.nextOperationSequence()
        )
    }

    private func upsertDraftProject(_ value: StudioProject) {
        var updated = draftProjects
        if let index = draftProjects.firstIndex(where: { $0.id == value.id }) {
            guard updated[index] != value else { return }
            updated[index] = value
        } else {
            updated.append(value)
        }
        updated.sort { $0.updatedAt > $1.updatedAt }
        if draftProjects != updated { draftProjects = updated }
    }

    private func saveDataPanel(_ data: Data, extension fileExtension: String, mime: UTType, suggestedName: String? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [mime]
        panel.nameFieldStringValue = suggestedName ?? "\(project?.title ?? "乐谱工程").\(fileExtension)"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic); DispatchQueue.main.async { self?.status = "已导出：\(url.lastPathComponent)" } }
            catch { DispatchQueue.main.async { self?.status = "写入导出文件失败：\(error.localizedDescription)" } }
        }
    }
}
