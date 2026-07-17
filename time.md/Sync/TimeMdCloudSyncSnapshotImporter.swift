import Foundation
import SQLite3

enum TimeMdCloudSyncSnapshotImporter {
    private static let maximumEntriesPerSnapshot = 50_000

    /// CloudKit compatibility entry point.
    @discardableResult
    static func importSnapshots(_ snapshots: [TimeMdCloudSyncRemoteSnapshot]) throws -> Int {
        let imported = try importDailySnapshots(
            snapshots.map(\.snapshot),
            transport: .cloudKit,
            localDeviceId: TimeMdCloudSyncStore.sourceDeviceId
        )
        TimeMdCloudSyncStore.lastImportAt = Date()
        return imported
    }

    /// Imports complete device-day snapshots from any trusted transport.
    ///
    /// Every snapshot replaces the previous imported state for that device and
    /// local day. This makes an empty snapshot meaningful and removes stale rows
    /// when a source device recalculates its usage.
    @discardableResult
    static func importDailySnapshots(
        _ snapshots: [TimeMdCloudSyncDailySnapshot],
        transport: TimeMdSyncTransport,
        localDeviceId: String,
        databaseURL: URL? = nil
    ) throws -> Int {
        let remoteSnapshots = snapshots.filter { $0.sourceDeviceId != localDeviceId }
        guard !remoteSnapshots.isEmpty else { return 0 }
        for snapshot in remoteSnapshots {
            try validate(snapshot)
        }

        let resolvedDatabaseURL = try databaseURL ?? HistoryStore.databaseURL()
        var db: OpaquePointer?
        guard sqlite3_open_v2(
            resolvedDatabaseURL.path,
            &db,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let db else {
            throw ScreenTimeDataError.sqlite(
                path: resolvedDatabaseURL.path,
                message: "Unable to open screen time database for device sync import"
            )
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 10_000)

        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else {
            throw sqliteError(db: db, path: resolvedDatabaseURL.path)
        }

        do {
            var imported = 0
            for snapshot in remoteSnapshots {
                try deleteExistingSnapshot(
                    snapshot,
                    transport: transport,
                    db: db,
                    databasePath: resolvedDatabaseURL.path
                )
                imported += try insertSnapshot(
                    snapshot,
                    transport: transport,
                    db: db,
                    databasePath: resolvedDatabaseURL.path
                )
            }

            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else {
                throw sqliteError(db: db, path: resolvedDatabaseURL.path)
            }
            return imported
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    /// Removes one imported device-day after the relay reports that the source
    /// identity was replaced or revoked. Historical days remain available; the
    /// current day is cleared so a re-paired Android cannot be counted twice.
    @discardableResult
    static func removeImportedDeviceDays(
        deviceIds: Set<String>,
        localDay: String,
        transport: TimeMdSyncTransport,
        databaseURL: URL? = nil
    ) throws -> Int {
        guard !deviceIds.isEmpty, localDayDate(localDay) != nil else { return 0 }
        let resolvedDatabaseURL = try databaseURL ?? HistoryStore.databaseURL()
        var db: OpaquePointer?
        guard sqlite3_open_v2(
            resolvedDatabaseURL.path,
            &db,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let db else {
            throw ScreenTimeDataError.sqlite(
                path: resolvedDatabaseURL.path,
                message: "Unable to open screen time database for device revocation cleanup"
            )
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 10_000)
        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else {
            throw sqliteError(db: db, path: resolvedDatabaseURL.path)
        }

        do {
            var removed = 0
            for deviceId in deviceIds {
                let placeholder = TimeMdCloudSyncDailySnapshot(
                    localDay: localDay,
                    sourceDeviceId: deviceId,
                    sourcePlatform: "android",
                    sourceAppVersion: nil,
                    entries: []
                )
                try deleteExistingSnapshot(
                    placeholder,
                    transport: transport,
                    db: db,
                    databasePath: resolvedDatabaseURL.path
                )
                removed += Int(sqlite3_changes(db))
            }
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else {
                throw sqliteError(db: db, path: resolvedDatabaseURL.path)
            }
            return removed
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    private static func validate(_ snapshot: TimeMdCloudSyncDailySnapshot) throws {
        guard !snapshot.sourceDeviceId.isEmpty, snapshot.sourceDeviceId.count <= 256 else {
            throw SyncImportError.invalidSnapshot("Invalid source device identifier")
        }
        guard let sourceDayStart = localDayDate(snapshot.localDay) else {
            throw SyncImportError.invalidSnapshot("Invalid local day")
        }
        let earliestEntryTime = sourceDayStart.addingTimeInterval(-18 * 60 * 60)
        let latestEntryTime = sourceDayStart.addingTimeInterval((24 + 18) * 60 * 60)
        guard snapshot.entries.count <= maximumEntriesPerSnapshot else {
            throw SyncImportError.invalidSnapshot("Snapshot contains too many entries")
        }

        var entryIDs = Set<String>()
        for entry in snapshot.entries {
            guard !entry.id.isEmpty,
                  entry.id.count <= 512,
                  entryIDs.insert(entry.id).inserted,
                  !entry.appName.isEmpty,
                  entry.durationSeconds.isFinite,
                  entry.durationSeconds >= 0,
                  entry.durationSeconds <= 48 * 60 * 60,
                  entry.startTime.timeIntervalSince1970.isFinite,
                  entry.startTime >= earliestEntryTime,
                  entry.startTime.addingTimeInterval(entry.durationSeconds) <= latestEntryTime,
                  entry.sourceDeviceId.isEmpty || entry.sourceDeviceId == snapshot.sourceDeviceId else {
                throw SyncImportError.invalidSnapshot("Snapshot contains an invalid or duplicate entry")
            }
        }
    }

    private static func localDayDate(_ value: String) -> Date? {
        guard value.count == 10 else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else {
            return nil
        }
        return date
    }

    private static func deleteExistingSnapshot(
        _ snapshot: TimeMdCloudSyncDailySnapshot,
        transport: TimeMdSyncTransport,
        db: OpaquePointer,
        databasePath: String
    ) throws {
        let sql = """
        DELETE FROM usage
        WHERE device_id = ?
          AND sync_transport = ?
          AND (source_local_day = ? OR (source_local_day IS NULL AND substr(start_time, 1, 10) = ?))
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError(db: db, path: databasePath)
        }
        defer { sqlite3_finalize(statement) }

        bindText(statement, 1, snapshot.sourceDeviceId)
        bindText(statement, 2, transport.rawValue)
        bindText(statement, 3, snapshot.localDay)
        bindText(statement, 4, snapshot.localDay)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw sqliteError(db: db, path: databasePath)
        }
    }

    private static func insertSnapshot(
        _ snapshot: TimeMdCloudSyncDailySnapshot,
        transport: TimeMdSyncTransport,
        db: OpaquePointer,
        databasePath: String
    ) throws -> Int {
        let sql = """
        INSERT INTO usage (
            app_name, duration_seconds, start_time, stream_type,
            source_timestamp, device_id, metadata_hash, url, title,
            source_platform, sync_transport, source_local_day, source_entry_id
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError(db: db, path: databasePath)
        }
        defer { sqlite3_finalize(statement) }

        var imported = 0
        for entry in snapshot.entries where entry.durationSeconds > 0 {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)

            bindText(statement, 1, entry.appName)
            sqlite3_bind_double(statement, 2, entry.durationSeconds)
            bindText(statement, 3, databaseDateString(entry.startTime))
            bindText(statement, 4, normalizedStreamType(entry.streamType, sourcePlatform: snapshot.sourcePlatform))
            sqlite3_bind_double(statement, 5, entry.startTime.timeIntervalSince1970)
            bindText(statement, 6, snapshot.sourceDeviceId)
            bindText(statement, 7, "\(transport.rawValue):\(snapshot.sourceDeviceId):\(entry.id)")
            bindOptionalText(statement, 8, entry.url)
            bindOptionalText(statement, 9, entry.title)
            bindText(statement, 10, normalizedPlatform(snapshot.sourcePlatform))
            bindText(statement, 11, transport.rawValue)
            bindText(statement, 12, snapshot.localDay)
            bindText(statement, 13, entry.id)

            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw sqliteError(db: db, path: databasePath)
            }
            imported += 1
        }
        return imported
    }

    private static func normalizedStreamType(_ streamType: String, sourcePlatform: String) -> String {
        let incoming = streamType.lowercased()
        let base: String
        if incoming.hasPrefix("ios_") {
            base = String(incoming.dropFirst(4))
        } else if incoming.hasPrefix("android_") {
            base = String(incoming.dropFirst(8))
        } else if incoming.hasPrefix("mobile_") {
            base = String(incoming.dropFirst(7))
        } else {
            base = incoming
        }

        guard ["app_usage", "web_usage", "media_usage"].contains(base) else {
            return base.isEmpty ? "synced_usage" : base
        }

        switch normalizedPlatform(sourcePlatform) {
        case "ios": return "ios_\(base)"
        case "android": return "android_\(base)"
        case "macos": return base
        default: return "mobile_\(base)"
        }
    }

    private static func normalizedPlatform(_ value: String) -> String {
        let platform = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if platform.contains("android") { return "android" }
        if platform.contains("ios") || platform.contains("iphone") || platform.contains("ipad") { return "ios" }
        if platform.contains("mac") { return "macos" }
        return platform.isEmpty ? "unknown" : String(platform.prefix(64))
    }

    private static func databaseDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func sqliteError(db: OpaquePointer, path: String) -> ScreenTimeDataError {
        ScreenTimeDataError.sqlite(path: path, message: String(cString: sqlite3_errmsg(db)))
    }

    private static func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, index, value, -1, transient)
    }

    private static func bindOptionalText(_ statement: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value, !value.isEmpty {
            bindText(statement, index, value)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }
}

private enum SyncImportError: LocalizedError {
    case invalidSnapshot(String)

    var errorDescription: String? {
        switch self {
        case .invalidSnapshot(let message): message
        }
    }
}
