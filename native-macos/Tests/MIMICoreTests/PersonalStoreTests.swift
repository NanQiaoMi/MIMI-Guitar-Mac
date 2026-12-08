import Foundation
import XCTest
@testable import MIMICore

final class PersonalStoreTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mimi-core-personal-store-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory, FileManager.default.fileExists(atPath: tempDirectory.path) {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        tempDirectory = nil
        try super.tearDownWithError()
    }

    func testInitInTempDirAndSaveLoadSnapshot() async throws {
        let store = try PersonalStore(directory: tempDirectory)

        let initial = try await store.snapshot()
        XCTAssertEqual(initial.schemaVersion, 2)
        XCTAssertEqual(initial.revision, 0)
        XCTAssertTrue(initial.scores.isEmpty)
        XCTAssertTrue(initial.favorites.isEmpty)

        var draft = initial
        let score = PersonalScore(
            id: "catalog:song-001",
            source: "catalog",
            sourceId: "song-001",
            revision: "rev-1",
            title: "晴天",
            artist: "周杰伦",
            category: "guitar",
            format: "ibe",
            scoreUrl: "/storage/scores/song-001.ibe",
            createdAt: 1_700_000_000_000,
            updatedAt: 1_700_000_000_000
        )
        draft.scores = [score]
        draft.favorites = [score.id]
        draft.practiceItems = [
            PracticeItem(scoreId: score.id, status: .practicing, note: "Focus on intro", order: 0, updatedAt: 1_700_000_001_000)
        ]
        draft.settings = [
            "theme": .string("paper"),
            "metronomeEnabled": .bool(true),
            "defaultTempoScale": .number(0.85),
        ]

        let saved = try await store.commit(draft, expectedRevision: 0)
        XCTAssertEqual(saved.revision, 1)
        XCTAssertEqual(saved.scores, [score])
        XCTAssertEqual(saved.favorites, [score.id])
        XCTAssertEqual(saved.practiceItems.count, 1)
        XCTAssertEqual(saved.settings["theme"], .string("paper"))

        // Re-open SQLite database from disk to verify persistence without catalog.sqlite.
        let reopened = try PersonalStore(directory: tempDirectory)
        let loaded = try await reopened.snapshot()
        XCTAssertEqual(loaded.revision, 1)
        XCTAssertEqual(loaded.scores, [score])
        XCTAssertEqual(loaded.favorites, [score.id])
        XCTAssertEqual(loaded.practiceItems.first?.note, "Focus on intro")
        XCTAssertEqual(loaded.settings["defaultTempoScale"], .number(0.85))
    }

    func testRevisionCASConflictRejection() async throws {
        let store = try PersonalStore(directory: tempDirectory)

        var first = try await store.snapshot()
        first.settings["step"] = .number(1)
        let committed = try await store.commit(first, expectedRevision: 0)
        XCTAssertEqual(committed.revision, 1)

        var stale = first
        stale.settings["step"] = .number(2)

        do {
            _ = try await store.commit(stale, expectedRevision: 0)
            XCTFail("Expected revisionConflict when committing with stale expectedRevision")
        } catch let error as PersonalStoreError {
            guard case .revisionConflict(let expected, let actual) = error else {
                return XCTFail("Expected .revisionConflict, got \(error)")
            }
            XCTAssertEqual(expected, 0)
            XCTAssertEqual(actual, 1)
        }

        // Also verify implicit CAS via data.revision when expectedRevision is omitted.
        do {
            _ = try await store.commit(stale)
            XCTFail("Expected revisionConflict when data.revision is stale")
        } catch let error as PersonalStoreError {
            guard case .revisionConflict(let expected, let actual) = error else {
                return XCTFail("Expected .revisionConflict, got \(error)")
            }
            XCTAssertEqual(expected, 0)
            XCTAssertEqual(actual, 1)
        }

        let current = try await store.snapshot()
        XCTAssertEqual(current.revision, 1)
        XCTAssertEqual(current.settings["step"], .number(1))
    }

    func testAssetSHA256VerificationAndRetrieval() async throws {
        let store = try PersonalStore(directory: tempDirectory)

        let payload = Data("MIMI-TEST-SCORE-BYTES-001".utf8)
        let validHash = PersonalStore.sha256(payload)
        let wrongHash = PersonalStore.sha256(Data("DIFFERENT-CONTENT".utf8))

        // 1. Mismatched SHA-256 must fail with .assetIntegrity before mutating revision.
        var badDraft = try await store.snapshot()
        badDraft.scores = [
            PersonalScore(
                id: "private:bad-asset",
                source: "private",
                sourceId: "private:bad-asset",
                revision: wrongHash,
                title: "Bad Asset",
                artist: "Tester",
                category: "guitar",
                format: "gp",
                assetId: wrongHash,
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_000_000
            )
        ]
        do {
            _ = try await store.commit(
                badDraft,
                assets: [PersonalAsset(id: wrongHash, bytes: payload, mimeType: "application/octet-stream")],
                expectedRevision: 0
            )
            XCTFail("Expected .assetIntegrity error for SHA-256 mismatch")
        } catch let error as PersonalStoreError {
            guard case .assetIntegrity = error else {
                return XCTFail("Expected .assetIntegrity, got \(error)")
            }
        }
        let afterFailedRevision = try await store.snapshot().revision
        XCTAssertEqual(afterFailedRevision, 0)

        // 2. Missing referenced asset must fail with .assetMissing.
        var missingAssetDraft = try await store.snapshot()
        missingAssetDraft.scores = [
            PersonalScore(
                id: "private:missing-asset",
                source: "private",
                sourceId: "private:missing-asset",
                revision: validHash,
                title: "Missing Asset",
                artist: "Tester",
                category: "guitar",
                format: "gp",
                assetId: validHash,
                createdAt: 1_700_000_000_000,
                updatedAt: 1_700_000_000_000
            )
        ]
        do {
            _ = try await store.commit(missingAssetDraft, assets: [], expectedRevision: 0)
            XCTFail("Expected .assetMissing when referenced asset is not provided")
        } catch let error as PersonalStoreError {
            guard case .assetMissing(let missingID) = error else {
                return XCTFail("Expected .assetMissing, got \(error)")
            }
            XCTAssertEqual(missingID, validHash)
        }

        // 3. Matching SHA-256 asset succeeds and can be read back identically.
        let validAsset = PersonalAsset(id: validHash, bytes: payload, mimeType: "application/octet-stream")
        let saved = try await store.commit(missingAssetDraft, assets: [validAsset], expectedRevision: 0)
        XCTAssertEqual(saved.revision, 1)

        let storedAsset = try await store.asset(id: validHash)
        XCTAssertEqual(storedAsset, validAsset)

        let metadata = try await store.assetMetadata(ids: [validHash])
        XCTAssertEqual(metadata, [PersonalAssetMetadata(id: validHash, size: payload.count, mimeType: "application/octet-stream")])
    }

    func testImportScorePersistsVerifiedOriginalAndPlayableAssets() async throws {
        let store = try PersonalStore(directory: tempDirectory)
        let originalBytes = Data("GP5-ORIGINAL-PAYLOAD".utf8)
        let playableBytes = Data("IBE-PLAYABLE-PAYLOAD".utf8)

        let imported = try await store.importScore(
            originalFileName: "etude.gp5",
            originalBytes: originalBytes,
            playableBytes: playableBytes,
            title: "Etude No. 1",
            artist: "Test Composer",
            category: "guitar",
            format: "gp5",
            expectedRevision: 0
        )

        XCTAssertEqual(imported.source, "private")
        XCTAssertEqual(imported.assetId, PersonalStore.sha256(playableBytes))
        XCTAssertEqual(imported.originalAssetId, PersonalStore.sha256(originalBytes))

        let snap = try await store.snapshot()
        XCTAssertEqual(snap.revision, 1)
        XCTAssertEqual(snap.scores.count, 1)
        XCTAssertEqual(snap.originals.count, 1)

        let loadedOriginal = try await store.asset(id: PersonalStore.sha256(originalBytes))
        let loadedPlayable = try await store.asset(id: PersonalStore.sha256(playableBytes))
        XCTAssertEqual(loadedOriginal?.bytes, originalBytes)
        XCTAssertEqual(loadedPlayable?.bytes, playableBytes)
    }
}
