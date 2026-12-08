import Foundation
import XCTest
@testable import MIMICore

final class PersonalBackupTests: XCTestCase {
    private var rootTempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        rootTempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mimi-core-backup-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootTempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let rootTempDir, FileManager.default.fileExists(atPath: rootTempDir.path) {
            try? FileManager.default.removeItem(at: rootTempDir)
        }
        rootTempDir = nil
        try super.tearDownWithError()
    }

    private func makeStore(name: String) throws -> PersonalStore {
        let dir = rootTempDir.appendingPathComponent(name, isDirectory: true)
        return try PersonalStore(directory: dir)
    }

    func testV1BackupExportImportRoundTrip() async throws {
        let sourceStore = try makeStore(name: "source-v1")
        let scoreBytes = Data("V1-BACKUP-SCORE-BYTES-123456".utf8)
        let imported = try await sourceStore.importScore(
            originalFileName: "autumn.gp5",
            originalBytes: scoreBytes,
            title: "Autumn Leaves",
            artist: "Standard",
            category: "guitar",
            format: "gp5"
        )

        var sourceSnap = try await sourceStore.snapshot()
        sourceSnap.favorites = [imported.id]
        sourceSnap.practiceItems = [
            PracticeItem(scoreId: imported.id, status: .todo, note: "Slow tempo first", order: 0, updatedAt: 1_700_000_100_000)
        ]
        sourceSnap.settings["fontScale"] = .number(1.1)
        _ = try await sourceStore.commit(sourceSnap, expectedRevision: sourceSnap.revision)

        let sourceBackup = BackupCoordinator(store: sourceStore)
        let exportedBytes = try await sourceBackup.exportV1()
        XCTAssertFalse(exportedBytes.isEmpty)

        let targetStore = try makeStore(name: "target-v1")
        let targetBackup = BackupCoordinator(store: targetStore)

        let preview = try await targetBackup.previewV1(exportedBytes)
        XCTAssertEqual(preview.format, PersonalBackupFormat.v1)
        XCTAssertEqual(preview.manifest.schemaVersion, 2)
        XCTAssertEqual(preview.expectedRevision, 0)
        XCTAssertEqual(preview.data.scores.count, 1)
        XCTAssertEqual(preview.assets.count, 1)

        let restored = try await targetBackup.restoreV1(preview, expectedRevision: preview.expectedRevision)
        XCTAssertEqual(restored.revision, 1)
        XCTAssertEqual(restored.scores.map(\.id), [imported.id])
        XCTAssertEqual(restored.favorites, [imported.id])
        XCTAssertEqual(restored.practiceItems.first?.note, "Slow tempo first")
        XCTAssertEqual(restored.settings["fontScale"], .number(1.1))

        let expectedAssetID = PersonalStore.sha256(scoreBytes)
        let restoredAsset = try await targetStore.asset(id: expectedAssetID)
        XCTAssertEqual(restoredAsset?.bytes, scoreBytes)
    }

    func testV1BackupMergePreservesLocalAndIncomingData() async throws {
        let sourceStore = try makeStore(name: "merge-source")
        var sourceDraft = try await sourceStore.snapshot()
        let incomingScore = PersonalScore(
            id: "catalog:incoming-a",
            source: "catalog",
            sourceId: "incoming-a",
            revision: "rev-a",
            title: "Incoming Song",
            artist: "Artist A",
            category: "guitar",
            format: "ibe",
            scoreUrl: "/storage/scores/incoming-a.ibe",
            createdAt: 1_700_000_000_000,
            updatedAt: 1_700_000_000_000
        )
        sourceDraft.scores = [incomingScore]
        sourceDraft.favorites = [incomingScore.id]
        sourceDraft.settings = [
            "incomingOnly": .string("yes"),
            "sharedKey": .string("from-backup"),
        ]
        _ = try await sourceStore.commit(sourceDraft, expectedRevision: 0)

        let targetStore = try makeStore(name: "merge-target")
        var targetDraft = try await targetStore.snapshot()
        let localScore = PersonalScore(
            id: "catalog:local-b",
            source: "catalog",
            sourceId: "local-b",
            revision: "rev-b",
            title: "Local Song",
            artist: "Artist B",
            category: "ukulele",
            format: "xhe",
            scoreUrl: "/storage/xhe/local-b.xhe",
            createdAt: 1_700_000_050_000,
            updatedAt: 1_700_000_050_000
        )
        targetDraft.scores = [localScore]
        targetDraft.favorites = [localScore.id]
        targetDraft.settings = [
            "localOnly": .bool(true),
            "sharedKey": .string("from-local"),
        ]
        _ = try await targetStore.commit(targetDraft, expectedRevision: 0)

        let backupData = try await BackupCoordinator(store: sourceStore).exportV1()
        let targetCoordinator = BackupCoordinator(store: targetStore)
        let preview = try await targetCoordinator.previewV1(backupData)
        XCTAssertEqual(preview.expectedRevision, 1)

        let merged = try await targetCoordinator.restoreV1(preview, expectedRevision: preview.expectedRevision)
        XCTAssertEqual(merged.revision, 2)
        XCTAssertEqual(Set(merged.scores.map(\.id)), Set([localScore.id, incomingScore.id]))
        XCTAssertEqual(Set(merged.favorites), Set([localScore.id, incomingScore.id]))
        XCTAssertEqual(merged.settings["localOnly"], .bool(true))
        XCTAssertEqual(merged.settings["incomingOnly"], .string("yes"))
        XCTAssertEqual(merged.settings["sharedKey"], .string("from-backup"))
    }

    func testV1BackupRejectsTamperedPayload() async throws {
        let sourceStore = try makeStore(name: "tamper-source")
        var draft = try await sourceStore.snapshot()
        draft.settings["marker"] = .string("original")
        _ = try await sourceStore.commit(draft, expectedRevision: 0)

        let exported = try await BackupCoordinator(store: sourceStore).exportV1()
        guard let originalText = String(data: exported, encoding: .utf8),
              originalText.contains("original") else {
            return XCTFail("Expected exported JSON to contain marker string")
        }
        let tampered = Data(originalText.replacingOccurrences(of: "original", with: "modified").utf8)

        let targetStore = try makeStore(name: "tamper-target")
        let targetCoordinator = BackupCoordinator(store: targetStore)
        do {
            _ = try await targetCoordinator.previewV1(tampered)
            XCTFail("Expected tampered v1 backup to fail SHA-256 verification")
        } catch let error as PersonalBackupError {
            guard case .invalid = error else {
                return XCTFail("Expected PersonalBackupError.invalid, got \(error)")
            }
        }
    }

    func testV2VolumeBackupExportImportRoundTrip() async throws {
        let sourceStore = try makeStore(name: "source-v2")
        let binaryAsset = Data(repeating: 0x5A, count: 4_096)
        let imported = try await sourceStore.importScore(
            originalFileName: "concert.gp",
            originalBytes: binaryAsset,
            title: "Concert Piece",
            artist: "Virtuoso",
            category: "guitar",
            format: "gp"
        )

        let exportParent = rootTempDir.appendingPathComponent("v2-export", isDirectory: true)
        let exported = try await BackupCoordinator(store: sourceStore).exportV2(to: exportParent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exported.manifestURL.path))
        XCTAssertEqual(exported.volumeURLs.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exported.volumeURLs[0].path))

        let manifestBytes = try Data(contentsOf: exported.manifestURL)
        let targetStore = try makeStore(name: "target-v2")
        let targetCoordinator = BackupCoordinator(store: targetStore)

        let preview = try await targetCoordinator.previewV2(manifest: manifestBytes, volumeURLs: exported.volumeURLs)
        XCTAssertEqual(preview.format, PersonalBackupFormat.v2)
        XCTAssertEqual(preview.assetCount, 1)
        XCTAssertEqual(preview.volumeCount, 1)

        let restored = try await targetCoordinator.restoreV2(preview, expectedRevision: preview.expectedRevision)
        XCTAssertEqual(restored.revision, 1)
        XCTAssertEqual(restored.scores.map(\.id), [imported.id])

        let restoredAsset = try await targetStore.asset(id: PersonalStore.sha256(binaryAsset))
        XCTAssertEqual(restoredAsset?.bytes, binaryAsset)
    }
}
