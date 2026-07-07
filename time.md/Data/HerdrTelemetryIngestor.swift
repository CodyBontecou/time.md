import CryptoKit
import Foundation

struct HerdrTelemetryImportResult: Sendable, Equatable {
    let readLines: Int
    let skippedInvalidLines: Int
    let insertedEvents: Int
    let insertedFocusIntervals: Int
    let insertedTraceSummaries: Int
    let consumedBytes: Int64
    let newOffset: Int64
}

struct HerdrTelemetryStatus: Sendable, Equatable {
    let isEnabled: Bool
    let eventFileExists: Bool
    let eventFilePath: String
    let eventFileSize: Int64
    let databasePath: String
    let lastConsumedOffset: Int64
    let lastImportCount: Int
    let lastImportDate: Date?
    let totalImportedEvents: Int
    let recentRepoFocus: [HerdrRepoFocusSummary]
}

actor HerdrTelemetryIngestor {
    static let shared = HerdrTelemetryIngestor()

    nonisolated static let enabledKey = "HerdrTelemetryEnabled"
    nonisolated static let lastConsumedOffsetKey = "HerdrTelemetryLastConsumedOffset"
    nonisolated static let lastImportCountKey = "HerdrTelemetryLastImportCount"
    nonisolated static let lastImportDateKey = "HerdrTelemetryLastImportDate"

    private init() {}

    nonisolated static var eventFileURL: URL {
        realHomeDirectory()
            .appendingPathComponent("Library/Application Support/time.md/herdr-telemetry/events.ndjson")
    }

    nonisolated static var displayEventFilePath: String {
        "~/Library/Application Support/time.md/herdr-telemetry/events.ndjson"
    }

    @discardableResult
    func importNewEvents() throws -> HerdrTelemetryImportResult {
        let fileURL = Self.eventFileURL
        let databaseURL = try HerdrTelemetryStore.databaseURL()
        _ = databaseURL

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let offset = currentOffset()
            let result = HerdrTelemetryImportResult(
                readLines: 0,
                skippedInvalidLines: 0,
                insertedEvents: 0,
                insertedFocusIntervals: 0,
                insertedTraceSummaries: 0,
                consumedBytes: 0,
                newOffset: offset
            )
            persistLastImport(result)
            return result
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        var offset = currentOffset()
        if fileSize < offset {
            offset = 0
            UserDefaults.standard.set(0, forKey: Self.lastConsumedOffsetKey)
        }

        guard fileSize > offset else {
            let result = HerdrTelemetryImportResult(
                readLines: 0,
                skippedInvalidLines: 0,
                insertedEvents: 0,
                insertedFocusIntervals: 0,
                insertedTraceSummaries: 0,
                consumedBytes: 0,
                newOffset: offset
            )
            persistLastImport(result)
            return result
        }

        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        let data = handle.readDataToEndOfFile()
        let parsed = parseCompleteLines(data)

        guard parsed.consumedBytes > 0 else {
            let result = HerdrTelemetryImportResult(
                readLines: 0,
                skippedInvalidLines: 0,
                insertedEvents: 0,
                insertedFocusIntervals: 0,
                insertedTraceSummaries: 0,
                consumedBytes: 0,
                newOffset: offset
            )
            persistLastImport(result)
            return result
        }

        let storeResult = try HerdrTelemetryStore.importEvents(parsed.records)
        let newOffset = offset + Int64(parsed.consumedBytes)
        UserDefaults.standard.set(newOffset, forKey: Self.lastConsumedOffsetKey)

        let result = HerdrTelemetryImportResult(
            readLines: parsed.readLines,
            skippedInvalidLines: parsed.skippedInvalidLines,
            insertedEvents: storeResult.insertedEvents,
            insertedFocusIntervals: storeResult.insertedFocusIntervals,
            insertedTraceSummaries: storeResult.insertedTraceSummaries,
            consumedBytes: Int64(parsed.consumedBytes),
            newOffset: newOffset
        )
        persistLastImport(result)
        return result
    }

    func status(isEnabled: Bool? = nil) -> HerdrTelemetryStatus {
        let eventURL = Self.eventFileURL
        let exists = FileManager.default.fileExists(atPath: eventURL.path)
        let size = ((try? FileManager.default.attributesOfItem(atPath: eventURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
        let databasePath = (try? HerdrTelemetryStore.databaseURL().path)
            ?? realHomeDirectory().appendingPathComponent("Library/Application Support/time.md/herdr-telemetry.db").path

        return HerdrTelemetryStatus(
            isEnabled: isEnabled ?? UserDefaults.standard.bool(forKey: Self.enabledKey),
            eventFileExists: exists,
            eventFilePath: eventURL.path,
            eventFileSize: size,
            databasePath: databasePath,
            lastConsumedOffset: currentOffset(),
            lastImportCount: UserDefaults.standard.integer(forKey: Self.lastImportCountKey),
            lastImportDate: UserDefaults.standard.object(forKey: Self.lastImportDateKey) as? Date,
            totalImportedEvents: (try? HerdrTelemetryStore.totalEventCount()) ?? 0,
            recentRepoFocus: (try? HerdrTelemetryStore.recentRepoFocus(limit: 5)) ?? []
        )
    }

    private func currentOffset() -> Int64 {
        let value = UserDefaults.standard.object(forKey: Self.lastConsumedOffsetKey)
        if let number = value as? NSNumber { return max(0, number.int64Value) }
        return 0
    }

    private func persistLastImport(_ result: HerdrTelemetryImportResult) {
        UserDefaults.standard.set(result.insertedEvents, forKey: Self.lastImportCountKey)
        UserDefaults.standard.set(Date(), forKey: Self.lastImportDateKey)
    }

    private struct ParsedLines {
        let records: [HerdrTelemetryEventRecord]
        let readLines: Int
        let skippedInvalidLines: Int
        let consumedBytes: Int
    }

    private func parseCompleteLines(_ data: Data) -> ParsedLines {
        let bytes = [UInt8](data)
        var records: [HerdrTelemetryEventRecord] = []
        var readLines = 0
        var skipped = 0
        var lineStart = 0
        var consumedBytes = 0

        for index in bytes.indices where bytes[index] == 10 {
            let rawLine = data.subdata(in: lineStart..<index)
            consumedBytes = index + 1
            lineStart = index + 1

            guard !rawLine.isEmpty else { continue }
            readLines += 1

            guard let line = String(data: rawLine, encoding: .utf8),
                  let record = Self.parseLine(line) else {
                skipped += 1
                continue
            }
            records.append(record)
        }

        return ParsedLines(
            records: records,
            readLines: readLines,
            skippedInvalidLines: skipped,
            consumedBytes: consumedBytes
        )
    }

    nonisolated private static func parseLine(_ line: String) -> HerdrTelemetryEventRecord? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: Any] else { return nil }

        let type = string(json["type"]) ?? "herdr.unknown.v1"
        guard type == "herdr.focus_interval.v1" else { return nil }

        let emittedAt = string(json["emitted_at"]) ?? ISO8601DateFormatter().string(from: Date())
        let id = string(json["id"]) ?? fallbackID(type: type, payload: line)
        let payloadJSON = sanitizedPayloadJSON(from: json) ?? line
        let repoRoot = string(json["repo_root"])
        let agent = string(json["agent"])
        let provider = string(json["provider"])
        let model = string(json["model"])

        var focusInterval: HerdrFocusIntervalRecord?
        if type == "herdr.focus_interval.v1",
           let startedAt = string(json["started_at"]),
           let endedAt = string(json["ended_at"]),
           let durationSeconds = double(json["duration_seconds"]) {
            focusInterval = HerdrFocusIntervalRecord(
                id: id,
                startedAt: startedAt,
                endedAt: endedAt,
                durationSeconds: durationSeconds,
                repoRoot: repoRoot,
                cwd: string(json["cwd"]) ?? string(json["foreground_cwd"]),
                agent: agent,
                agentStatus: string(json["agent_status"]),
                provider: provider,
                model: model
            )
        }

        return HerdrTelemetryEventRecord(
            id: id,
            type: type,
            emittedAt: emittedAt,
            repoRoot: repoRoot,
            workspaceID: string(json["workspace_id"]),
            paneID: string(json["pane_id"]),
            agent: agent,
            agentStatus: string(json["agent_status"]),
            provider: provider,
            model: model,
            payloadJSON: payloadJSON,
            focusInterval: focusInterval,
            traceSummary: nil
        )
    }

    nonisolated private static func sanitizedPayloadJSON(from json: [String: Any]) -> String? {
        var sanitized = json
        if var trace = sanitized["trace"] as? [String: Any] {
            if trace.removeValue(forKey: "transcript") != nil {
                trace["transcript_omitted"] = true
            }
            sanitized["trace"] = trace
        }
        if sanitized.removeValue(forKey: "host_event") != nil {
            sanitized["host_event_omitted"] = true
        }

        guard JSONSerialization.isValidJSONObject(sanitized),
              let data = try? JSONSerialization.data(withJSONObject: sanitized, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return nil
        }
        return string
    }

    nonisolated private static func string(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    nonisolated private static func double(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    nonisolated private static func int(_ value: Any?) -> Int? {
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }

    nonisolated private static func fallbackID(type: String, payload: String) -> String {
        let digest = SHA256.hash(data: Data(payload.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(type):\(digest)"
    }
}

final class HerdrTelemetryAutoImporter: @unchecked Sendable {
    static let shared = HerdrTelemetryAutoImporter()

    private let queue = DispatchQueue(label: "time.md.herdr-telemetry-auto-importer")
    private var timer: DispatchSourceTimer?
    private var isImporting = false
    private var didEnsurePluginConfig = false

    private init() {}

    func start() {
        guard FeatureFlags.default.enableHerdrIntegration else { return }
        queue.async { [weak self] in
            guard let self, self.timer == nil else { return }
            guard FeatureFlags.default.enableHerdrIntegration,
                  UserDefaults.standard.bool(forKey: HerdrTelemetryIngestor.enabledKey) else { return }

            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + .seconds(5), repeating: .seconds(30), leeway: .seconds(10))
            timer.setEventHandler { [weak self] in
                self?.importIfEnabled()
            }
            self.timer = timer
            timer.resume()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.timer?.cancel()
            self?.timer = nil
            self?.isImporting = false
        }
    }

    private func importIfEnabled() {
        guard FeatureFlags.default.enableHerdrIntegration,
              UserDefaults.standard.bool(forKey: HerdrTelemetryIngestor.enabledKey) else {
            stop()
            return
        }
        guard !isImporting else { return }
        isImporting = true
        Task.detached(priority: .utility) { [weak self] in
            await DataAccessContext.withScope(.background("herdr-auto-import")) {
                defer {
                    self?.queue.async { self?.isImporting = false }
                }
                do {
                    if HerdrIntegrationService.shared.isHerdrAvailable {
                        let shouldEnsurePluginConfig = self?.queue.sync { !(self?.didEnsurePluginConfig ?? false) } ?? true
                        if shouldEnsurePluginConfig {
                            let configuration = await HerdrIntegrationService.shared.configureForTimeMd(enabled: true, startDaemon: false)
                            if configuration.succeeded {
                                self?.queue.async { self?.didEnsurePluginConfig = true }
                            } else {
                                NSLog("[HerdrTelemetryAutoImporter] Herdr setup needs attention: \(configuration.output)")
                            }
                        }
                        _ = await HerdrIntegrationService.shared.emitSnapshot()
                    }
                    _ = try await HerdrTelemetryIngestor.shared.importNewEvents()
                } catch {
                    NSLog("[HerdrTelemetryAutoImporter] Import failed: \(error.localizedDescription)")
                }
            }
        }
    }
}
