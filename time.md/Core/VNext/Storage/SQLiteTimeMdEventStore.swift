import Foundation
import SQLite3

/// SQLite-backed raw event store for the vNext architecture.
///
/// This actor is intentionally small: it owns the append-only event stream and
/// JSON encodes typed payload/context/privacy fields. Future migrations can add
/// detail tables or rollups while keeping this raw table stable.
actor SQLiteTimeMdEventStore: TimeMdEventRollupProviding {
    let databaseURL: URL

    private let connection: SQLiteEventStoreConnection
    private let enableWAL: Bool

    init(configuration: TimeMdStorageConfiguration = .defaultManaged) throws {
        let url = try TimeMdStoragePaths.databaseURL(for: configuration)
        try self.init(databaseURL: url, enableWAL: configuration.enableWAL)
    }

    init(databaseURL: URL, enableWAL: Bool = true) throws {
        self.databaseURL = databaseURL
        self.enableWAL = enableWAL
        self.connection = SQLiteEventStoreConnection(path: databaseURL.path)
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    func append(_ events: [TimeMdEvent]) async throws {
        guard !events.isEmpty else { return }
        let db = try openIfNeeded()
        try execute("BEGIN IMMEDIATE")

        do {
            let sql = """
            INSERT OR REPLACE INTO timemd_events (
                id, kind, occurred_at, observed_at,
                source_name, source_version, source_channel,
                device_id, privacy_json, context_json, payload_json
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else {
                throw sqliteError()
            }
            defer { sqlite3_finalize(statement) }

            for event in events {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)

                try bind(.text(event.id.uuidString), to: statement, at: 1)
                try bind(.text(event.kind.rawValue), to: statement, at: 2)
                try bind(.double(event.occurredAt.timeIntervalSince1970), to: statement, at: 3)
                try bind(.double(event.observedAt.timeIntervalSince1970), to: statement, at: 4)
                try bind(.text(event.source.name), to: statement, at: 5)
                try bind(.optionalText(event.source.version), to: statement, at: 6)
                try bind(.text(event.source.channel.rawValue), to: statement, at: 7)
                try bind(.text(event.deviceID), to: statement, at: 8)
                try bind(.text(encode(event.privacy)), to: statement, at: 9)
                try bind(.text(encode(event.context)), to: statement, at: 10)
                try bind(.text(encode(event.payload)), to: statement, at: 11)

                guard sqlite3_step(statement) == SQLITE_DONE else {
                    throw sqliteError()
                }
            }

            try markSummaryRollupsStale()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func fetch(_ query: TimeMdEventQuery) async throws -> [TimeMdEvent] {
        let db = try openIfNeeded()
        var clauses: [String] = []
        var bindings: [SQLiteEventStoreBinding] = []

        if let startDate = query.startDate {
            clauses.append("occurred_at >= ?")
            bindings.append(.double(startDate.timeIntervalSince1970))
        }
        if let endDate = query.endDate {
            clauses.append("occurred_at <= ?")
            bindings.append(.double(endDate.timeIntervalSince1970))
        }
        if !query.kinds.isEmpty {
            let sortedKinds = query.kinds.sorted { $0.rawValue < $1.rawValue }
            clauses.append("kind IN (\(Array(repeating: "?", count: sortedKinds.count).joined(separator: ", ")))")
            bindings.append(contentsOf: sortedKinds.map { .text($0.rawValue) })
        }
        if !query.sourceChannels.isEmpty {
            let sortedChannels = query.sourceChannels.sorted { $0.rawValue < $1.rawValue }
            clauses.append("source_channel IN (\(Array(repeating: "?", count: sortedChannels.count).joined(separator: ", ")))")
            bindings.append(contentsOf: sortedChannels.map { .text($0.rawValue) })
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
        let orderSQL = query.ascending ? "ASC" : "DESC"
        let boundedLimit = min(max(query.limit, 1), 100_000)
        let sql = """
        SELECT id, kind, occurred_at, observed_at,
               source_name, source_version, source_channel,
               device_id, privacy_json, context_json, payload_json
        FROM timemd_events
        \(whereSQL)
        ORDER BY occurred_at \(orderSQL), inserted_at \(orderSQL)
        LIMIT ?
        """
        bindings.append(.int(boundedLimit))

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError()
        }
        defer { sqlite3_finalize(statement) }

        for (index, binding) in bindings.enumerated() {
            try bind(binding, to: statement, at: Int32(index + 1))
        }

        var events: [TimeMdEvent] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw sqliteError() }
            events.append(try decodeEvent(from: statement))
        }
        return events
    }

    func close() async {
        connection.close()
    }

    // MARK: - Summary rollups

    func summaryFromRollups(
        startDate: Date? = nil,
        endDate: Date? = nil,
        sourceChannels: Set<TimeMdSourceChannel> = [],
        limit: Int = 100_000,
        generatedAt: Date = Date()
    ) async throws -> TimeMdVNextUsageSummary {
        _ = try openIfNeeded()
        try await ensureSummaryRollupsFresh()
        let boundedLimit = min(max(limit, 1), 100_000)

        let totals = try queryEventFactTotals(
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels
        )
        let appUsage = try queryAppUsageRollups(
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            limit: boundedLimit
        )
        let browserUsage = try queryBrowserUsageRollups(
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            limit: boundedLimit
        )
        let inputSummary = try queryInputSummaryRollups(
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels
        )

        return TimeMdVNextUsageSummary(
            generatedAt: generatedAt,
            startDate: startDate ?? totals.firstOccurredAt,
            endDate: endDate ?? totals.lastOccurredAt,
            totalEventCount: totals.totalEventCount,
            redactedEventCount: totals.redactedEventCount,
            totalAppFocusSeconds: appUsage.reduce(0) { $0 + $1.durationSeconds },
            appUsage: appUsage,
            browserUsage: browserUsage,
            inputSummary: inputSummary
        )
    }

    func appFocusIntervalsFromRollups(
        startDate: Date? = nil,
        endDate: Date? = nil,
        sourceChannels: Set<TimeMdSourceChannel> = [],
        limit: Int = 100_000
    ) async throws -> [TimeMdVNextAppFocusInterval] {
        _ = try openIfNeeded()
        try await ensureSummaryRollupsFresh()
        return try queryAppFocusIntervalRollups(
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            limit: min(max(limit, 1), 100_000)
        )
    }

    func browserVisitsFromRollups(
        startDate: Date? = nil,
        endDate: Date? = nil,
        sourceChannels: Set<TimeMdSourceChannel> = [],
        browser: TimeMdBrowser? = nil,
        domain: String? = nil,
        limit: Int = 100_000,
        ascending: Bool = true
    ) async throws -> [TimeMdVNextBrowserVisit] {
        _ = try openIfNeeded()
        try await ensureSummaryRollupsFresh()
        return try queryBrowserVisitRollups(
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            browser: browser,
            domain: domain,
            limit: min(max(limit, 1), 100_000),
            ascending: ascending
        )
    }

    func rebuildSummaryRollups() async throws {
        _ = try openIfNeeded()
        let rawStats = try summaryRawStats()
        let events = try fetchEventsForSummaryRollups()
        let snapshot = Self.makeSummaryRollupSnapshot(events: events, rawStats: rawStats)

        try execute("BEGIN IMMEDIATE")
        do {
            try execute("DELETE FROM timemd_rollup_event_facts")
            try execute("DELETE FROM timemd_rollup_app_focus_intervals")
            try execute("DELETE FROM timemd_rollup_browser_visits")
            try execute("DELETE FROM timemd_rollup_input_events")

            try insertEventFacts(snapshot.eventFacts)
            try insertAppFocusIntervals(snapshot.appFocusIntervals)
            try insertBrowserVisits(snapshot.browserVisits)
            try insertInputEvents(snapshot.inputEvents)

            try upsertRollupMetadata(key: "summary_rollups_dirty", value: "0")
            try upsertRollupMetadata(key: "summary_rollups_raw_event_count", value: String(snapshot.rawStats.eventCount))
            try upsertRollupMetadata(key: "summary_rollups_raw_max_inserted_at", value: String(format: "%.6f", snapshot.rawStats.maxInsertedAt ?? 0))
            try upsertRollupMetadata(key: "summary_rollups_rebuilt_at", value: String(format: "%.6f", Date().timeIntervalSince1970))
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func ensureSummaryRollupsFresh() async throws {
        let rawStats = try summaryRawStats()
        let dirty = try rollupMetadataValue(for: "summary_rollups_dirty") != "0"
        let storedCount = try Int(rollupMetadataValue(for: "summary_rollups_raw_event_count") ?? "")
        let storedMaxInsertedAt = try Double(rollupMetadataValue(for: "summary_rollups_raw_max_inserted_at") ?? "") ?? 0
        let currentMaxInsertedAt = rawStats.maxInsertedAt ?? 0
        let maxMatches = abs(storedMaxInsertedAt - currentMaxInsertedAt) < 0.000_001

        if dirty || storedCount != rawStats.eventCount || !maxMatches {
            try await rebuildSummaryRollups()
        }
    }

    private func markSummaryRollupsStale() throws {
        try upsertRollupMetadata(key: "summary_rollups_dirty", value: "1")
    }

    private func summaryRawStats() throws -> TimeMdSummaryRawStats {
        let db = try openIfNeeded()
        let kinds = Self.summaryRollupKinds.sorted { $0.rawValue < $1.rawValue }
        let placeholders = Array(repeating: "?", count: kinds.count).joined(separator: ", ")
        let sql = "SELECT COUNT(*), MAX(inserted_at) FROM timemd_events WHERE kind IN (\(placeholders))"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError()
        }
        defer { sqlite3_finalize(statement) }

        for (index, kind) in kinds.enumerated() {
            try bind(.text(kind.rawValue), to: statement, at: Int32(index + 1))
        }

        guard sqlite3_step(statement) == SQLITE_ROW else { throw sqliteError() }
        let maxInsertedAt: Double?
        if sqlite3_column_type(statement, 1) == SQLITE_NULL {
            maxInsertedAt = nil
        } else {
            maxInsertedAt = sqlite3_column_double(statement, 1)
        }
        return TimeMdSummaryRawStats(
            eventCount: Int(sqlite3_column_int64(statement, 0)),
            maxInsertedAt: maxInsertedAt
        )
    }

    private func fetchEventsForSummaryRollups() throws -> [TimeMdEvent] {
        let db = try openIfNeeded()
        let kinds = Self.summaryRollupKinds.sorted { $0.rawValue < $1.rawValue }
        let placeholders = Array(repeating: "?", count: kinds.count).joined(separator: ", ")
        let sql = """
        SELECT id, kind, occurred_at, observed_at,
               source_name, source_version, source_channel,
               device_id, privacy_json, context_json, payload_json
        FROM timemd_events
        WHERE kind IN (\(placeholders))
        ORDER BY occurred_at ASC, inserted_at ASC
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError()
        }
        defer { sqlite3_finalize(statement) }

        for (index, kind) in kinds.enumerated() {
            try bind(.text(kind.rawValue), to: statement, at: Int32(index + 1))
        }

        var events: [TimeMdEvent] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw sqliteError() }
            events.append(try decodeEvent(from: statement))
        }
        return events
    }

    private nonisolated static let summaryRollupKinds: Set<TimeMdEventKind> = [
        .appFocusStarted,
        .appFocusEnded,
        .browserVisit,
        .keystroke,
        .cursor,
        .scroll
    ]

    private nonisolated static func makeSummaryRollupSnapshot(
        events: [TimeMdEvent],
        rawStats: TimeMdSummaryRawStats
    ) -> TimeMdSummaryRollupSnapshot {
        var eventFacts: [TimeMdSummaryRollupEventFact] = []
        var appFocusIntervals: [TimeMdSummaryRollupAppFocusInterval] = []
        var browserVisits: [TimeMdSummaryRollupBrowserVisit] = []
        var inputEvents: [TimeMdSummaryRollupInputEvent] = []
        var openFocusEvents: [String: TimeMdEvent] = [:]

        for event in events.sorted(by: summaryEventSort) {
            let redacted = isSummaryRedacted(event)
            eventFacts.append(TimeMdSummaryRollupEventFact(
                eventID: event.id.uuidString,
                kind: event.kind,
                occurredAt: event.occurredAt,
                sourceChannel: event.source.channel,
                deviceID: event.deviceID,
                redacted: redacted
            ))

            switch event.payload {
            case .appFocus(let payload):
                let key = appKey(for: event)
                switch payload.phase {
                case .started:
                    openFocusEvents[key] = event
                case .ended:
                    let startEvent = openFocusEvents[key]
                    let duration = payload.durationSeconds
                        ?? startEvent.map { max(0, event.occurredAt.timeIntervalSince($0.occurredAt)) }
                        ?? 0
                    openFocusEvents[key] = nil
                    guard duration > 0 else { continue }
                    let startedAt = startEvent?.occurredAt ?? event.occurredAt.addingTimeInterval(-duration)
                    let startRedacted = startEvent.map(isSummaryRedacted) ?? false
                    appFocusIntervals.append(TimeMdSummaryRollupAppFocusInterval(
                        endEventID: event.id.uuidString,
                        startEventID: startEvent?.id.uuidString,
                        sourceChannel: event.source.channel,
                        deviceID: event.deviceID,
                        key: key,
                        bundleIdentifier: event.context.bundleIdentifier ?? startEvent?.context.bundleIdentifier,
                        appName: event.context.appName ?? startEvent?.context.appName,
                        executablePath: event.context.executablePath ?? startEvent?.context.executablePath,
                        startedAt: startedAt,
                        endedAt: event.occurredAt,
                        durationSeconds: duration,
                        redactedEventCount: (redacted ? 1 : 0) + (startRedacted ? 1 : 0)
                    ))
                case .snapshot:
                    continue
                }

            case .webVisit(let payload):
                let domain = normalizedDomain(payload.domain.isEmpty ? event.context.domain : payload.domain)
                guard !domain.isEmpty else { continue }
                browserVisits.append(TimeMdSummaryRollupBrowserVisit(
                    eventID: event.id.uuidString,
                    sourceChannel: event.source.channel,
                    deviceID: event.deviceID,
                    domain: domain,
                    browser: payload.browser,
                    visitAt: payload.visitTime,
                    durationSeconds: payload.durationSeconds,
                    title: payload.title,
                    url: payload.url ?? event.context.url,
                    redacted: redacted
                ))

            case .keystroke(let payload):
                inputEvents.append(TimeMdSummaryRollupInputEvent(
                    eventID: event.id.uuidString,
                    sourceChannel: event.source.channel,
                    deviceID: event.deviceID,
                    occurredAt: event.occurredAt,
                    keyEventCount: 1,
                    rawCharacterEventCount: payload.character == nil ? 0 : 1,
                    secureInputRedactedKeyEventCount: (payload.secureInput || event.privacy.secureInputEnabled || event.privacy.contentRedacted) ? 1 : 0,
                    cursorMoveCount: 0,
                    cursorClickCount: 0,
                    scrollEventCount: 0,
                    redacted: redacted
                ))

            case .cursor(let payload):
                let moveCount: Int
                let clickCount: Int
                switch payload.kind {
                case .moved, .dragged:
                    moveCount = 1
                    clickCount = 0
                case .buttonDown:
                    moveCount = 0
                    clickCount = 1
                case .buttonUp:
                    moveCount = 0
                    clickCount = 0
                }
                inputEvents.append(TimeMdSummaryRollupInputEvent(
                    eventID: event.id.uuidString,
                    sourceChannel: event.source.channel,
                    deviceID: event.deviceID,
                    occurredAt: event.occurredAt,
                    keyEventCount: 0,
                    rawCharacterEventCount: 0,
                    secureInputRedactedKeyEventCount: 0,
                    cursorMoveCount: moveCount,
                    cursorClickCount: clickCount,
                    scrollEventCount: 0,
                    redacted: redacted
                ))

            case .scroll:
                inputEvents.append(TimeMdSummaryRollupInputEvent(
                    eventID: event.id.uuidString,
                    sourceChannel: event.source.channel,
                    deviceID: event.deviceID,
                    occurredAt: event.occurredAt,
                    keyEventCount: 0,
                    rawCharacterEventCount: 0,
                    secureInputRedactedKeyEventCount: 0,
                    cursorMoveCount: 0,
                    cursorClickCount: 0,
                    scrollEventCount: 1,
                    redacted: redacted
                ))

            default:
                continue
            }
        }

        return TimeMdSummaryRollupSnapshot(
            rawStats: rawStats,
            eventFacts: eventFacts,
            appFocusIntervals: appFocusIntervals,
            browserVisits: browserVisits,
            inputEvents: inputEvents
        )
    }

    private nonisolated static func summaryEventSort(_ lhs: TimeMdEvent, _ rhs: TimeMdEvent) -> Bool {
        if lhs.occurredAt == rhs.occurredAt { return lhs.observedAt < rhs.observedAt }
        return lhs.occurredAt < rhs.occurredAt
    }

    private nonisolated static func isSummaryRedacted(_ event: TimeMdEvent) -> Bool {
        event.privacy.contentRedacted || event.privacy.secureInputEnabled || event.privacy.privateBrowsingDetected
    }

    private nonisolated static func appKey(for event: TimeMdEvent) -> String {
        if let bundleIdentifier = event.context.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleIdentifier.isEmpty {
            return "bundle:\(bundleIdentifier)"
        }
        if let executablePath = event.context.executablePath?.trimmingCharacters(in: .whitespacesAndNewlines), !executablePath.isEmpty {
            return "path:\(executablePath)"
        }
        if let appName = event.context.appName?.trimmingCharacters(in: .whitespacesAndNewlines), !appName.isEmpty {
            return "name:\(appName)"
        }
        if let pid = event.context.processIdentifier {
            return "pid:\(pid)"
        }
        return "unknown"
    }

    private nonisolated static func normalizedDomain(_ domain: String?) -> String {
        let trimmed = (domain ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if trimmed.hasPrefix("www.") {
            return String(trimmed.dropFirst(4))
        }
        return trimmed
    }

    // MARK: - Schema

    @discardableResult
    private func openIfNeeded() throws -> OpaquePointer {
        if let db = connection.db { return db }

        var handle: OpaquePointer?
        let result = sqlite3_open_v2(
            databaseURL.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard result == SQLITE_OK, let handle else {
            let message: String
            if let handle {
                message = String(cString: sqlite3_errmsg(handle))
                sqlite3_close(handle)
            } else {
                message = "sqlite3_open_v2 returned \(result)"
            }
            throw TimeMdStorageError.databaseOpenFailed(path: databaseURL.path, message: message)
        }

        connection.db = handle
        sqlite3_busy_timeout(handle, 5_000)
        if enableWAL {
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA synchronous=NORMAL")
        }
        try ensureSchema()
        return handle
    }

    private func ensureSchema() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS timemd_events (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            occurred_at REAL NOT NULL,
            observed_at REAL NOT NULL,
            source_name TEXT NOT NULL,
            source_version TEXT,
            source_channel TEXT NOT NULL,
            device_id TEXT NOT NULL,
            privacy_json TEXT NOT NULL,
            context_json TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            inserted_at REAL NOT NULL DEFAULT (unixepoch('subsec'))
        );
        CREATE INDEX IF NOT EXISTS idx_timemd_events_occurred_at ON timemd_events(occurred_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_events_kind_occurred_at ON timemd_events(kind, occurred_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_events_source_occurred_at ON timemd_events(source_channel, occurred_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_events_device_occurred_at ON timemd_events(device_id, occurred_at);

        CREATE TABLE IF NOT EXISTS timemd_schema_migrations (
            key TEXT PRIMARY KEY,
            applied_at REAL NOT NULL DEFAULT (unixepoch('subsec'))
        );
        INSERT OR IGNORE INTO timemd_schema_migrations(key) VALUES ('raw_events_v1');
        INSERT OR IGNORE INTO timemd_schema_migrations(key) VALUES ('summary_rollups_v1');

        CREATE TABLE IF NOT EXISTS timemd_rollup_metadata (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at REAL NOT NULL DEFAULT (unixepoch('subsec'))
        );

        CREATE TABLE IF NOT EXISTS timemd_rollup_event_facts (
            event_id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            occurred_at REAL NOT NULL,
            source_channel TEXT NOT NULL,
            device_id TEXT NOT NULL,
            redacted INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_event_facts_time ON timemd_rollup_event_facts(occurred_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_event_facts_kind_time ON timemd_rollup_event_facts(kind, occurred_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_event_facts_source_time ON timemd_rollup_event_facts(source_channel, occurred_at);

        CREATE TABLE IF NOT EXISTS timemd_rollup_app_focus_intervals (
            end_event_id TEXT PRIMARY KEY,
            start_event_id TEXT,
            source_channel TEXT NOT NULL,
            device_id TEXT NOT NULL,
            key TEXT NOT NULL,
            bundle_identifier TEXT,
            app_name TEXT,
            executable_path TEXT,
            started_at REAL NOT NULL,
            ended_at REAL NOT NULL,
            duration_seconds REAL NOT NULL,
            redacted_event_count INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_app_focus_intervals_ended ON timemd_rollup_app_focus_intervals(ended_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_app_focus_intervals_source_ended ON timemd_rollup_app_focus_intervals(source_channel, ended_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_app_focus_intervals_key ON timemd_rollup_app_focus_intervals(key);

        CREATE TABLE IF NOT EXISTS timemd_rollup_browser_visits (
            event_id TEXT PRIMARY KEY,
            source_channel TEXT NOT NULL,
            device_id TEXT NOT NULL,
            domain TEXT NOT NULL,
            browser TEXT NOT NULL,
            visit_at REAL NOT NULL,
            duration_seconds REAL,
            title TEXT,
            url TEXT,
            redacted INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_browser_visits_visit ON timemd_rollup_browser_visits(visit_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_browser_visits_domain ON timemd_rollup_browser_visits(domain, browser);
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_browser_visits_source_visit ON timemd_rollup_browser_visits(source_channel, visit_at);

        CREATE TABLE IF NOT EXISTS timemd_rollup_input_events (
            event_id TEXT PRIMARY KEY,
            source_channel TEXT NOT NULL,
            device_id TEXT NOT NULL,
            occurred_at REAL NOT NULL,
            key_event_count INTEGER NOT NULL DEFAULT 0,
            raw_character_event_count INTEGER NOT NULL DEFAULT 0,
            secure_input_redacted_key_event_count INTEGER NOT NULL DEFAULT 0,
            cursor_move_count INTEGER NOT NULL DEFAULT 0,
            cursor_click_count INTEGER NOT NULL DEFAULT 0,
            scroll_event_count INTEGER NOT NULL DEFAULT 0,
            redacted INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_input_events_time ON timemd_rollup_input_events(occurred_at);
        CREATE INDEX IF NOT EXISTS idx_timemd_rollup_input_events_source_time ON timemd_rollup_input_events(source_channel, occurred_at);
        """)
    }

    private func execute(_ sql: String) throws {
        let db = try openIfNeeded()
        var errorPointer: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &errorPointer)
        guard result == SQLITE_OK else {
            let message: String
            if let errorPointer {
                message = String(cString: errorPointer)
                sqlite3_free(errorPointer)
            } else {
                message = String(cString: sqlite3_errmsg(db))
            }
            throw TimeMdStorageError.sqlite(path: databaseURL.path, message: message)
        }
    }

    // MARK: - Rollup SQL helpers

    private func rollupMetadataValue(for key: String) throws -> String? {
        let db = try openIfNeeded()
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM timemd_rollup_metadata WHERE key = ? LIMIT 1", -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError()
        }
        defer { sqlite3_finalize(statement) }
        try bind(.text(key), to: statement, at: 1)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return columnText(statement, 0)
    }

    private func upsertRollupMetadata(key: String, value: String) throws {
        let db = try openIfNeeded()
        let sql = """
        INSERT INTO timemd_rollup_metadata(key, value, updated_at)
        VALUES (?, ?, unixepoch('subsec'))
        ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw sqliteError()
        }
        defer { sqlite3_finalize(statement) }
        try bind(.text(key), to: statement, at: 1)
        try bind(.text(value), to: statement, at: 2)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError() }
    }

    private func insertEventFacts(_ rows: [TimeMdSummaryRollupEventFact]) throws {
        guard !rows.isEmpty else { return }
        let db = try openIfNeeded()
        let sql = """
        INSERT OR REPLACE INTO timemd_rollup_event_facts(
            event_id, kind, occurred_at, source_channel, device_id, redacted
        ) VALUES (?, ?, ?, ?, ?, ?)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }

        for row in rows {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(.text(row.eventID), to: statement, at: 1)
            try bind(.text(row.kind.rawValue), to: statement, at: 2)
            try bind(.double(row.occurredAt.timeIntervalSince1970), to: statement, at: 3)
            try bind(.text(row.sourceChannel.rawValue), to: statement, at: 4)
            try bind(.text(row.deviceID), to: statement, at: 5)
            try bind(.int(row.redacted ? 1 : 0), to: statement, at: 6)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError() }
        }
    }

    private func insertAppFocusIntervals(_ rows: [TimeMdSummaryRollupAppFocusInterval]) throws {
        guard !rows.isEmpty else { return }
        let db = try openIfNeeded()
        let sql = """
        INSERT OR REPLACE INTO timemd_rollup_app_focus_intervals(
            end_event_id, start_event_id, source_channel, device_id, key,
            bundle_identifier, app_name, executable_path,
            started_at, ended_at, duration_seconds, redacted_event_count
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }

        for row in rows {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(.text(row.endEventID), to: statement, at: 1)
            try bind(.optionalText(row.startEventID), to: statement, at: 2)
            try bind(.text(row.sourceChannel.rawValue), to: statement, at: 3)
            try bind(.text(row.deviceID), to: statement, at: 4)
            try bind(.text(row.key), to: statement, at: 5)
            try bind(.optionalText(row.bundleIdentifier), to: statement, at: 6)
            try bind(.optionalText(row.appName), to: statement, at: 7)
            try bind(.optionalText(row.executablePath), to: statement, at: 8)
            try bind(.double(row.startedAt.timeIntervalSince1970), to: statement, at: 9)
            try bind(.double(row.endedAt.timeIntervalSince1970), to: statement, at: 10)
            try bind(.double(row.durationSeconds), to: statement, at: 11)
            try bind(.int(row.redactedEventCount), to: statement, at: 12)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError() }
        }
    }

    private func insertBrowserVisits(_ rows: [TimeMdSummaryRollupBrowserVisit]) throws {
        guard !rows.isEmpty else { return }
        let db = try openIfNeeded()
        let sql = """
        INSERT OR REPLACE INTO timemd_rollup_browser_visits(
            event_id, source_channel, device_id, domain, browser, visit_at,
            duration_seconds, title, url, redacted
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }

        for row in rows {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(.text(row.eventID), to: statement, at: 1)
            try bind(.text(row.sourceChannel.rawValue), to: statement, at: 2)
            try bind(.text(row.deviceID), to: statement, at: 3)
            try bind(.text(row.domain), to: statement, at: 4)
            try bind(.text(row.browser.rawValue), to: statement, at: 5)
            try bind(.double(row.visitAt.timeIntervalSince1970), to: statement, at: 6)
            if let durationSeconds = row.durationSeconds {
                try bind(.double(durationSeconds), to: statement, at: 7)
            } else {
                try bind(.null, to: statement, at: 7)
            }
            try bind(.optionalText(row.title), to: statement, at: 8)
            try bind(.optionalText(row.url), to: statement, at: 9)
            try bind(.int(row.redacted ? 1 : 0), to: statement, at: 10)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError() }
        }
    }

    private func insertInputEvents(_ rows: [TimeMdSummaryRollupInputEvent]) throws {
        guard !rows.isEmpty else { return }
        let db = try openIfNeeded()
        let sql = """
        INSERT OR REPLACE INTO timemd_rollup_input_events(
            event_id, source_channel, device_id, occurred_at,
            key_event_count, raw_character_event_count, secure_input_redacted_key_event_count,
            cursor_move_count, cursor_click_count, scroll_event_count, redacted
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }

        for row in rows {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(.text(row.eventID), to: statement, at: 1)
            try bind(.text(row.sourceChannel.rawValue), to: statement, at: 2)
            try bind(.text(row.deviceID), to: statement, at: 3)
            try bind(.double(row.occurredAt.timeIntervalSince1970), to: statement, at: 4)
            try bind(.int(row.keyEventCount), to: statement, at: 5)
            try bind(.int(row.rawCharacterEventCount), to: statement, at: 6)
            try bind(.int(row.secureInputRedactedKeyEventCount), to: statement, at: 7)
            try bind(.int(row.cursorMoveCount), to: statement, at: 8)
            try bind(.int(row.cursorClickCount), to: statement, at: 9)
            try bind(.int(row.scrollEventCount), to: statement, at: 10)
            try bind(.int(row.redacted ? 1 : 0), to: statement, at: 11)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw sqliteError() }
        }
    }

    private func queryEventFactTotals(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>
    ) throws -> TimeMdSummaryRollupTotals {
        let db = try openIfNeeded()
        var clauses: [String] = []
        var bindings: [SQLiteEventStoreBinding] = []
        appendKindFilter(to: &clauses, bindings: &bindings, kinds: Self.summaryRollupKinds)
        appendRangeAndSourceFilters(
            timestampColumn: "occurred_at",
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            clauses: &clauses,
            bindings: &bindings
        )
        let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
        let sql = """
        SELECT COUNT(*), COALESCE(SUM(redacted), 0), MIN(occurred_at), MAX(occurred_at)
        FROM timemd_rollup_event_facts
        \(whereSQL)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        guard sqlite3_step(statement) == SQLITE_ROW else { throw sqliteError() }

        let first: Date? = sqlite3_column_type(statement, 2) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
        let last: Date? = sqlite3_column_type(statement, 3) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(statement, 3))
        return TimeMdSummaryRollupTotals(
            totalEventCount: Int(sqlite3_column_int64(statement, 0)),
            redactedEventCount: Int(sqlite3_column_int64(statement, 1)),
            firstOccurredAt: first,
            lastOccurredAt: last
        )
    }

    private func queryAppUsageRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        limit: Int
    ) throws -> [TimeMdVNextAppUsageSummary] {
        let db = try openIfNeeded()
        var clauses: [String] = []
        var bindings: [SQLiteEventStoreBinding] = []
        appendRangeAndSourceFilters(
            timestampColumn: "ended_at",
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            clauses: &clauses,
            bindings: &bindings
        )
        let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
        let sql = """
        SELECT key, bundle_identifier, app_name, executable_path,
               SUM(duration_seconds) AS total_seconds,
               COUNT(*) AS interval_count,
               MIN(started_at) AS first_seen_at,
               MAX(ended_at) AS last_seen_at
        FROM timemd_rollup_app_focus_intervals
        \(whereSQL)
        GROUP BY key
        ORDER BY total_seconds DESC,
                 COALESCE(app_name, bundle_identifier, executable_path, key) ASC,
                 COALESCE(bundle_identifier, '') ASC
        LIMIT ?
        """
        bindings.append(.int(limit))

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)

        var rows: [TimeMdVNextAppUsageSummary] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw sqliteError() }
            guard let key = columnText(statement, 0) else { continue }
            rows.append(TimeMdVNextAppUsageSummary(
                key: key,
                bundleIdentifier: columnText(statement, 1),
                appName: columnText(statement, 2),
                executablePath: columnText(statement, 3),
                durationSeconds: sqlite3_column_double(statement, 4),
                focusIntervalCount: Int(sqlite3_column_int64(statement, 5)),
                firstSeenAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6)),
                lastSeenAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 7))
            ))
        }
        return rows
    }

    private func queryAppFocusIntervalRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        limit: Int
    ) throws -> [TimeMdVNextAppFocusInterval] {
        let db = try openIfNeeded()
        var clauses: [String] = []
        var bindings: [SQLiteEventStoreBinding] = []
        if let startDate {
            clauses.append("ended_at >= ?")
            bindings.append(.double(startDate.timeIntervalSince1970))
        }
        if let endDate {
            clauses.append("started_at <= ?")
            bindings.append(.double(endDate.timeIntervalSince1970))
        }
        if !sourceChannels.isEmpty {
            let sortedChannels = sourceChannels.sorted { $0.rawValue < $1.rawValue }
            clauses.append("source_channel IN (\(Array(repeating: "?", count: sortedChannels.count).joined(separator: ", ")))")
            bindings.append(contentsOf: sortedChannels.map { .text($0.rawValue) })
        }
        let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
        let sql = """
        SELECT end_event_id, start_event_id, source_channel, device_id, key,
               bundle_identifier, app_name, executable_path,
               started_at, ended_at, duration_seconds, redacted_event_count
        FROM timemd_rollup_app_focus_intervals
        \(whereSQL)
        ORDER BY started_at ASC, ended_at ASC
        LIMIT ?
        """
        bindings.append(.int(limit))

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)

        var rows: [TimeMdVNextAppFocusInterval] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw sqliteError() }
            guard let endEventID = columnText(statement, 0),
                  let channelRaw = columnText(statement, 2),
                  let sourceChannel = TimeMdSourceChannel(rawValue: channelRaw),
                  let deviceID = columnText(statement, 3),
                  let key = columnText(statement, 4) else { continue }
            rows.append(TimeMdVNextAppFocusInterval(
                endEventID: endEventID,
                startEventID: columnText(statement, 1),
                sourceChannel: sourceChannel,
                deviceID: deviceID,
                key: key,
                bundleIdentifier: columnText(statement, 5),
                appName: columnText(statement, 6),
                executablePath: columnText(statement, 7),
                startedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 8)),
                endedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 9)),
                durationSeconds: sqlite3_column_double(statement, 10),
                redactedEventCount: Int(sqlite3_column_int64(statement, 11))
            ))
        }
        return rows
    }

    private func queryBrowserUsageRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        limit: Int
    ) throws -> [TimeMdVNextBrowserUsageSummary] {
        let db = try openIfNeeded()
        var clauses: [String] = []
        var bindings: [SQLiteEventStoreBinding] = []
        appendRangeAndSourceFilters(
            timestampColumn: "visit_at",
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            clauses: &clauses,
            bindings: &bindings
        )
        let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
        let sql = """
        SELECT domain, browser, COUNT(*) AS visit_count,
               SUM(CASE WHEN duration_seconds IS NULL THEN 0 ELSE duration_seconds END) AS total_duration_seconds,
               SUM(CASE WHEN duration_seconds IS NULL THEN 0 ELSE 1 END) AS duration_count,
               MIN(visit_at) AS first_visit_at,
               MAX(visit_at) AS last_visit_at
        FROM timemd_rollup_browser_visits
        \(whereSQL)
        GROUP BY domain, browser
        ORDER BY visit_count DESC, domain ASC, browser ASC
        LIMIT ?
        """
        bindings.append(.int(limit))

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)

        var rows: [TimeMdVNextBrowserUsageSummary] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw sqliteError() }
            guard let domain = columnText(statement, 0) else { continue }
            let browserRaw = columnText(statement, 1) ?? TimeMdBrowser.other.rawValue
            let browser = TimeMdBrowser(rawValue: browserRaw) ?? .other
            let latest = try latestBrowserVisitMetadata(
                domain: domain,
                browser: browser,
                startDate: startDate,
                endDate: endDate,
                sourceChannels: sourceChannels
            )
            rows.append(TimeMdVNextBrowserUsageSummary(
                domain: domain,
                browser: browser,
                visitCount: Int(sqlite3_column_int64(statement, 2)),
                totalDurationSeconds: sqlite3_column_int64(statement, 4) > 0 ? sqlite3_column_double(statement, 3) : nil,
                firstVisitAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                lastVisitAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6)),
                latestTitle: latest.title,
                latestURL: latest.url
            ))
        }
        return rows
    }

    private func queryBrowserVisitRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        browser: TimeMdBrowser?,
        domain: String?,
        limit: Int,
        ascending: Bool
    ) throws -> [TimeMdVNextBrowserVisit] {
        let db = try openIfNeeded()
        var clauses: [String] = []
        var bindings: [SQLiteEventStoreBinding] = []
        appendRangeAndSourceFilters(
            timestampColumn: "visit_at",
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            clauses: &clauses,
            bindings: &bindings
        )
        if let browser {
            clauses.append("browser = ?")
            bindings.append(.text(browser.rawValue))
        }
        let normalizedDomain = Self.normalizedDomain(domain)
        if !normalizedDomain.isEmpty {
            clauses.append("domain = ?")
            bindings.append(.text(normalizedDomain))
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
        let orderSQL = ascending ? "ASC" : "DESC"
        let sql = """
        SELECT event_id, source_channel, device_id, domain, browser,
               visit_at, duration_seconds, title, url, redacted
        FROM timemd_rollup_browser_visits
        \(whereSQL)
        ORDER BY visit_at \(orderSQL), event_id \(orderSQL)
        LIMIT ?
        """
        bindings.append(.int(limit))

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)

        var rows: [TimeMdVNextBrowserVisit] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw sqliteError() }
            guard let eventID = columnText(statement, 0),
                  let channelRaw = columnText(statement, 1),
                  let sourceChannel = TimeMdSourceChannel(rawValue: channelRaw),
                  let deviceID = columnText(statement, 2),
                  let domain = columnText(statement, 3) else { continue }
            let browserRaw = columnText(statement, 4) ?? TimeMdBrowser.other.rawValue
            rows.append(TimeMdVNextBrowserVisit(
                eventID: eventID,
                sourceChannel: sourceChannel,
                deviceID: deviceID,
                domain: domain,
                browser: TimeMdBrowser(rawValue: browserRaw) ?? .other,
                visitAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                durationSeconds: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 6),
                title: columnText(statement, 7),
                url: columnText(statement, 8),
                redacted: sqlite3_column_int64(statement, 9) != 0
            ))
        }
        return rows
    }

    private func latestBrowserVisitMetadata(
        domain: String,
        browser: TimeMdBrowser,
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>
    ) throws -> (title: String?, url: String?) {
        let db = try openIfNeeded()
        var clauses = ["domain = ?", "browser = ?"]
        var bindings: [SQLiteEventStoreBinding] = [.text(domain), .text(browser.rawValue)]
        appendRangeAndSourceFilters(
            timestampColumn: "visit_at",
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            clauses: &clauses,
            bindings: &bindings
        )
        let sql = """
        SELECT title, url
        FROM timemd_rollup_browser_visits
        WHERE \(clauses.joined(separator: " AND "))
        ORDER BY visit_at DESC
        LIMIT 1
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        guard sqlite3_step(statement) == SQLITE_ROW else { return (nil, nil) }
        return (columnText(statement, 0), columnText(statement, 1))
    }

    private func queryInputSummaryRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>
    ) throws -> TimeMdVNextInputSummary {
        let db = try openIfNeeded()
        var clauses: [String] = []
        var bindings: [SQLiteEventStoreBinding] = []
        appendRangeAndSourceFilters(
            timestampColumn: "occurred_at",
            startDate: startDate,
            endDate: endDate,
            sourceChannels: sourceChannels,
            clauses: &clauses,
            bindings: &bindings
        )
        let whereSQL = clauses.isEmpty ? "" : "WHERE \(clauses.joined(separator: " AND "))"
        let sql = """
        SELECT COALESCE(SUM(key_event_count), 0),
               COALESCE(SUM(raw_character_event_count), 0),
               COALESCE(SUM(secure_input_redacted_key_event_count), 0),
               COALESCE(SUM(cursor_move_count), 0),
               COALESCE(SUM(cursor_click_count), 0),
               COALESCE(SUM(scroll_event_count), 0)
        FROM timemd_rollup_input_events
        \(whereSQL)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw sqliteError() }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement)
        guard sqlite3_step(statement) == SQLITE_ROW else { throw sqliteError() }
        return TimeMdVNextInputSummary(
            keyEventCount: Int(sqlite3_column_int64(statement, 0)),
            rawCharacterEventCount: Int(sqlite3_column_int64(statement, 1)),
            secureInputRedactedKeyEventCount: Int(sqlite3_column_int64(statement, 2)),
            cursorMoveCount: Int(sqlite3_column_int64(statement, 3)),
            cursorClickCount: Int(sqlite3_column_int64(statement, 4)),
            scrollEventCount: Int(sqlite3_column_int64(statement, 5))
        )
    }

    private func appendKindFilter(
        to clauses: inout [String],
        bindings: inout [SQLiteEventStoreBinding],
        kinds: Set<TimeMdEventKind>
    ) {
        guard !kinds.isEmpty else { return }
        let sortedKinds = kinds.sorted { $0.rawValue < $1.rawValue }
        clauses.append("kind IN (\(Array(repeating: "?", count: sortedKinds.count).joined(separator: ", ")))")
        bindings.append(contentsOf: sortedKinds.map { .text($0.rawValue) })
    }

    private func appendRangeAndSourceFilters(
        timestampColumn: String,
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        clauses: inout [String],
        bindings: inout [SQLiteEventStoreBinding]
    ) {
        if let startDate {
            clauses.append("\(timestampColumn) >= ?")
            bindings.append(.double(startDate.timeIntervalSince1970))
        }
        if let endDate {
            clauses.append("\(timestampColumn) <= ?")
            bindings.append(.double(endDate.timeIntervalSince1970))
        }
        if !sourceChannels.isEmpty {
            let sortedChannels = sourceChannels.sorted { $0.rawValue < $1.rawValue }
            clauses.append("source_channel IN (\(Array(repeating: "?", count: sortedChannels.count).joined(separator: ", ")))")
            bindings.append(contentsOf: sortedChannels.map { .text($0.rawValue) })
        }
    }

    private func bind(_ bindings: [SQLiteEventStoreBinding], to statement: OpaquePointer) throws {
        for (index, binding) in bindings.enumerated() {
            try bind(binding, to: statement, at: Int32(index + 1))
        }
    }

    // MARK: - Encoding / decoding

    private func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(value)
            guard let string = String(data: data, encoding: .utf8) else {
                throw TimeMdStorageError.encodingFailed("Encoded JSON was not valid UTF-8.")
            }
            return string
        } catch let error as TimeMdStorageError {
            throw error
        } catch {
            throw TimeMdStorageError.encodingFailed(error.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from string: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = string.data(using: .utf8) else {
            throw TimeMdStorageError.decodingFailed("Stored JSON was not valid UTF-8.")
        }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw TimeMdStorageError.decodingFailed(error.localizedDescription)
        }
    }

    private func decodeEvent(from statement: OpaquePointer) throws -> TimeMdEvent {
        guard let idString = columnText(statement, 0),
              let id = UUID(uuidString: idString),
              let kindString = columnText(statement, 1),
              let kind = TimeMdEventKind(rawValue: kindString),
              let sourceName = columnText(statement, 4),
              let sourceChannelString = columnText(statement, 6),
              let sourceChannel = TimeMdSourceChannel(rawValue: sourceChannelString),
              let deviceID = columnText(statement, 7),
              let privacyJSON = columnText(statement, 8),
              let contextJSON = columnText(statement, 9),
              let payloadJSON = columnText(statement, 10) else {
            throw TimeMdStorageError.decodingFailed("Missing required event columns.")
        }

        return TimeMdEvent(
            id: id,
            kind: kind,
            occurredAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2)),
            observedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 3)),
            source: TimeMdEventSource(
                name: sourceName,
                version: columnText(statement, 5),
                channel: sourceChannel
            ),
            deviceID: deviceID,
            privacy: try decode(TimeMdPrivacyAnnotation.self, from: privacyJSON),
            context: try decode(TimeMdEventContext.self, from: contextJSON),
            payload: try decode(TimeMdEventPayload.self, from: payloadJSON)
        )
    }

    private func columnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard let value = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: value)
    }

    private func sqliteError() -> TimeMdStorageError {
        if let db = connection.db {
            return TimeMdStorageError.sqlite(
                path: databaseURL.path,
                message: String(cString: sqlite3_errmsg(db))
            )
        }
        return TimeMdStorageError.sqlite(path: databaseURL.path, message: "Database is not open.")
    }

    private func bind(_ binding: SQLiteEventStoreBinding, to statement: OpaquePointer, at index: Int32) throws {
        let result: Int32
        switch binding {
        case let .text(value):
            result = sqlite3_bind_text(statement, index, value, -1, SQLiteEventStoreConnection.transientDestructor)
        case let .optionalText(value):
            if let value {
                result = sqlite3_bind_text(statement, index, value, -1, SQLiteEventStoreConnection.transientDestructor)
            } else {
                result = sqlite3_bind_null(statement, index)
            }
        case let .double(value):
            result = sqlite3_bind_double(statement, index, value)
        case let .int(value):
            result = sqlite3_bind_int64(statement, index, sqlite3_int64(value))
        case .null:
            result = sqlite3_bind_null(statement, index)
        }

        guard result == SQLITE_OK else { throw sqliteError() }
    }
}

nonisolated private struct TimeMdSummaryRawStats: Sendable {
    var eventCount: Int
    var maxInsertedAt: Double?
}

nonisolated private struct TimeMdSummaryRollupSnapshot: Sendable {
    var rawStats: TimeMdSummaryRawStats
    var eventFacts: [TimeMdSummaryRollupEventFact]
    var appFocusIntervals: [TimeMdSummaryRollupAppFocusInterval]
    var browserVisits: [TimeMdSummaryRollupBrowserVisit]
    var inputEvents: [TimeMdSummaryRollupInputEvent]
}

nonisolated private struct TimeMdSummaryRollupEventFact: Sendable {
    var eventID: String
    var kind: TimeMdEventKind
    var occurredAt: Date
    var sourceChannel: TimeMdSourceChannel
    var deviceID: String
    var redacted: Bool
}

nonisolated private struct TimeMdSummaryRollupAppFocusInterval: Sendable {
    var endEventID: String
    var startEventID: String?
    var sourceChannel: TimeMdSourceChannel
    var deviceID: String
    var key: String
    var bundleIdentifier: String?
    var appName: String?
    var executablePath: String?
    var startedAt: Date
    var endedAt: Date
    var durationSeconds: Double
    var redactedEventCount: Int
}

nonisolated private struct TimeMdSummaryRollupBrowserVisit: Sendable {
    var eventID: String
    var sourceChannel: TimeMdSourceChannel
    var deviceID: String
    var domain: String
    var browser: TimeMdBrowser
    var visitAt: Date
    var durationSeconds: Double?
    var title: String?
    var url: String?
    var redacted: Bool
}

nonisolated private struct TimeMdSummaryRollupInputEvent: Sendable {
    var eventID: String
    var sourceChannel: TimeMdSourceChannel
    var deviceID: String
    var occurredAt: Date
    var keyEventCount: Int
    var rawCharacterEventCount: Int
    var secureInputRedactedKeyEventCount: Int
    var cursorMoveCount: Int
    var cursorClickCount: Int
    var scrollEventCount: Int
    var redacted: Bool
}

nonisolated private struct TimeMdSummaryRollupTotals: Sendable {
    var totalEventCount: Int
    var redactedEventCount: Int
    var firstOccurredAt: Date?
    var lastOccurredAt: Date?
}

nonisolated private enum SQLiteEventStoreBinding {
    case text(String)
    case optionalText(String?)
    case double(Double)
    case int(Int)
    case null
}

nonisolated private final class SQLiteEventStoreConnection {
    static let transientDestructor = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    let path: String
    var db: OpaquePointer?

    init(path: String) {
        self.path = path
    }

    deinit {
        close()
    }

    func close() {
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
    }
}
