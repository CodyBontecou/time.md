import AppKit
import ApplicationServices
import Foundation
import IOKit.hid
import os

/// Records local macOS permission state snapshots for transparent diagnostics.
///
/// Permission checks are low volume and local-only. The collector emits one
/// event per monitored permission at startup and then only when a status changes.
/// Full Disk Access does not expose a general public status API, so the event is
/// marked `unknown` with guidance instead of probing private user data.
nonisolated final class TimeMdPermissionMonitorCollector: TimeMdCollector, @unchecked Sendable {
    let collectorID = "vnext.permission-monitor"

    private let monitoredPermissions: [TimeMdPermission]
    private let pollIntervalSeconds: Int
    private let now: @Sendable () -> Date
    private let state = OSAllocatedUnfairLock(initialState: TimeMdPermissionMonitorMutableState())

    init(
        monitoredPermissions: [TimeMdPermission] = [.accessibility, .inputMonitoring, .fullDiskAccess],
        pollIntervalSeconds: Int = 60,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.monitoredPermissions = monitoredPermissions
        self.pollIntervalSeconds = max(10, pollIntervalSeconds)
        self.now = now
    }

    nonisolated func start(context: TimeMdCollectorContext) async throws {
        let shouldStart = state.withLock { state in
            guard state.monitorTask == nil else { return false }
            state.context = context
            return true
        }
        guard shouldStart else { return }

        await pollOnce(force: true)

        let task = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(self.pollIntervalSeconds) * 1_000_000_000)
                await self.pollOnce(force: false)
            }
        }

        let shouldKeepTask = state.withLock { state in
            guard state.monitorTask == nil else { return false }
            state.monitorTask = task
            return true
        }
        if !shouldKeepTask { task.cancel() }
    }

    nonisolated func stop() async {
        let task = state.withLock { state in
            let task = state.monitorTask
            state.monitorTask = nil
            state.context = nil
            state.lastStatuses.removeAll(keepingCapacity: true)
            return task
        }
        task?.cancel()
    }

    nonisolated func pollOnce(force: Bool = false) async {
        guard let collectorContext = state.withLock({ $0.context }) else { return }

        let snapshots = Dictionary(uniqueKeysWithValues: monitoredPermissions.map { permission in
            (permission, Self.snapshot(for: permission, configuration: collectorContext.configuration))
        })

        let changed = state.withLock { state in
            let changed = snapshots.filter { permission, snapshot in
                force || state.lastStatuses[permission] != snapshot
            }
            state.lastStatuses = snapshots
            return changed
        }
        guard !changed.isEmpty else { return }

        let eventTime = now()
        let events = changed
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { permission, snapshot in
                TimeMdEvent(
                    kind: .permissionState,
                    occurredAt: eventTime,
                    observedAt: eventTime,
                    source: collectorContext.source,
                    deviceID: collectorContext.deviceID(),
                    privacy: TimeMdPrivacyAnnotation(
                        captureMode: .aggregateOnly,
                        consentScope: .standardTelemetry,
                        notes: ["Permission status snapshot for local diagnostics."]
                    ),
                    context: TimeMdEventContext(metadata: [
                        "collector": collectorID,
                        "permission": permission.rawValue
                    ]),
                    payload: .permissionState(TimeMdPermissionStatePayload(
                        permission: permission,
                        status: snapshot.status,
                        requiredByCollectors: snapshot.requiredByCollectors,
                        message: snapshot.message
                    ))
                )
            }

        do {
            try await collectorContext.appendEvents(events)
        } catch {
            NSLog("[TimeMdPermissionMonitorCollector] Failed to append permission events: \(error.localizedDescription)")
        }
    }

    private nonisolated static func snapshot(
        for permission: TimeMdPermission,
        configuration: TimeMdTrackingConfiguration
    ) -> TimeMdPermissionSnapshot {
        let requiredBy = requiredCollectors(for: permission, configuration: configuration)
        switch permission {
        case .accessibility:
            let trusted = AXIsProcessTrusted()
            return TimeMdPermissionSnapshot(
                status: trusted ? .granted : .denied,
                requiredByCollectors: requiredBy,
                message: trusted ? nil : "Accessibility is needed for deeper app/window context and event-tap reliability."
            )
        case .inputMonitoring:
            let access = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
            switch access {
            case kIOHIDAccessTypeGranted:
                return TimeMdPermissionSnapshot(status: .granted, requiredByCollectors: requiredBy, message: nil)
            case kIOHIDAccessTypeDenied:
                return TimeMdPermissionSnapshot(
                    status: .denied,
                    requiredByCollectors: requiredBy,
                    message: "Input Monitoring is needed for opt-in keystroke/cursor event taps."
                )
            default:
                return TimeMdPermissionSnapshot(
                    status: .notDetermined,
                    requiredByCollectors: requiredBy,
                    message: "Input Monitoring has not been granted yet."
                )
            }
        case .fullDiskAccess:
            return TimeMdPermissionSnapshot(
                status: configuration.browser.mode == .off ? .unavailable : .unknown,
                requiredByCollectors: requiredBy,
                message: configuration.browser.mode == .off
                    ? "Browser history collection is off, so Full Disk Access is not currently required."
                    : "macOS does not expose a general Full Disk Access status API; browser collectors report read failures separately."
            )
        case .automation:
            return TimeMdPermissionSnapshot(
                status: .unknown,
                requiredByCollectors: requiredBy,
                message: "Automation permission is app-pair specific and is checked by features that use it."
            )
        case .notifications:
            return TimeMdPermissionSnapshot(
                status: .unknown,
                requiredByCollectors: requiredBy,
                message: "Notification authorization is managed by notification features."
            )
        case .launchAtLogin:
            return TimeMdPermissionSnapshot(
                status: .unknown,
                requiredByCollectors: requiredBy,
                message: "Launch-at-login state is represented by the timemd-agent LaunchAgent status."
            )
        }
    }

    private nonisolated static func requiredCollectors(
        for permission: TimeMdPermission,
        configuration: TimeMdTrackingConfiguration
    ) -> [String] {
        var collectors: [String] = []
        switch permission {
        case .accessibility:
            if configuration.appActivity.mode != .off { collectors.append("vnext.app-focus") }
            if configuration.keystrokes.mode != .off || configuration.cursor.mode != .off { collectors.append("vnext.input-events") }
        case .inputMonitoring:
            if configuration.keystrokes.mode != .off || configuration.cursor.mode != .off { collectors.append("vnext.input-events") }
        case .fullDiskAccess:
            if configuration.browser.mode != .off { collectors.append("vnext.browser-history") }
        case .automation, .notifications, .launchAtLogin:
            break
        }
        return collectors
    }
}

nonisolated private struct TimeMdPermissionMonitorMutableState: Sendable {
    var context: TimeMdCollectorContext?
    var monitorTask: Task<Void, Never>?
    var lastStatuses: [TimeMdPermission: TimeMdPermissionSnapshot] = [:]
}

nonisolated private struct TimeMdPermissionSnapshot: Equatable, Sendable {
    var status: TimeMdPermissionGrantStatus
    var requiredByCollectors: [String]
    var message: String?
}
