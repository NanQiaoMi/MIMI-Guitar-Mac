import Combine
import Foundation
import MIMICore
import SwiftUI
import WebKit

@MainActor
final class NativePlayerModel: ObservableObject {
    @Published var item: CatalogItem?
    @Published var personalScore: PersonalScore?
    @Published var mode: NativePlayerMode
    @Published var webViewIdentity = UUID()
    @Published var source: NativePlayerSource?
    @Published var sourceError: String?
    @Published var playerRootError: String?
    @Published var playerError: String?
    @Published var webContentRecoveryRequired = false
    @Published var statusMessage = "等待本地谱面引擎…"
    @Published var isLoading = false
    @Published var isLoadingSound = false
    @Published var soundProgress: Double?
    @Published var scoreReady = false
    @Published var audioReady = false
    @Published var isPlaying = false
    @Published var tempo: Double
    @Published var sourceTempo: Double
    @Published var zoom = 1.0
    var currentTime: Double = 0
    var endTime: Double = 0
    @Published var metadataTitle: String
    @Published var metadataArtist: String
    @Published var metadataAlbum = ""
    @Published var metadataKey = ""
    @Published var metadataTuning = ""
    var seekRatio: Double = 0
    var currentTick: Double = 0
    @Published var scoreEndTick = 0
    @Published var currentBar = 0
    @Published var currentBeat = 0
    @Published var currentBeatEndTick = 0
    var currentTickIsSeek = false
    @Published var currentBeatNotes: [NativeFretNote] = []
    @Published var currentBeatChord = ""
    @Published var playedBeatSequence = 0
    @Published var currentPage = 1
    @Published var pageCount = 1
    @Published var barCount = 1
    @Published var manuscriptMessage = ""
    @Published var tracks: [NativePlayerTrack] = []
    @Published var gmInstruments: [NativeGMInstrument] = []
    @Published var displayMode = "mixed"
    @Published var numberTab = true
    @Published var chordMode = "diagram"
    @Published var showFretboard = false
    @Published var capo = 0
    @Published var useSourceCapo = true
    @Published var transpose = 0
    @Published var metronome = false
    @Published var countIn = false
    @Published var loopRange: PracticeTickRange?
    @Published var loopPointA: (tick: Int, beatEndTick: Int)?
    @Published var loopDetails: NativePlayerLoopDetails?
    @Published var loopPointADetails: NativePlayerPointADetails?
    @Published var loopToastMessage: String?
    var loopToastTask: Task<Void, Never>?
    @Published var practiceItem: PracticeItem?
    @Published var practiceFragments: [PracticeFragment] = []
    @Published var practiceSessions: [PracticeSession] = []
    @Published var activePracticeSession: PracticeSession?
    @Published var resume: PlayerResume?
    @Published var outdatedResume: PlayerResume?
    @Published var practiceNoteDraft = ""
    @Published var saveError: String?
    @Published var practiceOperationError: String?
    @Published var practiceSpeedPlan: PracticeSpeedPlan?
    @Published var loopLapCount = 0
    @Published var practiceDataReady = false
    @Published var practiceJoined = false
    @Published var practiceBusy = false
    @Published var appIsActive = true
    @Published var nativeViewVisible = false
    @Published var audioFocusOwned = false
    @Published var resumeWritePending = false

    let contentRoot: URL
    let personalStore: PersonalStore
    let onPersonalDataChanged: @MainActor () -> Void
    let positionState = NativePlayerPositionState()

    var playbackPositionChanges: AnyPublisher<Void, Never> {
        positionState.playbackPositionChanges
    }
    let importedFileURL: URL?
    var selectedImportedURL: URL?
    var currentLoadID: String?
    var playerPageReady = false
    var pageViewportWidth: Double?
    var motionPreference = "full"
    var fretboardPreviewToken = UUID()
    var readinessTimeout: DispatchWorkItem?
    var practiceTimer: Timer?
    var practiceSliceStartUptime: TimeInterval?
    var practiceSliceStartWallMs: Double?
    var practiceSliceSequence = 0
    var practiceEpoch = UUID().uuidString
    var practiceGeneration = 0
    var lastResumeCheckpointUptime: TimeInterval?
    var lastSeenLapID = ""
    var scoreRevision = ""
    var scoreIdentity = ""
    var scoreSource: String = "catalog"
    var expectedNoteAtEdit: String?
    var practiceSpeedStart: Double = 60
    var practiceSpeedTarget: Double = 90
    var practiceSpeedStep: Double = 5
    var practiceLapsPerLevel: Int = 3
    var playbackSpeedRatio = 1.0
    var pendingSeek: (targetTick: Double, targetTimeMs: Double, requestedAtUptime: TimeInterval)?
    var positionFence: (timeMs: Double, tick: Double?, expiresAtUptime: TimeInterval, isPlaying: Bool)?
    var pendingTempoRequest: (targetBpm: Double, speedRatio: Double, requestedAtUptime: TimeInterval)?
    var tempoPositionFence: (speedRatio: Double, tick: Double?, expiresAtUptime: TimeInterval, isPlaying: Bool)?
    var rejectedTempoAnchor: (timeMs: Double?, durationMs: Double?, speedRatio: Double, tick: Double?, receivedAtUptime: TimeInterval)?
    var didReceiveInitialSourceTempo = false
    var hasExplicitTempoSelection = false
    var pendingAuditionPlay = false
    var onReady: (() -> Void)?
    static let maxWebContentRecoveryAttempts = 2
    var webContentCrashRetryCount = 0
    var webContentRecoveryTask: Task<Void, Never>?
    var resumeDirty = false
    var lastResumeWriteUptime: TimeInterval?
    var lastTrackMixWriteUptime: TimeInterval?
    var lastTrackMixSignature: [String] = []
    var pendingResumeValue: PlayerResume?
    var resumeWriteGeneration: UInt64 = 0
    var pendingResumeSubmission: (value: PlayerResume, generation: UInt64)?
    var resumePersistTask: Task<Void, Never>?
    var lastSaveRetry: (() -> Void)?
    weak var webView: WKWebView?

    init(
        item: CatalogItem?,
        personalScore: PersonalScore?,
        contentRoot: URL,
        personalStore: PersonalStore,
        importedFileURL: URL?,
        mode: NativePlayerMode,
        onPersonalDataChanged: @escaping @MainActor () -> Void = {}
    ) {
        self.item = item
        self.personalScore = personalScore
        self.mode = mode
        self.contentRoot = contentRoot
        self.personalStore = personalStore
        self.onPersonalDataChanged = onPersonalDataChanged
        self.importedFileURL = importedFileURL
        selectedImportedURL = importedFileURL
        let initialTempo = Double(item?.bpm ?? 80)
        tempo = min(300, max(20, initialTempo))
        sourceTempo = initialTempo > 0 ? initialTempo : 80
        metadataTitle = personalScore?.title ?? item?.title ?? ""
        metadataArtist = personalScore?.artist ?? item?.artist ?? ""
        if PlayerBundleAssets.rootURL() == nil {
            playerRootError = "未找到应用自带的 Resources/Player 文件。请从打包后的 MIMI Guitar.app 启动。"
        }
        if let personalScore {
            loadPersonalScore(personalScore)
        } else if let item {
            open(item: item, autoplay: false)
        } else if let importedFileURL {
            do {
                source = try Self.resolveImportedSource(importedFileURL)
                scoreIdentity = "import:\(source?.url.lastPathComponent ?? UUID().uuidString)"
                scoreSource = "private"
                computeRevision(for: source!)
            } catch { sourceError = error.localizedDescription }
        }
        if PlayerBundleAssets.rootURL() == nil { statusMessage = "未找到本地播放器资源" }
        NativePlayerTerminationCoordinator.shared.register(self)
    }

    /// 曲目类别：播放器用它选择原谱音源（guitar / ukulele / bass）。
    /// 个人谱优先取自身 category，曲库谱取 CatalogItem.category，其余按 guitar 处理。
    var scoreCategory: String {
        for raw in [item?.category, personalScore?.category] {
            let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["guitar", "ukulele", "bass"].contains(value) { return value }
        }
        return "guitar"
    }
    var isXhe: Bool { source?.kind == .xhe }
    var isScoreSource: Bool {
        source?.kind == .ibe || source?.kind == .guitarPro || source?.kind == .musicXML
    }
    var activeCapo: Int { useSourceCapo ? (primaryTrack?.sourceCapo ?? 0) : capo }
    var primaryTrack: NativePlayerTrack? { tracks.first(where: { !$0.percussion && !$0.tuning.isEmpty }) ?? tracks.first }
    var displayKey: String {
        if let key = item?.key, !key.isEmpty { return key }
        let keys = ["C", "G", "D", "A", "E", "B", "F♯", "C♯", "F", "B♭", "E♭", "A♭", "D♭", "G♭", "C♭"]
        if let signature = Int(metadataKey), (-7...7).contains(signature) { return signature >= 0 ? keys[signature] : keys[7 + abs(signature)] }
        return "C"
    }
    var manuscriptScreenshotURL: URL? {
        guard let reference = item?.screenshotURL, !reference.isEmpty else { return nil }
        return try? AppPaths.resolve(reference: reference, contentRoot: contentRoot)
    }
    var canPlay: Bool { isScoreSource && scoreReady && audioReady && playerError == nil }
    var canSeek: Bool { canPlay && scoreEndTick > 0 }
    var playDisabledReason: String {
        if let playerError { return "无法播放：\(playerError)" }
        if isXhe { return "文本和弦谱不含可播放音轨。" }
        if !isScoreSource { return "当前曲谱格式没有本地数字播放能力。" }
        if !scoreReady { return scoreAvailabilityReason }
        if !audioReady { return "曲谱已载入，等待本地音源加载完成。" }
        return "当前播放功能暂不可用。"
    }
    var scoreAvailabilityReason: String {
        if let sourceError { return sourceError }
        if let playerError { return playerError }
        if isXhe { return "XHE 是文本和弦谱，不提供电子谱面、音轨和实时指板设置。" }
        if source == nil { return isLoading ? statusMessage : "曲谱来源尚未载入。" }
        return isLoading ? statusMessage : "曲谱渲染引擎尚未就绪。"
    }
    var practiceAvailabilityReason: String {
        if isTemporaryLocalImport { return "临时导入的文件不会自动加入个人练习记录。" }
        if !canPlay { return playDisabledReason }
        if scoreRevision.count != 64 { return "本地曲谱校验尚未完成。" }
        return "该曲谱尚未加入练习资料。"
    }
    var exportAvailabilityReason: String {
        if let sourceError { return sourceError }
        if source == nil { return "曲谱来源尚未载入。" }
        if isXhe { return "XHE 可保存原件或打印；文本和弦谱不支持 PDF 或谱面长图导出。" }
        if let playerError { return playerError }
        if !scoreReady { return isLoading ? statusMessage : "等待完整谱面渲染完成。" }
        return "当前导出功能不可用。"
    }
    var isTemporaryLocalImport: Bool { selectedImportedURL != nil && personalScore == nil && item == nil }
    var canJoinPractice: Bool {
        canPlay && scoreRevision.count == 64 && !isTemporaryLocalImport && (personalScore != nil || item != nil)
    }
    var canExport: Bool {
        source != nil && (scoreReady || (isXhe && !isLoading && sourceError == nil && playerError == nil))
    }
    var canExportRenderedScore: Bool { canExport && !isXhe }
    var tempoRange: ClosedRange<Double> {
        let low = min(300, max(20, sourceTempo * 0.125))
        let high = min(300, max(20, sourceTempo * 8))
        return low...max(low, high)
    }

    var playbackClock: String {
        guard endTime > 0 else { return "0:00 / 0:00" }
        return "\(Self.clock(currentTime)) / \(Self.clock(endTime))"
    }

    private static func clock(_ milliseconds: Double) -> String {
        let totalSeconds = max(0, Int(milliseconds / 1000))
        return "\(totalSeconds / 60):\(String(format: "%02d", totalSeconds % 60))"
    }
}
