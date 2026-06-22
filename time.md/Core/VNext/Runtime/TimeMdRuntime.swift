import Foundation

nonisolated protocol TimeMdCollector: Sendable {
    var collectorID: String { get }
    var requiredPermissions: Set<TimeMdPermission> { get }

    func start(context: TimeMdCollectorContext) async throws
    func stop() async
    func setPaused(_ paused: Bool, reason: TimeMdPauseReason?) async
}

extension TimeMdCollector {
    var requiredPermissions: Set<TimeMdPermission> { [] }

    func setPaused(_ paused: Bool, reason: TimeMdPauseReason?) async {
        // Default no-op. High-volume collectors can override without changing
        // the runtime contract.
    }
}

nonisolated struct TimeMdCollectorContext: Sendable {
    var configuration: TimeMdTrackingConfiguration
    var source: TimeMdEventSource
    var deviceIDProvider: @Sendable () -> String
    var appendEvents: @Sendable ([TimeMdEvent]) async throws -> Void

    func append(_ event: TimeMdEvent) async throws {
        try await appendEvents([event])
    }

    func deviceID() -> String {
        deviceIDProvider()
    }
}

nonisolated enum TimeMdPermission: String, Codable, CaseIterable, Hashable, Sendable {
    case accessibility
    case inputMonitoring
    case fullDiskAccess
    case automation
    case notifications
    case launchAtLogin
}

nonisolated enum TimeMdRuntimeState: Equatable, Sendable {
    case stopped
    case starting
    case running(startedAt: Date)
    case paused(reason: TimeMdPauseReason, pausedAt: Date)
    case failed(message: String)
}

actor TimeMdRuntime {
    private let store: any TimeMdEventStore
    private var collectors: [any TimeMdCollector]
    private var configuration: TimeMdTrackingConfiguration
    private var state: TimeMdRuntimeState = .stopped
    private var pauseMonitorTask: Task<Void, Never>?
    private let source: TimeMdEventSource
    private let deviceIDProvider: @Sendable () -> String
    private let now: @Sendable () -> Date

    init(
        store: any TimeMdEventStore,
        collectors: [any TimeMdCollector] = [],
        configuration: TimeMdTrackingConfiguration = .init(),
        source: TimeMdEventSource = .agent,
        deviceIDProvider: @escaping @Sendable () -> String,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.collectors = collectors
        self.configuration = configuration
        self.source = source
        self.deviceIDProvider = deviceIDProvider
        self.now = now
    }

    func currentState() -> TimeMdRuntimeState {
        state
    }

    func registeredCollectors() -> [String] {
        collectors.map(\.collectorID)
    }

    func registerCollector(_ collector: any TimeMdCollector) {
        collectors.append(collector)
    }

    func updateConfiguration(_ configuration: TimeMdTrackingConfiguration) async throws {
        self.configuration = configuration
        if case .running = state {
            try await recordTrackingState(.configurationReloaded, reason: nil)
        }
    }

    func start() async throws {
        guard case .stopped = state else { return }
        state = .starting

        let context = makeCollectorContext()
        do {
            for collector in collectors {
                try await collector.start(context: context)
            }
            state = .running(startedAt: now())
            try await recordTrackingState(.started, reason: nil)
            try await applySharedPauseState(TimeMdPauseStateStore.loadEffective())
            startPauseStateMonitor()
        } catch {
            for collector in collectors {
                await collector.stop()
            }
            state = .failed(message: error.localizedDescription)
            throw error
        }
    }

    func stop() async throws {
        guard state != .stopped else { return }
        pauseMonitorTask?.cancel()
        pauseMonitorTask = nil
        for collector in collectors {
            await collector.stop()
        }
        state = .stopped
        try await recordTrackingState(.stopped, reason: nil)
    }

    func pause(reason: TimeMdPauseReason = .manual) async throws {
        guard case .running = state else { return }
        for collector in collectors {
            await collector.setPaused(true, reason: reason)
        }
        state = .paused(reason: reason, pausedAt: now())
        try await recordTrackingState(.paused, reason: reason)
    }

    func resume() async throws {
        guard case .paused = state else { return }
        for collector in collectors {
            await collector.setPaused(false, reason: nil)
        }
        state = .running(startedAt: now())
        try await recordTrackingState(.resumed, reason: nil)
    }

    private func startPauseStateMonitor() {
        guard pauseMonitorTask == nil else { return }
        pauseMonitorTask = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                let sharedState = TimeMdPauseStateStore.loadEffective()
                do {
                    try await self?.applySharedPauseState(sharedState)
                } catch {
                    NSLog("[TimeMdRuntime] Failed to apply shared pause state: \(error.localizedDescription)")
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func applySharedPauseState(_ sharedState: TimeMdSharedPauseState?) async throws {
        if let sharedState {
            guard case .running = state else { return }
            try await pause(reason: sharedState.reason ?? .manual)
        } else if case .paused = state {
            try await resume()
        }
    }

    private func makeCollectorContext() -> TimeMdCollectorContext {
        let store = self.store
        return TimeMdCollectorContext(
            configuration: configuration,
            source: source,
            deviceIDProvider: deviceIDProvider
        ) { events in
            try await store.append(events)
        }
    }

    private func recordTrackingState(_ name: TimeMdTrackingStateName, reason: TimeMdPauseReason?) async throws {
        let event = TimeMdEvent(
            kind: .trackingState,
            occurredAt: now(),
            source: source,
            deviceID: deviceIDProvider(),
            privacy: TimeMdPrivacyAnnotation(captureMode: .aggregateOnly),
            payload: .trackingState(TimeMdTrackingStatePayload(state: name, reason: reason))
        )
        try await store.append(event)
    }
}

nonisolated enum TimeMdVNextBootstrap {
    static func makeDefaultStore(configuration: TimeMdTrackingConfiguration = .init()) throws -> SQLiteTimeMdEventStore {
        try SQLiteTimeMdEventStore(configuration: configuration.storage)
    }

    static func makeRuntime(
        configuration: TimeMdTrackingConfiguration = .init(),
        collectors: [any TimeMdCollector] = [],
        source: TimeMdEventSource = .agent,
        deviceIDProvider: @escaping @Sendable () -> String
    ) throws -> TimeMdRuntime {
        let store = try makeDefaultStore(configuration: configuration)
        return TimeMdRuntime(
            store: store,
            collectors: collectors,
            configuration: configuration,
            source: source,
            deviceIDProvider: deviceIDProvider
        )
    }
}
