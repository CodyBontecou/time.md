import CryptoKit
import SQLite3
import XCTest
@testable import time_md

final class TimeMdCrossPlatformSyncTests: XCTestCase {
    func testCryptoRoundTripAndAADContract() throws {
        let configuration = TimeMdCrossPlatformConfiguration(
            apiURL: URL(string: "https://sync.timemd.app")!,
            spaceId: "space-123",
            deviceId: "macos-device-123",
            platform: "macos",
            credential: "credential-123",
            keyVersion: 1,
            encryptionKey: Data(repeating: 7, count: 32)
        )
        let snapshot = makeSnapshot(
            deviceId: configuration.deviceId,
            platform: "macOS",
            entries: [makeEntry(id: "entry-1", deviceId: configuration.deviceId)]
        )

        let envelope = try TimeMdCrossPlatformCrypto.encrypt(snapshot: snapshot, configuration: configuration)
        let decoded = try TimeMdCrossPlatformCrypto.decrypt(envelope: envelope, configuration: configuration)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertFalse(envelope.ciphertext.contains("com.example.Editor"))

        let aad = String(
            data: TimeMdCrossPlatformCrypto.authenticatedData(
                spaceId: "space-1",
                sourceDeviceId: "android-1",
                sourcePlatform: "android",
                localDay: "2026-07-14",
                keyVersion: 1
            ),
            encoding: .utf8
        )
        XCTAssertEqual(
            aad,
            [
                "tech.isolated.timemd.encrypted-daily-snapshot.v1",
                "1",
                "space-1",
                "android-1",
                "android",
                "2026-07-14",
                "1",
                "A256GCM"
            ].joined(separator: "\n")
        )
    }

    func testCrossLanguageAESGCMKnownVector() throws {
        let key = Data((0..<32).map(UInt8.init))
        let nonceData = Data((0..<12).map(UInt8.init))
        let sealedData = try XCTUnwrap(Data(base64URLEncoded: "M2u7fuuIpjvuM_j4wsQIAeKi4VuCFn89fTTIwl4kIMRkc9qT3f5U-hxb4QAqfY-W1DbzVHE"))
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let box = try AES.GCM.SealedBox(
            nonce: nonce,
            ciphertext: sealedData.dropLast(16),
            tag: sealedData.suffix(16)
        )
        let aad = TimeMdCrossPlatformCrypto.authenticatedData(
            spaceId: "space-test",
            sourceDeviceId: "android-test",
            sourcePlatform: "android",
            localDay: "2026-07-14",
            keyVersion: 1
        )
        let plaintext = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad)
        XCTAssertEqual(String(data: plaintext, encoding: .utf8), "time.md cross-platform AES-GCM vector")
    }

    func testTamperedEnvelopeIsRejected() throws {
        let configuration = TimeMdCrossPlatformConfiguration(
            apiURL: URL(string: "https://sync.timemd.app")!,
            spaceId: "space-123",
            deviceId: "macos-device-123",
            platform: "macos",
            credential: "credential-123",
            keyVersion: 1,
            encryptionKey: Data(repeating: 9, count: 32)
        )
        let snapshot = makeSnapshot(deviceId: configuration.deviceId, platform: "macOS", entries: [])
        var envelope = try TimeMdCrossPlatformCrypto.encrypt(snapshot: snapshot, configuration: configuration)
        envelope.localDay = "2026-07-15"
        XCTAssertThrowsError(try TimeMdCrossPlatformCrypto.decrypt(envelope: envelope, configuration: configuration))
    }

    func testImporterRejectsEntriesOutsideAuthenticatedSourceDay() throws {
        let databaseURL = try temporaryDatabase()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        let unrelatedDate = ISO8601DateFormatter().date(from: "2026-08-14T10:00:00Z")!
        let snapshot = makeSnapshot(
            deviceId: "android-one",
            platform: "android",
            entries: [makeEntry(id: "wrong-day", deviceId: "android-one", start: unrelatedDate)]
        )

        XCTAssertThrowsError(
            try TimeMdCloudSyncSnapshotImporter.importDailySnapshots(
                [snapshot],
                transport: .crossPlatform,
                localDeviceId: "macos-local",
                databaseURL: databaseURL
            )
        )
        XCTAssertEqual(try scalar(databaseURL, "SELECT COUNT(*) FROM usage"), 0)
    }

    func testPairingBundleRoundTrip() throws {
        let bundle = TimeMdPairingBundle(
            apiURL: URL(string: "https://sync.timemd.app")!,
            spaceId: "space-123",
            pairingToken: "pairing-token-123",
            keyVersion: 1,
            encryptionKey: Data(repeating: 4, count: 32)
        )
        XCTAssertEqual(try TimeMdPairingBundle.decode(code: bundle.encodedCode()), bundle)
    }

    func testSnapshotBuilderPrefersDirectObservationsOverKnowledgeCRows() throws {
        let databaseURL = try temporaryDatabase()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        try execute(databaseURL, """
        INSERT INTO usage (app_name, duration_seconds, start_time, stream_type, metadata_hash)
        VALUES
          ('com.example.Editor', 60, '2026-07-14T10:00:00', 'app_usage', 'direct_observation'),
          ('com.example.Editor', 120, '2026-07-14T10:00:00', 'app_usage', NULL),
          ('com.example.Mail', 60, '2026-07-14T08:00:00', 'app_usage', NULL),
          ('https://example.com', 30, '2026-07-14T10:05:00', 'web_usage', NULL)
        """)
        let date = Calendar.current.date(
            from: DateComponents(year: 2026, month: 7, day: 14, hour: 12)
        )!

        let snapshot = try TimeMdCloudSyncSnapshotBuilder.snapshot(
            for: date,
            databaseURL: databaseURL,
            sourceDeviceId: "macos-local"
        )

        XCTAssertEqual(snapshot.entries.count, 3)
        XCTAssertEqual(snapshot.entries.reduce(0) { $0 + $1.durationSeconds }, 150, accuracy: 0.001)
        XCTAssertEqual(
            snapshot.entries.filter { $0.streamType == "app_usage" }.map(\.durationSeconds).sorted(),
            [60, 60]
        )
    }

    func testAnalyticsKeepNonOverlappingKnowledgeCHistory() async throws {
        let databaseURL = try temporaryDatabase()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        try execute(databaseURL, """
        INSERT INTO usage (app_name, duration_seconds, start_time, stream_type, metadata_hash)
        VALUES
          ('com.example.Editor', 60, '2026-07-14T10:00:00', 'app_usage', 'direct_observation'),
          ('com.example.Editor', 120, '2026-07-14T10:00:00', 'app_usage', NULL),
          ('com.example.Mail', 60, '2026-07-14T08:00:00', 'app_usage', NULL)
        """)
        let day = Calendar.current.date(
            from: DateComponents(year: 2026, month: 7, day: 14, hour: 12)
        )!
        let service = SQLiteScreenTimeDataService(pathOverride: databaseURL.path)
        let summary = try await service.fetchDashboardSummary(filters: FilterSnapshot(
            startDate: day,
            endDate: day,
            granularity: .day,
            selectedUsageSources: [.mac]
        ))

        XCTAssertEqual(summary.totalSeconds, 120, accuracy: 0.001)
    }

    func testImportedDeviceRowsCoexistAndWholeDayReplacementRemovesStaleEntries() throws {
        let databaseURL = try temporaryDatabase()
        defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }
        let start = ISO8601DateFormatter().date(from: "2026-07-14T10:00:00Z")!

        let androidOne = makeSnapshot(
            deviceId: "android-one",
            platform: "android",
            entries: [
                makeEntry(id: "one-a", deviceId: "android-one", start: start),
                makeEntry(id: "one-b", deviceId: "android-one", appName: "com.example.Other", start: start)
            ]
        )
        let androidTwo = makeSnapshot(
            deviceId: "android-two",
            platform: "android",
            entries: [makeEntry(id: "two-a", deviceId: "android-two", start: start)]
        )

        XCTAssertEqual(
            try TimeMdCloudSyncSnapshotImporter.importDailySnapshots(
                [androidOne, androidTwo],
                transport: .crossPlatform,
                localDeviceId: "macos-local",
                databaseURL: databaseURL
            ),
            3
        )
        XCTAssertEqual(try scalar(databaseURL, "SELECT COUNT(*) FROM usage"), 3)
        XCTAssertEqual(try scalar(databaseURL, "SELECT COUNT(*) FROM usage WHERE stream_type = 'android_app_usage'"), 3)

        let replacement = makeSnapshot(
            deviceId: "android-one",
            platform: "android",
            entries: [makeEntry(id: "one-a", deviceId: "android-one", start: start)]
        )
        XCTAssertEqual(
            try TimeMdCloudSyncSnapshotImporter.importDailySnapshots(
                [replacement],
                transport: .crossPlatform,
                localDeviceId: "macos-local",
                databaseURL: databaseURL
            ),
            1
        )
        XCTAssertEqual(try scalar(databaseURL, "SELECT COUNT(*) FROM usage"), 2)
        XCTAssertEqual(try scalar(databaseURL, "SELECT COUNT(*) FROM usage WHERE device_id = 'android-one'"), 1)

        XCTAssertEqual(
            try TimeMdCloudSyncSnapshotImporter.removeImportedDeviceDays(
                deviceIds: ["android-two"],
                localDay: "2026-07-14",
                transport: .crossPlatform,
                databaseURL: databaseURL
            ),
            1
        )
        XCTAssertEqual(try scalar(databaseURL, "SELECT COUNT(*) FROM usage"), 1)
    }

    private func makeSnapshot(
        deviceId: String,
        platform: String,
        entries: [TimeMdCloudSyncUsageEntry]
    ) -> TimeMdCloudSyncDailySnapshot {
        TimeMdCloudSyncDailySnapshot(
            generatedAt: ISO8601DateFormatter().date(from: "2026-07-14T12:00:00Z")!,
            localDay: "2026-07-14",
            sourceDeviceId: deviceId,
            sourcePlatform: platform,
            sourceAppVersion: "test",
            entries: entries
        )
    }

    private func makeEntry(
        id: String,
        deviceId: String,
        appName: String = "com.example.Editor",
        start: Date = ISO8601DateFormatter().date(from: "2026-07-14T10:00:00Z")!
    ) -> TimeMdCloudSyncUsageEntry {
        TimeMdCloudSyncUsageEntry(
            id: id,
            sourceDeviceId: deviceId,
            sourcePlatform: "android",
            streamType: "app_usage",
            appName: appName,
            startTime: start,
            durationSeconds: 60,
            url: nil,
            title: "Editor",
            metadataHash: nil
        )
    }

    private func temporaryDatabase() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("timemd-sync-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("screentime.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        guard let db else { throw TestError.database }
        defer { sqlite3_close(db) }
        let schema = """
        CREATE TABLE usage (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            app_name TEXT NOT NULL,
            duration_seconds REAL NOT NULL,
            start_time TEXT NOT NULL,
            stream_type TEXT NOT NULL,
            source_timestamp REAL,
            device_id TEXT,
            metadata_hash TEXT,
            url TEXT,
            title TEXT,
            source_platform TEXT,
            sync_transport TEXT,
            source_local_day TEXT,
            source_entry_id TEXT
        );
        CREATE UNIQUE INDEX idx_usage_imported_entry
            ON usage(device_id, source_local_day, source_entry_id)
            WHERE sync_transport IS NOT NULL;
        """
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else {
            throw TestError.database
        }
        return url
    }

    private func execute(_ url: URL, _ sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            throw TestError.database
        }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw TestError.database
        }
    }

    private func scalar(_ url: URL, _ sql: String) throws -> Int {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            throw TestError.database
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw TestError.database
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw TestError.database }
        return Int(sqlite3_column_int64(statement, 0))
    }
}

private enum TestError: Error {
    case database
}
