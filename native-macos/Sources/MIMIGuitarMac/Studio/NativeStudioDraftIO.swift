import AppKit
import CryptoKit
import Foundation
import MIMICore

final class NativeStudioDraftIO {
    static let shared = NativeStudioDraftIO()
    private static let sequenceLock = NSLock()
    private static var globalSequence: UInt64 = 0

    static func nextOperationSequence() -> UInt64 {
        sequenceLock.lock()
        globalSequence &+= 1
        let sequence = globalSequence
        sequenceLock.unlock()
        return sequence
    }

    typealias PersistNotification = (Result<NativeStudioDraftValue, Error>, NativeStudioDraftToken) -> Void
    typealias BarrierCompletion = (Result<Void, Error>, NativeStudioDraftToken) -> Void

    private struct Barrier {
        let targetSequence: UInt64
        let completion: BarrierCompletion
    }

    private struct Job {
        enum Content {
            case project(StudioProject)
            case lyrics([NativeStudioLyricsDraftEntry])
            case removeProject
        }

        let key: String
        let token: NativeStudioDraftToken
        let content: Content
        let notification: PersistNotification?
        let barriers: [Barrier]
    }

    private let queue = DispatchQueue(label: "com.mimi.guitar.mac.studio-drafts", qos: .utility)
    private let lock = NSLock()
    private var pending: [String: Job] = [:]
    private var latestSequenceByKey: [String: UInt64] = [:]
    private var drainScheduled = false
    private var cachedDraftsDirectory: URL?
    private let queueSpecificKey = DispatchSpecificKey<UInt8>()
    private var terminationObserver: NSObjectProtocol?

    private init() {
        queue.setSpecific(key: queueSpecificKey, value: 1)
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flushPendingSynchronously()
        }
    }

    func enqueueProjectDraft(
        _ project: StudioProject,
        token: NativeStudioDraftToken,
        onPersist: @escaping PersistNotification,
        onBarrier: BarrierCompletion? = nil
    ) {
        let barriers = onBarrier.map { [Barrier(targetSequence: token.operationSequence, completion: $0)] } ?? []
        enqueue(Job(
            key: projectKey(project.id),
            token: token,
            content: .project(project),
            notification: onPersist,
            barriers: barriers
        ))
    }

    func enqueueRemoveProjectDraft(
        id: String,
        token: NativeStudioDraftToken,
        onPersist: @escaping PersistNotification
    ) {
        enqueue(Job(
            key: projectKey(id),
            token: token,
            content: .removeProject,
            notification: onPersist,
            barriers: []
        ))
    }

    func enqueueLyricsDrafts(
        _ entries: [NativeStudioLyricsDraftEntry],
        token: NativeStudioDraftToken,
        onPersist: @escaping PersistNotification
    ) {
        enqueue(Job(
            key: "lyrics-drafts",
            token: token,
            content: .lyrics(entries),
            notification: onPersist,
            barriers: []
        ))
    }

    func loadAllProjectDrafts() async throws -> [StudioProject] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[StudioProject], Error>) in
            queue.async {
                do {
                    let directory = try self.draftsDirectory()
                    let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    var latestByProjectID: [String: (project: StudioProject, isCanonicalFile: Bool)] = [:]
                    for url in urls where url.pathExtension.lowercased() == "json" && url.lastPathComponent != "lyrics-drafts.json" {
                        let data: Data
                        do {
                            data = try Data(contentsOf: url)
                        } catch {
                            throw NativeStudioDraftIOError.projectDraftReadFailed(url.lastPathComponent, error.localizedDescription)
                        }
                        let project: StudioProject
                        do {
                            project = try JSONDecoder().decode(StudioProject.self, from: data)
                        } catch {
                            throw NativeStudioDraftIOError.projectDraftDecodeFailed(url.lastPathComponent, error.localizedDescription)
                        }
                        guard Self.isValidProjectID(project.id) else {
                            throw NativeStudioDraftIOError.invalidProjectDraftID(url.lastPathComponent)
                        }
                        let isCanonicalFile = url.lastPathComponent == Self.projectDraftFileName(id: project.id)
                        if let existing = latestByProjectID[project.id] {
                            if project.updatedAt > existing.project.updatedAt ||
                                (project.updatedAt == existing.project.updatedAt && isCanonicalFile && !existing.isCanonicalFile) {
                                latestByProjectID[project.id] = (project, isCanonicalFile)
                            }
                        } else {
                            latestByProjectID[project.id] = (project, isCanonicalFile)
                        }
                    }
                    continuation.resume(returning: latestByProjectID.values.map { $0.project })
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func loadLyricsDrafts() async throws -> [NativeStudioLyricsDraftEntry] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[NativeStudioLyricsDraftEntry], Error>) in
            queue.async {
                do {
                    let directory = try self.draftsDirectory()
                    let url = directory.appendingPathComponent("lyrics-drafts.json", isDirectory: false)
                    guard FileManager.default.fileExists(atPath: url.path) else {
                        continuation.resume(returning: [])
                        return
                    }
                    let data: Data
                    do {
                        data = try Data(contentsOf: url)
                    } catch {
                        throw NativeStudioDraftIOError.lyricsDraftReadFailed(url.lastPathComponent, error.localizedDescription)
                    }
                    let entries: [NativeStudioLyricsDraftEntry]
                    do {
                        entries = try JSONDecoder().decode([NativeStudioLyricsDraftEntry].self, from: data)
                    } catch {
                        throw NativeStudioDraftIOError.lyricsDraftDecodeFailed(url.lastPathComponent, error.localizedDescription)
                    }
                    continuation.resume(returning: entries)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func loadProject(at url: URL) async -> StudioProject? {
        await withCheckedContinuation { (continuation: CheckedContinuation<StudioProject?, Never>) in
            queue.async {
                guard let data = try? Data(contentsOf: url),
                      let project = try? JSONDecoder().decode(StudioProject.self, from: data),
                      Self.isValidProjectID(project.id) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: project)
            }
        }
    }

    func loadProjectDraft(id: String) async -> StudioProject? {
        guard Self.isValidProjectID(id) else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<StudioProject?, Never>) in
            queue.async {
                self.drain()
                do {
                    let directory = try self.draftsDirectory()
                    let canonicalURL = self.projectDraftURL(id: id, in: directory)
                    if let project = self.readProject(at: canonicalURL), project.id == id {
                        continuation.resume(returning: project)
                        return
                    }

                    let legacyURL = self.legacyProjectDraftURL(id: id, in: directory)
                    guard legacyURL != canonicalURL,
                          let legacyProject = self.readProject(at: legacyURL),
                          legacyProject.id == id else {
                        continuation.resume(returning: nil)
                        return
                    }

                    // Migrate only a legacy file whose decoded ID matches this request.
                    // A sanitized filename may belong to a different project ID.
                    do {
                        let data = try JSONEncoder().encode(legacyProject)
                        try data.write(to: canonicalURL, options: .atomic)
                        try? self.removeLegacyProjectDraftIfMatching(id: id, in: directory, canonicalURL: canonicalURL)
                    } catch {
                        // The validated legacy snapshot remains usable if migration fails.
                    }
                    continuation.resume(returning: legacyProject)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func flushPendingSynchronously() {
        if DispatchQueue.getSpecific(key: queueSpecificKey) != nil {
            drain()
        } else {
            queue.sync { drain() }
        }
    }

    private func enqueue(_ job: Job) {
        lock.lock()
        let previousSequence = latestSequenceByKey[job.key] ?? 0
        guard job.token.operationSequence > previousSequence else {
            lock.unlock()
            return
        }
        latestSequenceByKey[job.key] = job.token.operationSequence

        var replacement = job
        if let previous = pending[job.key] {
            replacement = Job(
                key: job.key,
                token: job.token,
                content: job.content,
                notification: job.notification,
                barriers: previous.barriers + job.barriers
            )
        }
        pending[job.key] = replacement

        let shouldSchedule = !drainScheduled
        if shouldSchedule { drainScheduled = true }
        lock.unlock()

        if shouldSchedule { queue.async { self.drain() } }
    }

    private func drain() {
        while true {
            lock.lock()
            let jobs = pending.values.sorted { $0.token.operationSequence < $1.token.operationSequence }
            pending.removeAll()
            if jobs.isEmpty {
                drainScheduled = false
                lock.unlock()
                return
            }
            lock.unlock()

            for job in jobs { persist(job) }
        }
    }

    private func persist(_ job: Job) {
        do {
            let directory = try draftsDirectory()
            let result: Result<NativeStudioDraftValue, Error>
            switch job.content {
            case .project(let project):
                guard Self.isValidProjectID(project.id) else { throw NativeStudioDraftIOError.invalidProjectID }
                let url = projectDraftURL(id: project.id, in: directory)
                try JSONEncoder().encode(project).write(to: url, options: .atomic)
                // The new snapshot is durable before the matching legacy path is removed.
                try? removeLegacyProjectDraftIfMatching(id: project.id, in: directory, canonicalURL: url)
                result = .success(.project(project))
            case .lyrics(let entries):
                let url = directory.appendingPathComponent("lyrics-drafts.json", isDirectory: false)
                try JSONEncoder().encode(entries).write(to: url, options: .atomic)
                result = .success(.lyrics(entries))
            case .removeProject:
                let id = job.token.projectID
                let canonicalURL = projectDraftURL(id: id, in: directory)
                if FileManager.default.fileExists(atPath: canonicalURL.path) { try FileManager.default.removeItem(at: canonicalURL) }
                if Self.isValidProjectID(id) {
                    try removeLegacyProjectDraftIfMatching(id: id, in: directory, canonicalURL: canonicalURL)
                }
                result = .success(.removed)
            }
            notify(job, result: result)
        } catch {
            notify(job, result: .failure(error))
        }
    }

    private func notify(_ job: Job, result: Result<NativeStudioDraftValue, Error>) {
        lock.lock()
        let isLatest = latestSequenceByKey[job.key] == job.token.operationSequence
        lock.unlock()

        if isLatest, let notification = job.notification {
            DispatchQueue.main.async { notification(result, job.token) }
        }
        let barrierResult = result.map { _ in () }
        for barrier in job.barriers where barrier.targetSequence <= job.token.operationSequence {
            DispatchQueue.main.async { barrier.completion(barrierResult, job.token) }
        }
    }

    private func draftsDirectory() throws -> URL {
        if let cachedDraftsDirectory { return cachedDraftsDirectory }
        let root = try AppPaths.userDataDirectory().appendingPathComponent("StudioDrafts", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        cachedDraftsDirectory = root
        return root
    }

    private func projectKey(_ id: String) -> String { "project:\(id)" }

    private func projectDraftURL(id: String, in directory: URL) -> URL {
        directory.appendingPathComponent(Self.projectDraftFileName(id: id), isDirectory: false)
    }

    private func legacyProjectDraftURL(id: String, in directory: URL) -> URL {
        directory.appendingPathComponent(Self.legacySafeFileName(id) + ".json", isDirectory: false)
    }

    private func readProject(at url: URL) -> StudioProject? {
        guard let data = try? Data(contentsOf: url),
              let project = try? JSONDecoder().decode(StudioProject.self, from: data),
              Self.isValidProjectID(project.id) else { return nil }
        return project
    }

    private func removeLegacyProjectDraftIfMatching(id: String, in directory: URL, canonicalURL: URL) throws {
        let legacyURL = legacyProjectDraftURL(id: id, in: directory)
        guard legacyURL != canonicalURL,
              let legacyProject = readProject(at: legacyURL),
              legacyProject.id == id else { return }
        if FileManager.default.fileExists(atPath: legacyURL.path) {
            try FileManager.default.removeItem(at: legacyURL)
        }
    }

    private static func projectDraftFileName(id: String) -> String {
        let digest = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return "project-\(digest).json"
    }

    private static func isValidProjectID(_ id: String) -> Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && id.count <= 512
    }

    private static func legacySafeFileName(_ value: String) -> String {
        String(value.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }.prefix(100))
    }
}

enum NativeStudioDraftIOError: Error, LocalizedError {
    case invalidProjectID
    case invalidProjectDraftID(String)
    case projectDraftReadFailed(String, String)
    case projectDraftDecodeFailed(String, String)
    case lyricsDraftReadFailed(String, String)
    case lyricsDraftDecodeFailed(String, String)

    var errorDescription: String? {
        switch self {
        case .invalidProjectID:
            return "草稿工程 ID 无效。"
        case .invalidProjectDraftID(let fileName):
            return "草稿索引文件 \(fileName) 中的工程 ID 无效。"
        case .projectDraftReadFailed(let fileName, let reason):
            return "读取草稿索引文件 \(fileName) 失败：\(reason)"
        case .projectDraftDecodeFailed(let fileName, let reason):
            return "解析草稿索引文件 \(fileName) 失败：\(reason)"
        case .lyricsDraftReadFailed(let fileName, let reason):
            return "读取歌词草稿文件 \(fileName) 失败：\(reason)"
        case .lyricsDraftDecodeFailed(let fileName, let reason):
            return "解析歌词草稿文件 \(fileName) 失败：\(reason)"
        }
    }
}
