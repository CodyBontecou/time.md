import AppKit
import Darwin
import Foundation

@main
struct TimeMdAgentMain {
    static func main() async {
        do {
            try await TimeMdAgentCLI(arguments: Array(CommandLine.arguments.dropFirst())).run()
        } catch TimeMdAgentCLI.Exit.requested(let code) {
            exit(code)
        } catch {
            fputs("timemd-agent: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

private struct TimeMdAgentCLI {
    enum Exit: Error {
        case requested(Int32)
    }

    let arguments: [String]

    func run() async throws {
        let command = arguments.first ?? "run"
        let rest = arguments.dropFirst()

        switch command {
        case "run", "daemon":
            try await runDaemon()
        case "once":
            let seconds = parseDoubleFlag("--seconds", in: Array(rest)) ?? parseDoubleFlag("--duration", in: Array(rest)) ?? 10
            try await runOnce(seconds: seconds)
        case "status":
            try printStatus()
        case "export":
            try await runExport(arguments: Array(rest))
        case "summary":
            try await runSummary(arguments: Array(rest))
        case "app-intervals", "intervals", "sessions":
            try await runAppIntervals(arguments: Array(rest))
        case "rebuild-rollups", "rebuild-summary-rollups":
            try await rebuildSummaryRollups()
        case "pause":
            try runPause(arguments: Array(rest))
        case "resume":
            try runResume()
        case "reload", "reload-config", "reload-configuration":
            try runReload()
        case "install", "install-launch-agent":
            try LaunchAgentController().install(loadAfterInstall: !arguments.contains("--no-load"))
        case "uninstall", "uninstall-launch-agent":
            try LaunchAgentController().uninstall()
        case "start", "load":
            try LaunchAgentController().load()
        case "stop", "unload":
            try LaunchAgentController().unload()
        case "restart":
            let controller = LaunchAgentController()
            try? controller.unload()
            try controller.load()
        case "help", "--help", "-h":
            print(Self.helpText)
            throw Exit.requested(0)
        default:
            fputs("Unknown timemd-agent command: \(command)\n\n\(Self.helpText)\n", stderr)
            throw Exit.requested(64)
        }
    }

    private func runDaemon() async throws {
        let runtime = try makeRuntime()
        try await runtime.start()
        let scheduledExportRunner = try makeScheduledExportRunner()
        await scheduledExportRunner.start()

        let daemonState = TimeMdAgentDaemonState(lastHandledControlID: TimeMdAgentControlStore.loadCommand()?.id)
        await writeHeartbeat(runtime: runtime, daemonState: daemonState, state: "running")
        let heartbeatTask = startHeartbeatTask(runtime: runtime, daemonState: daemonState)
        let controlTask = startControlMonitorTask(
            runtime: runtime,
            scheduledExportRunner: scheduledExportRunner,
            daemonState: daemonState,
            heartbeatTask: heartbeatTask
        )

        printJSON([
            "status": "running",
            "pid": getpid(),
            "database_path": try databasePath(),
            "collectors": await runtime.registeredCollectors(),
            "source_channel": TimeMdEventSource.agent.channel.rawValue,
            "heartbeat_path": try TimeMdAgentControlStore.heartbeatURL().path,
            "control_path": try TimeMdAgentControlStore.commandURL().path
        ])
        installSignalHandlers(
            runtime: runtime,
            scheduledExportRunner: scheduledExportRunner,
            daemonState: daemonState,
            heartbeatTask: heartbeatTask,
            controlTask: controlTask
        )
        await MainActor.run {
            RunLoop.main.run()
        }
    }

    private func runOnce(seconds: TimeInterval) async throws {
        let runtime = try makeRuntime()
        try await runtime.start()
        await MainActor.run {
            RunLoop.main.run(until: Date().addingTimeInterval(max(seconds, 1)))
        }
        try await runtime.stop()
        await TimeMdAgentBrowserHistoryService.invalidateIfNeeded()
        printJSON([
            "status": "completed",
            "seconds": seconds,
            "database_path": try databasePath(),
            "collectors": await runtime.registeredCollectors()
        ])
    }

    private func makeRuntime() throws -> TimeMdRuntime {
        let configuration = TimeMdTrackingConfigurationStore.load()
        return try TimeMdVNextBootstrap.makeRuntime(
            configuration: configuration,
            collectors: [
                TimeMdPermissionMonitorCollector(),
                TimeMdPowerMonitorCollector(),
                TimeMdAppFocusCollector(),
                TimeMdBrowserHistoryCollector(historyService: TimeMdAgentBrowserHistoryService()),
                TimeMdInputEventCollector()
            ],
            source: .agent,
            deviceIDProvider: { DeviceInfo.current().id }
        )
    }

    private func makeScheduledExportRunner() throws -> TimeMdScheduledExportRunner {
        let configuration = TimeMdTrackingConfigurationStore.load()
        let databaseURL = try TimeMdStoragePaths.databaseURL(for: configuration.storage)
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: configuration.storage.enableWAL)
        let exporter = TimeMdEventExporter(store: store, databaseURL: databaseURL)
        return TimeMdScheduledExportRunner(
            exporter: exporter,
            deviceIDProvider: { DeviceInfo.current().id },
            source: .agent
        )
    }

    private func startHeartbeatTask(
        runtime: TimeMdRuntime,
        daemonState: TimeMdAgentDaemonState
    ) -> Task<Void, Never> {
        Task(priority: .utility) {
            while !Task.isCancelled {
                await writeHeartbeat(runtime: runtime, daemonState: daemonState, state: "running")
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func startControlMonitorTask(
        runtime: TimeMdRuntime,
        scheduledExportRunner: TimeMdScheduledExportRunner,
        daemonState: TimeMdAgentDaemonState,
        heartbeatTask: Task<Void, Never>
    ) -> Task<Void, Never> {
        Task(priority: .utility) {
            while !Task.isCancelled {
                if let command = TimeMdAgentControlStore.loadCommand(), await daemonState.shouldHandle(command) {
                    switch command.kind {
                    case .reloadConfiguration:
                        await writeHeartbeat(
                            runtime: runtime,
                            daemonState: daemonState,
                            state: "reloading",
                            note: command.note ?? "Reload requested. Exiting so launchd can restart with fresh configuration."
                        )
                        heartbeatTask.cancel()
                        await scheduledExportRunner.stop()
                        try? await runtime.stop()
                        await TimeMdAgentBrowserHistoryService.invalidateIfNeeded()
                        await writeHeartbeat(
                            runtime: runtime,
                            daemonState: daemonState,
                            state: "exiting",
                            note: "Configuration reload requested; process exiting for restart."
                        )
                        exit(0)
                    }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func writeHeartbeat(
        runtime: TimeMdRuntime,
        daemonState: TimeMdAgentDaemonState,
        state: String,
        note: String? = nil,
        lastError: String? = nil
    ) async {
        let snapshotState = await daemonState.snapshot()
        let snapshot = TimeMdAgentHeartbeatSnapshot(
            pid: getpid(),
            startedAt: snapshotState.startedAt,
            updatedAt: Date(),
            state: state,
            databasePath: try? databasePath(),
            collectors: await runtime.registeredCollectors(),
            sourceChannel: TimeMdEventSource.agent.channel,
            launchedByLaunchd: ProcessInfo.processInfo.environment["TIMEMD_AGENT_LAUNCHED_BY_LAUNCHD"] == "1",
            lastHandledControlID: snapshotState.lastHandledControlID,
            lastConfigurationReloadAt: snapshotState.lastConfigurationReloadAt,
            lastError: lastError,
            note: note
        )
        do {
            try TimeMdAgentControlStore.writeHeartbeat(snapshot)
        } catch {
            NSLog("[timemd-agent] Failed to write heartbeat: \(error.localizedDescription)")
        }
    }

    private func runExport(arguments: [String]) async throws {
        let configuration = TimeMdTrackingConfigurationStore.load()
        let databaseURL = try TimeMdStoragePaths.databaseURL(for: configuration.storage)
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: configuration.storage.enableWAL)
        let exporter = TimeMdEventExporter(store: store, databaseURL: databaseURL)
        let formats = parseFormats(arguments: arguments, fallback: configuration.exports.formats)
        let destination: URL
        if let explicitDestination = parsePathFlag("--destination", in: arguments) ?? parsePathFlag("--out", in: arguments) {
            destination = explicitDestination
        } else {
            destination = try TimeMdScheduledExportRunner.destinationDirectory(for: configuration.exports)
        }
        let limit = parseIntFlag("--limit", in: arguments) ?? 100_000
        let query = TimeMdEventQuery(
            startDate: parseDateFlag("--since", in: arguments),
            endDate: parseDateFlag("--until", in: arguments),
            limit: limit,
            ascending: true
        )
        let result = try await exporter.export(TimeMdEventExportRequest(
            formats: formats,
            destinationDirectory: destination,
            query: query,
            filenamePrefix: parseStringFlag("--prefix", in: arguments) ?? "timemd-vnext-events",
            source: .cli,
            deviceID: DeviceInfo.current().id,
            recordsExportRunEvent: true
        ))
        printEncodable(result)
        await store.close()
    }

    private func runSummary(arguments: [String]) async throws {
        let configuration = TimeMdTrackingConfigurationStore.load()
        let databaseURL = try TimeMdStoragePaths.databaseURL(for: configuration.storage)
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: configuration.storage.enableWAL)
        let service = TimeMdEventSummaryService(store: store)
        let summary = try await service.summary(
            startDate: parseDateFlag("--since", in: arguments),
            endDate: parseDateFlag("--until", in: arguments),
            sourceChannels: parseSourceChannels(arguments: arguments),
            limit: parseIntFlag("--limit", in: arguments) ?? 100_000
        )
        printEncodable(summary)
        await store.close()
    }

    private func runAppIntervals(arguments: [String]) async throws {
        let configuration = TimeMdTrackingConfigurationStore.load()
        let databaseURL = try TimeMdStoragePaths.databaseURL(for: configuration.storage)
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: configuration.storage.enableWAL)
        let service = TimeMdEventSummaryService(store: store)
        let intervals = try await service.appFocusIntervals(
            startDate: parseDateFlag("--since", in: arguments),
            endDate: parseDateFlag("--until", in: arguments),
            sourceChannels: parseSourceChannels(arguments: arguments),
            limit: parseIntFlag("--limit", in: arguments) ?? 1_000
        )
        printEncodable(intervals)
        await store.close()
    }

    private func rebuildSummaryRollups() async throws {
        let configuration = TimeMdTrackingConfigurationStore.load()
        let databaseURL = try TimeMdStoragePaths.databaseURL(for: configuration.storage)
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: configuration.storage.enableWAL)
        try await store.rebuildSummaryRollups()
        printJSON([
            "status": "rebuilt",
            "database_path": databaseURL.path,
            "rollups": [
                "event_facts",
                "app_focus_intervals",
                "browser_visits",
                "input_events"
            ]
        ])
        await store.close()
    }

    private func runPause(arguments: [String]) throws {
        let duration: TimeInterval?
        if arguments.contains("--indefinite") {
            duration = nil
        } else if let seconds = parseDoubleFlag("--seconds", in: arguments) ?? parseDoubleFlag("--duration", in: arguments) {
            duration = max(1, seconds)
        } else if let minutes = parseDoubleFlag("--minutes", in: arguments) {
            duration = max(1, minutes) * 60
        } else {
            duration = 30 * 60
        }
        let state = try TimeMdPauseStateStore.pause(
            reason: .manual,
            duration: duration,
            source: .cli,
            note: "Paused from timemd-agent command."
        )
        printEncodable(state)
    }

    private func runResume() throws {
        let state = try TimeMdPauseStateStore.resume(
            source: .cli,
            note: "Resumed from timemd-agent command."
        )
        printEncodable(state)
    }

    private func runReload() throws {
        let command = try TimeMdAgentControlStore.request(
            .reloadConfiguration,
            source: .cli,
            note: "Reload requested from timemd-agent command."
        )
        printEncodable(command)
    }

    private func printStatus() throws {
        let controller = LaunchAgentController()
        let configuration = TimeMdTrackingConfigurationStore.load()
        let powerState = TimeMdPowerStateReader.current()
        let powerPolicy = configuration.performance.effectiveHighVolumeTrackingPolicy(for: powerState)
        printJSON([
            "label": LaunchAgentController.label,
            "launch_agent_plist": controller.plistURL.path,
            "launch_agent_installed": FileManager.default.fileExists(atPath: controller.plistURL.path),
            "launch_agent_loaded": controller.isLoaded(),
            "database_path": try databasePath(),
            "shared_pause_state": pauseStateJSON(),
            "agent_heartbeat": heartbeatJSON(),
            "agent_control": controlCommandJSON(),
            "configuration": [
                "app_activity_mode": configuration.appActivity.mode.rawValue,
                "browser_mode": configuration.browser.mode.rawValue,
                "keystroke_mode": configuration.keystrokes.mode.rawValue,
                "keystroke_capture_level": configuration.keystrokes.captureLevel.rawValue,
                "raw_keystroke_consent_granted": configuration.keystrokes.rawContentConsentGranted,
                "cursor_mode": configuration.cursor.mode.rawValue,
                "cursor_capture_level": configuration.cursor.captureLevel.rawValue,
                "respect_secure_input": configuration.privacy.respectSecureInput,
                "suppress_private_browsing_when_detectable": configuration.privacy.suppressPrivateBrowsingWhenDetectable,
                "redact_sensitive_window_titles": configuration.privacy.redactSensitiveWindowTitles,
                "excluded_bundle_identifier_count": configuration.privacy.excludedBundleIdentifiers.count,
                "excluded_app_name_substring_count": configuration.privacy.excludedAppNameSubstrings.count,
                "excluded_executable_path_substring_count": configuration.privacy.excludedExecutablePathSubstrings.count,
                "excluded_domain_count": configuration.privacy.excludedDomains.count,
                "excluded_url_substring_count": configuration.privacy.excludedURLSubstrings.count,
                "sensitive_title_substring_count": configuration.privacy.sensitiveWindowTitleSubstrings.count,
                "reduce_high_volume_tracking_on_battery": configuration.performance.reduceHighVolumeTrackingOnBattery,
                "pause_high_volume_tracking_on_low_power_mode": configuration.performance.pauseHighVolumeTrackingOnLowPowerMode,
                "battery_sampling_interval_multiplier": configuration.performance.batterySamplingIntervalMultiplier,
                "low_power_sampling_interval_multiplier": configuration.performance.lowPowerSamplingIntervalMultiplier,
                "maximum_buffered_events_per_collector": configuration.performance.maximumBufferedEventsPerCollector,
                "scheduled_exports_enabled": configuration.exports.isEnabled,
                "scheduled_export_formats": configuration.exports.formats.map(\.rawValue),
                "scheduled_export_destination": configuration.exports.destinationPath as Any? ?? NSNull()
            ],
            "current_power_state": powerStateJSON(powerState),
            "effective_high_volume_policy": powerPolicyJSON(powerPolicy)
        ])
    }

    private func powerStateJSON(_ state: TimeMdPowerStateSnapshot) -> [String: Any] {
        [
            "is_charging": state.isCharging as Any? ?? NSNull(),
            "battery_level": state.batteryLevel as Any? ?? NSNull(),
            "is_low_power_mode_enabled": state.isLowPowerModeEnabled as Any? ?? NSNull(),
            "thermal_state": state.thermalState as Any? ?? NSNull(),
            "is_on_battery": state.isOnBattery as Any? ?? NSNull(),
            "power_source": state.powerSource as Any? ?? NSNull()
        ]
    }

    private func powerPolicyJSON(_ policy: TimeMdEffectiveHighVolumeTrackingPolicy) -> [String: Any] {
        [
            "is_paused": policy.isPaused,
            "sampling_interval_multiplier": policy.samplingIntervalMultiplier,
            "reasons": policy.reasons
        ]
    }

    private func databasePath() throws -> String {
        let configuration = TimeMdTrackingConfigurationStore.load()
        return try TimeMdStoragePaths.databaseURL(for: configuration.storage).path
    }

    private func installSignalHandlers(
        runtime: TimeMdRuntime,
        scheduledExportRunner: TimeMdScheduledExportRunner,
        daemonState: TimeMdAgentDaemonState,
        heartbeatTask: Task<Void, Never>,
        controlTask: Task<Void, Never>
    ) {
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        let stopGracefully: @Sendable () -> Void = {
            Task {
                heartbeatTask.cancel()
                controlTask.cancel()
                await self.writeHeartbeat(runtime: runtime, daemonState: daemonState, state: "stopping")
                await scheduledExportRunner.stop()
                try? await runtime.stop()
                await TimeMdAgentBrowserHistoryService.invalidateIfNeeded()
                await self.writeHeartbeat(runtime: runtime, daemonState: daemonState, state: "stopped")
                exit(0)
            }
        }

        let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminate.setEventHandler(handler: stopGracefully)
        terminate.resume()

        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        interrupt.setEventHandler(handler: stopGracefully)
        interrupt.resume()

        SignalSourceRetainer.shared.sources = [terminate, interrupt]
    }

    private func pauseStateJSON() -> [String: Any] {
        let rawState = TimeMdPauseStateStore.load()
        let effectiveState = TimeMdPauseStateStore.loadEffective()
        let now = Date()
        guard let state = rawState else {
            return [
                "is_paused": false,
                "effective": false,
                "reason": NSNull(),
                "paused_at": NSNull(),
                "resume_at": NSNull(),
                "remaining_seconds": NSNull(),
                "updated_at": NSNull(),
                "updated_by": NSNull(),
                "note": NSNull()
            ]
        }
        return [
            "is_paused": state.isPaused,
            "effective": effectiveState != nil,
            "reason": state.reason?.rawValue as Any? ?? NSNull(),
            "paused_at": state.pausedAt.map(isoString) as Any? ?? NSNull(),
            "resume_at": state.resumeAt.map(isoString) as Any? ?? NSNull(),
            "remaining_seconds": state.remainingSeconds(at: now) as Any? ?? NSNull(),
            "updated_at": isoString(state.updatedAt),
            "updated_by": state.updatedBy.channel.rawValue,
            "note": state.note as Any? ?? NSNull()
        ]
    }

    private func heartbeatJSON() -> [String: Any] {
        let now = Date()
        guard let heartbeat = TimeMdAgentControlStore.loadHeartbeat() else {
            return [
                "present": false,
                "fresh": false,
                "process_alive": false,
                "pid": NSNull(),
                "state": NSNull(),
                "updated_at": NSNull(),
                "age_seconds": NSNull()
            ]
        }
        return [
            "present": true,
            "fresh": heartbeat.isFresh(at: now),
            "process_alive": processIsAlive(pid: heartbeat.pid),
            "pid": Int(heartbeat.pid),
            "state": heartbeat.state,
            "started_at": isoString(heartbeat.startedAt),
            "updated_at": isoString(heartbeat.updatedAt),
            "age_seconds": max(0, now.timeIntervalSince(heartbeat.updatedAt)),
            "database_path": heartbeat.databasePath as Any? ?? NSNull(),
            "collectors": heartbeat.collectors,
            "source_channel": heartbeat.sourceChannel.rawValue,
            "launched_by_launchd": heartbeat.launchedByLaunchd,
            "last_handled_control_id": heartbeat.lastHandledControlID?.uuidString as Any? ?? NSNull(),
            "last_configuration_reload_at": heartbeat.lastConfigurationReloadAt.map(isoString) as Any? ?? NSNull(),
            "last_error": heartbeat.lastError as Any? ?? NSNull(),
            "note": heartbeat.note as Any? ?? NSNull()
        ]
    }

    private func controlCommandJSON() -> [String: Any] {
        guard let command = TimeMdAgentControlStore.loadCommand() else {
            return [
                "present": false,
                "id": NSNull(),
                "kind": NSNull(),
                "created_at": NSNull(),
                "source": NSNull(),
                "note": NSNull()
            ]
        }
        return [
            "present": true,
            "id": command.id.uuidString,
            "kind": command.kind.rawValue,
            "created_at": isoString(command.createdAt),
            "source": command.source.channel.rawValue,
            "note": command.note as Any? ?? NSNull()
        ]
    }

    private func processIsAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        let result = kill(pid, 0)
        return result == 0 || errno == EPERM
    }

    private func isoString(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private func parseDoubleFlag(_ flag: String, in args: [String]) -> Double? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return Double(args[index + 1])
    }

    private func parseIntFlag(_ flag: String, in args: [String]) -> Int? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return Int(args[index + 1])
    }

    private func parseStringFlag(_ flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    private func parsePathFlag(_ flag: String, in args: [String]) -> URL? {
        guard let value = parseStringFlag(flag, in: args), !value.isEmpty else { return nil }
        return URL(fileURLWithPath: NSString(string: value).expandingTildeInPath, isDirectory: true)
    }

    private func parseDateFlag(_ flag: String, in args: [String]) -> Date? {
        guard let value = parseStringFlag(flag, in: args) else { return nil }
        if let date = ISO8601DateFormatter().date(from: value) { return date }
        if value == "today" {
            return Calendar.current.startOfDay(for: Date())
        }
        let units: [(suffix: String, multiplier: TimeInterval)] = [
            ("m", 60), ("h", 3_600), ("d", 86_400), ("w", 7 * 86_400)
        ]
        for unit in units where value.hasSuffix(unit.suffix) {
            let number = String(value.dropLast(unit.suffix.count))
            if let amount = Double(number) {
                return Date().addingTimeInterval(-amount * unit.multiplier)
            }
        }
        return nil
    }

    private func parseSourceChannels(arguments: [String]) -> Set<TimeMdSourceChannel> {
        var rawValues: [String] = []
        for (index, value) in arguments.enumerated() where value == "--source" || value == "--source-channel" || value == "--source-channels" {
            guard arguments.indices.contains(index + 1) else { continue }
            rawValues.append(contentsOf: arguments[index + 1].split(separator: ",").map(String.init))
        }
        return Set(rawValues.compactMap { TimeMdSourceChannel(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) })
    }

    private func parseFormats(arguments: [String], fallback: [TimeMdExportFormat]) -> [TimeMdExportFormat] {
        var rawValues: [String] = []
        for (index, value) in arguments.enumerated() where value == "--format" || value == "--formats" {
            guard arguments.indices.contains(index + 1) else { continue }
            rawValues.append(contentsOf: arguments[index + 1].split(separator: ",").map(String.init))
        }
        let formats = rawValues.compactMap { value -> TimeMdExportFormat? in
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
            switch normalized {
            case "obsidian", "obsidianMarkdown": return .obsidianMarkdown
            case "sqlite", "sqliteDump", "db": return .sqliteDump
            default: return TimeMdExportFormat(rawValue: normalized)
            }
        }
        return formats.isEmpty ? fallback : formats
    }

    private func printEncodable<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value), let string = String(data: data, encoding: .utf8) else {
            print("{}")
            return
        }
        print(string)
    }

    private func printJSON(_ object: Any) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            print("{}")
            return
        }
        print(string)
    }

    static let helpText = """
    timemd-agent — headless vNext tracker for time.md

    Usage:
      timemd-agent run
      timemd-agent once --seconds 10
      timemd-agent status
      timemd-agent export --format jsonl --format csv --destination ~/Desktop
      timemd-agent summary --since 7d --limit 100000
      timemd-agent app-intervals --since 1d --limit 1000
      timemd-agent rebuild-rollups
      timemd-agent pause --minutes 30 | resume
      timemd-agent reload
      timemd-agent install [--no-load]
      timemd-agent uninstall
      timemd-agent start|stop|restart

    Commands:
      run         Start vNext collectors and stay alive. Used by LaunchAgent.
      once        Run collectors briefly, then stop. Useful for smoke tests.
      status      Print machine-readable LaunchAgent/config/database status.
      export      Write local vNext raw-event exports in json, jsonl, csv, yaml, markdown, obsidian, or sqlite.
      summary     Print dashboard-ready vNext usage aggregates as JSON.
      app-intervals  Print completed vNext app-focus intervals, sourced from rollups when available.
      rebuild-rollups  Rebuild materialized vNext summary tables from canonical raw events.
      pause       Pause app/agent vNext collectors for 30 minutes by default (or --minutes/--seconds/--indefinite).
      resume      Resume app/agent vNext collectors.
      reload      Ask the running LaunchAgent to reload configuration by gracefully restarting.
      install     Write ~/Library/LaunchAgents/com.bontecou.time.md.agent.plist and load it.
      uninstall   Stop and remove the user LaunchAgent.

    Data remains local under ~/Library/Application Support/time.md/vnext unless
    the shared vNext configuration points at a user-selected directory.
    """
}

private actor TimeMdAgentDaemonState {
    struct Snapshot: Sendable {
        var startedAt: Date
        var lastHandledControlID: UUID?
        var lastConfigurationReloadAt: Date?
    }

    private let startedAt: Date
    private var lastHandledControlID: UUID?
    private var lastConfigurationReloadAt: Date?

    init(startedAt: Date = Date(), lastHandledControlID: UUID? = nil) {
        self.startedAt = startedAt
        self.lastHandledControlID = lastHandledControlID
    }

    func snapshot() -> Snapshot {
        Snapshot(
            startedAt: startedAt,
            lastHandledControlID: lastHandledControlID,
            lastConfigurationReloadAt: lastConfigurationReloadAt
        )
    }

    func shouldHandle(_ command: TimeMdAgentControlCommand) -> Bool {
        guard command.id != lastHandledControlID else { return false }
        lastHandledControlID = command.id
        if command.kind == .reloadConfiguration {
            lastConfigurationReloadAt = Date()
        }
        return true
    }
}

private final class SignalSourceRetainer {
    static let shared = SignalSourceRetainer()
    var sources: [DispatchSourceSignal] = []
}

private struct LaunchAgentController {
    static let label = "com.bontecou.time.md.agent"

    var plistURL: URL {
        home()
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.label).plist")
    }

    func install(loadAfterInstall: Bool) throws {
        let directory = plistURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try plistData().write(to: plistURL, options: .atomic)
        print("installed \(plistURL.path)")
        if loadAfterInstall {
            try? unload()
            try load()
        }
    }

    func uninstall() throws {
        try? unload()
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try FileManager.default.removeItem(at: plistURL)
        }
        print("uninstalled \(plistURL.path)")
    }

    func load() throws {
        guard FileManager.default.fileExists(atPath: plistURL.path) else {
            throw TimeMdAgentError.launchAgentMissing(plistURL.path)
        }
        _ = try runLaunchctl(["bootstrap", domain, plistURL.path])
        _ = try? runLaunchctl(["enable", "\(domain)/\(Self.label)"])
        print("loaded \(Self.label)")
    }

    func unload() throws {
        _ = try? runLaunchctl(["bootout", domain, plistURL.path])
        _ = try? runLaunchctl(["bootout", "\(domain)/\(Self.label)"])
        print("unloaded \(Self.label)")
    }

    func isLoaded() -> Bool {
        (try? runLaunchctl(["print", "\(domain)/\(Self.label)"], quietly: true)) != nil
    }

    private var domain: String { "gui/\(getuid())" }

    private func plistData() throws -> Data {
        let executable = try currentExecutablePath()
        let out = home().appendingPathComponent("Library/Logs/time.md-agent.out.log").path
        let err = home().appendingPathComponent("Library/Logs/time.md-agent.err.log").path
        let plist: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": [executable, "run"],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Background",
            "StandardOutPath": out,
            "StandardErrorPath": err,
            "EnvironmentVariables": [
                "TIMEMD_AGENT_LAUNCHED_BY_LAUNCHD": "1"
            ]
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    private func runLaunchctl(_ args: [String], quietly: Bool = false) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args

        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        try process.run()
        process.waitUntilExit()

        let stdout = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderrText = String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            if !quietly, !stderrText.isEmpty { fputs(stderrText, Darwin.stderr) }
            throw TimeMdAgentError.launchctl(args.joined(separator: " "), stderrText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return stdout
    }

    private func currentExecutablePath() throws -> String {
        var size = UInt32(0)
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else {
            throw TimeMdAgentError.executablePathUnavailable
        }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
    }

    private func home() -> URL {
        if let pw = getpwuid(getuid()), let home = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }
}

private enum TimeMdAgentError: LocalizedError {
    case executablePathUnavailable
    case launchAgentMissing(String)
    case launchctl(String, String)

    var errorDescription: String? {
        switch self {
        case .executablePathUnavailable:
            return "Unable to resolve current executable path."
        case .launchAgentMissing(let path):
            return "LaunchAgent plist is missing at \(path). Run `timemd-agent install` first."
        case .launchctl(let command, let message):
            return "launchctl \(command) failed: \(message)"
        }
    }
}

private extension TimeMdAgentBrowserHistoryService {
    static func invalidateIfNeeded() async {
        // Placeholder hook for parity with the app's cached history service.
    }
}
