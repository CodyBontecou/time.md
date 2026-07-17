import Foundation
import SQLite3

enum TimeMdCloudSyncSnapshotBuilder {
    static func snapshot(
        for date: Date = Date(),
        databaseURL overrideDatabaseURL: URL? = nil,
        sourceDeviceId overrideSourceDeviceId: String? = nil
    ) throws -> TimeMdCloudSyncDailySnapshot {
        let databaseURL = try overrideDatabaseURL ?? HistoryStore.databaseURL()
        let deviceId = overrideSourceDeviceId ?? TimeMdCloudSyncStore.sourceDeviceId
        let day = localDayString(for: date)
        let range = dayRange(for: date)
        let entries = try readUsageEntries(
            databaseURL: databaseURL,
            rangeStart: range.start,
            rangeEnd: range.end,
            sourceDeviceId: deviceId
        )

        return TimeMdCloudSyncDailySnapshot(
            localDay: day,
            sourceDeviceId: deviceId,
            sourcePlatform: "macOS",
            sourceAppVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            entries: entries
        )
    }

    static func localDayString(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func dayRange(for date: Date) -> (start: String, end: String) {
        let calendar = Calendar.current
        let startDate = calendar.startOfDay(for: date)
        let endDate = calendar.date(byAdding: .day, value: 1, to: startDate) ?? startDate.addingTimeInterval(86_400)
        return (databaseDateString(startDate), databaseDateString(endDate))
    }

    private static func databaseDateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func dateFromDatabaseString(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: value)
    }

    private static func readUsageEntries(
        databaseURL: URL,
        rangeStart: String,
        rangeEnd: String,
        sourceDeviceId: String
    ) throws -> [TimeMdCloudSyncUsageEntry] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let db else {
            throw ScreenTimeDataError.sqlite(path: databaseURL.path, message: "Unable to open screen time database for iCloud sync")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5_000)

        let sql = """
        SELECT u.id, u.app_name, u.duration_seconds, u.start_time, u.stream_type,
               u.source_timestamp, u.metadata_hash, u.url, u.title
        FROM usage u
        WHERE u.start_time >= ?
          AND u.start_time < ?
          AND u.sync_transport IS NULL
          AND (u.metadata_hash IS NULL OR (
              u.metadata_hash NOT LIKE 'cloudkit:%'
              AND u.metadata_hash NOT LIKE 'crossplatform:%'
          ))
          AND (
              u.stream_type NOT IN ('app_usage', 'media_usage')
              OR u.metadata_hash = 'direct_observation'
              OR NOT EXISTS (
                  SELECT 1 FROM usage direct
                  WHERE direct.metadata_hash = 'direct_observation'
                    AND direct.sync_transport IS NULL
                    AND direct.stream_type IN ('app_usage', 'media_usage')
                    AND direct.app_name = u.app_name
                    AND julianday(direct.start_time) < julianday(u.start_time) + (u.duration_seconds / 86400.0)
                    AND julianday(direct.start_time) + (direct.duration_seconds / 86400.0) > julianday(u.start_time)
              )
          )
        ORDER BY u.start_time ASC, u.id ASC
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw ScreenTimeDataError.sqlite(path: databaseURL.path, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        bindText(statement, 1, rangeStart)
        bindText(statement, 2, rangeEnd)

        var entries: [TimeMdCloudSyncUsageEntry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let rowId = sqlite3_column_int64(statement, 0)
            let appName = columnText(statement, 1) ?? "Unknown"
            let duration = sqlite3_column_double(statement, 2)
            let startString = columnText(statement, 3) ?? rangeStart
            let streamType = columnText(statement, 4) ?? "app_usage"
            let sourceTimestamp = sqlite3_column_type(statement, 5) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 5)
            let metadataHash = columnText(statement, 6)
            let url = columnText(statement, 7)
            let title = columnText(statement, 8)
            let startDate = dateFromDatabaseString(startString) ?? Date(timeIntervalSince1970: sourceTimestamp ?? 0)

            entries.append(TimeMdCloudSyncUsageEntry(
                id: "macos-row-\(rowId)",
                sourceDeviceId: sourceDeviceId,
                sourcePlatform: "macOS",
                streamType: streamType,
                appName: appName,
                startTime: startDate,
                durationSeconds: max(0, duration),
                url: url,
                title: title,
                metadataHash: metadataHash
            ))
        }

        return entries
    }

    private static func columnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let pointer = sqlite3_column_text(statement, index) else {
            return nil
        }
        let value = String(cString: pointer)
        return value.isEmpty ? nil : value
    }

    private static func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, index, value, -1, transient)
    }
}
