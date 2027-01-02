import Foundation
import MIMICore

struct NativeStudioLyricsDraftEntry: Codable {
    var projectID: String
    var trackID: String
    var text: String
    var expectedRevision: Int
    var expectedProjectUpdatedAt: Double?
    var updatedAt: Double
}

struct NativeStudioCursorAdvance {
    let projectID: String
    let operationGeneration: Int
    let origin: StudioCursorPosition
    let targetBarIndex: Int
}

struct NativeStudioPendingOperation {
    let operation: String
    let arguments: [String: Any]
    let cursorAdvance: NativeStudioCursorAdvance?
}

struct NativeStudioProjectSaveRequest {
    let project: StudioProject
    let revision: Int
    let manual: Bool
    let generation: UInt64
}

enum NativeStudioSaveQueueEntry {
    case project(NativeStudioProjectSaveRequest, deferred: Bool)
    case operation(@MainActor () async -> Void)
}

struct NativeStudioDraftToken: Equatable {
    let projectID: String
    let generation: UInt64
    let contentRevision: Int
    let operationSequence: UInt64
}

@MainActor
final class NativeStudioAsyncGate<Value> {
    private var continuation: CheckedContinuation<Value, Never>?
    var timeoutTask: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: Value) {
        guard let continuation else { return }
        self.continuation = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        continuation.resume(returning: value)
    }
}

enum NativeStudioWaitError: LocalizedError {
    case timedOut
    case javascriptTimedOut

    var errorDescription: String? {
        switch self {
        case .timedOut: return "等待本地草稿写入超时。"
        case .javascriptTimedOut: return "工坊引擎未及时返回导出结果。"
        }
    }
}

enum NativeStudioDraftValue {
    case project(StudioProject)
    case lyrics([NativeStudioLyricsDraftEntry])
    case removed
}

struct NativeStudioShortcutInfo: Codable, Identifiable {
    let key: String
    let desc: String
    let category: String
    let keyCombos: [String]?
    let searchTerms: String?
    var id: String { key }
}

enum StudioBridgeError: Error, LocalizedError {
    case notReady
    case invalidProject
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .notReady: return "工坊渲染页面尚未准备好。"
        case .invalidProject: return "无法序列化当前工坊工程。"
        case .exportFailed(let message): return message
        }
    }
}
