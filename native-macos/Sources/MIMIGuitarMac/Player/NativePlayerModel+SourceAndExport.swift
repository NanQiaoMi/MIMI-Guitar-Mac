import AppKit
import CryptoKit
import Foundation
import ImageIO
import MIMICore
import UniformTypeIdentifiers
import WebKit

extension NativePlayerModel {
    func openScreenshot() {
        guard let url = manuscriptScreenshotURL else { manuscriptMessage = "没有可打开的本地手稿扫描件。"; return }
        NSWorkspace.shared.open(url)
    }

    func exportScreenshot() {
        guard let source = manuscriptScreenshotURL else { manuscriptMessage = "没有可导出的本地手稿扫描件。"; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: source.pathExtension) ?? .image]
        panel.nameFieldStringValue = "\(Self.safeFileName(metadataTitle))-原版手稿.\(source.pathExtension)"
        panel.begin { [weak self] response in
            guard response == .OK, let destination = panel.url else { return }
            do {
                if source.standardizedFileURL == destination.standardizedFileURL { return }
                try FileManager.default.copyItem(at: source, to: destination)
                DispatchQueue.main.async { self?.manuscriptMessage = "原版手稿已保存：\(destination.lastPathComponent)" }
            } catch {
                DispatchQueue.main.async { self?.manuscriptMessage = "原版手稿保存失败：\(error.localizedDescription)" }
            }
        }
    }

    func open(item: CatalogItem, autoplay: Bool) {
        self.item = item
        personalScore = nil
        selectedImportedURL = nil
        pendingAuditionPlay = autoplay
        metadataTitle = item.title
        metadataArtist = item.artist ?? ""
        tempo = Double(item.bpm ?? 80)
        sourceTempo = tempo
        didReceiveInitialSourceTempo = false
        hasExplicitTempoSelection = false
        scoreIdentity = "catalog:\(item.id)"
        scoreSource = "catalog"
        sourceError = nil
        playerError = nil
        resetWebContentCrashRecoveryState()
        source = nil
        currentLoadID = nil
        tracks = []
        lastTrackMixSignature = []
        resetPositionSample()
        scoreReady = false
        audioReady = false
        do {
            let resolved = try Self.resolveSource(item: item, contentRoot: contentRoot, importedFileURL: nil)
            source = resolved
            computeRevision(for: resolved)
            Task { [personalStore] in try? await personalStore.recordRecent(item.id) }
            if playerPageReady, webView != nil {
                pageDidBecomeReady()
            } else {
                webViewIdentity = UUID()
            }
        } catch { sourceError = error.localizedDescription }
    }

    func exportPDF() {
        guard let webView, canExportRenderedScore else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(Self.safeFileName(metadataTitle)).pdf"
        let author = metadataArtist
        panel.begin { [weak self, weak webView] response in
            guard response == .OK, let url = panel.url, let self, let webView else { return }
            webView.callAsyncJavaScript(
                "return await window.NativePlayer.exportPdfPages(author)",
                arguments: ["author": author],
                in: nil,
                in: .page,
                completionHandler: { result in
                    guard case .success(let value) = result, let json = value as? String else {
                        let message: String
                        if case .failure(let error) = result { message = error.localizedDescription }
                        else { message = "没有收到分页谱面数据。" }
                        DispatchQueue.main.async { self.statusMessage = "PDF 导出失败：\(message)" }
                        return
                    }
                    DispatchQueue.global(qos: .userInitiated).async {
                        let data = Self.makePDF(json: json)
                        guard let data else {
                            DispatchQueue.main.async { self.statusMessage = "PDF 页面图像无效，未生成文件。" }
                            return
                        }
                        do {
                            try data.write(to: url, options: .atomic)
                            DispatchQueue.main.async { self.statusMessage = "PDF 已保存：\(url.lastPathComponent)" }
                        } catch {
                            DispatchQueue.main.async { self.statusMessage = "PDF 保存失败：\(error.localizedDescription)" }
                        }
                    }
                }
            )
        }
    }

    private nonisolated static func makePDF(json: String) -> Data? {
        guard let bytes = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let pageImages = object["pages"] as? [String],
              let width = object["widthPoints"] as? Double,
              let height = object["heightPoints"] as? Double,
              !pageImages.isEmpty, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        let output = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: width, height: height)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
        for encoded in pageImages {
            guard let imageData = Data(base64Encoded: encoded),
                  let source = CGImageSourceCreateWithData(imageData as CFData, nil),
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

    func exportOriginalSource() {
        guard let source else { return }
        let panel = NSSavePanel()
        let ext = source.url.pathExtension
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = "\(Self.safeFileName(metadataTitle)).\(ext.isEmpty ? "score" : ext)"
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let destination = panel.url else { return }
            let origin = source.url
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let bytes = try Data(contentsOf: origin, options: .mappedIfSafe)
                    guard !bytes.isEmpty else { throw NativePlayerError.importMissing }
                    try bytes.write(to: destination, options: .atomic)
                    DispatchQueue.main.async { self?.statusMessage = "原谱原件已保存：\(destination.lastPathComponent)" }
                } catch {
                    DispatchQueue.main.async { self?.playerError = "原谱保存失败：\(error.localizedDescription)" }
                }
            }
        }
    }

    func loadPersonalScore(_ score: PersonalScore) {
        guard !["project", "studio", "mimi-project"].contains(score.format.lowercased()) else {
            sourceError = "这是工坊工程，请在制谱工坊中打开；工坊工程 JSON 不会作为 AlphaTab 谱面播放。"
            statusMessage = "请在制谱工坊中打开此工程"
            return
        }
        resetPositionSample()
        didReceiveInitialSourceTempo = false
        hasExplicitTempoSelection = false
        let suppliedCatalogItem = item
        personalScore = score
        item = nil
        scoreIdentity = score.id
        scoreSource = score.source
        metadataTitle = score.title
        metadataArtist = score.artist
        sourceError = nil
        playerError = nil
        resetWebContentCrashRecoveryState()
        source = nil
        currentLoadID = nil
        tracks = []
        lastTrackMixSignature = []
        scoreReady = false
        audioReady = false
        let expectedScoreID = score.id
        let currentContentRoot = contentRoot
        let suppliedImportedURL = importedFileURL
        Task { [weak self, personalStore] in
            do {
                var resolvedCatalogItem: CatalogItem?
                var verifiedAsset: (url: URL, byteCount: Int, hash: String)?
                var expectedAssetID: String?
                let resolved: NativePlayerSource

                if score.source == "catalog" {
                    let rawCatalogID = score.sourceId.hasPrefix("catalog:")
                        ? String(score.sourceId.dropFirst("catalog:".count))
                        : score.sourceId
                    let suppliedItemID = suppliedCatalogItem.map {
                        $0.id.hasPrefix("catalog:") ? String($0.id.dropFirst("catalog:".count)) : $0.id
                    }
                    let catalogItem: CatalogItem
                    if suppliedItemID == rawCatalogID, let suppliedCatalogItem {
                        catalogItem = suppliedCatalogItem
                    } else {
                        let catalogStore = try CatalogStore(databaseURL: AppPaths.catalogURL(contentRoot: currentContentRoot))
                        guard let found = try await catalogStore.item(id: rawCatalogID) else {
                            throw NativePlayerError.noScore
                        }
                        catalogItem = found
                    }
                    resolvedCatalogItem = catalogItem
                    // Catalog entries (including XHE-only rows) stay in the packaged Content/storage
                    // tree and are never mistaken for user imports that must live in Imports.
                    resolved = try Self.resolveSource(item: catalogItem, contentRoot: currentContentRoot, importedFileURL: nil)
                } else if let suppliedURL = suppliedImportedURL {
                    resolved = try Self.resolveImportedSource(suppliedURL, formatHint: score.format)
                } else if let assetID = score.assetId {
                    guard let asset = try await personalStore.asset(id: assetID) else {
                        throw NativePlayerError.assetMissing(assetID)
                    }
                    let ext = Self.fileExtension(for: score.format)
                    guard let ext else { throw NativePlayerError.unsupportedFormat(score.format) }
                    let assetBytes = asset.bytes
                    let expectedAssetRevision = score.revision
                    let materialized = try await Task.detached(priority: .userInitiated) {
                        try Self.materializePersonalAsset(assetBytes, assetID: assetID, expectedRevision: expectedAssetRevision, extensionName: ext)
                    }.value
                    resolved = try Self.resolveImportedSource(materialized.url, formatHint: score.format)
                    verifiedAsset = materialized
                    expectedAssetID = assetID
                } else if let reference = score.scoreUrl, !reference.isEmpty {
                    guard let storedURL = try? AppPaths.resolve(reference: reference, contentRoot: currentContentRoot) else {
                        throw NativePlayerError.noScore
                    }
                    resolved = try Self.resolveImportedSource(storedURL, formatHint: score.format)
                } else {
                    throw NativePlayerError.noScore
                }

                let fileInfo: (byteCount: Int, hash: String)
                if let verifiedAsset, verifiedAsset.url == resolved.url {
                    fileInfo = (verifiedAsset.byteCount, verifiedAsset.hash)
                } else {
                    let sourceURL = resolved.url
                    fileInfo = try await Task.detached(priority: .userInitiated) {
                        let values = try sourceURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                        guard values.isRegularFile == true,
                              let size = values.fileSize, size > 0, size <= 30 * 1024 * 1024 else {
                            throw NativePlayerError.importSizeLimit
                        }
                        let bytes = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
                        return (bytes.count, Self.sha256(bytes))
                    }.value
                }
                guard fileInfo.byteCount > 0, fileInfo.byteCount <= 30 * 1024 * 1024 else { throw NativePlayerError.importSizeLimit }
                if let expectedAssetID {
                    guard fileInfo.hash == expectedAssetID, fileInfo.hash == score.revision else {
                        throw NativePlayerError.assetRevisionMismatch
                    }
                }
                await MainActor.run {
                    guard let self, self.scoreIdentity == expectedScoreID else { return }
                    if let resolvedCatalogItem {
                        self.item = resolvedCatalogItem
                        self.metadataTitle = resolvedCatalogItem.title
                        self.metadataArtist = resolvedCatalogItem.artist ?? ""
                    }
                    self.source = resolved
                    self.scoreRevision = fileInfo.hash
                    self.tempo = Double(score.format.lowercased() == "xhe" ? 80 : (self.item?.bpm ?? Int(self.sourceTempo)))
                    self.sourceTempo = max(20, self.tempo)
                    if self.playerPageReady, self.webView != nil {
                        self.pageDidBecomeReady()
                    } else {
                        self.webViewIdentity = UUID()
                    }
                    self.refreshPracticeData()
                }
            } catch {
                await MainActor.run {
                    guard let self, self.scoreIdentity == expectedScoreID else { return }
                    self.sourceError = error.localizedDescription
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    static func resolveImportedSource(_ url: URL, formatHint: String? = nil) throws -> NativePlayerSource {
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        let importRoot = try AppPaths.userDataDirectory()
            .appendingPathComponent("Imports", isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL
        guard Self.contains(canonical, in: importRoot) else { throw NativePlayerError.importOutsideSandbox }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw NativePlayerError.importMissing
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: canonical.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, size <= 30 * 1024 * 1024 else { throw NativePlayerError.importSizeLimit }
        let ext = canonical.pathExtension.lowercased()
        let kind = try sourceKind(for: ext, formatHint: formatHint)
        return NativePlayerSource(url: canonical, kind: kind, isImported: true)
    }

    static func resolveCatalogScoreSource(
        _ url: URL,
        kind: NativePlayerSourceKind,
        contentRoot: URL
    ) throws -> NativePlayerSource {
        let canonicalContentRoot = contentRoot.standardizedFileURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let storageRoot = canonicalContentRoot.appendingPathComponent("storage", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        guard Self.contains(storageRoot, in: canonicalContentRoot),
              Self.contains(canonical, in: storageRoot),
              Self.contains(canonical, in: canonicalContentRoot) else {
            throw NativePlayerError.catalogScoreMissing
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw NativePlayerError.catalogScoreMissing
        }
        return NativePlayerSource(url: canonical, kind: kind, isImported: false)
    }

    nonisolated private static func materializePersonalAsset(
        _ bytes: Data,
        assetID: String,
        expectedRevision: String,
        extensionName: String
    ) throws -> (url: URL, byteCount: Int, hash: String) {
        guard !bytes.isEmpty, bytes.count <= 30 * 1024 * 1024 else {
            throw NativePlayerError.importSizeLimit
        }
        let assetHash = Self.sha256(bytes)
        guard assetHash == assetID, assetHash == expectedRevision else {
            throw NativePlayerError.assetRevisionMismatch
        }
        let importRoot = try AppPaths.userDataDirectory().appendingPathComponent("Imports", isDirectory: true)
        try FileManager.default.createDirectory(at: importRoot, withIntermediateDirectories: true)
        let file = importRoot.appendingPathComponent("playable-\(assetID).\(extensionName)")
        if let existing = try? Data(contentsOf: file, options: .mappedIfSafe) {
            let existingHash = Self.sha256(existing)
            if existingHash == assetID, existingHash == expectedRevision {
                return (file, existing.count, existingHash)
            }
        }
        try bytes.write(to: file, options: .atomic)
        return (file, bytes.count, assetHash)
    }

    private static func fileExtension(for format: String) -> String? {
        let value = format.lowercased()
        if ["ibe", "gp", "gp3", "gp4", "gp5", "gp6", "gp7", "gp8", "gpx", "musicxml", "xml", "json", "xhe"].contains(value) { return value == "musicxml" ? "musicxml" : value }
        if value == "guitarpro" || value == "guitar-pro" { return "gp" }
        return nil
    }

    nonisolated private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func computeRevision(for source: NativePlayerSource) {
        let expectedIdentity = scoreIdentity
        let expectedURL = source.url
        let expectedAssetID = personalScore?.assetId
        let expectedRevision = personalScore?.revision
        Task { [weak self] in
            do {
                let hash = try await Task.detached(priority: .userInitiated) {
                    let data = try Data(contentsOf: expectedURL, options: .mappedIfSafe)
                    guard !data.isEmpty else { throw NativePlayerError.importMissing }
                    return Self.sha256(data)
                }.value
                guard let self, self.scoreIdentity == expectedIdentity, self.source?.url == expectedURL else { return }
                if let expectedAssetID, let expectedRevision,
                   hash != expectedAssetID || hash != expectedRevision {
                    throw NativePlayerError.assetRevisionMismatch
                }
                self.scoreRevision = hash
            } catch {
                guard let self, self.scoreIdentity == expectedIdentity, self.source?.url == expectedURL else { return }
                self.sourceError = error.localizedDescription
                self.scoreRevision = ""
            }
        }
    }

    func printScore() {
        guard let webView, canExport else { return }
        send("setStaticExport", arguments: ["enabled": true])
        webView.printOperation(with: NSPrintInfo.shared).run()
        send("setStaticExport", arguments: ["enabled": false])
    }

    func exportLongImage() {
        guard let webView, canExportRenderedScore else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(Self.safeFileName(metadataTitle))-乐谱长图.png"
        panel.begin { [weak self, weak webView] response in
            guard response == .OK, let url = panel.url, let self, let webView else { return }
            webView.callAsyncJavaScript(
                "return await window.NativePlayer.exportPngData()",
                arguments: [:],
                in: nil,
                in: .page,
                completionHandler: { result in
                    guard case .success(let value) = result,
                          let base64 = value as? String,
                          let png = Data(base64Encoded: base64),
                          png.starts(with: [0x89, 0x50, 0x4E, 0x47]) else {
                        let message: String
                        if case .failure(let error) = result { message = error.localizedDescription }
                        else { message = "没有可用的长图数据。" }
                        DispatchQueue.main.async { self.statusMessage = "长图生成失败：\(message)" }
                        return
                    }
                    DispatchQueue.global(qos: .userInitiated).async {
                        do {
                            try png.write(to: url, options: .atomic)
                            DispatchQueue.main.async { self.statusMessage = "谱面长图已保存：\(url.lastPathComponent)" }
                        } catch {
                            DispatchQueue.main.async { self.statusMessage = "长图保存失败：\(error.localizedDescription)" }
                        }
                    }
                }
            )
        }
    }

    private static func safeFileName(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r")
        let clean = value.components(separatedBy: invalid).filter { !$0.isEmpty }.joined(separator: "-")
        return clean.isEmpty ? "MIMI-Guitar" : String(clean.prefix(100))
    }

    static func resolveSource(
        item: CatalogItem,
        contentRoot: URL,
        importedFileURL: URL?
    ) throws -> NativePlayerSource {
        if let importedFileURL {
            return try resolveImportedSource(importedFileURL)
        }

        let selectedReference: String
        let selectedKind: NativePlayerSourceKind
        if let scoreURL = item.scoreURL, !scoreURL.isEmpty {
            let extensionName = URL(fileURLWithPath: scoreURL).pathExtension.lowercased()
            selectedKind = try sourceKind(for: extensionName, formatHint: item.format)
            selectedReference = scoreURL
        } else if let xheURL = item.xheURL, !xheURL.isEmpty {
            selectedKind = .xhe
            selectedReference = xheURL
        } else if item.format.lowercased() == "xhe", let scoreURL = item.scoreURL, !scoreURL.isEmpty {
            selectedKind = .xhe
            selectedReference = scoreURL
        } else {
            throw NativePlayerError.noScore
        }

        let url = try AppPaths.resolve(reference: selectedReference, contentRoot: contentRoot)
        return try resolveCatalogScoreSource(url, kind: selectedKind, contentRoot: contentRoot)
    }

    private static func sourceKind(for extensionName: String, formatHint: String? = nil) throws -> NativePlayerSourceKind {
        if extensionName == "ibe" { return .ibe }
        if extensionName == "xhe" { return .xhe }
        if extensionName == "musicxml" || extensionName == "xml" { return .musicXML }
        if extensionName == "json" { return .json }
        let guitarProExtensions: Set<String> = ["gp", "gp3", "gp4", "gp5", "gp6", "gp7", "gp8", "gpx"]
        if guitarProExtensions.contains(extensionName) { return .guitarPro }
        if extensionName.isEmpty, formatHint?.lowercased() == "xhe" { return .xhe }
        throw NativePlayerError.unsupportedFormat(extensionName)
    }

    private static func contains(_ candidate: URL, in parent: URL) -> Bool {
        let childPath = candidate.standardizedFileURL.path
        let parentPath = parent.standardizedFileURL.path
        return childPath.hasPrefix(parentPath.hasSuffix("/") ? parentPath : parentPath + "/")
    }
}
