import Foundation
import SQLite3

struct HerdrTelemetryEventRecord: Sendable {
    let id: String
    let type: String
    let emittedAt: String
    let repoRoot: String?
    let workspaceID: String?
    let paneID: String?
    let agent: String?
    let agentStatus: String?
    let provider: String?
    let model: String?
    let payloadJSON: String

    let focusInterval: HerdrFocusIntervalRecord?
    let traceSummary: HerdrAgentTraceSummaryRecord?
}

struct HerdrFocusIntervalRecord: Sendable {
    let id: String
    let startedAt: String
    let endedAt: String
    let durationSeconds: Double
    let repoRoot: String?
    let cwd: String?
    let agent: String?
    let agentStatus: String?
    let provider: String?
    let model: String?
}

struct HerdrAgentTraceSummaryRecord: Sendable {
    let id: String
    let emittedAt: String
    let repoRoot: String?
    let agent: String?
    let provider: String?
    let model: String?
    let messageCount: Int?
    let toolCallCount: Int?
    let estimatedTokens: Int?
    let totalTokens: Int?
    let payloadJSON: String
}

struct HerdrRepoFocusSummary: Identifiable, Sendable, Equatable {
    let repoRoot: String
    let totalSeconds: Double
    let intervalCount: Int

    var id: String { repoRoot }
}

struct HerdrDailyFocusSummary: Identifiable, Sendable, Equatable {
    let day: String
    let totalSeconds: Double

    var id: String { day }
}

struct HerdrRecentTraceSummary: Identifiable, Sendable, Equatable {
    let id: String
    let emittedAt: String
    let repoRoot: String?
    let agent: String?
    let provider: String?
    let model: String?
    let messageCount: Int?
    let toolCallCount: Int?
    let tokenCount: Int?
    let hasExactTokens: Bool
}

struct HerdrTelemetryDashboardData: Sendable, Equatable {
    let totalEvents: Int
    let totalFocusSeconds: Double
    let focusIntervalCount: Int
    let traceSummaryCount: Int
    let messageCount: Int
    let toolCallCount: Int
    let tokenCount: Int
    let repoFocus: [HerdrRepoFocusSummary]
    let dailyFocus: [HerdrDailyFocusSummary]
    let recentTraces: [HerdrRecentTraceSummary]
}

struct HerdrTelemetryStoreImportResult: Sendable, Equatable {
    var insertedEvents: Int
    var insertedFocusIntervals: Int
    var insertedTraceSummaries: Int

    nonisolated init(
        insertedEvents: Int = 0,
        insertedFocusIntervals: Int = 0,
        insertedTraceSummaries: Int = 0
    ) {
        self.insertedEvents = insertedEvents
        self.insertedFocusIntervals = insertedFocusIntervals
        self.insertedTraceSummaries = insertedTraceSummaries
    }
}

enum HerdrTelemetryStore {
    nonisolated static func databaseURL() throws -> URL {
        let base = realHomeDirectory()
            .appendingPathComponent("Library/Application Support/time.md", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let url = base.appendingPathComponent("herdr-telemetry.db")
        try ensureSchema(at: url)
        return url
    }

    nonisolated static func importEvents(_ events: [HerdrTelemetryEventRecord]) throws -> HerdrTelemetryStoreImportResult {
        DataAccessContext.warnIfUnscopedQuery("HerdrTelemetryStore.importEvents")
        guard !events.isEmpty else { return HerdrTelemetryStoreImportResult() }

        let db = try openReadWrite()
        defer { sqlite3_close(db) }

        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else {
            throw sqliteError(db: db, path: "herdr_events")
        }

        do {
            var result = HerdrTelemetryStoreImportResult()

            for event in events {
                if try insertEvent(event, db: db) {
                    result.insertedEvents += 1
                }
                if let focusInterval = event.focusInterval, try insertFocusInterval(focusInterval, db: db) {
                    result.insertedFocusIntervals += 1
                }
                if let traceSummary = event.traceSummary, try insertTraceSummary(traceSummary, db: db) {
                    result.insertedTraceSummaries += 1
                }
            }

            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else {
                throw sqliteError(db: db, path: "herdr_events")
            }
            return result
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    nonisolated static func totalEventCount() throws -> Int {
        DataAccessContext.warnIfUnscopedQuery("HerdrTelemetryStore.totalEventCount")
        let db = try openReadOnly()
        defer { sqlite3_close(db) }
        return try queryInt(db: db, sql: "SELECT COUNT(*) FROM herdr_events")
    }

    nonisolated static func recentRepoFocus(limit: Int = 5) throws -> [HerdrRepoFocusSummary] {
        DataAccessContext.warnIfUnscopedQuery("HerdrTelemetryStore.recentRepoFocus")
        guard limit > 0 else { return [] }

        let db = try openReadOnly()
        defer { sqlite3_close(db) }

        let sql = """
        SELECT repo_root, SUM(duration_seconds), COUNT(*)
        FROM herdr_focus_intervals
        WHERE repo_root IS NOT NULL AND repo_root != ''
        GROUP BY repo_root
        ORDER BY SUM(duration_seconds) DESC
        LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_focus_intervals")
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int(statement, 1, Int32(min(limit, Int(Int32.max))))

        var rows: [HerdrRepoFocusSummary] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let repoRoot = columnText(statement, 0) else { continue }
            rows.append(HerdrRepoFocusSummary(
                repoRoot: repoRoot,
                totalSeconds: sqlite3_column_double(statement, 1),
                intervalCount: Int(sqlite3_column_int64(statement, 2))
            ))
        }
        return rows
    }

    nonisolated static func dashboardData(filters: FilterSnapshot? = nil, repoLimit: Int = 8, dayLimit: Int = 14, traceLimit: Int = 10) throws -> HerdrTelemetryDashboardData {
        DataAccessContext.warnIfUnscopedQuery("HerdrTelemetryStore.dashboardData")
        let db = try openReadOnly()
        defer { sqlite3_close(db) }

        let range = dateRange(from: filters)
        let totalEvents = try queryEventCount(db: db, range: range)
        let focusTotals = try queryFocusTotals(db: db, range: range)
        let traceTotals = try queryTraceTotals(db: db, range: range)

        return HerdrTelemetryDashboardData(
            totalEvents: totalEvents,
            totalFocusSeconds: focusTotals.seconds,
            focusIntervalCount: focusTotals.intervals,
            traceSummaryCount: traceTotals.traces,
            messageCount: traceTotals.messages,
            toolCallCount: traceTotals.toolCalls,
            tokenCount: traceTotals.tokens,
            repoFocus: try queryRepoFocus(db: db, range: range, limit: repoLimit),
            dailyFocus: try queryDailyFocus(db: db, range: range, limit: dayLimit),
            recentTraces: try queryRecentTraces(db: db, range: range, limit: traceLimit)
        )
    }

    // MARK: - Schema

    nonisolated private static func ensureSchema(at url: URL) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(
            url.path,
            &handle,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard result == SQLITE_OK, let db = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Failed to open Herdr telemetry database"
            if let handle { sqlite3_close(handle) }
            throw ScreenTimeDataError.sqlite(path: url.path, message: message)
        }
        defer { sqlite3_close(db) }

        sqlite3_exec(db, "PRAGMA journal_mode=WAL", nil, nil, nil)
        sqlite3_busy_timeout(db, 5000)

        let sql = """
        CREATE TABLE IF NOT EXISTS herdr_events (
          id TEXT PRIMARY KEY,
          type TEXT NOT NULL,
          emitted_at TEXT NOT NULL,
          repo_root TEXT,
          workspace_id TEXT,
          pane_id TEXT,
          agent TEXT,
          agent_status TEXT,
          provider TEXT,
          model TEXT,
          payload_json TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS herdr_focus_intervals (
          id TEXT PRIMARY KEY,
          started_at TEXT NOT NULL,
          ended_at TEXT NOT NULL,
          duration_seconds REAL NOT NULL,
          repo_root TEXT,
          cwd TEXT,
          agent TEXT,
          agent_status TEXT,
          provider TEXT,
          model TEXT
        );

        CREATE TABLE IF NOT EXISTS herdr_agent_trace_summaries (
          id TEXT PRIMARY KEY,
          emitted_at TEXT NOT NULL,
          repo_root TEXT,
          agent TEXT,
          provider TEXT,
          model TEXT,
          message_count INTEGER,
          tool_call_count INTEGER,
          estimated_tokens INTEGER,
          total_tokens INTEGER,
          payload_json TEXT NOT NULL
        );

        CREATE INDEX IF NOT EXISTS idx_herdr_events_type_emitted ON herdr_events(type, emitted_at);
        CREATE INDEX IF NOT EXISTS idx_herdr_events_repo_emitted ON herdr_events(repo_root, emitted_at);
        CREATE INDEX IF NOT EXISTS idx_herdr_focus_repo_started ON herdr_focus_intervals(repo_root, started_at);
        CREATE INDEX IF NOT EXISTS idx_herdr_trace_repo_emitted ON herdr_agent_trace_summaries(repo_root, emitted_at);
        """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw sqliteError(db: db, path: url.path)
        }
    }

    // MARK: - Inserts

    nonisolated private static func insertEvent(_ event: HerdrTelemetryEventRecord, db: OpaquePointer) throws -> Bool {
        let sql = """
        INSERT OR IGNORE INTO herdr_events
            (id, type, emitted_at, repo_root, workspace_id, pane_id, agent, agent_status, provider, model, payload_json)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_events")
        }
        defer { sqlite3_finalize(statement) }

        bindText(statement, 1, event.id)
        bindText(statement, 2, event.type)
        bindText(statement, 3, event.emittedAt)
        bindOptionalText(statement, 4, event.repoRoot)
        bindOptionalText(statement, 5, event.workspaceID)
        bindOptionalText(statement, 6, event.paneID)
        bindOptionalText(statement, 7, event.agent)
        bindOptionalText(statement, 8, event.agentStatus)
        bindOptionalText(statement, 9, event.provider)
        bindOptionalText(statement, 10, event.model)
        bindText(statement, 11, event.payloadJSON)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw sqliteError(db: db, path: "herdr_events")
        }
        return sqlite3_changes(db) > 0
    }

    nonisolated private static func insertFocusInterval(_ interval: HerdrFocusIntervalRecord, db: OpaquePointer) throws -> Bool {
        let sql = """
        INSERT OR IGNORE INTO herdr_focus_intervals
            (id, started_at, ended_at, duration_seconds, repo_root, cwd, agent, agent_status, provider, model)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_focus_intervals")
        }
        defer { sqlite3_finalize(statement) }

        bindText(statement, 1, interval.id)
        bindText(statement, 2, interval.startedAt)
        bindText(statement, 3, interval.endedAt)
        sqlite3_bind_double(statement, 4, interval.durationSeconds)
        bindOptionalText(statement, 5, interval.repoRoot)
        bindOptionalText(statement, 6, interval.cwd)
        bindOptionalText(statement, 7, interval.agent)
        bindOptionalText(statement, 8, interval.agentStatus)
        bindOptionalText(statement, 9, interval.provider)
        bindOptionalText(statement, 10, interval.model)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw sqliteError(db: db, path: "herdr_focus_intervals")
        }
        return sqlite3_changes(db) > 0
    }

    nonisolated private static func insertTraceSummary(_ summary: HerdrAgentTraceSummaryRecord, db: OpaquePointer) throws -> Bool {
        let sql = """
        INSERT OR IGNORE INTO herdr_agent_trace_summaries
            (id, emitted_at, repo_root, agent, provider, model, message_count, tool_call_count, estimated_tokens, total_tokens, payload_json)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_agent_trace_summaries")
        }
        defer { sqlite3_finalize(statement) }

        bindText(statement, 1, summary.id)
        bindText(statement, 2, summary.emittedAt)
        bindOptionalText(statement, 3, summary.repoRoot)
        bindOptionalText(statement, 4, summary.agent)
        bindOptionalText(statement, 5, summary.provider)
        bindOptionalText(statement, 6, summary.model)
        bindOptionalInt(statement, 7, summary.messageCount)
        bindOptionalInt(statement, 8, summary.toolCallCount)
        bindOptionalInt(statement, 9, summary.estimatedTokens)
        bindOptionalInt(statement, 10, summary.totalTokens)
        bindText(statement, 11, summary.payloadJSON)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw sqliteError(db: db, path: "herdr_agent_trace_summaries")
        }
        return sqlite3_changes(db) > 0
    }

    // MARK: - SQLite helpers

    nonisolated private static func openReadWrite() throws -> OpaquePointer {
        let url = try databaseURL()
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let db = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Failed to open Herdr telemetry database"
            if let handle { sqlite3_close(handle) }
            throw ScreenTimeDataError.sqlite(path: url.path, message: message)
        }
        sqlite3_busy_timeout(db, 5000)
        return db
    }

    nonisolated private static func openReadOnly() throws -> OpaquePointer {
        let url = try databaseURL()
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let db = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Failed to open Herdr telemetry database"
            if let handle { sqlite3_close(handle) }
            throw ScreenTimeDataError.sqlite(path: url.path, message: message)
        }
        sqlite3_busy_timeout(db, 5000)
        return db
    }

    nonisolated private static func queryInt(db: OpaquePointer, sql: String, bindings: [String] = []) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_events")
        }
        defer { sqlite3_finalize(statement) }
        bindTexts(statement, bindings)

        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(statement, 0))
    }

    nonisolated private static func queryEventCount(db: OpaquePointer, range: QueryDateRange?) throws -> Int {
        guard let range else {
            return try queryInt(db: db, sql: "SELECT COUNT(*) FROM herdr_events")
        }
        return try queryInt(
            db: db,
            sql: """
            SELECT COUNT(*)
            FROM herdr_events
            WHERE julianday(emitted_at) >= julianday(?) AND julianday(emitted_at) < julianday(?)
            """,
            bindings: [range.startISO, range.endISO]
        )
    }

    nonisolated private static func queryFocusTotals(db: OpaquePointer, range: QueryDateRange?) throws -> (seconds: Double, intervals: Int) {
        let sql: String
        let bindings: [String]
        if let range {
            sql = """
            SELECT COALESCE(SUM(\(overlapSecondsSQL)), 0), COUNT(*)
            FROM herdr_focus_intervals
            WHERE \(overlapWhereSQL)
            """
            bindings = [range.endISO, range.startISO, range.startISO, range.endISO]
        } else {
            sql = "SELECT COALESCE(SUM(duration_seconds), 0), COUNT(*) FROM herdr_focus_intervals"
            bindings = []
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_focus_intervals")
        }
        defer { sqlite3_finalize(statement) }
        bindTexts(statement, bindings)

        guard sqlite3_step(statement) == SQLITE_ROW else { return (0, 0) }
        return (sqlite3_column_double(statement, 0), Int(sqlite3_column_int64(statement, 1)))
    }

    nonisolated private static func queryTraceTotals(db: OpaquePointer, range: QueryDateRange?) throws -> (traces: Int, messages: Int, toolCalls: Int, tokens: Int) {
        let whereClause = range == nil ? "" : "WHERE julianday(emitted_at) >= julianday(?) AND julianday(emitted_at) < julianday(?)"
        let sql = """
        SELECT COUNT(*),
               COALESCE(SUM(message_count), 0),
               COALESCE(SUM(tool_call_count), 0),
               COALESCE(SUM(COALESCE(total_tokens, estimated_tokens, 0)), 0)
        FROM herdr_agent_trace_summaries
        \(whereClause)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_agent_trace_summaries")
        }
        defer { sqlite3_finalize(statement) }
        if let range { bindTexts(statement, [range.startISO, range.endISO]) }

        guard sqlite3_step(statement) == SQLITE_ROW else { return (0, 0, 0, 0) }
        return (
            Int(sqlite3_column_int64(statement, 0)),
            Int(sqlite3_column_int64(statement, 1)),
            Int(sqlite3_column_int64(statement, 2)),
            Int(sqlite3_column_int64(statement, 3))
        )
    }

    nonisolated private static func queryRepoFocus(db: OpaquePointer, range: QueryDateRange?, limit: Int) throws -> [HerdrRepoFocusSummary] {
        guard limit > 0 else { return [] }
        let secondsExpression = range == nil ? "duration_seconds" : overlapSecondsSQL
        let rangeCondition = range == nil ? "" : "AND \(overlapWhereSQL)"
        let sql = """
        SELECT repo_root, SUM(\(secondsExpression)) AS focus_seconds, COUNT(*)
        FROM herdr_focus_intervals
        WHERE repo_root IS NOT NULL AND repo_root != ''
        \(rangeCondition)
        GROUP BY repo_root
        ORDER BY focus_seconds DESC
        LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_focus_intervals")
        }
        defer { sqlite3_finalize(statement) }
        if let range {
            bindTexts(statement, [range.endISO, range.startISO, range.startISO, range.endISO])
            sqlite3_bind_int(statement, 5, Int32(min(limit, Int(Int32.max))))
        } else {
            sqlite3_bind_int(statement, 1, Int32(min(limit, Int(Int32.max))))
        }

        var rows: [HerdrRepoFocusSummary] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let repoRoot = columnText(statement, 0) else { continue }
            rows.append(HerdrRepoFocusSummary(
                repoRoot: repoRoot,
                totalSeconds: sqlite3_column_double(statement, 1),
                intervalCount: Int(sqlite3_column_int64(statement, 2))
            ))
        }
        return rows
    }

    nonisolated private static func queryDailyFocus(db: OpaquePointer, range: QueryDateRange?, limit: Int) throws -> [HerdrDailyFocusSummary] {
        guard limit > 0 else { return [] }
        let secondsExpression = range == nil ? "duration_seconds" : overlapSecondsSQL
        let whereClause = range == nil ? "" : "WHERE \(overlapWhereSQL)"
        let sql = """
        SELECT date(started_at, 'localtime'), SUM(\(secondsExpression))
        FROM herdr_focus_intervals
        \(whereClause)
        GROUP BY date(started_at, 'localtime')
        ORDER BY date(started_at, 'localtime') DESC
        LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_focus_intervals")
        }
        defer { sqlite3_finalize(statement) }
        if let range {
            bindTexts(statement, [range.endISO, range.startISO, range.startISO, range.endISO])
            sqlite3_bind_int(statement, 5, Int32(min(limit, Int(Int32.max))))
        } else {
            sqlite3_bind_int(statement, 1, Int32(min(limit, Int(Int32.max))))
        }

        var rows: [HerdrDailyFocusSummary] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let day = columnText(statement, 0) else { continue }
            rows.append(HerdrDailyFocusSummary(day: day, totalSeconds: sqlite3_column_double(statement, 1)))
        }
        return rows.reversed()
    }

    nonisolated private static func queryRecentTraces(db: OpaquePointer, range: QueryDateRange?, limit: Int) throws -> [HerdrRecentTraceSummary] {
        guard limit > 0 else { return [] }
        let whereClause = range == nil ? "" : "WHERE julianday(emitted_at) >= julianday(?) AND julianday(emitted_at) < julianday(?)"
        let sql = """
        SELECT id, emitted_at, repo_root, agent, provider, model, message_count, tool_call_count,
               COALESCE(total_tokens, estimated_tokens), total_tokens IS NOT NULL
        FROM herdr_agent_trace_summaries
        \(whereClause)
        ORDER BY emitted_at DESC
        LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            throw sqliteError(db: db, path: "herdr_agent_trace_summaries")
        }
        defer { sqlite3_finalize(statement) }
        if let range {
            bindTexts(statement, [range.startISO, range.endISO])
            sqlite3_bind_int(statement, 3, Int32(min(limit, Int(Int32.max))))
        } else {
            sqlite3_bind_int(statement, 1, Int32(min(limit, Int(Int32.max))))
        }

        var rows: [HerdrRecentTraceSummary] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = columnText(statement, 0), let emittedAt = columnText(statement, 1) else { continue }
            rows.append(HerdrRecentTraceSummary(
                id: id,
                emittedAt: emittedAt,
                repoRoot: columnText(statement, 2),
                agent: columnText(statement, 3),
                provider: columnText(statement, 4),
                model: columnText(statement, 5),
                messageCount: sqlite3_column_type(statement, 6) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, 6)),
                toolCallCount: sqlite3_column_type(statement, 7) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, 7)),
                tokenCount: sqlite3_column_type(statement, 8) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, 8)),
                hasExactTokens: sqlite3_column_int(statement, 9) != 0
            ))
        }
        return rows
    }

    private struct QueryDateRange: Sendable {
        let startISO: String
        let endISO: String
    }

    nonisolated private static let overlapSecondsSQL = "MAX(0, (MIN(julianday(ended_at), julianday(?)) - MAX(julianday(started_at), julianday(?))) * 86400.0)"
    nonisolated private static let overlapWhereSQL = "julianday(ended_at) > julianday(?) AND julianday(started_at) < julianday(?)"

    nonisolated private static func dateRange(from filters: FilterSnapshot?) -> QueryDateRange? {
        guard let filters else { return nil }
        let start = filters.startDate
        let end = filters.endDate > start ? filters.endDate : start.addingTimeInterval(0.001)
        return QueryDateRange(startISO: utcTimestamp(start), endISO: utcTimestamp(end))
    }

    nonisolated private static func utcTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    nonisolated private static func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, index, value, -1, transient)
    }

    nonisolated private static func bindTexts(_ statement: OpaquePointer, _ values: [String]) {
        for (offset, value) in values.enumerated() {
            bindText(statement, Int32(offset + 1), value)
        }
    }

    nonisolated private static func bindOptionalText(_ statement: OpaquePointer, _ index: Int32, _ value: String?) {
        guard let value, !value.isEmpty else {
            sqlite3_bind_null(statement, index)
            return
        }
        bindText(statement, index, value)
    }

    nonisolated private static func bindOptionalInt(_ statement: OpaquePointer, _ index: Int32, _ value: Int?) {
        guard let value else {
            sqlite3_bind_null(statement, index)
            return
        }
        sqlite3_bind_int64(statement, index, sqlite3_int64(value))
    }

    nonisolated private static func columnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(statement, index) != SQLITE_NULL,
              let cStr = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: cStr)
    }

    nonisolated private static func sqliteError(db: OpaquePointer, path: String) -> ScreenTimeDataError {
        ScreenTimeDataError.sqlite(path: path, message: String(cString: sqlite3_errmsg(db)))
    }
}
