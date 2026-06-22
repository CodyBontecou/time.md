import AppKit
import CoreGraphics
import Foundation

/// Native vNext foreground app collector.
///
/// The collector observes `NSWorkspace` activation and session/sleep events,
/// buffers the active foreground interval, then writes paired start/end events
/// into the vNext raw event stream once the interval clears the configured
/// minimum duration. This keeps the vNext store transparent while avoiding
/// Cmd-Tab fly-through noise.
nonisolated final class TimeMdAppFocusCollector: TimeMdCollector, @unchecked Sendable {
    let collectorID = "vnext.app-focus"
    let requiredPermissions: Set<TimeMdPermission> = [.accessibility]

    private var context: TimeMdCollectorContext?
    private var observers: [NSObjectProtocol] = []
    private var activeFocus: ActiveFocus?
    private var isScreenActive = true
    private var isPaused = false

    init() {}

    func start(context: TimeMdCollectorContext) async throws {
        await MainActor.run {
            self.startOnMain(context: context)
        }
    }

    func stop() async {
        await MainActor.run {
            self.stopOnMain()
        }
    }

    func setPaused(_ paused: Bool, reason: TimeMdPauseReason?) async {
        await MainActor.run {
            self.setPausedOnMain(paused, reason: reason)
        }
    }

    @MainActor
    private func startOnMain(context: TimeMdCollectorContext) {
        guard observers.isEmpty else { return }
        guard context.configuration.appActivity.mode != .off else { return }

        self.context = context
        isScreenActive = true
        isPaused = false

        let notificationCenter = NSWorkspace.shared.notificationCenter
        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                self?.handleAppSwitch(to: app)
            }
        })

        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenInactive(reason: "screensDidSleep")
            }
        })

        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenActive(reason: "screensDidWake")
            }
        })

        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenInactive(reason: "willSleep")
            }
        })

        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenActive(reason: "didWake")
            }
        })

        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenInactive(reason: "sessionDidResignActive")
            }
        })

        observers.append(notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleScreenActive(reason: "sessionDidBecomeActive")
            }
        })

        seedFrontmostApp(reason: "collectorStarted")
    }

    @MainActor
    private func stopOnMain() {
        finalizeActiveFocus(endedAt: Date(), reason: "collectorStopped")
        let notificationCenter = NSWorkspace.shared.notificationCenter
        for observer in observers {
            notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        context = nil
        activeFocus = nil
        isPaused = false
    }

    @MainActor
    private func setPausedOnMain(_ paused: Bool, reason: TimeMdPauseReason?) {
        guard paused != isPaused else { return }
        isPaused = paused
        if paused {
            finalizeActiveFocus(endedAt: Date(), reason: reason?.rawValue ?? "paused")
            activeFocus = nil
        } else if isScreenActive {
            seedFrontmostApp(reason: reason?.rawValue ?? "resumed")
        }
    }

    @MainActor
    private func handleAppSwitch(to app: NSRunningApplication) {
        guard isScreenActive, !isPaused else { return }
        let next = AppFocusIdentity(app: app, includeWindowTitle: shouldCaptureWindowTitle())

        if activeFocus?.identity.stableIdentifier == next.stableIdentifier {
            activeFocus?.identity = next
            return
        }

        finalizeActiveFocus(endedAt: Date(), reason: "appSwitch")

        guard !isExcluded(next) else {
            activeFocus = nil
            return
        }
        activeFocus = ActiveFocus(identity: next, startedAt: Date(), startReason: "appSwitch")
    }

    @MainActor
    private func handleScreenInactive(reason: String) {
        guard isScreenActive else { return }
        isScreenActive = false
        finalizeActiveFocus(endedAt: Date(), reason: reason)
        activeFocus = nil
    }

    @MainActor
    private func handleScreenActive(reason: String) {
        guard !isScreenActive else { return }
        isScreenActive = true
        guard !isPaused else { return }
        seedFrontmostApp(reason: reason)
    }

    @MainActor
    private func seedFrontmostApp(reason: String) {
        guard activeFocus == nil, !isPaused, isScreenActive else { return }
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let identity = AppFocusIdentity(app: app, includeWindowTitle: shouldCaptureWindowTitle())
        guard !isExcluded(identity) else { return }
        activeFocus = ActiveFocus(identity: identity, startedAt: Date(), startReason: reason)
    }

    @MainActor
    private func finalizeActiveFocus(endedAt: Date, reason: String) {
        guard let focus = activeFocus, let context else {
            activeFocus = nil
            return
        }
        activeFocus = nil

        let duration = endedAt.timeIntervalSince(focus.startedAt)
        guard duration >= context.configuration.appActivity.minimumFocusDurationSeconds else { return }

        let decision = TimeMdPrivacyPolicyEngine.appDecision(
            bundleIdentifier: focus.identity.bundleIdentifier,
            appName: focus.identity.localizedName,
            executablePath: focus.identity.executablePath,
            windowTitle: focus.identity.windowTitle,
            configuration: context.configuration
        )
        guard !decision.isExcluded else { return }

        let eventIdentity = decision.redactsContent ? focus.identity.redactingWindowTitle() : focus.identity
        var notes = decision.notes
        if eventIdentity.windowTitle != nil {
            notes.append("Active window title captured when available.")
        }
        let eventContext = eventIdentity.eventContext(isBackground: false, endReason: reason)
        let privacy = TimeMdPrivacyAnnotation(
            captureMode: eventIdentity.windowTitle == nil ? .metadataOnly : .rawContent,
            consentScope: .standardTelemetry,
            containsSensitiveContent: focus.identity.windowTitle != nil,
            contentRedacted: decision.redactsContent,
            appliedExclusions: decision.appliedExclusions,
            notes: notes
        )

        let events = [
            TimeMdEvent(
                kind: .appFocusStarted,
                occurredAt: focus.startedAt,
                observedAt: endedAt,
                source: context.source,
                deviceID: context.deviceID(),
                privacy: privacy,
                context: eventContext,
                payload: .appFocus(TimeMdAppFocusPayload(phase: .started, durationSeconds: nil))
            ),
            TimeMdEvent(
                kind: .appFocusEnded,
                occurredAt: endedAt,
                observedAt: endedAt,
                source: context.source,
                deviceID: context.deviceID(),
                privacy: privacy,
                context: eventContext,
                payload: .appFocus(TimeMdAppFocusPayload(phase: .ended, durationSeconds: duration))
            )
        ]

        Task.detached(priority: .utility) {
            do {
                try await context.appendEvents(events)
            } catch {
                NSLog("[TimeMdAppFocusCollector] Failed to append app focus events: \(error.localizedDescription)")
            }
        }
    }

    @MainActor
    private func shouldCaptureWindowTitle() -> Bool {
        guard let context else { return false }
        return context.configuration.appActivity.detailLevel != .frontmostAppOnly
    }

    @MainActor
    private func isExcluded(_ identity: AppFocusIdentity) -> Bool {
        guard let context else { return false }
        return TimeMdPrivacyPolicyEngine.appDecision(
            bundleIdentifier: identity.bundleIdentifier,
            appName: identity.localizedName,
            executablePath: identity.executablePath,
            windowTitle: identity.windowTitle,
            configuration: context.configuration
        ).isExcluded
    }
}

nonisolated private struct ActiveFocus: Sendable {
    var identity: AppFocusIdentity
    var startedAt: Date
    var startReason: String
}

nonisolated private struct AppFocusIdentity: Sendable {
    var bundleIdentifier: String?
    var localizedName: String?
    var processIdentifier: Int32
    var executablePath: String?
    var bundlePath: String?
    var windowTitle: String?

    init(app: NSRunningApplication, includeWindowTitle: Bool) {
        self.bundleIdentifier = app.bundleIdentifier
        self.localizedName = app.localizedName
        self.processIdentifier = app.processIdentifier
        self.executablePath = app.executableURL?.path
        self.bundlePath = app.bundleURL?.path
        self.windowTitle = includeWindowTitle ? Self.frontmostWindowTitle(for: app.processIdentifier) : nil
    }

    var stableIdentifier: String {
        bundleIdentifier ?? executablePath ?? localizedName ?? "pid:\(processIdentifier)"
    }

    func redactingWindowTitle() -> AppFocusIdentity {
        var copy = self
        copy.windowTitle = nil
        return copy
    }

    func eventContext(isBackground: Bool, endReason: String) -> TimeMdEventContext {
        TimeMdEventContext(
            bundleIdentifier: bundleIdentifier,
            appName: localizedName,
            processIdentifier: processIdentifier,
            executablePath: executablePath,
            windowTitle: windowTitle,
            isBackground: isBackground,
            metadata: [
                "collector": "vnext.app-focus",
                "end_reason": endReason,
                "bundle_path": bundlePath ?? ""
            ].filter { !$0.value.isEmpty }
        )
    }

    private static func frontmostWindowTitle(for processIdentifier: pid_t) -> String? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return nil
        }

        for window in windows {
            guard let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == processIdentifier else { continue }
            if let layer = window[kCGWindowLayer as String] as? Int, layer != 0 { continue }
            guard let title = window[kCGWindowName as String] as? String else { continue }
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }
}
