import Foundation

/// Lightweight scheduled export loop used by the headless agent.
///
/// The runner rereads `tracking-config.json` before each decision so changing
/// the config from the app or CLI can take effect without rebuilding the
/// LaunchAgent. It intentionally writes only local files and records an
/// aggregate `exportRun` event after each successful run.
actor TimeMdScheduledExportRunner {
    private let exporter: TimeMdEventExporter
    private let configurationProvider: @Sendable () -> TimeMdTrackingConfiguration
    private let deviceIDProvider: @Sendable () -> String
    private let source: TimeMdEventSource
    private let stateStore: TimeMdScheduledExportStateStore
    private let now: @Sendable () -> Date
    private var task: Task<Void, Never>?

    init(
        exporter: TimeMdEventExporter,
        configurationProvider: @escaping @Sendable () -> TimeMdTrackingConfiguration = { TimeMdTrackingConfigurationStore.load() },
        deviceIDProvider: @escaping @Sendable () -> String,
        source: TimeMdEventSource = .agent,
        stateStore: TimeMdScheduledExportStateStore = .live,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.exporter = exporter
        self.configurationProvider = configurationProvider
        self.deviceIDProvider = deviceIDProvider
        self.source = source
        self.stateStore = stateStore
        self.now = now
    }

    func start() {
        guard task == nil else { return }
        task = Task(priority: .utility) { [exporter, configurationProvider, deviceIDProvider, source, stateStore, now] in
            await Self.loop(
                exporter: exporter,
                configurationProvider: configurationProvider,
                deviceIDProvider: deviceIDProvider,
                source: source,
                stateStore: stateStore,
                now: now
            )
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    nonisolated private static func loop(
        exporter: TimeMdEventExporter,
        configurationProvider: @escaping @Sendable () -> TimeMdTrackingConfiguration,
        deviceIDProvider: @escaping @Sendable () -> String,
        source: TimeMdEventSource,
        stateStore: TimeMdScheduledExportStateStore,
        now: @escaping @Sendable () -> Date
    ) async {
        while !Task.isCancelled {
            let configuration = configurationProvider()
            guard configuration.exports.isEnabled,
                  configuration.exports.cadence != .manualOnly,
                  !configuration.exports.formats.isEmpty else {
                await sleep(seconds: 60)
                continue
            }

            do {
                let state = stateStore.load()
                let currentDate = now()
                let nextRun = nextRunDate(
                    for: configuration.exports.cadence,
                    after: state.lastRunAt ?? currentDate,
                    calendar: Calendar.current
                )

                if nextRun > currentDate {
                    await sleep(until: min(nextRun, currentDate.addingTimeInterval(60)))
                    continue
                }

                let destination = try destinationDirectory(for: configuration.exports)
                let request = TimeMdEventExportRequest(
                    formats: configuration.exports.formats,
                    destinationDirectory: destination,
                    query: TimeMdEventQuery(limit: 100_000, ascending: true),
                    filenamePrefix: "timemd-vnext-scheduled",
                    source: source,
                    deviceID: deviceIDProvider(),
                    recordsExportRunEvent: true
                )
                let result = try await exporter.export(request)
                stateStore.save(TimeMdScheduledExportState(lastRunAt: result.completedAt, lastResult: result))
            } catch {
                let failedAt = now()
                stateStore.save(TimeMdScheduledExportState(
                    lastRunAt: failedAt,
                    lastResult: nil,
                    lastError: error.localizedDescription
                ))
                NSLog("[TimeMdScheduledExportRunner] Scheduled vNext export failed: \(error.localizedDescription)")
                await sleep(seconds: 60)
            }
        }
    }

    nonisolated static func destinationDirectory(for configuration: TimeMdScheduledExportConfiguration) throws -> URL {
        if let path = configuration.destinationPath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            return URL(fileURLWithPath: NSString(string: path).expandingTildeInPath, isDirectory: true)
        }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        return downloads.appendingPathComponent("time.md vNext Exports", isDirectory: true)
    }

    nonisolated static func nextRunDate(
        for cadence: TimeMdExportCadence,
        after date: Date,
        calendar: Calendar = .current
    ) -> Date {
        switch cadence {
        case .manualOnly:
            return .distantFuture
        case .everyMinutes(let minutes):
            return date.addingTimeInterval(TimeInterval(max(minutes, 1) * 60))
        case .hourly(let minute):
            let boundedMinute = min(max(minute, 0), 59)
            var components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
            components.minute = boundedMinute
            components.second = 0
            let candidate = calendar.date(from: components) ?? date
            return candidate > date ? candidate : calendar.date(byAdding: .hour, value: 1, to: candidate) ?? date.addingTimeInterval(3600)
        case .daily(let hour, let minute):
            var components = calendar.dateComponents([.year, .month, .day], from: date)
            components.hour = min(max(hour, 0), 23)
            components.minute = min(max(minute, 0), 59)
            components.second = 0
            let candidate = calendar.date(from: components) ?? date
            return candidate > date ? candidate : calendar.date(byAdding: .day, value: 1, to: candidate) ?? date.addingTimeInterval(86_400)
        case .weekly(let weekday, let hour, let minute):
            let boundedWeekday = min(max(weekday, 1), 7)
            var components = DateComponents()
            components.weekday = boundedWeekday
            components.hour = min(max(hour, 0), 23)
            components.minute = min(max(minute, 0), 59)
            components.second = 0
            return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime) ?? date.addingTimeInterval(7 * 86_400)
        }
    }

    nonisolated private static func sleep(until date: Date) async {
        await sleep(seconds: max(1, date.timeIntervalSinceNow))
    }

    nonisolated private static func sleep(seconds: TimeInterval) async {
        let nanoseconds = UInt64(max(seconds, 1) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }
}

nonisolated struct TimeMdScheduledExportState: Codable, Hashable, Sendable {
    var lastRunAt: Date?
    var lastResult: TimeMdEventExportResult?
    var lastError: String?

    init(lastRunAt: Date? = nil, lastResult: TimeMdEventExportResult? = nil, lastError: String? = nil) {
        self.lastRunAt = lastRunAt
        self.lastResult = lastResult
        self.lastError = lastError
    }
}

nonisolated struct TimeMdScheduledExportStateStore: Sendable {
    var load: @Sendable () -> TimeMdScheduledExportState
    var save: @Sendable (TimeMdScheduledExportState) -> Void

    static let live = TimeMdScheduledExportStateStore(
        load: {
            do {
                let url = try stateURL()
                guard FileManager.default.fileExists(atPath: url.path) else { return TimeMdScheduledExportState() }
                let data = try Data(contentsOf: url)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return try decoder.decode(TimeMdScheduledExportState.self, from: data)
            } catch {
                NSLog("[TimeMdScheduledExportStateStore] Failed to load state: \(error.localizedDescription)")
                return TimeMdScheduledExportState()
            }
        },
        save: { state in
            do {
                let url = try stateURL()
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(state)
                try data.write(to: url, options: .atomic)
            } catch {
                NSLog("[TimeMdScheduledExportStateStore] Failed to save state: \(error.localizedDescription)")
            }
        }
    )

    nonisolated private static func stateURL() throws -> URL {
        try TimeMdStoragePaths.managedDataDirectory()
            .appendingPathComponent("scheduled-export-state.json")
    }
}
