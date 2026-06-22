import Foundation

enum HandlerError: Error, CustomStringConvertible {
    case missingArgument(String)
    case unknownTool(String)

    var description: String {
        switch self {
        case .missingArgument(let name): return "Missing required argument: \(name)"
        case .unknownTool(let name): return "Unknown tool: \(name)"
        }
    }
}

enum Handlers {
    static func dispatch(name: String, arguments: [String: Any]?, db: Database) throws -> String {
        let args = Args(raw: arguments)
        switch name {
        case "get_schema":          return schema(db: db)
        case "get_range_totals":    return try rangeTotals(args: args, db: db)
        case "get_today":           return try today(args: args, db: db)
        case "get_top_apps":        return try topApps(args: args, db: db)
        case "get_top_categories":  return try topCategories(args: args, db: db)
        case "get_sessions":        return try sessions(args: args, db: db)
        case "get_hourly_distribution": return try hourlyDistribution(args: args, db: db)
        case "get_daily_trend":     return try dailyTrend(args: args, db: db)
        case "get_weekday_breakdown": return try weekdayBreakdown(args: args, db: db)
        case "get_app_detail":      return try appDetail(args: args, db: db)
        case "get_web_usage":       return try streamAggregate(args: args, db: db, streamType: "web_usage")
        case "get_media_usage":     return try streamAggregate(args: args, db: db, streamType: "media_usage")
        case "get_longest_sessions": return try longestSessions(args: args, db: db)
        case "get_session_buckets": return try sessionBuckets(args: args, db: db)
        case "get_focus_blocks":    return try focusBlocks(args: args, db: db)
        case "get_context_switches": return try contextSwitches(args: args, db: db)
        case "get_app_transitions": return try appTransitions(args: args, db: db)
        case "get_devices":         return try devices(db: db)
        case "get_stream_types":    return try streamTypes(db: db)
        case "get_category_mappings": return try categoryMappings(db: db)
        case "compare_periods":     return try comparePeriods(args: args, db: db)
        case "get_heatmap":         return try heatmap(args: args, db: db)
        case "get_daily_app_breakdown": return try dailyAppBreakdown(args: args, db: db)
        case "get_category_trend":  return try categoryTrend(args: args, db: db)
        case "get_first_last_use":  return try firstLastUse(args: args, db: db)
        case "get_active_days":     return try activeDays(args: args, db: db)
        case "get_time_of_day_split": return try timeOfDaySplit(args: args, db: db)
        case "get_weekend_vs_weekday": return try weekendVsWeekday(args: args, db: db)
        case "get_new_apps":        return try newApps(args: args, db: db)
        case "get_abandoned_apps":  return try abandonedApps(args: args, db: db)
        case "get_usage_streaks":   return try usageStreaks(args: args, db: db)
        case "get_pickup_count":    return try pickupCount(args: args, db: db)
        case "get_typical_day":     return try typicalDay(args: args, db: db)
        case "get_metadata_hash_breakdown": return try metadataHashBreakdown(args: args, db: db)
        case "raw_query":           return try rawQuery(args: args, db: db)
        case "get_vnext_events":    return try vNextEvents(args: args, db: db)
        case "get_vnext_summary":   return try vNextSummary(args: args, db: db)
        case "get_cursor_heatmap":  return try cursorHeatmap(args: args, db: db)
        case "get_top_typed_words": return try topTypedWords(args: args, db: db)
        case "get_top_typed_keys":  return try topTypedKeys(args: args, db: db)
        case "get_typing_intensity": return try typingIntensity(args: args, db: db)
        case "get_input_event_counts": return try inputEventCounts(args: args, db: db)
        default: throw HandlerError.unknownTool(name)
        }
    }

    // MARK: - Argument wrapper

    private struct Args {
        let raw: [String: Any]?

        func string(_ key: String) -> String? {
            guard let value = raw?[key] else { return nil }
            if let s = value as? String { return s }
            if let n = value as? NSNumber { return n.stringValue }
            return nil
        }

        func requiredString(_ key: String) throws -> String {
            guard let s = string(key), !s.isEmpty else {
                throw HandlerError.missingArgument(key)
            }
            return s
        }

        func int(_ key: String, default fallback: Int) -> Int {
            guard let value = raw?[key] else { return fallback }
            if let i = value as? Int { return i }
            if let i = value as? Int64 { return Int(i) }
            if let d = value as? Double { return Int(d) }
            if let s = value as? String, let i = Int(s) { return i }
            return fallback
        }

        func double(_ key: String, default fallback: Double) -> Double {
            guard let value = raw?[key] else { return fallback }
            if let d = value as? Double { return d }
            if let i = value as? Int { return Double(i) }
            if let i = value as? Int64 { return Double(i) }
            if let s = value as? String, let d = Double(s) { return d }
            return fallback
        }
    }

    // MARK: - Deduplication helper

    /// Returns a SQL AND-fragment (including leading AND) that prefers
    /// direct_observation rows over knowledgeC rows on a per-session basis.
    /// A knowledgeC row is excluded only when a direct_observation row exists
    /// for the exact same (app_name, start_time) — so knowledgeC-only sessions
    /// (periods when the in-app tracker wasn't running) are preserved.
    ///
    /// After appending this to a WHERE clause, push two extra bindings:
    /// rangeStart and rangeEnd (same values used for the main time filter).
    /// These narrow the correlated subquery scan for better performance.
    private static func dedupClause(alias: String = "") -> String {
        let col      = alias.isEmpty ? "metadata_hash" : "\(alias).metadata_hash"
        let nameCol  = alias.isEmpty ? "app_name"      : "\(alias).app_name"
        let timeCol  = alias.isEmpty ? "start_time"    : "\(alias).start_time"
        return """
          AND (\(col) = 'direct_observation'
               OR NOT EXISTS (
                   SELECT 1 FROM usage _dedup
                   WHERE _dedup.app_name        = \(nameCol)
                     AND _dedup.start_time      = \(timeCol)
                     AND _dedup.metadata_hash   = 'direct_observation'
                     AND _dedup.start_time >= ?
                     AND _dedup.start_time <  ?
                   LIMIT 1
               ))
        """
    }

    // MARK: - App name resolution

    /// Resolves a user-friendly app name to the stored app_name (bundle ID).
    /// 1. Exact match — returned as-is.
    /// 2. Fuzzy: strips dots from bundle IDs and spaces from the query, then
    ///    does a case-insensitive LIKE. Picks the highest-usage match.
    ///    "World of Warcraft" → "worldofwarcraft" matches "com.blizzard.worldofwarcraft".
    /// 3. Falls back to the original input (query returns 0 rows gracefully).
    private static func resolveAppName(_ input: String, db: Database) throws -> String {
        // 1. Exact match
        let exact = try db.query(
            "SELECT app_name FROM usage WHERE app_name = ? LIMIT 1",
            bindings: [.text(input)]
        )
        if let match = exact.first?["app_name"] as? String { return match }

        // 2. Fuzzy: collapse dots in bundle IDs and spaces in the query, then LIKE
        let normalized = input.lowercased().replacingOccurrences(of: " ", with: "")
        let fuzzy = try db.query(
            """
            SELECT app_name, SUM(duration_seconds) AS total
            FROM usage
            WHERE REPLACE(LOWER(app_name), '.', '') LIKE ?
            GROUP BY app_name
            ORDER BY total DESC
            LIMIT 1
            """,
            bindings: [.text("%\(normalized)%")]
        )
        if let match = fuzzy.first?["app_name"] as? String { return match }

        // 3. No match — return original so the caller gets 0 results gracefully
        return input
    }

    // MARK: - Live session injection

    /// Returns the current in-progress session if its start falls within [rangeStart, now)
    /// and the range end is still in the future (i.e., this range covers the present moment).
    private static func liveSession(db: Database, rangeStart: String, rangeEnd: String) -> Database.CurrentSession? {
        let now = DateRange.format(Date())
        guard rangeEnd > now, rangeStart <= now else { return nil }
        guard let session = db.currentSession() else { return nil }
        // Sanity: session must have started within this range
        let sessionStart = DateRange.format(Date(timeIntervalSince1970: session.startTimestamp))
        guard sessionStart >= rangeStart else { return nil }
        return session
    }

    /// Injects live session seconds into an array of `[app_name, total_seconds, session_count]` rows.
    /// If the app already appears, its total is incremented. Otherwise a new row is appended.
    /// Result is re-sorted by total_seconds descending.
    private static func injectIntoAppRows(
        _ rows: [[String: Any]],
        appName: String,
        elapsed: Double
    ) -> [[String: Any]] {
        var mutable = rows
        if let idx = mutable.firstIndex(where: { $0["app_name"] as? String == appName }) {
            var row = mutable[idx]
            row["total_seconds"] = (row["total_seconds"] as? Double ?? 0) + elapsed
            mutable[idx] = row
        } else {
            mutable.append(["app_name": appName, "total_seconds": elapsed, "session_count": Int64(1)])
        }
        return mutable.sorted { ($0["total_seconds"] as? Double ?? 0) > ($1["total_seconds"] as? Double ?? 0) }
    }

    /// Injects live session seconds into an array of `[stream_type, total_seconds, session_count]` rows.
    private static func injectIntoStreamRows(
        _ rows: [[String: Any]],
        streamType: String,
        elapsed: Double
    ) -> [[String: Any]] {
        var mutable = rows
        if let idx = mutable.firstIndex(where: { $0["stream_type"] as? String == streamType }) {
            var row = mutable[idx]
            row["total_seconds"] = (row["total_seconds"] as? Double ?? 0) + elapsed
            mutable[idx] = row
        } else {
            mutable.append(["stream_type": streamType, "total_seconds": elapsed, "session_count": Int64(1)])
        }
        return mutable
    }

    // MARK: - Tool implementations

    private static func schema(db: Database) -> String {
        let schema: [String: Any] = [
            "database_path": Database.screentimeDBPath,
            "category_db_path": Database.categoryMappingsDBPath,
            "category_db_attached": db.hasCategoryMappings,
            "input_tracking_db_path": Database.inputTrackingDBPath,
            "input_tracking_db_attached": db.hasInputTrackingTable("keystroke_events"),
            "vnext_db_path": Database.vNextDBPath,
            "vnext_db_attached": db.hasVNextEventsTable(),
            "vnext_summary_rollups_available": db.hasVNextSummaryRollupTables(),
            "vnext_summary_rollups_fresh": (try? vNextSummaryRollupsAreFresh(db: db)) ?? false,
            "tables": [
                [
                    "name": "usage",
                    "description": "One row per observed app/web/media session. The primary time.md data source.",
                    "columns": [
                        ["name": "id", "type": "INTEGER", "description": "Auto-increment primary key."],
                        ["name": "app_name", "type": "TEXT", "description": "App bundle identifier or browser URL for web sessions."],
                        ["name": "duration_seconds", "type": "REAL", "description": "Session length in seconds."],
                        ["name": "start_time", "type": "TEXT", "description": "Local ISO-8601 datetime 'yyyy-MM-ddTHH:mm:ss'."],
                        ["name": "stream_type", "type": "TEXT", "description": "One of app_usage, web_usage, media_usage."],
                        ["name": "source_timestamp", "type": "REAL", "description": "Apple-epoch timestamp used for dedup."],
                        ["name": "device_id", "type": "TEXT", "description": "Hardware UUID of the source device (nullable)."],
                        ["name": "metadata_hash", "type": "TEXT", "description": "Source indicator e.g. 'direct_observation' (in-app tracker) or knowledgeC hashes."]
                    ]
                ],
                [
                    "name": "cat.app_category_map",
                    "description": "User-defined category for each app_name. Lives in a separate database attached as 'cat'.",
                    "columns": [
                        ["name": "app_name", "type": "TEXT", "description": "Primary key — matches usage.app_name."],
                        ["name": "category", "type": "TEXT", "description": "User-assigned category label."]
                    ]
                ],
                [
                    "name": "vn.timemd_events",
                    "description": "vNext append-only raw telemetry event stream. Lives in vnext/timemd.db attached as 'vn'. JSON columns decode into privacy/context/payload via get_vnext_events.",
                    "columns": [
                        ["name": "id", "type": "TEXT", "description": "UUID primary key."],
                        ["name": "kind", "type": "TEXT", "description": "Event kind: appFocusStarted, appFocusEnded, browserVisit, keystroke, cursor, scroll, trackingState, consent, exportRun, custom."],
                        ["name": "occurred_at", "type": "REAL", "description": "Unix epoch seconds when the event occurred."],
                        ["name": "observed_at", "type": "REAL", "description": "Unix epoch seconds when time.md observed/recorded it."],
                        ["name": "source_channel", "type": "TEXT", "description": "app, agent, cli, importJob, or test."],
                        ["name": "device_id", "type": "TEXT"],
                        ["name": "privacy_json", "type": "TEXT"],
                        ["name": "context_json", "type": "TEXT"],
                        ["name": "payload_json", "type": "TEXT"]
                    ]
                ],
                [
                    "name": "vn.timemd_rollup_*",
                    "description": "Materialized vNext summary projection tables for fast dashboard/MCP summaries. Rebuilt locally by the app/agent from vn.timemd_events when raw events change.",
                    "columns": [
                        ["name": "timemd_rollup_event_facts", "type": "table", "description": "One row per summary-relevant event with kind/time/source/redaction fields."],
                        ["name": "timemd_rollup_app_focus_intervals", "type": "table", "description": "Completed app focus intervals with duration and app identity fields."],
                        ["name": "timemd_rollup_browser_visits", "type": "table", "description": "Browser visit facts with normalized domain/browser/title/url fields."],
                        ["name": "timemd_rollup_input_events", "type": "table", "description": "Input event counters extracted from keystroke/cursor/scroll payloads."],
                    ]
                ],
                [
                    "name": "inp.keystroke_events",
                    "description": "Raw key-down events when input tracking is enabled. Lives in input-tracking.db attached as 'inp'.",
                    "columns": [
                        ["name": "ts", "type": "REAL", "description": "Unix epoch seconds."],
                        ["name": "bundle_id", "type": "TEXT", "description": "Frontmost app bundle ID at the time of the keystroke."],
                        ["name": "key_code", "type": "INTEGER", "description": "macOS virtual key code (or 0 if intensity-only level)."],
                        ["name": "char", "type": "TEXT", "description": "Captured character if 'Record actual letters' is on, else NULL."],
                        ["name": "secure_input", "type": "INTEGER", "description": "1 when macOS Secure Input was active (char dropped)."]
                    ]
                ],
                [
                    "name": "inp.mouse_events",
                    "description": "Raw mouse events. Includes moves (kind=0), clicks (1=down, 2=up), scrolls (3), drags (4).",
                    "columns": [
                        ["name": "ts", "type": "REAL", "description": "Unix epoch seconds."],
                        ["name": "bundle_id", "type": "TEXT"],
                        ["name": "kind", "type": "INTEGER", "description": "0=move 1=down 2=up 3=scroll 4=drag"],
                        ["name": "x", "type": "REAL"],
                        ["name": "y", "type": "REAL"],
                        ["name": "screen_id", "type": "INTEGER"]
                    ]
                ],
                [
                    "name": "inp.typed_words",
                    "description": "Hourly word-frequency aggregates derived from keystroke_events.",
                    "columns": [
                        ["name": "word", "type": "TEXT"],
                        ["name": "bundle_id", "type": "TEXT"],
                        ["name": "hour_bucket", "type": "TEXT", "description": "'yyyy-MM-dd HH:00' local time."],
                        ["name": "count", "type": "INTEGER"]
                    ]
                ],
                [
                    "name": "inp.cursor_heatmap_bins",
                    "description": "Hourly cursor heatmap aggregates (32-px bins) derived from mouse_events.",
                    "columns": [
                        ["name": "hour_bucket", "type": "TEXT"],
                        ["name": "bundle_id", "type": "TEXT"],
                        ["name": "screen_id", "type": "INTEGER"],
                        ["name": "bin_x", "type": "INTEGER"],
                        ["name": "bin_y", "type": "INTEGER"],
                        ["name": "samples", "type": "INTEGER"]
                    ]
                ]
            ],
            "stream_types": ["app_usage", "web_usage", "media_usage"],
            "metadata_hash_values": ["direct_observation", "knowledgeC (various hashes)"]
        ]
        return toJSON(schema)
    }

    private static func rangeTotals(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        var rows = try db.query(
            """
            SELECT stream_type, SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY stream_type
            ORDER BY total_seconds DESC
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        var grandTotal = rows.reduce(0.0) { $0 + ($1["total_seconds"] as? Double ?? 0) }
        if let live = liveSession(db: db, rangeStart: r.start, rangeEnd: r.end) {
            rows = injectIntoStreamRows(rows, streamType: live.streamType, elapsed: live.elapsedSeconds)
            grandTotal += live.elapsedSeconds
        }
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "total_seconds": grandTotal,
            "by_stream": rows
        ])
    }

    private static func today(args: Args, db: Database) throws -> String {
        let limit = max(1, min(args.int("limit", default: 20), 500))
        let r = try DateRange.parse(since: "today")
        var streams = try db.query(
            """
            SELECT stream_type, SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY stream_type
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        var topAppsRows = try db.query(
            """
            SELECT app_name, SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY app_name
            ORDER BY total_seconds DESC
            LIMIT ?
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end), .int(Int64(limit))]
        )
        var grandTotal = streams.reduce(0.0) { $0 + ($1["total_seconds"] as? Double ?? 0) }
        if let live = liveSession(db: db, rangeStart: r.start, rangeEnd: r.end) {
            streams = injectIntoStreamRows(streams, streamType: live.streamType, elapsed: live.elapsedSeconds)
            topAppsRows = injectIntoAppRows(topAppsRows, appName: live.appName, elapsed: live.elapsedSeconds)
            grandTotal += live.elapsedSeconds
        }
        return toJSON([
            "date": r.start,
            "total_seconds": grandTotal,
            "by_stream": streams,
            "top_apps": topAppsRows
        ])
    }

    private static func topApps(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 25), 500))
        let streamFilter = args.string("stream_type")
        var sql = """
        SELECT app_name, SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
        FROM usage
        WHERE start_time >= ? AND start_time < ?
        """
        var bindings: [SQLValue] = [.text(r.start), .text(r.end)]
        if let s = streamFilter {
            sql += " AND stream_type = ?"
            bindings.append(.text(s))
        }
        sql += dedupClause()
        bindings.append(contentsOf: [.text(r.start), .text(r.end)])
        sql += " GROUP BY app_name ORDER BY total_seconds DESC LIMIT ?"
        bindings.append(.int(Int64(limit)))
        var rows = try db.query(sql, bindings: bindings)
        // Only inject app_usage live session (skip if a different stream is filtered)
        if streamFilter == nil || streamFilter == "app_usage",
           let live = liveSession(db: db, rangeStart: r.start, rangeEnd: r.end),
           live.streamType == "app_usage" {
            rows = injectIntoAppRows(rows, appName: live.appName, elapsed: live.elapsedSeconds)
        }
        let streamValue: Any = streamFilter ?? NSNull()
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "stream_type": streamValue,
            "apps": rows
        ])
    }

    private static func topCategories(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 20), 500))
        guard db.hasCategoryMappings else {
            return toJSON([
                "range": ["start": r.start, "end": r.end],
                "categories": [] as [Any],
                "note": "No category mappings database found."
            ])
        }
        let rows = try db.query(
            """
            SELECT COALESCE(m.category, 'Uncategorized') AS category,
                   SUM(u.duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count,
                   COUNT(DISTINCT u.app_name) AS app_count
            FROM usage u
            LEFT JOIN cat.app_category_map m ON u.app_name = m.app_name
            WHERE u.start_time >= ? AND u.start_time < ?
            \(dedupClause(alias: "u"))
            GROUP BY category
            ORDER BY total_seconds DESC
            LIMIT ?
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end), .int(Int64(limit))]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "categories": rows
        ])
    }

    private static func sessions(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "1d", until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 500), 10000))
        var sql = """
        SELECT app_name, duration_seconds, start_time, stream_type, device_id, metadata_hash
        FROM usage
        WHERE start_time >= ? AND start_time < ?
        """
        var bindings: [SQLValue] = [.text(r.start), .text(r.end)]
        if let rawApp = args.string("app_name") {
            let app = (try? resolveAppName(rawApp, db: db)) ?? rawApp
            sql += " AND app_name = ?"
            bindings.append(.text(app))
        }
        if let stream = args.string("stream_type") {
            sql += " AND stream_type = ?"
            bindings.append(.text(stream))
        }
        sql += dedupClause()
        bindings.append(contentsOf: [.text(r.start), .text(r.end)])
        sql += " ORDER BY start_time DESC LIMIT ?"
        bindings.append(.int(Int64(limit)))
        let rows = try db.query(sql, bindings: bindings)
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "count": rows.count,
            "sessions": rows
        ])
    }

    private static func hourlyDistribution(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        var sql = """
        SELECT CAST(strftime('%H', start_time) AS INTEGER) AS hour,
               SUM(duration_seconds) AS total_seconds,
               COUNT(*) AS session_count
        FROM usage
        WHERE start_time >= ? AND start_time < ?
        """
        var bindings: [SQLValue] = [.text(r.start), .text(r.end)]
        if let rawApp = args.string("app_name") {
            let app = (try? resolveAppName(rawApp, db: db)) ?? rawApp
            sql += " AND app_name = ?"
            bindings.append(.text(app))
        }
        sql += dedupClause()
        bindings.append(contentsOf: [.text(r.start), .text(r.end)])
        sql += " GROUP BY hour ORDER BY hour"
        let rows = try db.query(sql, bindings: bindings)
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "hours": rows
        ])
    }

    private static func dailyTrend(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        var sql = """
        SELECT date(start_time) AS day,
               SUM(duration_seconds) AS total_seconds,
               COUNT(*) AS session_count
        FROM usage
        WHERE start_time >= ? AND start_time < ?
        """
        var bindings: [SQLValue] = [.text(r.start), .text(r.end)]
        if let rawApp = args.string("app_name") {
            let app = (try? resolveAppName(rawApp, db: db)) ?? rawApp
            sql += " AND app_name = ?"
            bindings.append(.text(app))
        }
        sql += dedupClause()
        bindings.append(contentsOf: [.text(r.start), .text(r.end)])
        sql += " GROUP BY day ORDER BY day"
        let rows = try db.query(sql, bindings: bindings)
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "days": rows
        ])
    }

    private static func weekdayBreakdown(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let rows = try db.query(
            """
            SELECT CAST(strftime('%w', start_time) AS INTEGER) AS weekday,
                   SUM(duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count,
                   COUNT(DISTINCT date(start_time)) AS days_observed
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY weekday
            ORDER BY weekday
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        let enriched = rows.map { row -> [String: Any] in
            var copy = row
            let total = row["total_seconds"] as? Double ?? 0
            let days = max(1, (row["days_observed"] as? Int64).map { Int($0) } ?? 1)
            copy["average_seconds"] = total / Double(days)
            return copy
        }
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "weekday_key": "0=Sunday..6=Saturday",
            "weekdays": enriched
        ])
    }

    private static func appDetail(args: Args, db: Database) throws -> String {
        let rawApp = try args.requiredString("app_name")
        let app = (try? resolveAppName(rawApp, db: db)) ?? rawApp
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let totals = try db.query(
            """
            SELECT SUM(duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count,
                   MIN(start_time) AS first_seen,
                   MAX(start_time) AS last_seen,
                   MAX(duration_seconds) AS longest_session
            FROM usage
            WHERE app_name = ? AND start_time >= ? AND start_time < ?
            \(dedupClause())
            """,
            bindings: [.text(app), .text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        let daily = try db.query(
            """
            SELECT date(start_time) AS day, SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
            FROM usage
            WHERE app_name = ? AND start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY day ORDER BY day
            """,
            bindings: [.text(app), .text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        let hourly = try db.query(
            """
            SELECT CAST(strftime('%H', start_time) AS INTEGER) AS hour, SUM(duration_seconds) AS total_seconds
            FROM usage
            WHERE app_name = ? AND start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY hour ORDER BY hour
            """,
            bindings: [.text(app), .text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        let longest = try db.query(
            """
            SELECT duration_seconds, start_time, stream_type
            FROM usage
            WHERE app_name = ? AND start_time >= ? AND start_time < ?
            \(dedupClause())
            ORDER BY duration_seconds DESC LIMIT 10
            """,
            bindings: [.text(app), .text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        var category: String = "Uncategorized"
        if db.hasCategoryMappings {
            let catRows = try db.query(
                "SELECT category FROM cat.app_category_map WHERE app_name = ?",
                bindings: [.text(app)]
            )
            if let first = catRows.first, let c = first["category"] as? String {
                category = c
            }
        }
        return toJSON([
            "app_name": app,
            "category": category,
            "range": ["start": r.start, "end": r.end],
            "summary": totals.first ?? [:],
            "daily_trend": daily,
            "hourly_distribution": hourly,
            "longest_sessions": longest
        ])
    }

    private static func streamAggregate(args: Args, db: Database, streamType: String) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 50), 500))
        let rows = try db.query(
            """
            SELECT app_name, SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
            FROM usage
            WHERE stream_type = ? AND start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY app_name ORDER BY total_seconds DESC LIMIT ?
            """,
            bindings: [.text(streamType), .text(r.start), .text(r.end), .text(r.start), .text(r.end), .int(Int64(limit))]
        )
        return toJSON([
            "stream_type": streamType,
            "range": ["start": r.start, "end": r.end],
            "apps": rows
        ])
    }

    private static func longestSessions(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 20), 500))
        var sql = """
        SELECT app_name, duration_seconds, start_time, stream_type
        FROM usage
        WHERE start_time >= ? AND start_time < ?
        """
        var bindings: [SQLValue] = [.text(r.start), .text(r.end)]
        if let s = args.string("stream_type") {
            sql += " AND stream_type = ?"
            bindings.append(.text(s))
        }
        sql += dedupClause()
        bindings.append(contentsOf: [.text(r.start), .text(r.end)])
        sql += " ORDER BY duration_seconds DESC LIMIT ?"
        bindings.append(.int(Int64(limit)))
        let rows = try db.query(sql, bindings: bindings)
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "sessions": rows
        ])
    }

    private static func sessionBuckets(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let rows = try db.query(
            """
            SELECT
              CASE
                WHEN duration_seconds < 60 THEN '<1m'
                WHEN duration_seconds < 300 THEN '1-5m'
                WHEN duration_seconds < 900 THEN '5-15m'
                WHEN duration_seconds < 1800 THEN '15-30m'
                WHEN duration_seconds < 3600 THEN '30-60m'
                ELSE '60m+'
              END AS bucket,
              COUNT(*) AS session_count,
              SUM(duration_seconds) AS total_seconds
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY bucket
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        let bucketOrder = ["<1m", "1-5m", "5-15m", "15-30m", "30-60m", "60m+"]
        let sorted = rows.sorted { lhs, rhs in
            let l = (lhs["bucket"] as? String).flatMap(bucketOrder.firstIndex(of:)) ?? 0
            let r = (rhs["bucket"] as? String).flatMap(bucketOrder.firstIndex(of:)) ?? 0
            return l < r
        }
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "buckets": sorted
        ])
    }

    private static func focusBlocks(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let minDuration = args.double("min_duration_seconds", default: 900)
        let blocks = try db.query(
            """
            SELECT date(start_time) AS day, app_name, duration_seconds, start_time, stream_type
            FROM usage
            WHERE start_time >= ? AND start_time < ? AND duration_seconds >= ?
            \(dedupClause())
            ORDER BY start_time
            """,
            bindings: [.text(r.start), .text(r.end), .double(minDuration), .text(r.start), .text(r.end)]
        )
        let byDay = try db.query(
            """
            SELECT date(start_time) AS day,
                   COUNT(*) AS focus_block_count,
                   SUM(duration_seconds) AS total_focus_seconds
            FROM usage
            WHERE start_time >= ? AND start_time < ? AND duration_seconds >= ?
            \(dedupClause())
            GROUP BY day ORDER BY day
            """,
            bindings: [.text(r.start), .text(r.end), .double(minDuration), .text(r.start), .text(r.end)]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "min_duration_seconds": minDuration,
            "by_day": byDay,
            "blocks": blocks
        ])
    }

    private static func contextSwitches(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let rows = try db.query(
            """
            SELECT date(start_time) AS day, COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ? AND stream_type = 'app_usage'
            \(dedupClause())
            GROUP BY day ORDER BY day
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "note": "Each row is one app_usage session; the count is a proxy for context switches.",
            "by_day": rows
        ])
    }

    private static func appTransitions(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 25), 500))
        let rows = try db.query(
            """
            WITH ordered AS (
              SELECT app_name, start_time,
                     LAG(app_name) OVER (PARTITION BY date(start_time) ORDER BY start_time) AS prev_app
              FROM usage
              WHERE start_time >= ? AND start_time < ? AND stream_type = 'app_usage'
              \(dedupClause())
            )
            SELECT prev_app AS from_app, app_name AS to_app, COUNT(*) AS transition_count
            FROM ordered
            WHERE prev_app IS NOT NULL AND prev_app != app_name
            GROUP BY from_app, to_app
            ORDER BY transition_count DESC
            LIMIT ?
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end), .int(Int64(limit))]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "transitions": rows
        ])
    }

    private static func devices(db: Database) throws -> String {
        let rows = try db.query(
            """
            SELECT device_id,
                   COUNT(*) AS session_count,
                   SUM(duration_seconds) AS total_seconds,
                   MIN(start_time) AS first_seen,
                   MAX(start_time) AS last_seen
            FROM usage
            WHERE device_id IS NOT NULL
            GROUP BY device_id
            ORDER BY total_seconds DESC
            """
        )
        return toJSON(["devices": rows])
    }

    private static func streamTypes(db: Database) throws -> String {
        let rows = try db.query(
            """
            SELECT stream_type,
                   COUNT(*) AS session_count,
                   SUM(duration_seconds) AS total_seconds,
                   MIN(start_time) AS first_seen,
                   MAX(start_time) AS last_seen
            FROM usage
            GROUP BY stream_type
            ORDER BY total_seconds DESC
            """
        )
        return toJSON(["stream_types": rows])
    }

    private static func categoryMappings(db: Database) throws -> String {
        guard db.hasCategoryMappings else {
            return toJSON(["mappings": [] as [Any], "note": "No category mappings database found."])
        }
        let rows = try db.query("SELECT app_name, category FROM cat.app_category_map ORDER BY app_name")
        return toJSON(["mappings": rows])
    }

    private static func comparePeriods(args: Args, db: Database) throws -> String {
        let cur = try DateRange.parse(since: args.string("current_since") ?? "7d", until: args.string("current_until"))
        let prev = try DateRange.parse(since: args.string("previous_since") ?? "14d", until: args.string("previous_until") ?? args.string("current_since") ?? "7d")
        let limit = max(1, min(args.int("limit", default: 25), 500))

        let currentTotal = try db.query(
            """
            SELECT SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            """,
            bindings: [.text(cur.start), .text(cur.end), .text(cur.start), .text(cur.end)]
        ).first ?? [:]
        let previousTotal = try db.query(
            """
            SELECT SUM(duration_seconds) AS total_seconds, COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            """,
            bindings: [.text(prev.start), .text(prev.end), .text(prev.start), .text(prev.end)]
        ).first ?? [:]

        let currentApps = try db.query(
            """
            SELECT app_name, SUM(duration_seconds) AS total_seconds
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY app_name
            """,
            bindings: [.text(cur.start), .text(cur.end), .text(cur.start), .text(cur.end)]
        )
        let previousApps = try db.query(
            """
            SELECT app_name, SUM(duration_seconds) AS total_seconds
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY app_name
            """,
            bindings: [.text(prev.start), .text(prev.end), .text(prev.start), .text(prev.end)]
        )
        var previousMap: [String: Double] = [:]
        for row in previousApps {
            if let name = row["app_name"] as? String {
                previousMap[name] = row["total_seconds"] as? Double ?? 0
            }
        }
        var deltas: [[String: Any]] = []
        for row in currentApps {
            guard let name = row["app_name"] as? String else { continue }
            let currentSeconds = row["total_seconds"] as? Double ?? 0
            let previousSeconds = previousMap[name] ?? 0
            let delta = currentSeconds - previousSeconds
            let pct: Any = previousSeconds > 0 ? (delta / previousSeconds) * 100 : NSNull()
            deltas.append([
                "app_name": name,
                "current_seconds": currentSeconds,
                "previous_seconds": previousSeconds,
                "delta_seconds": delta,
                "percent_change": pct
            ])
            previousMap.removeValue(forKey: name)
        }
        for (name, previousSeconds) in previousMap {
            deltas.append([
                "app_name": name,
                "current_seconds": 0,
                "previous_seconds": previousSeconds,
                "delta_seconds": -previousSeconds,
                "percent_change": -100.0
            ])
        }
        deltas.sort { (lhs, rhs) in
            let l = abs(lhs["delta_seconds"] as? Double ?? 0)
            let r = abs(rhs["delta_seconds"] as? Double ?? 0)
            return l > r
        }
        let trimmed = Array(deltas.prefix(limit))

        return toJSON([
            "current_range": ["start": cur.start, "end": cur.end],
            "previous_range": ["start": prev.start, "end": prev.end],
            "current_total": currentTotal,
            "previous_total": previousTotal,
            "app_deltas": trimmed
        ])
    }

    private static func heatmap(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        var sql = """
        SELECT CAST(strftime('%w', start_time) AS INTEGER) AS weekday,
               CAST(strftime('%H', start_time) AS INTEGER) AS hour,
               SUM(duration_seconds) AS total_seconds,
               COUNT(*) AS session_count
        FROM usage
        WHERE start_time >= ? AND start_time < ?
        """
        var bindings: [SQLValue] = [.text(r.start), .text(r.end)]
        if let rawApp = args.string("app_name") {
            let app = (try? resolveAppName(rawApp, db: db)) ?? rawApp
            sql += " AND app_name = ?"
            bindings.append(.text(app))
        }
        if let stream = args.string("stream_type") {
            sql += " AND stream_type = ?"
            bindings.append(.text(stream))
        }
        sql += dedupClause()
        bindings.append(contentsOf: [.text(r.start), .text(r.end)])
        sql += " GROUP BY weekday, hour ORDER BY weekday, hour"
        let rows = try db.query(sql, bindings: bindings)
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "weekday_key": "0=Sunday..6=Saturday",
            "cells": rows
        ])
    }

    private static func dailyAppBreakdown(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let topPerDay = max(1, min(args.int("top_per_day", default: 5), 50))
        let rows = try db.query(
            """
            WITH ranked AS (
              SELECT date(start_time) AS day, app_name,
                     SUM(duration_seconds) AS total_seconds,
                     COUNT(*) AS session_count,
                     ROW_NUMBER() OVER (
                       PARTITION BY date(start_time)
                       ORDER BY SUM(duration_seconds) DESC
                     ) AS rank
              FROM usage
              WHERE start_time >= ? AND start_time < ?
              \(dedupClause())
              GROUP BY day, app_name
            )
            SELECT day, app_name, total_seconds, session_count, rank
            FROM ranked
            WHERE rank <= ?
            ORDER BY day, rank
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end), .int(Int64(topPerDay))]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "top_per_day": topPerDay,
            "rows": rows
        ])
    }

    private static func categoryTrend(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        guard db.hasCategoryMappings else {
            return toJSON([
                "range": ["start": r.start, "end": r.end],
                "rows": [] as [Any],
                "note": "No category mappings database found."
            ])
        }
        let rows = try db.query(
            """
            SELECT date(u.start_time) AS day,
                   COALESCE(m.category, 'Uncategorized') AS category,
                   SUM(u.duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count
            FROM usage u
            LEFT JOIN cat.app_category_map m ON u.app_name = m.app_name
            WHERE u.start_time >= ? AND u.start_time < ?
            \(dedupClause(alias: "u"))
            GROUP BY day, category
            ORDER BY day, total_seconds DESC
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "rows": rows
        ])
    }

    private static func firstLastUse(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let streamType = args.string("stream_type") ?? "app_usage"
        let rows = try db.query(
            """
            SELECT date(start_time) AS day,
                   MIN(start_time) AS first_session,
                   MAX(start_time) AS last_session,
                   SUM(duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ? AND stream_type = ?
            \(dedupClause())
            GROUP BY day
            ORDER BY day
            """,
            bindings: [.text(r.start), .text(r.end), .text(streamType), .text(r.start), .text(r.end)]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "stream_type": streamType,
            "days": rows
        ])
    }

    private static func activeDays(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let active = try db.query(
            """
            SELECT date(start_time) AS day,
                   SUM(duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY day
            HAVING total_seconds > 0
            ORDER BY day
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )

        let activeSet = Set(active.compactMap { $0["day"] as? String })
        let calendar = Calendar.current
        var zeroDays: [String] = []
        guard let startDate = DateRange.parseDate(String(r.start.prefix(10))),
              let endDate = DateRange.parseDate(String(r.end.prefix(10))) else {
            return toJSON([
                "range": ["start": r.start, "end": r.end],
                "active_day_count": active.count,
                "active_days": active
            ])
        }
        var cursor = calendar.startOfDay(for: startDate)
        let endDay = calendar.startOfDay(for: endDate)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        while cursor < endDay {
            let key = formatter.string(from: cursor)
            if !activeSet.contains(key) {
                zeroDays.append(key)
            }
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? endDay
        }
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "active_day_count": active.count,
            "zero_day_count": zeroDays.count,
            "active_days": active,
            "zero_days": zeroDays
        ])
    }

    private static func timeOfDaySplit(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let rows = try db.query(
            """
            SELECT
              CASE
                WHEN CAST(strftime('%H', start_time) AS INTEGER) < 6 THEN 'night'
                WHEN CAST(strftime('%H', start_time) AS INTEGER) < 12 THEN 'morning'
                WHEN CAST(strftime('%H', start_time) AS INTEGER) < 17 THEN 'afternoon'
                WHEN CAST(strftime('%H', start_time) AS INTEGER) < 21 THEN 'evening'
                ELSE 'late_night'
              END AS period,
              SUM(duration_seconds) AS total_seconds,
              COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY period
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        let order = ["night", "morning", "afternoon", "evening", "late_night"]
        let sorted = rows.sorted { lhs, rhs in
            let l = (lhs["period"] as? String).flatMap(order.firstIndex(of:)) ?? 0
            let rr = (rhs["period"] as? String).flatMap(order.firstIndex(of:)) ?? 0
            return l < rr
        }
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "period_ranges": [
                "night": "00:00-05:59",
                "morning": "06:00-11:59",
                "afternoon": "12:00-16:59",
                "evening": "17:00-20:59",
                "late_night": "21:00-23:59"
            ],
            "periods": sorted
        ])
    }

    private static func weekendVsWeekday(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let rows = try db.query(
            """
            SELECT
              CASE WHEN CAST(strftime('%w', start_time) AS INTEGER) IN (0, 6)
                   THEN 'weekend' ELSE 'weekday' END AS kind,
              SUM(duration_seconds) AS total_seconds,
              COUNT(*) AS session_count,
              COUNT(DISTINCT date(start_time)) AS days_observed
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY kind
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end)]
        )
        let enriched = rows.map { row -> [String: Any] in
            var copy = row
            let total = row["total_seconds"] as? Double ?? 0
            let days = max(1, (row["days_observed"] as? Int64).map { Int($0) } ?? 1)
            copy["average_seconds_per_day"] = total / Double(days)
            return copy
        }
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "groups": enriched
        ])
    }

    private static func newApps(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 25), 500))
        let rows = try db.query(
            """
            SELECT app_name,
                   MIN(start_time) AS first_seen,
                   SUM(CASE WHEN start_time >= ? AND start_time < ? THEN duration_seconds ELSE 0 END) AS period_total_seconds,
                   SUM(CASE WHEN start_time >= ? AND start_time < ? THEN 1 ELSE 0 END) AS period_session_count
            FROM usage
            WHERE 1=1
            \(dedupClause())
            GROUP BY app_name
            HAVING first_seen >= ? AND first_seen < ?
            ORDER BY period_total_seconds DESC
            LIMIT ?
            """,
            bindings: [
                .text(r.start), .text(r.end),
                .text(r.start), .text(r.end),
                .text(r.start), .text(r.end),
                .text(r.start), .text(r.end),
                .int(Int64(limit))
            ]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "apps": rows
        ])
    }

    private static func abandonedApps(args: Args, db: Database) throws -> String {
        let cur = try DateRange.parse(
            since: args.string("current_since") ?? "7d",
            until: args.string("current_until")
        )
        let prev = try DateRange.parse(
            since: args.string("previous_since") ?? "14d",
            until: args.string("previous_until") ?? args.string("current_since") ?? "7d"
        )
        let limit = max(1, min(args.int("limit", default: 25), 500))

        let previousRows = try db.query(
            """
            SELECT app_name,
                   SUM(duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            GROUP BY app_name
            """,
            bindings: [.text(prev.start), .text(prev.end), .text(prev.start), .text(prev.end)]
        )
        let currentApps = try db.query(
            """
            SELECT DISTINCT app_name FROM usage
            WHERE start_time >= ? AND start_time < ?
            \(dedupClause())
            """,
            bindings: [.text(cur.start), .text(cur.end), .text(cur.start), .text(cur.end)]
        )
        let currentSet = Set(currentApps.compactMap { $0["app_name"] as? String })

        let abandoned = previousRows.filter { row in
            guard let name = row["app_name"] as? String else { return false }
            return !currentSet.contains(name)
        }
        .sorted { (lhs, rhs) in
            let l = lhs["total_seconds"] as? Double ?? 0
            let r = rhs["total_seconds"] as? Double ?? 0
            return l > r
        }
        .prefix(limit)

        return toJSON([
            "current_range": ["start": cur.start, "end": cur.end],
            "previous_range": ["start": prev.start, "end": prev.end],
            "abandoned_count": abandoned.count,
            "apps": Array(abandoned)
        ])
    }

    private static func usageStreaks(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "all", until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 10), 100))
        let rows = try db.query(
            """
            WITH days AS (
              SELECT DISTINCT date(start_time) AS day
              FROM usage
              WHERE start_time >= ? AND start_time < ?
              \(dedupClause())
            ),
            numbered AS (
              SELECT day,
                     julianday(day) - ROW_NUMBER() OVER (ORDER BY day) AS grp
              FROM days
            )
            SELECT MIN(day) AS start_day,
                   MAX(day) AS end_day,
                   COUNT(*) AS length
            FROM numbered
            GROUP BY grp
            ORDER BY length DESC, start_day DESC
            LIMIT ?
            """,
            bindings: [.text(r.start), .text(r.end), .text(r.start), .text(r.end), .int(Int64(limit))]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "streaks": rows
        ])
    }

    private static func pickupCount(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let threshold = args.double("threshold_seconds", default: 10)
        let summary = try db.query(
            """
            SELECT COUNT(*) AS pickup_count,
                   AVG(duration_seconds) AS avg_pickup_seconds,
                   SUM(duration_seconds) AS total_pickup_seconds
            FROM usage
            WHERE start_time >= ? AND start_time < ?
              AND duration_seconds < ?
              AND stream_type = 'app_usage'
            \(dedupClause())
            """,
            bindings: [.text(r.start), .text(r.end), .double(threshold), .text(r.start), .text(r.end)]
        )
        let perDay = try db.query(
            """
            SELECT date(start_time) AS day, COUNT(*) AS pickup_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?
              AND duration_seconds < ?
              AND stream_type = 'app_usage'
            \(dedupClause())
            GROUP BY day
            ORDER BY day
            """,
            bindings: [.text(r.start), .text(r.end), .double(threshold), .text(r.start), .text(r.end)]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "threshold_seconds": threshold,
            "summary": summary.first ?? [:],
            "by_day": perDay
        ])
    }

    private static func typicalDay(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "30d", until: args.string("until"))
        let rawAppFilter = args.string("app_name")
        let appFilter: String? = rawAppFilter.map { (try? resolveAppName($0, db: db)) ?? $0 }
        var filterClause = ""
        var bindings: [SQLValue] = [.text(r.start), .text(r.end)]
        if let app = appFilter {
            filterClause = " AND app_name = ?"
            bindings.append(.text(app))
        }
        bindings.append(contentsOf: [.text(r.start), .text(r.end)])

        let dayCountRow = try db.query(
            "SELECT COUNT(DISTINCT date(start_time)) AS n FROM usage WHERE start_time >= ? AND start_time < ?" + filterClause + dedupClause(),
            bindings: bindings
        )
        let dayCount = max(1, (dayCountRow.first?["n"] as? Int64).map { Int($0) } ?? 1)

        let hourRows = try db.query(
            """
            SELECT CAST(strftime('%H', start_time) AS INTEGER) AS hour,
                   SUM(duration_seconds) AS total_seconds,
                   COUNT(*) AS session_count
            FROM usage
            WHERE start_time >= ? AND start_time < ?\(filterClause)
            \(dedupClause())
            GROUP BY hour
            ORDER BY hour
            """,
            bindings: bindings
        )
        let enriched = hourRows.map { row -> [String: Any] in
            var copy = row
            let total = row["total_seconds"] as? Double ?? 0
            copy["average_seconds"] = total / Double(dayCount)
            return copy
        }
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "app_name": (appFilter as Any?) ?? NSNull(),
            "days_observed": dayCount,
            "hours": enriched
        ])
    }

    private static func metadataHashBreakdown(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "all", until: args.string("until"))
        let rows = try db.query(
            """
            SELECT COALESCE(metadata_hash, '(null)') AS metadata_hash,
                   COUNT(*) AS session_count,
                   SUM(duration_seconds) AS total_seconds,
                   MIN(start_time) AS first_seen,
                   MAX(start_time) AS last_seen
            FROM usage
            WHERE start_time >= ? AND start_time < ?
            GROUP BY metadata_hash
            ORDER BY total_seconds DESC
            """,
            bindings: [.text(r.start), .text(r.end)]
        )
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "sources": rows
        ])
    }

    private static func rawQuery(args: Args, db: Database) throws -> String {
        let sql = try args.requiredString("sql")
        let rows = try db.queryReadOnlyRaw(sql)
        return toJSON([
            "row_count": rows.count,
            "rows": rows
        ])
    }

    // MARK: - Input tracking handlers

    /// Range start as a `'yyyy-MM-dd HH:00'` bucket label (matches how the
    /// `cursor_heatmap_bins` and `typed_words` tables key their rows).
    private static func hourBucket(from iso: String) -> String {
        // Input is `yyyy-MM-ddTHH:mm:ss`. Strip the `T`, truncate to hour.
        let s = iso.replacingOccurrences(of: "T", with: " ")
        let prefix = String(s.prefix(13))  // "yyyy-MM-dd HH"
        return prefix + ":00"
    }

    private static func cursorHeatmap(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let startBucket = hourBucket(from: r.start)
        let endBucket = hourBucket(from: r.end)

        var sql = """
        SELECT screen_id, bin_x, bin_y, SUM(samples) AS samples
        FROM inp.cursor_heatmap_bins
        WHERE hour_bucket >= ? AND hour_bucket <= ?
        """
        var bindings: [SQLValue] = [.text(startBucket), .text(endBucket)]
        if let screenID = args.string("screen_id"), let id = Int(screenID) {
            sql += " AND screen_id = ?"
            bindings.append(.int(Int64(id)))
        }
        if let bundleID = args.string("bundle_id"), !bundleID.isEmpty {
            sql += " AND bundle_id = ?"
            bindings.append(.text(bundleID))
        }
        sql += " GROUP BY screen_id, bin_x, bin_y"

        let rows = try db.query(sql, bindings: bindings)
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "bin_size_pixels": 32,
            "bins": rows
        ])
    }

    private static func topTypedWords(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let startBucket = hourBucket(from: r.start)
        let endBucket = hourBucket(from: r.end)
        let limit = max(1, min(args.int("limit", default: 50), 500))

        var sql = """
        SELECT word, SUM(count) AS total
        FROM inp.typed_words
        WHERE hour_bucket >= ? AND hour_bucket <= ?
        """
        var bindings: [SQLValue] = [.text(startBucket), .text(endBucket)]
        if let bundleID = args.string("bundle_id"), !bundleID.isEmpty {
            sql += " AND bundle_id = ?"
            bindings.append(.text(bundleID))
        }
        sql += " GROUP BY word ORDER BY total DESC LIMIT ?"
        bindings.append(.int(Int64(limit)))

        let rows = try db.query(sql, bindings: bindings)
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "words": rows
        ])
    }

    private static func topTypedKeys(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 50), 500))
        let startTS = isoToUnix(r.start)
        let endTS = isoToUnix(r.end)

        let sql = """
        SELECT key_code, COUNT(*) AS count
        FROM inp.keystroke_events
        WHERE ts >= ? AND ts <= ?
        GROUP BY key_code
        ORDER BY count DESC
        LIMIT ?
        """
        let rows = try db.query(sql, bindings: [
            .double(startTS), .double(endTS), .int(Int64(limit))
        ])
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "keys": rows
        ])
    }

    private static func typingIntensity(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "1d", until: args.string("until"))
        let granularity = (args.string("granularity") ?? "hour").lowercased()
        let startTS = isoToUnix(r.start)
        let endTS = isoToUnix(r.end)

        let bucketExpr: String
        switch granularity {
        case "minute":
            bucketExpr = "strftime('%Y-%m-%d %H:%M:00', datetime(ts, 'unixepoch', 'localtime'))"
        default:
            bucketExpr = "strftime('%Y-%m-%d %H:00:00', datetime(ts, 'unixepoch', 'localtime'))"
        }

        let sql = """
        SELECT \(bucketExpr) AS bucket, COUNT(*) AS count
        FROM inp.keystroke_events
        WHERE ts >= ? AND ts <= ?
        GROUP BY bucket
        ORDER BY bucket
        """
        let rows = try db.query(sql, bindings: [.double(startTS), .double(endTS)])
        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "granularity": granularity,
            "points": rows
        ])
    }

    private static func inputEventCounts(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since"), until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 25), 500))
        let startTS = isoToUnix(r.start)
        let endTS = isoToUnix(r.end)

        let keyRows = try db.query(
            """
            SELECT COALESCE(bundle_id, '(unknown)') AS bundle_id, COUNT(*) AS keystroke_count
            FROM inp.keystroke_events
            WHERE ts >= ? AND ts <= ?
            GROUP BY bundle_id
            ORDER BY keystroke_count DESC
            LIMIT ?
            """,
            bindings: [.double(startTS), .double(endTS), .int(Int64(limit))]
        )
        let mouseRows = try db.query(
            """
            SELECT COALESCE(bundle_id, '(unknown)') AS bundle_id, COUNT(*) AS mouse_event_count
            FROM inp.mouse_events
            WHERE ts >= ? AND ts <= ?
            GROUP BY bundle_id
            ORDER BY mouse_event_count DESC
            LIMIT ?
            """,
            bindings: [.double(startTS), .double(endTS), .int(Int64(limit))]
        )

        return toJSON([
            "range": ["start": r.start, "end": r.end],
            "by_bundle": [
                "keystrokes": keyRows,
                "mouse_events": mouseRows
            ]
        ])
    }

    // MARK: - vNext raw events

    private static func vNextEvents(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "1d", until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 500), 10_000))
        let kind = args.string("kind")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceChannel = args.string("source_channel")?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard db.hasVNextEventsTable() else {
            return toJSON([
                "database_path": Database.vNextDBPath,
                "events": [],
                "range": ["start": r.start, "end": r.end],
                "status": "vnext_store_not_found"
            ])
        }

        var clauses = ["occurred_at >= ?", "occurred_at <= ?"]
        var bindings: [SQLValue] = [.double(isoToUnix(r.start)), .double(isoToUnix(r.end))]
        if let kind, !kind.isEmpty {
            clauses.append("kind = ?")
            bindings.append(.text(kind))
        }
        if let sourceChannel, !sourceChannel.isEmpty {
            clauses.append("source_channel = ?")
            bindings.append(.text(sourceChannel))
        }
        bindings.append(.int(Int64(limit)))

        let rows = try db.query(
            """
            SELECT id, kind, occurred_at, observed_at,
                   source_name, source_version, source_channel, device_id,
                   privacy_json, context_json, payload_json, inserted_at
            FROM vn.timemd_events
            WHERE \(clauses.joined(separator: " AND "))
            ORDER BY occurred_at DESC, inserted_at DESC
            LIMIT ?
            """,
            bindings: bindings
        )

        let filters: [String: Any] = [
            "kind": kind as Any? ?? NSNull(),
            "source_channel": sourceChannel as Any? ?? NSNull(),
            "limit": limit
        ]
        let output: [String: Any] = [
            "database_path": Database.vNextDBPath,
            "range": ["start": r.start, "end": r.end],
            "filters": filters,
            "events": rows.map(decodeVNextJSONColumns)
        ]
        return toJSON(output)
    }

    private static func vNextSummary(args: Args, db: Database) throws -> String {
        let r = try DateRange.parse(since: args.string("since") ?? "7d", until: args.string("until"))
        let limit = max(1, min(args.int("limit", default: 100_000), 100_000))
        let sourceChannel = args.string("source_channel")?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard db.hasVNextEventsTable() else {
            return toJSON([
                "database_path": Database.vNextDBPath,
                "range": ["start": r.start, "end": r.end],
                "status": "vnext_store_not_found",
                "summary": emptyVNextSummary(range: r)
            ])
        }

        if db.hasVNextSummaryRollupTables(), try vNextSummaryRollupsAreFresh(db: db) {
            let summary = try makeVNextRollupSummary(
                range: r,
                sourceChannel: sourceChannel,
                limit: limit,
                db: db
            )
            return toJSON([
                "database_path": Database.vNextDBPath,
                "range": ["start": r.start, "end": r.end],
                "filters": [
                    "source_channel": sourceChannel as Any? ?? NSNull(),
                    "limit": limit
                ],
                "summary_source": "rollups",
                "summary": summary
            ])
        }

        var clauses = ["occurred_at >= ?", "occurred_at <= ?", "kind IN ('appFocusStarted', 'appFocusEnded', 'browserVisit', 'keystroke', 'cursor', 'scroll')"]
        var bindings: [SQLValue] = [.double(isoToUnix(r.start)), .double(isoToUnix(r.end))]
        if let sourceChannel, !sourceChannel.isEmpty {
            clauses.append("source_channel = ?")
            bindings.append(.text(sourceChannel))
        }
        bindings.append(.int(Int64(limit)))

        let rows = try db.query(
            """
            SELECT id, kind, occurred_at, observed_at,
                   source_name, source_version, source_channel, device_id,
                   privacy_json, context_json, payload_json, inserted_at
            FROM vn.timemd_events
            WHERE \(clauses.joined(separator: " AND "))
            ORDER BY occurred_at ASC, inserted_at ASC
            LIMIT ?
            """,
            bindings: bindings
        ).map(decodeVNextJSONColumns)

        let summary = makeVNextSummary(rows: rows, range: r)
        return toJSON([
            "database_path": Database.vNextDBPath,
            "range": ["start": r.start, "end": r.end],
            "filters": [
                "source_channel": sourceChannel as Any? ?? NSNull(),
                "limit": limit
            ],
            "summary_source": db.hasVNextSummaryRollupTables() ? "raw_events_stale_rollups" : "raw_events",
            "summary": summary
        ])
    }

    private static func vNextSummaryRollupsAreFresh(db: Database) throws -> Bool {
        guard db.hasVNextSummaryRollupTables() else { return false }
        let metadataRows = try db.query(
            """
            SELECT key, value
            FROM vn.timemd_rollup_metadata
            WHERE key IN (
              'summary_rollups_dirty',
              'summary_rollups_raw_event_count',
              'summary_rollups_raw_max_inserted_at'
            )
            """
        )
        var metadata: [String: String] = [:]
        for row in metadataRows {
            if let key = row["key"] as? String, let value = row["value"] as? String {
                metadata[key] = value
            }
        }
        guard metadata["summary_rollups_dirty"] == "0" else { return false }

        let rawStats = try db.query(
            """
            SELECT COUNT(*) AS event_count,
                   COALESCE(MAX(inserted_at), 0) AS max_inserted_at
            FROM vn.timemd_events
            WHERE kind IN ('appFocusStarted', 'appFocusEnded', 'browserVisit', 'keystroke', 'cursor', 'scroll')
            """
        ).first ?? [:]
        let rawCount = rawStats["event_count"] as? Int64 ?? 0
        let rawMaxInsertedAt = rawStats["max_inserted_at"] as? Double ?? 0
        let storedCount = Int64(metadata["summary_rollups_raw_event_count"] ?? "")
        let storedMaxInsertedAt = Double(metadata["summary_rollups_raw_max_inserted_at"] ?? "") ?? -1
        return storedCount == rawCount && abs(storedMaxInsertedAt - rawMaxInsertedAt) < 0.000_001
    }

    private static func makeVNextRollupSummary(
        range: (start: String, end: String),
        sourceChannel: String?,
        limit: Int,
        db: Database
    ) throws -> [String: Any] {
        let startTS = isoToUnix(range.start)
        let endTS = isoToUnix(range.end)

        func rangeClauses(column: String) -> (clauses: [String], bindings: [SQLValue]) {
            var clauses = ["\(column) >= ?", "\(column) <= ?"]
            var bindings: [SQLValue] = [.double(startTS), .double(endTS)]
            if let sourceChannel, !sourceChannel.isEmpty {
                clauses.append("source_channel = ?")
                bindings.append(.text(sourceChannel))
            }
            return (clauses, bindings)
        }

        var eventFilter = rangeClauses(column: "occurred_at")
        eventFilter.clauses.append("kind IN ('appFocusStarted', 'appFocusEnded', 'browserVisit', 'keystroke', 'cursor', 'scroll')")
        let totals = try db.query(
            """
            SELECT COUNT(*) AS total_event_count,
                   COALESCE(SUM(redacted), 0) AS redacted_event_count
            FROM vn.timemd_rollup_event_facts
            WHERE \(eventFilter.clauses.joined(separator: " AND "))
            """,
            bindings: eventFilter.bindings
        ).first ?? [:]

        var appFilter = rangeClauses(column: "ended_at")
        appFilter.bindings.append(.int(Int64(limit)))
        let appRows = try db.query(
            """
            SELECT key,
                   bundle_identifier,
                   app_name,
                   executable_path,
                   SUM(duration_seconds) AS duration_seconds,
                   COUNT(*) AS focus_interval_count,
                   MIN(started_at) AS first_seen_at,
                   MAX(ended_at) AS last_seen_at
            FROM vn.timemd_rollup_app_focus_intervals
            WHERE \(appFilter.clauses.joined(separator: " AND "))
            GROUP BY key
            ORDER BY duration_seconds DESC,
                     COALESCE(app_name, bundle_identifier, executable_path, key) ASC,
                     COALESCE(bundle_identifier, '') ASC
            LIMIT ?
            """,
            bindings: appFilter.bindings
        ).map { row -> [String: Any] in
            let appName = row["app_name"] as? String
            let bundleIdentifier = row["bundle_identifier"] as? String
            let executablePath = row["executable_path"] as? String
            return [
                "key": row["key"] as? String ?? "unknown",
                "bundle_identifier": bundleIdentifier as Any? ?? NSNull(),
                "app_name": appName as Any? ?? NSNull(),
                "executable_path": executablePath as Any? ?? NSNull(),
                "display_name": appName ?? bundleIdentifier ?? executablePath ?? (row["key"] as? String ?? "unknown"),
                "duration_seconds": row["duration_seconds"] as? Double ?? 0,
                "focus_interval_count": row["focus_interval_count"] as? Int64 ?? 0,
                "first_seen_at": (row["first_seen_at"] as? Double).map(unixToISO) as Any? ?? NSNull(),
                "last_seen_at": (row["last_seen_at"] as? Double).map(unixToISO) as Any? ?? NSNull()
            ]
        }

        var browserFilter = rangeClauses(column: "visit_at")
        browserFilter.bindings.append(.int(Int64(limit)))
        let browserGroups = try db.query(
            """
            SELECT domain,
                   browser,
                   COUNT(*) AS visit_count,
                   SUM(CASE WHEN duration_seconds IS NULL THEN 0 ELSE duration_seconds END) AS total_duration_seconds,
                   SUM(CASE WHEN duration_seconds IS NULL THEN 0 ELSE 1 END) AS duration_count,
                   MIN(visit_at) AS first_visit_at,
                   MAX(visit_at) AS last_visit_at
            FROM vn.timemd_rollup_browser_visits
            WHERE \(browserFilter.clauses.joined(separator: " AND "))
            GROUP BY domain, browser
            ORDER BY visit_count DESC, domain ASC, browser ASC
            LIMIT ?
            """,
            bindings: browserFilter.bindings
        )
        let browserRows = try browserGroups.map { row -> [String: Any] in
            let domain = row["domain"] as? String ?? ""
            let browser = row["browser"] as? String ?? "other"
            var latestFilter = rangeClauses(column: "visit_at")
            latestFilter.clauses.append("domain = ?")
            latestFilter.clauses.append("browser = ?")
            latestFilter.bindings.append(.text(domain))
            latestFilter.bindings.append(.text(browser))
            let latest = try db.query(
                """
                SELECT title, url
                FROM vn.timemd_rollup_browser_visits
                WHERE \(latestFilter.clauses.joined(separator: " AND "))
                ORDER BY visit_at DESC
                LIMIT 1
                """,
                bindings: latestFilter.bindings
            ).first ?? [:]
            let durationCount = row["duration_count"] as? Int64 ?? 0
            return [
                "domain": domain,
                "browser": browser,
                "visit_count": row["visit_count"] as? Int64 ?? 0,
                "total_duration_seconds": durationCount > 0 ? (row["total_duration_seconds"] as? Double ?? 0) : NSNull(),
                "first_visit_at": (row["first_visit_at"] as? Double).map(unixToISO) as Any? ?? NSNull(),
                "last_visit_at": (row["last_visit_at"] as? Double).map(unixToISO) as Any? ?? NSNull(),
                "latest_title": latest["title"] as Any? ?? NSNull(),
                "latest_url": latest["url"] as Any? ?? NSNull()
            ]
        }

        let inputFilter = rangeClauses(column: "occurred_at")
        let input = try db.query(
            """
            SELECT COALESCE(SUM(key_event_count), 0) AS key_event_count,
                   COALESCE(SUM(raw_character_event_count), 0) AS raw_character_event_count,
                   COALESCE(SUM(secure_input_redacted_key_event_count), 0) AS secure_input_redacted_key_event_count,
                   COALESCE(SUM(cursor_move_count), 0) AS cursor_move_count,
                   COALESCE(SUM(cursor_click_count), 0) AS cursor_click_count,
                   COALESCE(SUM(scroll_event_count), 0) AS scroll_event_count
            FROM vn.timemd_rollup_input_events
            WHERE \(inputFilter.clauses.joined(separator: " AND "))
            """,
            bindings: inputFilter.bindings
        ).first ?? [:]

        return [
            "generated_at": unixToISO(Date().timeIntervalSince1970),
            "start": range.start,
            "end": range.end,
            "total_event_count": totals["total_event_count"] as? Int64 ?? 0,
            "redacted_event_count": totals["redacted_event_count"] as? Int64 ?? 0,
            "total_app_focus_seconds": appRows.reduce(0.0) { $0 + ($1["duration_seconds"] as? Double ?? 0) },
            "app_usage": appRows,
            "browser_usage": browserRows,
            "input_summary": [
                "key_event_count": input["key_event_count"] as? Int64 ?? 0,
                "raw_character_event_count": input["raw_character_event_count"] as? Int64 ?? 0,
                "secure_input_redacted_key_event_count": input["secure_input_redacted_key_event_count"] as? Int64 ?? 0,
                "cursor_move_count": input["cursor_move_count"] as? Int64 ?? 0,
                "cursor_click_count": input["cursor_click_count"] as? Int64 ?? 0,
                "scroll_event_count": input["scroll_event_count"] as? Int64 ?? 0
            ]
        ]
    }

    private static func emptyVNextSummary(range: (start: String, end: String)) -> [String: Any] {
        [
            "generated_at": unixToISO(Date().timeIntervalSince1970),
            "start": range.start,
            "end": range.end,
            "total_event_count": 0,
            "redacted_event_count": 0,
            "total_app_focus_seconds": 0,
            "app_usage": [Any](),
            "browser_usage": [Any](),
            "input_summary": [
                "key_event_count": 0,
                "raw_character_event_count": 0,
                "secure_input_redacted_key_event_count": 0,
                "cursor_move_count": 0,
                "cursor_click_count": 0,
                "scroll_event_count": 0
            ]
        ]
    }

    private static func makeVNextSummary(rows: [[String: Any]], range: (start: String, end: String)) -> [String: Any] {
        struct AppAccumulator {
            var key: String
            var bundleIdentifier: String?
            var appName: String?
            var executablePath: String?
            var durationSeconds: Double = 0
            var focusIntervalCount: Int = 0
            var firstSeenAt: Double?
            var lastSeenAt: Double?
        }
        struct DomainKey: Hashable {
            var domain: String
            var browser: String
        }
        struct DomainAccumulator {
            var domain: String
            var browser: String
            var visitCount: Int = 0
            var totalDurationSeconds: Double = 0
            var sawDuration = false
            var firstVisitAt: Double?
            var lastVisitAt: Double?
            var latestTitle: String?
            var latestURL: String?
        }

        var apps: [String: AppAccumulator] = [:]
        var domains: [DomainKey: DomainAccumulator] = [:]
        var openFocus: [String: [String: Any]] = [:]
        var keyEventCount = 0
        var rawCharacterEventCount = 0
        var secureInputRedactedKeyEventCount = 0
        var cursorMoveCount = 0
        var cursorClickCount = 0
        var scrollEventCount = 0
        var redactedEventCount = 0

        for row in rows {
            let kind = row["kind"] as? String ?? ""
            let occurredAt = row["occurred_at"] as? Double ?? 0
            let context = row["context"] as? [String: Any] ?? [:]
            let privacy = row["privacy"] as? [String: Any] ?? [:]

            if boolValue(privacy["contentRedacted"]) || boolValue(privacy["secureInputEnabled"]) || boolValue(privacy["privateBrowsingDetected"]) {
                redactedEventCount += 1
            }

            switch kind {
            case "appFocusStarted":
                openFocus[appKey(context: context)] = row

            case "appFocusEnded":
                let key = appKey(context: context)
                let payload = payloadObject(row, caseName: "appFocus")
                let explicitDuration = payload["durationSeconds"] as? Double
                let inferredDuration = (openFocus[key]?["occurred_at"] as? Double).map { max(0, occurredAt - $0) }
                openFocus[key] = nil
                guard let duration = explicitDuration ?? inferredDuration, duration > 0 else { continue }
                var accumulator = apps[key] ?? AppAccumulator(
                    key: key,
                    bundleIdentifier: context["bundleIdentifier"] as? String,
                    appName: context["appName"] as? String,
                    executablePath: context["executablePath"] as? String
                )
                accumulator.durationSeconds += duration
                accumulator.focusIntervalCount += 1
                accumulator.firstSeenAt = min(accumulator.firstSeenAt ?? occurredAt, occurredAt)
                accumulator.lastSeenAt = max(accumulator.lastSeenAt ?? occurredAt, occurredAt)
                apps[key] = accumulator

            case "browserVisit":
                let payload = payloadObject(row, caseName: "webVisit")
                let domain = normalizedVNextDomain((payload["domain"] as? String) ?? (context["domain"] as? String))
                guard !domain.isEmpty else { continue }
                let browser = (payload["browser"] as? String) ?? (context["browser"] as? String) ?? "other"
                let key = DomainKey(domain: domain, browser: browser)
                let visitTime = payload["visitTime"] as? Double ?? occurredAt
                var accumulator = domains[key] ?? DomainAccumulator(domain: domain, browser: browser)
                accumulator.visitCount += 1
                if let duration = payload["durationSeconds"] as? Double {
                    accumulator.totalDurationSeconds += max(0, duration)
                    accumulator.sawDuration = true
                }
                accumulator.firstVisitAt = min(accumulator.firstVisitAt ?? visitTime, visitTime)
                if accumulator.lastVisitAt == nil || visitTime >= (accumulator.lastVisitAt ?? 0) {
                    accumulator.lastVisitAt = visitTime
                    accumulator.latestTitle = payload["title"] as? String
                    accumulator.latestURL = (payload["url"] as? String) ?? (context["url"] as? String)
                }
                domains[key] = accumulator

            case "keystroke":
                let payload = payloadObject(row, caseName: "keystroke")
                keyEventCount += 1
                if payload["character"] is String { rawCharacterEventCount += 1 }
                if boolValue(payload["secureInput"]) || boolValue(privacy["secureInputEnabled"]) || boolValue(privacy["contentRedacted"]) {
                    secureInputRedactedKeyEventCount += 1
                }

            case "cursor":
                let payload = payloadObject(row, caseName: "cursor")
                switch payload["kind"] as? String {
                case "moved", "dragged": cursorMoveCount += 1
                case "buttonDown": cursorClickCount += 1
                default: break
                }

            case "scroll":
                scrollEventCount += 1

            default:
                continue
            }
        }

        let appUsage = apps.values
            .sorted {
                if $0.durationSeconds == $1.durationSeconds {
                    return (($0.appName ?? $0.bundleIdentifier ?? $0.key), $0.bundleIdentifier ?? "") < (($1.appName ?? $1.bundleIdentifier ?? $1.key), $1.bundleIdentifier ?? "")
                }
                return $0.durationSeconds > $1.durationSeconds
            }
            .map { app -> [String: Any] in
                [
                    "key": app.key,
                    "bundle_identifier": app.bundleIdentifier as Any? ?? NSNull(),
                    "app_name": app.appName as Any? ?? NSNull(),
                    "executable_path": app.executablePath as Any? ?? NSNull(),
                    "display_name": app.appName ?? app.bundleIdentifier ?? app.executablePath ?? app.key,
                    "duration_seconds": app.durationSeconds,
                    "focus_interval_count": app.focusIntervalCount,
                    "first_seen_at": app.firstSeenAt.map(unixToISO) as Any? ?? NSNull(),
                    "last_seen_at": app.lastSeenAt.map(unixToISO) as Any? ?? NSNull()
                ]
            }

        let browserUsage = domains.values
            .sorted {
                if $0.visitCount == $1.visitCount { return ($0.domain, $0.browser) < ($1.domain, $1.browser) }
                return $0.visitCount > $1.visitCount
            }
            .map { domain -> [String: Any] in
                [
                    "domain": domain.domain,
                    "browser": domain.browser,
                    "visit_count": domain.visitCount,
                    "total_duration_seconds": domain.sawDuration ? domain.totalDurationSeconds : NSNull(),
                    "first_visit_at": domain.firstVisitAt.map(unixToISO) as Any? ?? NSNull(),
                    "last_visit_at": domain.lastVisitAt.map(unixToISO) as Any? ?? NSNull(),
                    "latest_title": domain.latestTitle as Any? ?? NSNull(),
                    "latest_url": domain.latestURL as Any? ?? NSNull()
                ]
            }

        return [
            "generated_at": unixToISO(Date().timeIntervalSince1970),
            "start": range.start,
            "end": range.end,
            "total_event_count": rows.count,
            "redacted_event_count": redactedEventCount,
            "total_app_focus_seconds": apps.values.reduce(0) { $0 + $1.durationSeconds },
            "app_usage": appUsage,
            "browser_usage": browserUsage,
            "input_summary": [
                "key_event_count": keyEventCount,
                "raw_character_event_count": rawCharacterEventCount,
                "secure_input_redacted_key_event_count": secureInputRedactedKeyEventCount,
                "cursor_move_count": cursorMoveCount,
                "cursor_click_count": cursorClickCount,
                "scroll_event_count": scrollEventCount
            ]
        ]
    }

    private static func appKey(context: [String: Any]) -> String {
        for (prefix, key) in [("bundle", "bundleIdentifier"), ("path", "executablePath"), ("name", "appName")] {
            if let value = context[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "\(prefix):\(value)"
            }
        }
        if let pid = context["processIdentifier"] { return "pid:\(pid)" }
        return "unknown"
    }

    private static func normalizedVNextDomain(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("www.") ? String(trimmed.dropFirst(4)) : trimmed
    }

    private static func payloadObject(_ row: [String: Any], caseName: String) -> [String: Any] {
        guard let payload = row["payload"] as? [String: Any] else { return [:] }
        guard let caseValue = payload[caseName] as? [String: Any] else { return [:] }
        return (caseValue["_0"] as? [String: Any]) ?? caseValue
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String { return ["1", "true", "yes"].contains(string.lowercased()) }
        return false
    }

    private static func decodeVNextJSONColumns(_ row: [String: Any]) -> [String: Any] {
        var decoded = row
        for key in ["privacy_json", "context_json", "payload_json"] {
            guard let string = row[key] as? String,
                  let data = string.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) else { continue }
            let outputKey = key.replacingOccurrences(of: "_json", with: "")
            decoded[outputKey] = object
            decoded.removeValue(forKey: key)
        }
        return decoded
    }

    /// Converts a `DateRange` ISO string `'yyyy-MM-ddTHH:mm:ss'` to unix epoch.
    private static func isoToUnix(_ iso: String) -> Double {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: iso)?.timeIntervalSince1970 ?? 0
    }

    private static func unixToISO(_ timestamp: Double) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: timestamp))
    }

    // MARK: - JSON helper

    private static func toJSON(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: value,
            options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
        ),
              let string = String(data: data, encoding: .utf8) else {
            return "{\"error\": \"Failed to serialize result\"}"
        }
        return string
    }
}
