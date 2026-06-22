import Foundation
import IOKit.ps

/// Lightweight local power snapshot used by collectors to make power-aware
/// sampling decisions without coupling tests to IOKit.
nonisolated struct TimeMdPowerStateSnapshot: Codable, Hashable, Sendable {
    var isCharging: Bool?
    var batteryLevel: Double?
    var isLowPowerModeEnabled: Bool?
    var thermalState: String?
    var isOnBattery: Bool?
    var powerSource: String?

    init(
        isCharging: Bool? = nil,
        batteryLevel: Double? = nil,
        isLowPowerModeEnabled: Bool? = nil,
        thermalState: String? = nil,
        isOnBattery: Bool? = nil,
        powerSource: String? = nil
    ) {
        self.isCharging = isCharging
        self.batteryLevel = batteryLevel
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.thermalState = thermalState
        self.isOnBattery = isOnBattery
        self.powerSource = powerSource
    }
}

/// Effective high-volume tracking policy after combining user preferences with
/// current power/thermal state. Keystroke/cursor collectors apply this policy
/// locally; the power monitor records snapshots for dashboard/CLI diagnostics.
nonisolated struct TimeMdEffectiveHighVolumeTrackingPolicy: Codable, Hashable, Sendable {
    var isPaused: Bool
    var samplingIntervalMultiplier: Double
    var reasons: [String]

    static let normal = TimeMdEffectiveHighVolumeTrackingPolicy(
        isPaused: false,
        samplingIntervalMultiplier: 1,
        reasons: []
    )
}

nonisolated enum TimeMdPowerStateReader {
    static func current(processInfo: ProcessInfo = .processInfo) -> TimeMdPowerStateSnapshot {
        let battery = batterySnapshot()
        return TimeMdPowerStateSnapshot(
            isCharging: battery.isCharging,
            batteryLevel: battery.batteryLevel,
            isLowPowerModeEnabled: processInfo.isLowPowerModeEnabled,
            thermalState: thermalStateName(processInfo.thermalState),
            isOnBattery: battery.isOnBattery,
            powerSource: battery.powerSource
        )
    }

    private static func batterySnapshot() -> (isCharging: Bool?, batteryLevel: Double?, isOnBattery: Bool?, powerSource: String?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return (nil, nil, nil, nil)
        }

        let provider = IOPSGetProvidingPowerSourceType(info).takeRetainedValue() as String
        let isOnBattery = provider == kIOPSBatteryPowerValue
        let isOnAC = provider == kIOPSACPowerValue
        let powerSource = isOnBattery ? "battery" : (isOnAC ? "ac" : provider)

        guard let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return (isOnAC, nil, isOnBattery, powerSource)
        }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else {
                continue
            }

            let currentCapacity = description[kIOPSCurrentCapacityKey] as? Double
                ?? (description[kIOPSCurrentCapacityKey] as? Int).map(Double.init)
            let maxCapacity = description[kIOPSMaxCapacityKey] as? Double
                ?? (description[kIOPSMaxCapacityKey] as? Int).map(Double.init)
            let batteryLevel: Double?
            if let currentCapacity, let maxCapacity, maxCapacity > 0 {
                batteryLevel = min(max(currentCapacity / maxCapacity, 0), 1)
            } else {
                batteryLevel = currentCapacity.map { min(max($0 / 100, 0), 1) }
            }

            let isCharging = description[kIOPSIsChargingKey] as? Bool ?? isOnAC
            return (isCharging, batteryLevel, isOnBattery, powerSource)
        }

        return (isOnAC, nil, isOnBattery, powerSource)
    }

    private static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

/// Records local power/thermal state snapshots so dashboards and agents can
/// explain reduced or paused high-volume tracking without guessing.
actor TimeMdPowerMonitorCollector: TimeMdCollector {
    nonisolated let collectorID = "vnext.power-monitor"
    nonisolated let requiredPermissions: Set<TimeMdPermission> = []

    private let pollIntervalSeconds: Int
    private let now: @Sendable () -> Date
    private let snapshotProvider: @Sendable () -> TimeMdPowerStateSnapshot

    private var context: TimeMdCollectorContext?
    private var monitorTask: Task<Void, Never>?
    private var lastSnapshot: TimeMdPowerStateSnapshot?
    private var isPaused = false

    init(
        pollIntervalSeconds: Int = 60,
        now: @escaping @Sendable () -> Date = { Date() },
        snapshotProvider: @escaping @Sendable () -> TimeMdPowerStateSnapshot = { TimeMdPowerStateReader.current() }
    ) {
        self.pollIntervalSeconds = max(10, pollIntervalSeconds)
        self.now = now
        self.snapshotProvider = snapshotProvider
    }

    func start(context: TimeMdCollectorContext) async throws {
        guard monitorTask == nil else { return }
        self.context = context
        isPaused = false

        await pollOnce(force: true)

        let task = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let interval = self.pollIntervalSeconds
                try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                await self.pollOnce(force: false)
            }
        }
        monitorTask = task
    }

    func stop() async {
        monitorTask?.cancel()
        monitorTask = nil
        context = nil
        lastSnapshot = nil
        isPaused = false
    }

    func setPaused(_ paused: Bool, reason: TimeMdPauseReason?) async {
        isPaused = paused
    }

    func pollOnce(force: Bool = false) async {
        guard !isPaused, let collectorContext = context else { return }
        let snapshot = snapshotProvider()
        let shouldEmit = force || lastSnapshot != snapshot
        lastSnapshot = snapshot
        guard shouldEmit else { return }

        let eventTime = now()
        let policy = collectorContext.configuration.performance.effectiveHighVolumeTrackingPolicy(for: snapshot)
        var metadata = [
            "collector": collectorID,
            "sampling_interval_multiplier": String(format: "%.3f", policy.samplingIntervalMultiplier),
            "high_volume_paused": policy.isPaused ? "true" : "false"
        ]
        if let powerSource = snapshot.powerSource { metadata["power_source"] = powerSource }
        if !policy.reasons.isEmpty { metadata["policy_reasons"] = policy.reasons.joined(separator: ",") }

        let event = TimeMdEvent(
            kind: .powerState,
            occurredAt: eventTime,
            observedAt: eventTime,
            source: collectorContext.source,
            deviceID: collectorContext.deviceID(),
            privacy: TimeMdPrivacyAnnotation(
                captureMode: .aggregateOnly,
                consentScope: .standardTelemetry,
                notes: ["Power/thermal snapshot for local performance policy diagnostics."]
            ),
            context: TimeMdEventContext(metadata: metadata),
            payload: .powerState(TimeMdPowerStatePayload(
                isCharging: snapshot.isCharging,
                batteryLevel: snapshot.batteryLevel,
                isLowPowerModeEnabled: snapshot.isLowPowerModeEnabled,
                thermalState: snapshot.thermalState,
                isOnBattery: snapshot.isOnBattery,
                powerSource: snapshot.powerSource
            ))
        )

        do {
            try await collectorContext.append(event)
        } catch {
            NSLog("[TimeMdPowerMonitorCollector] Failed to append power state event: \(error.localizedDescription)")
        }
    }
}
