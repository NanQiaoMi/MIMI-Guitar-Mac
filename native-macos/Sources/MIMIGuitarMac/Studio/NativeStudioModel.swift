import Combine
import Foundation
import MIMICore
import WebKit

@MainActor
final class NativeStudioModel: ObservableObject {
    static let automaticSaveIdleDelayNanoseconds: UInt64 = 450_000_000
    static let automaticSaveMaximumDelayNanoseconds: UInt64 = 1_800_000_000

    @Published var project: StudioProject?
    @Published var savedProjects: [StudioProject] = []
    @Published var draftProjects: [StudioProject] = []
    @Published var cursor = StudioCursorPosition(trackIndex: 0, barIndex: 0, beatIndex: 0, stringIndex: 1)
    @Published var selectedTrack = 0
    @Published var isDirty = false
    @Published var isPlaying = false
    @Published var isBooted = false
    let playbackPosition = StudioPlaybackPosition()
    var currentTick: Double { playbackPosition.currentTick }
    var endTick: Double { playbackPosition.endTick }
    @Published var status = "正在打开本地工坊…"
    @Published var didLoadInitialDataSuccessfully = false
    @Published var engineError: String?
    @Published var conversionWarnings: [String] = []
    @Published var lyricDraft = ""
    @Published var lyricTargetProjectID: String?
    @Published var lyricTargetTrackID: String?
    @Published var lyricExpectedRevision = 0
    @Published var lyricExpectedProjectUpdatedAt: Double?
    @Published var contentRevision = 0
    @Published var chordMode = false
    @Published var showingClearLyricsAlert = false
    @Published var shortcutQuery = ""
    @Published var shortcutCategory = "all"
    @Published var shortcutResults: [NativeStudioShortcutInfo] = []
    @Published var pendingDeleteID: String?
    @Published var showingDeleteAlert = false
    @Published var showingLeaveAlert = false
    @Published var pendingNavigationScoreID: String?
    @Published var isBusy = false
    @Published var selectedFret = 0

    let contentRoot: URL
    let personalStore: PersonalStore
    let onOpenPractice: (String) -> Void
    let onPersonalDataChanged: () -> Void
    let onStudioFileConsumed: () -> Void
    weak var webView: WKWebView?

    var personalRevision = 0
    var savedUpdatedAt: Double?
    var projectVersions: [String: Double] = [:]
    var persistedContentRevisions: [String: Int] = [:]
    let draftIO = NativeStudioDraftIO.shared
    var draftGenerationByProject: [String: UInt64] = [:]
    var latestDraftTokenByProject: [String: NativeStudioDraftToken] = [:]
    var draftIndexGeneration: UInt64 = 0
    var lyricsDraftSequence: UInt64 = 0
    var projectSaveTail: Task<Void, Never>?
    var projectSaveWorkerGeneration: UInt64 = 0
    var projectSaveQueue: [NativeStudioSaveQueueEntry] = []
    var automaticSaveFirstQueuedAt: UInt64?
    var automaticSaveLastQueuedAt: UInt64?
    var automaticSaveDebounceGeneration: UInt64 = 0
    var automaticSaveDebounceTask: Task<Void, Never>?
    var studioGeneration: UInt64 = 0
    var canvasSubmissionGeneration: UInt64 = 0
    var projectOpenRequestGeneration: UInt64 = 0
    var sourceOriginalBytes: Data?
    var sourceFileName = ""
    @Published var linkedPracticeScoreID: String?
    var undoStack: [StudioProject] = []
    var redoStack: [StudioProject] = []
    var pendingOperations: [NativeStudioPendingOperation] = []
    var applyingOperation = false
    var operationGeneration = 0
    var isPreparingForWebViewTeardown = false
    var isPreparingForProjectReplacement = false
    var pendingEditorCommandIDs = Set<UUID>()
    var discardPendingEditsForTeardown = false
    var departureDraftFlush: (id: UUID, webViewID: ObjectIdentifier?, projectID: String?, studioGeneration: UInt64, task: Task<Bool, Never>)?
    var activePreviewToken: UUID?
    var hasLoaded = false
    var pendingClone: CatalogItem?
    var pendingCloneScore: PersonalScore?
    var pendingImportURL: URL?
    var pendingProjectID: String?
    var pendingOpenProject: StudioProject?
    var lyricDrafts: [String: NativeStudioLyricsDraftEntry] = [:]

    init(contentRoot: URL, personalStore: PersonalStore, onOpenPractice: @escaping (String) -> Void, onPersonalDataChanged: @escaping () -> Void, onStudioFileConsumed: @escaping () -> Void = {}, cloneFrom: CatalogItem? = nil, cloneFromScore: PersonalScore? = nil, importURL: URL? = nil, projectID: String? = nil, openProject: StudioProject? = nil) {
        self.contentRoot = contentRoot
        self.personalStore = personalStore
        self.onOpenPractice = onOpenPractice
        self.onPersonalDataChanged = onPersonalDataChanged
        self.onStudioFileConsumed = onStudioFileConsumed
        pendingClone = cloneFrom
        pendingCloneScore = cloneFromScore
        pendingImportURL = importURL
        pendingProjectID = projectID
        pendingOpenProject = openProject
    }

    var currentTrack: StudioTrack? {
        guard let project, project.tracks.indices.contains(selectedTrack) else { return nil }
        return project.tracks[selectedTrack]
    }

    var currentBar: StudioBar? {
        guard let project, project.bars.indices.contains(cursor.barIndex) else { return nil }
        return project.bars[cursor.barIndex]
    }

    var currentBeat: StudioBeat? {
        guard let bar = currentBar, let track = currentTrack else { return nil }
        let beats = bar.trackBeats[track.id] ?? []
        return beats.indices.contains(cursor.beatIndex) ? beats[cursor.beatIndex] : nil
    }

    var activeTechniques: Set<String> {
        guard let note = currentBeat?.notes.first(where: { $0.string == cursor.stringIndex }) else { return [] }
        var active = Set<String>()
        if note.tie == true { active.insert("tie") }
        if note.hammerPull == true { active.insert("hammerPull") }
        if note.slide == true { active.insert("slide") }
        if note.bend == true { active.insert("bend") }
        if note.harmonic == true { active.insert("harmonic") }
        if note.palmMute == true { active.insert("palmMute") }
        if note.dead == true { active.insert("dead") }
        if note.vibrato == true { active.insert("vibrato") }
        return active
    }

    var lyricsTargetMatchesCurrentProject: Bool {
        guard let project, let lyricTargetProjectID else { return false }
        return project.id == lyricTargetProjectID
    }

    var lyricsTargetMatchesRevision: Bool {
        guard let project, lyricExpectedRevision == contentRevision,
              let lyricExpectedProjectUpdatedAt else { return false }
        return project.updatedAt == lyricExpectedProjectUpdatedAt
    }

    var lyricWordCount: Int {
        let range = NSRange(lyricDraft.startIndex..<lyricDraft.endIndex, in: lyricDraft)
        let expression = try? NSRegularExpression(pattern: "[\\u4e00-\\u9fa5]|[a-zA-Z0-9'’]+")
        return expression?.numberOfMatches(in: lyricDraft, range: range) ?? 0
    }

    var lyricAvailablePositions: Int {
        guard let project, let trackID = lyricTargetTrackID else { return 0 }
        return project.bars.flatMap { $0.trackBeats[trackID] ?? [] }
            .filter { !$0.isRest && !$0.notes.isEmpty }.count
    }

    var lyricExistingCount: Int {
        guard let project, let trackID = lyricTargetTrackID else { return 0 }
        return project.bars.flatMap { $0.trackBeats[trackID] ?? [] }
            .filter { !($0.lyrics ?? "").isEmpty }.count
    }

    func openPractice(_ id: String) { onOpenPractice(id) }
}
