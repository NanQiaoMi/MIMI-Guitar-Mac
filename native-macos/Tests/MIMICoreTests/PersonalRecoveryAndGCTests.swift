import Foundation
import SQLite3
import XCTest
@testable import MIMICore

final class PersonalRecoveryAndGCTests: XCTestCase {
    // MARK: - Helpers

    private func makeTemporaryDirectory(label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mimi-personal-tests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func executeSQLite(at dbURL: URL, sql: String) throws {
        var db: OpaquePointer?
        let openCode = sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE, nil)
        guard openCode == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 failed (\(openCode))"
            if let db { sqlite3_close(db) }
            XCTFail("Failed to open SQLite for test fixture: \(msg)")
            throw PersonalStoreError.storage(msg)
        }
        defer { sqlite3_close(db) }

        var errMsg: UnsafeMutablePointer<CChar>?
        let execCode = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if execCode != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "sqlite3_exec failed (\(execCode))"
            sqlite3_free(errMsg)
            XCTFail("Failed to execute SQLite fixture statement: \(msg)")
            throw PersonalStoreError.storage(msg)
        }
    }

    private func makeValidStudioProject(
        id: String,
        title: String,
        source: StudioSource?,
        timestamp: Double
    ) -> StudioProject {
        let trackID = "track-1"
        let track = StudioTrack(
            id: trackID,
            name: "Acoustic Guitar",
            program: 25,
            tuning: [64, 59, 55, 50, 45, 40],
            tuningName: "Standard"
        )
        let beat = StudioBeat(
            id: "beat-1",
            duration: 4,
            isRest: false,
            notes: [StudioNote(string: 1, fret: 0)]
        )
        let bar = StudioBar(
            id: "bar-1",
            index: 0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            trackBeats: [trackID: [beat]]
        )
        return StudioProject(
            schemaVersion: 1,
            id: id,
            title: title,
            artist: "Test Artist",
            key: "C",
            initialTempo: 120,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            tracks: [track],
            bars: [bar],
            source: source,
            createdAt: timestamp,
            updatedAt: timestamp
        )
    }

    // MARK: - NATIVE-01: Corrupt DB / JSON detection & quarantine

    func testCorruptBinarySQLiteTriggersCorruptedDatabaseError() throws {
        let dir = try makeTemporaryDirectory(label: "corrupt-binary")
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = PersonalStore.databaseURL(in: dir)
        try Data("this is not a valid sqlite database header or btree".utf8).write(to: dbURL, options: .atomic)

        do {
            _ = try PersonalStore(directory: dir)
            XCTFail("Expected PersonalStoreError.corruptedDatabase for corrupt binary SQLite file")
        } catch let error as PersonalStoreError {
            guard case .corruptedDatabase(let path, let reason) = error else {
                XCTFail("Expected .corruptedDatabase, got \(error)")
                return
            }
            XCTAssertEqual(path, dbURL.path)
            XCTAssertFalse(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    func testTruncatedAndInvalidPersonalStateJSONTriggersCorruptedDatabaseError() async throws {
        let dir = try makeTemporaryDirectory(label: "corrupt-json")
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbURL = PersonalStore.databaseURL(in: dir)
        do {
            let store = try PersonalStore(directory: dir)
            _ = try await store.importScore(
                originalFileName: "song.gp",
                originalBytes: Data("gp-original-bytes".utf8),
                title: "Seed Score",
                format: "gp"
            )
        }

        // Case 1: Truncated JSON in personal_state.data_json
        try executeSQLite(
            at: dbURL,
            sql: #"UPDATE personal_state SET data_json = '{"schemaVersion":2,"revision":' WHERE key = 'current';"#
        )

        do {
            _ = try PersonalStore(directory: dir)
            XCTFail("Expected PersonalStoreError.corruptedDatabase for truncated data_json")
        } catch let error as PersonalStoreError {
            guard case .corruptedDatabase(let path, let reason) = error else {
                XCTFail("Expected .corruptedDatabase for truncated JSON, got \(error)")
                return
            }
            XCTAssertEqual(path, dbURL.path)
            XCTAssertFalse(reason.isEmpty)
        }

        // Case 2: Syntactically valid JSON with invalid schema/validation data
        try executeSQLite(
            at: dbURL,
            sql: #"UPDATE personal_state SET data_json = '{"schemaVersion":99,"revision":-5,"scores":[],"favorites":[],"practiceItems":[],"practiceFragments":[],"resumes":[],"sessions":[],"projects":[],"originals":[],"history":[],"settings":{},"migrationCompleted":true}' WHERE key = 'current';"#
        )

        do {
            _ = try PersonalStore(directory: dir)
            XCTFail("Expected PersonalStoreError.corruptedDatabase for schema-invalid data_json")
        } catch let error as PersonalStoreError {
            guard case .corruptedDatabase(let path, let reason) = error else {
                XCTFail("Expected .corruptedDatabase for invalid schema JSON, got \(error)")
                return
            }
            XCTAssertEqual(path, dbURL.path)
            XCTAssertFalse(reason.isEmpty)
        }
    }

    func testQuarantineAndResetDatabasePreservesSidecarsHandlesCollisionsAndReturnsWorkingStore() async throws {
        let dir = try makeTemporaryDirectory(label: "quarantine")
        defer { try? FileManager.default.removeItem(at: dir) }

        let fm = FileManager.default
        let dbURL = PersonalStore.databaseURL(in: dir)
        let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
        let shmURL = URL(fileURLWithPath: dbURL.path + "-shm")

        let corruptMain1 = Data("corrupt-main-payload-1".utf8)
        let corruptWal1 = Data("corrupt-wal-payload-1".utf8)
        let corruptShm1 = Data("corrupt-shm-payload-1".utf8)
        try corruptMain1.write(to: dbURL, options: .atomic)
        try corruptWal1.write(to: walURL, options: .atomic)
        try corruptShm1.write(to: shmURL, options: .atomic)

        // 2025-01-01T00:00:00Z -> 20250101-000000
        let fixedDate = Date(timeIntervalSince1970: 1_735_689_600)

        let firstResult = try PersonalStore.quarantineAndResetDatabase(at: dbURL, now: fixedDate)
        XCTAssertEqual(firstResult.quarantinedDatabaseURL?.lastPathComponent, "personal.corrupt-20250101-000000.sqlite")
        XCTAssertEqual(
            Set(firstResult.quarantinedFiles.map(\.lastPathComponent)),
            Set([
                "personal.corrupt-20250101-000000.sqlite",
                "personal.corrupt-20250101-000000.sqlite-wal",
                "personal.corrupt-20250101-000000.sqlite-shm",
            ])
        )

        let quarantinedMain1 = dir.appendingPathComponent("personal.corrupt-20250101-000000.sqlite")
        let quarantinedWal1 = dir.appendingPathComponent("personal.corrupt-20250101-000000.sqlite-wal")
        let quarantinedShm1 = dir.appendingPathComponent("personal.corrupt-20250101-000000.sqlite-shm")
        XCTAssertEqual(try Data(contentsOf: quarantinedMain1), corruptMain1)
        XCTAssertEqual(try Data(contentsOf: quarantinedWal1), corruptWal1)
        XCTAssertEqual(try Data(contentsOf: quarantinedShm1), corruptShm1)

        // Fresh store returned by quarantine must be operational
        let freshSnapshot1 = try await firstResult.store.snapshot()
        XCTAssertEqual(freshSnapshot1.revision, 0)
        _ = try await firstResult.store.importScore(
            originalFileName: "fresh.gp",
            originalBytes: Data("fresh-score-bytes".utf8),
            title: "Fresh Score",
            format: "gp"
        )
        let afterWrite1 = try await firstResult.store.snapshot()
        XCTAssertEqual(afterWrite1.revision, 1)
        XCTAssertEqual(afterWrite1.scores.count, 1)

        // Simulate a second corruption at the exact same timestamp -> must use -2 suffix without overwriting
        let corruptMain2 = Data("corrupt-main-payload-2-different".utf8)
        let corruptWal2 = Data("corrupt-wal-payload-2-different".utf8)
        let corruptShm2 = Data("corrupt-shm-payload-2-different".utf8)
        try corruptMain2.write(to: dbURL, options: .atomic)
        try corruptWal2.write(to: walURL, options: .atomic)
        try corruptShm2.write(to: shmURL, options: .atomic)

        let secondResult = try PersonalStore.quarantineAndResetDatabase(at: dbURL, now: fixedDate)
        XCTAssertEqual(secondResult.quarantinedDatabaseURL?.lastPathComponent, "personal.corrupt-20250101-000000-2.sqlite")
        XCTAssertEqual(
            Set(secondResult.quarantinedFiles.map(\.lastPathComponent)),
            Set([
                "personal.corrupt-20250101-000000-2.sqlite",
                "personal.corrupt-20250101-000000-2.sqlite-wal",
                "personal.corrupt-20250101-000000-2.sqlite-shm",
            ])
        )

        // First quarantine files remain untouched
        XCTAssertEqual(try Data(contentsOf: quarantinedMain1), corruptMain1)
        XCTAssertEqual(try Data(contentsOf: quarantinedWal1), corruptWal1)
        XCTAssertEqual(try Data(contentsOf: quarantinedShm1), corruptShm1)

        // Second quarantine files preserve second corrupt payload
        let quarantinedMain2 = dir.appendingPathComponent("personal.corrupt-20250101-000000-2.sqlite")
        let quarantinedWal2 = dir.appendingPathComponent("personal.corrupt-20250101-000000-2.sqlite-wal")
        let quarantinedShm2 = dir.appendingPathComponent("personal.corrupt-20250101-000000-2.sqlite-shm")
        XCTAssertTrue(fm.fileExists(atPath: quarantinedMain2.path))
        XCTAssertEqual(try Data(contentsOf: quarantinedMain2), corruptMain2)
        XCTAssertEqual(try Data(contentsOf: quarantinedWal2), corruptWal2)
        XCTAssertEqual(try Data(contentsOf: quarantinedShm2), corruptShm2)

        // Second fresh store is operational
        let freshSnapshot2 = try await secondResult.store.snapshot()
        XCTAssertEqual(freshSnapshot2.revision, 0)
        XCTAssertTrue(freshSnapshot2.scores.isEmpty)
    }

    // MARK: - NATIVE-02: Orphan original & BLOB GC

    func testDeletingPrivateScoreWithExclusiveOriginalAndSessionReclaimsAssetAndExcludesFromBackups() async throws {
        let dir = try makeTemporaryDirectory(label: "gc-exclusive")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try PersonalStore(directory: dir)
        let originalBytes = Data("exclusive-original-gp-file-bytes".utf8)
        let playableBytes = Data("exclusive-playable-ibe-file-bytes".utf8)
        let score = try await store.importScore(
            originalFileName: "exclusive.gp",
            originalBytes: originalBytes,
            playableBytes: playableBytes,
            title: "Exclusive Song",
            format: "gp"
        )
        let originalAssetID = try XCTUnwrap(score.originalAssetId)
        let playableAssetID = try XCTUnwrap(score.assetId)
        XCTAssertNotEqual(originalAssetID, playableAssetID)

        // Attach a PracticeSession referencing this private score
        var dataWithSession = try await store.snapshot()
        XCTAssertEqual(dataWithSession.originals.count, 1)
        let now = Date().timeIntervalSince1970 * 1_000
        let session = PracticeSession(
            id: "session-\(UUID().uuidString.lowercased())",
            scoreId: score.id,
            scoreRevision: score.revision,
            state: "completed",
            startedAt: now - 10_000,
            updatedAt: now,
            endedAt: now,
            slices: [
                PracticeSlice(id: "slice-1", sequence: 1, epoch: "epoch-1", startedAt: now - 10_000, durationMs: 5_000),
            ]
        )
        dataWithSession.sessions.append(session)
        let committed = try await store.commit(dataWithSession, expectedRevision: dataWithSession.revision)
        XCTAssertEqual(committed.sessions.count, 1)

        // Verify assets exist before deletion
        let originalBeforeDelete = try await store.asset(id: originalAssetID)
        let playableBeforeDelete = try await store.asset(id: playableAssetID)
        let metadataBeforeDelete = try await store.assetMetadata(ids: [originalAssetID, playableAssetID])
        XCTAssertNotNil(originalBeforeDelete)
        XCTAssertNotNil(playableBeforeDelete)
        XCTAssertEqual(metadataBeforeDelete.count, 2)

        // Delete the private score
        let afterDelete = try await store.deletePrivateScore(id: score.id)
        XCTAssertTrue(afterDelete.scores.isEmpty)
        XCTAssertTrue(afterDelete.sessions.isEmpty)
        XCTAssertTrue(afterDelete.originals.isEmpty)

        // Both assets and asset_metadata rows must be reclaimed in the same transaction
        let originalAfterDelete = try await store.asset(id: originalAssetID)
        let playableAfterDelete = try await store.asset(id: playableAssetID)
        let metadataAfterDelete = try await store.assetMetadata(ids: [originalAssetID, playableAssetID])
        XCTAssertNil(originalAfterDelete)
        XCTAssertNil(playableAfterDelete)
        XCTAssertTrue(metadataAfterDelete.isEmpty)

        // Subsequent BackupCoordinator.exportV1() and exportV2() must exclude deleted assets
        let coordinator = BackupCoordinator(store: store)
        let v1Bytes = try await coordinator.exportV1()
        let v1Preview = try await coordinator.previewV1(v1Bytes)
        XCTAssertTrue(v1Preview.manifest.assets.isEmpty)
        XCTAssertTrue(v1Preview.assets.isEmpty)
        XCTAssertTrue(v1Preview.data.originals.isEmpty)
        XCTAssertTrue(v1Preview.data.sessions.isEmpty)

        let v2Dir = dir.appendingPathComponent("v2-export", isDirectory: true)
        let v2Export = try await coordinator.exportV2(to: v2Dir)
        XCTAssertTrue(v2Export.manifest.assets.isEmpty)
        XCTAssertTrue(v2Export.volumeURLs.isEmpty)
        XCTAssertTrue(v2Export.manifest.data.originals.isEmpty)
        XCTAssertTrue(v2Export.manifest.data.sessions.isEmpty)
    }

    func testDeletingScoresSharingOriginalAssetPreservesUntilLastReferenceRemoved() async throws {
        let dir = try makeTemporaryDirectory(label: "gc-shared-original")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try PersonalStore(directory: dir)
        let sharedOriginalBytes = Data("shared-original-source-bytes".utf8)
        let playableBytesA = Data("playable-bytes-for-score-A".utf8)
        let playableBytesB = Data("playable-bytes-for-score-B".utf8)

        let scoreA = try await store.importScore(
            originalFileName: "shared.gp",
            originalBytes: sharedOriginalBytes,
            playableBytes: playableBytesA,
            title: "Shared A",
            format: "gp"
        )
        let scoreB = try await store.importScore(
            originalFileName: "shared.gp",
            originalBytes: sharedOriginalBytes,
            playableBytes: playableBytesB,
            title: "Shared B",
            format: "gp"
        )

        let sharedOriginalID = try XCTUnwrap(scoreA.originalAssetId)
        XCTAssertEqual(scoreB.originalAssetId, sharedOriginalID)
        let playableIDA = try XCTUnwrap(scoreA.assetId)
        let playableIDB = try XCTUnwrap(scoreB.assetId)

        // Delete first score: exclusive playableA is reclaimed, shared original and playableB stay
        _ = try await store.deletePrivateScore(id: scoreA.id)
        let playableAAfterFirst = try await store.asset(id: playableIDA)
        let playableAMetaAfterFirst = try await store.assetMetadata(ids: [playableIDA])
        XCTAssertNil(playableAAfterFirst)
        XCTAssertTrue(playableAMetaAfterFirst.isEmpty)

        let preservedOriginal = try await store.asset(id: sharedOriginalID)
        let preservedOriginalMeta = try await store.assetMetadata(ids: [sharedOriginalID])
        let playableBAfterFirst = try await store.asset(id: playableIDB)
        XCTAssertEqual(preservedOriginal?.bytes, sharedOriginalBytes)
        XCTAssertEqual(preservedOriginalMeta.count, 1)
        XCTAssertNotNil(playableBAfterFirst)

        // Delete second score: shared original and playableB are now both reclaimed
        let afterSecondDelete = try await store.deletePrivateScore(id: scoreB.id)
        let sharedOriginalAfterSecond = try await store.asset(id: sharedOriginalID)
        let playableBAfterSecond = try await store.asset(id: playableIDB)
        let remainingMetaAfterSecond = try await store.assetMetadata(ids: [sharedOriginalID, playableIDB])
        XCTAssertTrue(afterSecondDelete.scores.isEmpty)
        XCTAssertTrue(afterSecondDelete.originals.isEmpty)
        XCTAssertNil(sharedOriginalAfterSecond)
        XCTAssertNil(playableBAfterSecond)
        XCTAssertTrue(remainingMetaAfterSecond.isEmpty)
    }

    func testDeletingPrivateScoreReferencedByStudioProjectPreservesOriginalUntilProjectDeleted() async throws {
        let dir = try makeTemporaryDirectory(label: "gc-studio-ref")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try PersonalStore(directory: dir)
        let sharedOriginalBytes = Data("studio-referenced-original-gp-bytes".utf8)
        let playableBytes = Data("private-score-only-playable-bytes".utf8)

        let score = try await store.importScore(
            originalFileName: "riff.gp",
            originalBytes: sharedOriginalBytes,
            playableBytes: playableBytes,
            title: "Riff",
            format: "gp"
        )
        let originalAssetID = try XCTUnwrap(score.originalAssetId)
        let playableAssetID = try XCTUnwrap(score.assetId)

        let snapshotBeforeProject = try await store.snapshot()
        let originalRef = try XCTUnwrap(snapshotBeforeProject.originals.first)
        XCTAssertEqual(originalRef.assetId, originalAssetID)

        let now = Date().timeIntervalSince1970 * 1_000
        let project = makeValidStudioProject(
            id: "project-\(UUID().uuidString.lowercased())",
            title: "Riff Studio Project",
            source: StudioSource(
                kind: "file",
                id: originalRef.id,
                fileName: originalRef.fileName,
                format: "gp",
                title: score.title
            ),
            timestamp: now
        )
        _ = try await store.saveProject(project)

        // Delete the private score: playable asset is reclaimed, but Studio project's OriginalReference & BLOB survive
        let afterScoreDelete = try await store.deletePrivateScore(id: score.id)
        let playableAfterScoreDelete = try await store.asset(id: playableAssetID)
        let originalAfterScoreDelete = try await store.asset(id: originalAssetID)
        let originalMetaAfterScoreDelete = try await store.assetMetadata(ids: [originalAssetID])
        XCTAssertTrue(afterScoreDelete.scores.isEmpty)
        XCTAssertEqual(afterScoreDelete.projects.count, 1)
        XCTAssertTrue(afterScoreDelete.originals.contains(where: { $0.id == originalRef.id }))
        XCTAssertNil(playableAfterScoreDelete)
        XCTAssertEqual(originalAfterScoreDelete?.bytes, sharedOriginalBytes)
        XCTAssertEqual(originalMetaAfterScoreDelete.count, 1)

        // Now delete the Studio project: OriginalReference and BLOB are reclaimed
        let afterProjectDelete = try await store.deleteProject(id: project.id, expectedUpdatedAt: project.updatedAt)
        let originalAfterProjectDelete = try await store.asset(id: originalAssetID)
        let originalMetaAfterProjectDelete = try await store.assetMetadata(ids: [originalAssetID])
        XCTAssertTrue(afterProjectDelete.projects.isEmpty)
        XCTAssertTrue(afterProjectDelete.originals.isEmpty)
        XCTAssertNil(originalAfterProjectDelete)
        XCTAssertTrue(originalMetaAfterProjectDelete.isEmpty)
    }

    // MARK: - NATIVE-08: Safe backup canonicalization

    func testCanonicalPersonalJSONThrowsOnJSExceptionAndRecoversOnSameThread() throws {
        // Construct a deeply nested object that triggers a JavaScriptCore RangeError
        // ("Maximum call stack size exceeded") inside canonicalJson(JSON.parse(...)).
        var deeplyNested: Any = 1
        for _ in 0..<10_000 {
            deeplyNested = ["a": deeplyNested]
        }

        do {
            _ = try canonicalPersonalJSON(deeplyNested)
            XCTFail("Expected PersonalBackupError.invalid for JS-exception-triggering structure")
        } catch let error as PersonalBackupError {
            guard case .invalid(let detail) = error else {
                XCTFail("Expected PersonalBackupError.invalid, got \(error)")
                return
            }
            XCTAssertFalse(detail.isEmpty)
        }

        // Subsequent valid calls on the exact same thread must still succeed cleanly
        let nestedDict: [String: Any] = [
            "b": true,
            "a": [3, 2, 1],
        ]
        let validInput: [String: Any] = [
            "z": 1.0,
            "a": -0.0,
            "nested": nestedDict,
        ]
        let canonical = try canonicalPersonalJSON(validInput)
        XCTAssertEqual(canonical, #"{"a":0,"nested":{"a":[3,2,1],"b":true},"z":1}"#)
    }

    func testNonFiniteEncodingAndMalformedBackupPreviewThrowSafely() async throws {
        // Non-finite numbers in Encodable personal models fail cleanly without crashing
        XCTAssertThrowsError(try personalJSONObject(PersonalSettingValue.number(.nan)))
        XCTAssertThrowsError(try personalJSONObject(PersonalSettingValue.number(.infinity)))

        // Malformed backup payload fails with PersonalBackupError.invalid
        let dir = try makeTemporaryDirectory(label: "malformed-backup")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try PersonalStore(directory: dir)
        let coordinator = BackupCoordinator(store: store)
        do {
            _ = try await coordinator.previewV1(Data("{malformed json".utf8))
            XCTFail("Expected PersonalBackupError.invalid for malformed backup JSON")
        } catch let error as PersonalBackupError {
            guard case .invalid(let detail) = error else {
                XCTFail("Expected PersonalBackupError.invalid, got \(error)")
                return
            }
            XCTAssertFalse(detail.isEmpty)
        }

        // Canonicalization still works cleanly after malformed backup errors
        let canonical = try canonicalPersonalJSON(["b": 2, "a": 1])
        XCTAssertEqual(canonical, #"{"a":1,"b":2}"#)
    }
}
