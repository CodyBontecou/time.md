import Foundation
import SQLite3

/// Request for exporting vNext raw events.
nonisolated struct TimeMdEventExportRequest: Hashable, Sendable {
    var formats: [TimeMdExportFormat]
    var destinationDirectory: URL
    var query: TimeMdEventQuery
    var filenamePrefix: String
    var source: TimeMdEventSource
    var deviceID: String
    var recordsExportRunEvent: Bool

    init(
        formats: [TimeMdExportFormat],
        destinationDirectory: URL,
        query: TimeMdEventQuery = .init(limit: 100_000, ascending: true),
        filenamePrefix: String = "timemd-vnext-events",
        source: TimeMdEventSource = .cli,
        deviceID: String,
        recordsExportRunEvent: Bool = true
    ) {
        self.formats = formats
        self.destinationDirectory = destinationDirectory
        self.query = query
        self.filenamePrefix = filenamePrefix
        self.source = source
        self.deviceID = deviceID
        self.recordsExportRunEvent = recordsExportRunEvent
    }
}

nonisolated struct TimeMdEventExportResult: Codable, Hashable, Sendable {
    var startedAt: Date
    var completedAt: Date
    var rowCount: Int
    var files: [String]
}

nonisolated enum TimeMdEventExportError: LocalizedError, Sendable {
    case noFormats
    case sqliteDatabaseURLMissing
    case sqliteBackupFailed(path: String, message: String)

    var errorDescription: String? {
        switch self {
        case .noFormats:
            return "Choose at least one vNext export format."
        case .sqliteDatabaseURLMissing:
            return "SQLite dump export requires a source database URL."
        case let .sqliteBackupFailed(path, message):
            return "Failed to export SQLite database at \(path): \(message)"
        }
    }
}

/// Raw event exporter for the vNext local SQLite event stream.
///
/// This intentionally exports the append-only event envelope first. Derived
/// summaries can be layered on top later without losing the raw, inspectable
/// stream that powers coding-agent and Obsidian workflows.
actor TimeMdEventExporter {
    private let store: any TimeMdEventStore
    private let databaseURL: URL?
    private let fileManager: FileManager
    private let now: @Sendable () -> Date

    init(
        store: any TimeMdEventStore,
        databaseURL: URL? = nil,
        fileManager: FileManager = .default,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.databaseURL = databaseURL
        self.fileManager = fileManager
        self.now = now
    }

    func export(_ request: TimeMdEventExportRequest) async throws -> TimeMdEventExportResult {
        let formats = Array(Set(request.formats)).sorted { $0.rawValue < $1.rawValue }
        guard !formats.isEmpty else { throw TimeMdEventExportError.noFormats }

        let startedAt = now()
        try fileManager.createDirectory(at: request.destinationDirectory, withIntermediateDirectories: true)
        let events = try await store.fetch(request.query)
        let baseName = Self.makeFilename(prefix: request.filenamePrefix, date: startedAt)

        var writtenFiles: [URL] = []
        for format in formats {
            let url = request.destinationDirectory
                .appendingPathComponent("\(baseName)-\(Self.formatFilenameComponent(format))")
                .appendingPathExtension(format.fileExtension)

            switch format {
            case .json:
                try Self.writeJSON(events: events, exportedAt: startedAt, to: url)
            case .jsonl:
                try Self.writeJSONL(events: events, to: url)
            case .csv:
                try Self.writeCSV(events: events, to: url)
            case .yaml:
                try Self.writeYAML(events: events, exportedAt: startedAt, to: url)
            case .markdown:
                try Self.writeMarkdown(events: events, exportedAt: startedAt, to: url, obsidian: false)
            case .obsidianMarkdown:
                try Self.writeMarkdown(events: events, exportedAt: startedAt, to: url, obsidian: true)
            case .sqliteDump:
                guard let databaseURL else { throw TimeMdEventExportError.sqliteDatabaseURLMissing }
                try Self.backupSQLiteDatabase(from: databaseURL, to: url)
            }
            writtenFiles.append(url)
        }

        let completedAt = now()
        if request.recordsExportRunEvent {
            let event = TimeMdEvent(
                kind: .exportRun,
                occurredAt: completedAt,
                observedAt: completedAt,
                source: request.source,
                deviceID: request.deviceID,
                privacy: TimeMdPrivacyAnnotation(
                    captureMode: .aggregateOnly,
                    consentScope: .exportAutomation,
                    notes: ["vNext raw event export completed locally."]
                ),
                payload: .exportRun(TimeMdExportRunPayload(
                    formats: formats,
                    destinationPath: request.destinationDirectory.path,
                    rowCount: events.count,
                    status: "completed"
                ))
            )
            try await store.append(event)
        }

        return TimeMdEventExportResult(
            startedAt: startedAt,
            completedAt: completedAt,
            rowCount: events.count,
            files: writtenFiles.map(\.path)
        )
    }

    nonisolated private static func makeFilename(prefix: String, date: Date) -> String {
        let safePrefix = prefix
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        let stamp = formatter.string(from: date)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "Z", with: "")
        return "\(safePrefix.isEmpty ? "timemd-vnext-events" : safePrefix)-\(stamp)"
    }

    nonisolated private static func formatFilenameComponent(_ format: TimeMdExportFormat) -> String {
        switch format {
        case .obsidianMarkdown: return "obsidian"
        case .sqliteDump: return "sqlite"
        default: return format.rawValue
        }
    }

    nonisolated private static func writeJSON(events: [TimeMdEvent], exportedAt: Date, to url: URL) throws {
        let document = TimeMdEventExportDocument(exportedAt: exportedAt, rowCount: events.count, events: events)
        let data = try jsonEncoder(pretty: true).encode(document)
        try data.write(to: url, options: .atomic)
    }

    nonisolated private static func writeJSONL(events: [TimeMdEvent], to url: URL) throws {
        let encoder = jsonEncoder(pretty: false)
        var output = Data()
        for event in events {
            output.append(try encoder.encode(event))
            output.append(0x0A)
        }
        try output.write(to: url, options: .atomic)
    }

    nonisolated private static func writeCSV(events: [TimeMdEvent], to url: URL) throws {
        let header = [
            "id", "kind", "occurred_at", "observed_at",
            "source_name", "source_version", "source_channel", "device_id",
            "bundle_identifier", "app_name", "browser", "domain", "url", "screen_id",
            "capture_mode", "consent_scope", "content_redacted", "secure_input_enabled",
            "context_json", "privacy_json", "payload_json"
        ]
        var lines = [header.map(csvEscape).joined(separator: ",")]
        for event in events {
            let row = [
                event.id.uuidString,
                event.kind.rawValue,
                isoString(event.occurredAt),
                isoString(event.observedAt),
                event.source.name,
                event.source.version ?? "",
                event.source.channel.rawValue,
                event.deviceID,
                event.context.bundleIdentifier ?? "",
                event.context.appName ?? "",
                event.context.browser?.rawValue ?? "",
                event.context.domain ?? "",
                event.context.url ?? "",
                event.context.screenID.map(String.init) ?? "",
                event.privacy.captureMode.rawValue,
                event.privacy.consentScope.rawValue,
                String(event.privacy.contentRedacted),
                String(event.privacy.secureInputEnabled),
                (try? jsonString(event.context)) ?? "",
                (try? jsonString(event.privacy)) ?? "",
                (try? jsonString(event.payload)) ?? ""
            ]
            lines.append(row.map(csvEscape).joined(separator: ","))
        }
        try lines.joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
    }

    nonisolated private static func writeYAML(events: [TimeMdEvent], exportedAt: Date, to url: URL) throws {
        var lines: [String] = [
            "exported_at: \(yamlScalar(isoString(exportedAt)))",
            "row_count: \(events.count)",
            "events:"
        ]
        for event in events {
            lines.append("  - id: \(yamlScalar(event.id.uuidString))")
            lines.append("    kind: \(yamlScalar(event.kind.rawValue))")
            lines.append("    occurred_at: \(yamlScalar(isoString(event.occurredAt)))")
            lines.append("    observed_at: \(yamlScalar(isoString(event.observedAt)))")
            lines.append("    source_channel: \(yamlScalar(event.source.channel.rawValue))")
            lines.append("    source_name: \(yamlScalar(event.source.name))")
            lines.append("    device_id: \(yamlScalar(event.deviceID))")
            lines.append("    context_json: \(yamlScalar((try? jsonString(event.context)) ?? "{}"))")
            lines.append("    privacy_json: \(yamlScalar((try? jsonString(event.privacy)) ?? "{}"))")
            lines.append("    payload_json: \(yamlScalar((try? jsonString(event.payload)) ?? "{}"))")
        }
        try lines.joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
    }

    nonisolated private static func writeMarkdown(events: [TimeMdEvent], exportedAt: Date, to url: URL, obsidian: Bool) throws {
        var lines: [String] = []
        if obsidian {
            lines.append("---")
            lines.append("type: timemd-vnext-export")
            lines.append("exported_at: \(isoString(exportedAt))")
            lines.append("row_count: \(events.count)")
            lines.append("tags:")
            lines.append("  - time.md")
            lines.append("  - vnext")
            lines.append("  - local-first")
            lines.append("---")
            lines.append("")
        }

        lines.append("# time.md vNext raw event export")
        lines.append("")
        lines.append("- Exported at: `\(isoString(exportedAt))`")
        lines.append("- Row count: `\(events.count)`")
        lines.append("")
        lines.append("| occurred_at | kind | source | app/domain/url | privacy |")
        lines.append("| --- | --- | --- | --- | --- |")

        for event in events {
            let focus = event.context.url ?? event.context.domain ?? event.context.appName ?? event.context.bundleIdentifier ?? ""
            lines.append("| \(markdownCell(isoString(event.occurredAt))) | \(markdownCell(event.kind.rawValue)) | \(markdownCell(event.source.channel.rawValue)) | \(markdownCell(focus)) | \(markdownCell(event.privacy.captureMode.rawValue)) |")
        }

        lines.append("")
        lines.append("## Raw JSON payloads")
        lines.append("")
        for event in events {
            lines.append("### \(event.kind.rawValue) — \(isoString(event.occurredAt))")
            lines.append("")
            lines.append("```json")
            lines.append((try? jsonString(event)) ?? "{}")
            lines.append("```")
            lines.append("")
        }

        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    nonisolated private static func backupSQLiteDatabase(from sourceURL: URL, to destinationURL: URL) throws {
        try? FileManager.default.removeItem(at: destinationURL)

        var source: OpaquePointer?
        let sourceResult = sqlite3_open_v2(sourceURL.path, &source, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard sourceResult == SQLITE_OK, let sourceDB = source else {
            let message = source.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 returned \(sourceResult)"
            if let source { sqlite3_close(source) }
            throw TimeMdEventExportError.sqliteBackupFailed(path: sourceURL.path, message: message)
        }
        defer { sqlite3_close(sourceDB) }
        sqlite3_busy_timeout(sourceDB, 5_000)

        var destination: OpaquePointer?
        let destinationResult = sqlite3_open_v2(destinationURL.path, &destination, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard destinationResult == SQLITE_OK, let destinationDB = destination else {
            let message = destination.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 returned \(destinationResult)"
            if let destination { sqlite3_close(destination) }
            throw TimeMdEventExportError.sqliteBackupFailed(path: destinationURL.path, message: message)
        }
        defer { sqlite3_close(destinationDB) }
        sqlite3_busy_timeout(destinationDB, 5_000)

        guard let backup = sqlite3_backup_init(destinationDB, "main", sourceDB, "main") else {
            throw TimeMdEventExportError.sqliteBackupFailed(path: destinationURL.path, message: String(cString: sqlite3_errmsg(destinationDB)))
        }
        let step = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE, finish == SQLITE_OK else {
            throw TimeMdEventExportError.sqliteBackupFailed(path: destinationURL.path, message: String(cString: sqlite3_errmsg(destinationDB)))
        }
    }

    nonisolated private static func jsonEncoder(pretty: Bool) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return encoder
    }

    nonisolated private static func jsonString<T: Encodable>(_ value: T) throws -> String {
        let data = try jsonEncoder(pretty: false).encode(value)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    nonisolated private static func isoString(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    nonisolated private static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }

    nonisolated private static func yamlScalar(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "''"))'"
    }

    nonisolated private static func markdownCell(_ value: String) -> String {
        value
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}

nonisolated private struct TimeMdEventExportDocument: Codable, Sendable {
    var exportedAt: Date
    var rowCount: Int
    var events: [TimeMdEvent]
}
