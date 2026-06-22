import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import os.lock

/// Opt-in vNext keyboard and cursor collector.
///
/// It is registered in the runtime but remains inactive until the vNext config
/// enables keystroke and/or cursor tracking. Raw typed characters require the
/// explicit `.rawCharacters` capture level; secure input always redacts text.
nonisolated final class TimeMdInputEventCollector: TimeMdCollector, @unchecked Sendable {
    let collectorID = "vnext.input-events"
    let requiredPermissions: Set<TimeMdPermission> = [.accessibility, .inputMonitoring]

    private var context: TimeMdCollectorContext?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var flushTimer: DispatchSourceTimer?
    private var appActivationObserver: NSObjectProtocol?

    private var bufferLock = os_unfair_lock_s()
    private var keystrokes: [PendingKeyEvent] = []
    private var cursorEvents: [PendingCursorEvent] = []
    private var isPaused = false
    private var keystrokeLevel: TimeMdKeystrokeCaptureLevel = .off
    private var cursorLevel: TimeMdCursorCaptureLevel = .off
    private var baseHeatmapSampleInterval: TimeInterval = 0.25
    private var baseFullTrailSampleInterval: TimeInterval = 0.05
    private var heatmapSampleInterval: TimeInterval = 0.25
    private var fullTrailSampleInterval: TimeInterval = 0.05
    private var maximumBufferedEvents = 10_000
    private var frontmostAppExcluded = false
    private var powerPolicyPaused = false
    private var powerPolicyNotes: [String] = []
    private var lastPowerPolicyRefreshTimestamp: TimeInterval = 0
    private var lastMouseSampleTimestamp: TimeInterval = 0
    private let powerPolicyRefreshInterval: TimeInterval
    private let powerStateProvider: @Sendable () -> TimeMdPowerStateSnapshot

    init(
        powerPolicyRefreshInterval: TimeInterval = 15,
        powerStateProvider: @escaping @Sendable () -> TimeMdPowerStateSnapshot = { TimeMdPowerStateReader.current() }
    ) {
        self.powerPolicyRefreshInterval = max(powerPolicyRefreshInterval, 1)
        self.powerStateProvider = powerStateProvider
    }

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
        setPausedLocked(paused)
    }

    private func setPausedLocked(_ paused: Bool) {
        os_unfair_lock_lock(&bufferLock)
        isPaused = paused
        os_unfair_lock_unlock(&bufferLock)
    }

    @MainActor
    private func startOnMain(context: TimeMdCollectorContext) {
        guard eventTap == nil else { return }
        let keyLevel = Self.effectiveKeystrokeCaptureLevel(for: context.configuration)
        let cursorLevel = context.configuration.cursor.captureLevel
        guard context.configuration.keystrokes.mode != .off || context.configuration.cursor.mode != .off else { return }
        guard keyLevel != .off || cursorLevel != .off else { return }

        let baseHeatmapInterval = max(Double(context.configuration.cursor.heatmapSampleIntervalMilliseconds), 25) / 1_000
        let baseTrailInterval = max(Double(context.configuration.cursor.fullTrailSampleIntervalMilliseconds), 10) / 1_000
        let powerPolicy = context.configuration.performance.effectiveHighVolumeTrackingPolicy(for: powerStateProvider())

        os_unfair_lock_lock(&bufferLock)
        self.context = context
        self.keystrokeLevel = keyLevel
        self.cursorLevel = cursorLevel
        self.baseHeatmapSampleInterval = baseHeatmapInterval
        self.baseFullTrailSampleInterval = baseTrailInterval
        self.heatmapSampleInterval = baseHeatmapInterval * powerPolicy.samplingIntervalMultiplier
        self.fullTrailSampleInterval = baseTrailInterval * powerPolicy.samplingIntervalMultiplier
        self.maximumBufferedEvents = max(context.configuration.performance.maximumBufferedEventsPerCollector, 100)
        self.powerPolicyPaused = powerPolicy.isPaused
        self.powerPolicyNotes = powerPolicy.reasons
        self.lastPowerPolicyRefreshTimestamp = Date().timeIntervalSince1970
        self.isPaused = false
        os_unfair_lock_unlock(&bufferLock)

        installAppActivationObserver(context: context)
        refreshFrontmostPrivacyStateOnMain(context: context, app: NSWorkspace.shared.frontmostApplication)

        var mask: CGEventMask = 0
        if keyLevel != .off {
            for type in [CGEventType.keyDown, .keyUp, .flagsChanged] {
                mask |= CGEventMask(1) << CGEventMask(type.rawValue)
            }
        }
        if cursorLevel != .off {
            for type in [
                CGEventType.mouseMoved,
                .leftMouseDown, .leftMouseUp,
                .rightMouseDown, .rightMouseUp,
                .otherMouseDown, .otherMouseUp,
                .scrollWheel,
                .leftMouseDragged, .rightMouseDragged
            ] {
                mask |= CGEventMask(1) << CGEventMask(type.rawValue)
            }
        }

        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: Self.tapCallback,
            userInfo: userInfo
        ) else {
            NSLog("[TimeMdInputEventCollector] Unable to install event tap. Accessibility/Input Monitoring permission may be missing.")
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = source

        startFlushTimer(context: context)
    }

    @MainActor
    private func stopOnMain() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        flushTimer?.cancel()
        flushTimer = nil
        if let appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver)
        }
        appActivationObserver = nil

        Task { await flushNow() }

        os_unfair_lock_lock(&bufferLock)
        context = nil
        keystrokeLevel = .off
        cursorLevel = .off
        baseHeatmapSampleInterval = 0.25
        baseFullTrailSampleInterval = 0.05
        heatmapSampleInterval = 0.25
        fullTrailSampleInterval = 0.05
        maximumBufferedEvents = 10_000
        frontmostAppExcluded = false
        powerPolicyPaused = false
        powerPolicyNotes = []
        lastPowerPolicyRefreshTimestamp = 0
        isPaused = false
        os_unfair_lock_unlock(&bufferLock)
    }

    static func effectiveKeystrokeCaptureLevel(for configuration: TimeMdTrackingConfiguration) -> TimeMdKeystrokeCaptureLevel {
        let level = configuration.keystrokes.captureLevel
        guard level == .rawCharacters,
              configuration.keystrokes.requiresExplicitRawContentConsent,
              !configuration.keystrokes.rawContentConsentGranted else {
            return level
        }
        NSLog("[TimeMdInputEventCollector] Raw character capture requested without explicit consent; falling back to key codes.")
        return .keyCodesAndModifiers
    }

    @MainActor
    private func installAppActivationObserver(context: TimeMdCollectorContext) {
        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                self?.refreshFrontmostPrivacyStateOnMain(context: context, app: app)
            }
        }
    }

    @MainActor
    private func refreshFrontmostPrivacyStateOnMain(context: TimeMdCollectorContext, app: NSRunningApplication?) {
        let decision = TimeMdPrivacyPolicyEngine.appDecision(
            bundleIdentifier: app?.bundleIdentifier,
            appName: app?.localizedName,
            executablePath: app?.executableURL?.path,
            configuration: context.configuration
        )
        os_unfair_lock_lock(&bufferLock)
        frontmostAppExcluded = decision.isExcluded
        if decision.isExcluded {
            keystrokes.removeAll(keepingCapacity: true)
            cursorEvents.removeAll(keepingCapacity: true)
        }
        os_unfair_lock_unlock(&bufferLock)
    }

    private func startFlushTimer(context: TimeMdCollectorContext) {
        let interval = max(min(context.configuration.keystrokes.flushIntervalSeconds, context.configuration.cursor.flushIntervalSeconds), 0.5)
        let milliseconds = Int(interval * 1_000)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + .milliseconds(milliseconds), repeating: .milliseconds(milliseconds))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            Task { await self.flushNow() }
        }
        flushTimer = timer
        timer.resume()
    }

    private static let tapCallback: CGEventTapCallBack = { _, type, event, refcon in
        guard let refcon else { return Unmanaged.passUnretained(event) }
        let collector = Unmanaged<TimeMdInputEventCollector>.fromOpaque(refcon).takeUnretainedValue()

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = collector.eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        collector.handleEvent(type: type, event: event)
        return Unmanaged.passUnretained(event)
    }

    private func refreshPowerPolicyIfNeeded(timestamp: TimeInterval) {
        var configuration: TimeMdTrackingConfiguration?
        var baseHeatmapInterval: TimeInterval = 0.25
        var baseTrailInterval: TimeInterval = 0.05

        os_unfair_lock_lock(&bufferLock)
        if let context, timestamp - lastPowerPolicyRefreshTimestamp >= powerPolicyRefreshInterval {
            configuration = context.configuration
            baseHeatmapInterval = baseHeatmapSampleInterval
            baseTrailInterval = baseFullTrailSampleInterval
            lastPowerPolicyRefreshTimestamp = timestamp
        }
        os_unfair_lock_unlock(&bufferLock)

        guard let configuration else { return }
        let policy = configuration.performance.effectiveHighVolumeTrackingPolicy(for: powerStateProvider())

        os_unfair_lock_lock(&bufferLock)
        heatmapSampleInterval = baseHeatmapInterval * policy.samplingIntervalMultiplier
        fullTrailSampleInterval = baseTrailInterval * policy.samplingIntervalMultiplier
        powerPolicyPaused = policy.isPaused
        powerPolicyNotes = policy.reasons
        os_unfair_lock_unlock(&bufferLock)
    }

    private func handleEvent(type: CGEventType, event: CGEvent) {
        let timestamp = Date().timeIntervalSince1970
        refreshPowerPolicyIfNeeded(timestamp: timestamp)

        os_unfair_lock_lock(&bufferLock)
        let paused = isPaused
        let excludedFrontmostApp = frontmostAppExcluded
        let powerPaused = powerPolicyPaused
        let policyNotes = powerPolicyNotes
        let keyLevel = keystrokeLevel
        let cursorLevel = self.cursorLevel
        let heatmapInterval = heatmapSampleInterval
        let trailInterval = fullTrailSampleInterval
        let lastSample = lastMouseSampleTimestamp
        let maxBuffered = maximumBufferedEvents
        os_unfair_lock_unlock(&bufferLock)

        guard !paused, !powerPaused, !excludedFrontmostApp else { return }

        switch type {
        case .keyDown, .keyUp, .flagsChanged:
            guard keyLevel != .off else { return }
            // Store key down by default; flagsChanged is useful for modifier-only shortcuts.
            guard type == .keyDown || type == .flagsChanged else { return }
            let secureInput = IsSecureEventInputEnabled()
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let modifiers = event.flags.rawValue
            let character = keyLevel == .rawCharacters && !secureInput ? Self.character(from: event) : nil
            let storedKeyCode: Int64 = keyLevel == .countsOnly ? 0 : keyCode
            let storedModifiers: UInt64 = keyLevel == .countsOnly ? 0 : modifiers
            let pending = PendingKeyEvent(
                timestamp: timestamp,
                phase: type == .flagsChanged ? .flagsChanged : .down,
                keyCode: storedKeyCode,
                modifiers: storedModifiers,
                character: character,
                secureInput: secureInput,
                isAutoRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                performancePolicyNotes: policyNotes
            )
            os_unfair_lock_lock(&bufferLock)
            if keystrokes.count + cursorEvents.count < maxBuffered {
                keystrokes.append(pending)
            }
            os_unfair_lock_unlock(&bufferLock)

        case .mouseMoved, .leftMouseDragged, .rightMouseDragged,
             .leftMouseDown, .leftMouseUp,
             .rightMouseDown, .rightMouseUp,
             .otherMouseDown, .otherMouseUp,
             .scrollWheel:
            guard cursorLevel != .off else { return }
            guard shouldCaptureCursorEvent(
                type: type,
                level: cursorLevel,
                timestamp: timestamp,
                lastSample: lastSample,
                heatmapInterval: heatmapInterval,
                trailInterval: trailInterval
            ) else { return }

            let location = event.location
            let pending = PendingCursorEvent(
                timestamp: timestamp,
                kind: cursorKind(for: type),
                location: TimeMdPoint(x: location.x, y: location.y),
                button: mouseButton(for: type, event: event),
                clickCount: clickCount(for: type, event: event),
                scrollDeltaX: type == .scrollWheel ? Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) : nil,
                scrollDeltaY: type == .scrollWheel ? Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)) : nil,
                preciseScroll: type == .scrollWheel && event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                performancePolicyNotes: policyNotes
            )
            os_unfair_lock_lock(&bufferLock)
            if type == .mouseMoved || type == .leftMouseDragged || type == .rightMouseDragged {
                lastMouseSampleTimestamp = timestamp
            }
            if keystrokes.count + cursorEvents.count < maxBuffered {
                cursorEvents.append(pending)
            }
            os_unfair_lock_unlock(&bufferLock)

        default:
            break
        }
    }

    private func shouldCaptureCursorEvent(
        type: CGEventType,
        level: TimeMdCursorCaptureLevel,
        timestamp: TimeInterval,
        lastSample: TimeInterval,
        heatmapInterval: TimeInterval,
        trailInterval: TimeInterval
    ) -> Bool {
        switch type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel:
            return level == .clicksAndScrolls || level == .fullTrail
        case .mouseMoved:
            switch level {
            case .heatmapSamples:
                return timestamp - lastSample >= heatmapInterval
            case .fullTrail:
                return timestamp - lastSample >= trailInterval
            default:
                return false
            }
        case .leftMouseDragged, .rightMouseDragged:
            return level == .fullTrail && timestamp - lastSample >= trailInterval
        default:
            return false
        }
    }

    private func flushNow() async {
        let (keys, cursors, collectorContext) = drainBuffers()

        guard let collectorContext, !keys.isEmpty || !cursors.isEmpty else { return }

        let appContext = await MainActor.run { Self.frontmostAppContext() }
        let appDecision = TimeMdPrivacyPolicyEngine.appDecision(
            bundleIdentifier: appContext.bundleIdentifier,
            appName: appContext.appName,
            executablePath: appContext.executablePath,
            windowTitle: appContext.windowTitle,
            configuration: collectorContext.configuration
        )
        guard !appDecision.isExcluded else { return }

        let screens = await MainActor.run { Self.screenSnapshot() }
        var events: [TimeMdEvent] = []
        events.reserveCapacity(keys.count + cursors.count)

        for key in keys {
            let capturesRaw = key.character != nil
            var notes = key.performancePolicyNotes + appDecision.notes
            if key.secureInput {
                notes.append("Secure Input was enabled; character content redacted.")
            }
            let privacy = TimeMdPrivacyAnnotation(
                captureMode: capturesRaw ? .rawContent : (key.keyCode == 0 ? .aggregateOnly : .keyCodes),
                consentScope: capturesRaw ? .rawKeystrokeContent : .inputMetadata,
                containsSensitiveContent: capturesRaw,
                contentRedacted: key.secureInput || key.character == nil,
                secureInputEnabled: key.secureInput,
                appliedExclusions: appDecision.appliedExclusions,
                notes: notes
            )
            events.append(TimeMdEvent(
                kind: .keystroke,
                occurredAt: Date(timeIntervalSince1970: key.timestamp),
                observedAt: Date(),
                source: collectorContext.source,
                deviceID: collectorContext.deviceID(),
                privacy: privacy,
                context: appContext,
                payload: .keystroke(TimeMdKeystrokePayload(
                    phase: key.phase,
                    keyCode: key.keyCode,
                    modifiers: key.modifiers,
                    character: key.character,
                    secureInput: key.secureInput,
                    isAutoRepeat: key.isAutoRepeat
                ))
            ))
        }

        for cursor in cursors {
            let screenID = Self.screenID(for: cursor.location, screens: screens)
            let context = appContext.withScreen(screenID: screenID, screens: screens)
            if let dx = cursor.scrollDeltaX, let dy = cursor.scrollDeltaY {
                events.append(TimeMdEvent(
                    kind: .scroll,
                    occurredAt: Date(timeIntervalSince1970: cursor.timestamp),
                    observedAt: Date(),
                    source: collectorContext.source,
                    deviceID: collectorContext.deviceID(),
                    privacy: TimeMdPrivacyAnnotation(
                        captureMode: .metadataOnly,
                        consentScope: .fullCursorTrail,
                        appliedExclusions: appDecision.appliedExclusions,
                        notes: cursor.performancePolicyNotes + appDecision.notes
                    ),
                    context: context,
                    payload: .scroll(TimeMdScrollPayload(
                        location: cursor.location,
                        screenID: screenID,
                        deltaX: dx,
                        deltaY: dy,
                        precise: cursor.preciseScroll
                    ))
                ))
            } else {
                events.append(TimeMdEvent(
                    kind: .cursor,
                    occurredAt: Date(timeIntervalSince1970: cursor.timestamp),
                    observedAt: Date(),
                    source: collectorContext.source,
                    deviceID: collectorContext.deviceID(),
                    privacy: TimeMdPrivacyAnnotation(
                        captureMode: .metadataOnly,
                        consentScope: .cursorHeatmap,
                        appliedExclusions: appDecision.appliedExclusions,
                        notes: cursor.performancePolicyNotes + appDecision.notes
                    ),
                    context: context,
                    payload: .cursor(TimeMdCursorPayload(
                        kind: cursor.kind,
                        location: cursor.location,
                        screenID: screenID,
                        button: cursor.button,
                        clickCount: cursor.clickCount
                    ))
                ))
            }
        }

        do {
            try await collectorContext.appendEvents(events)
        } catch {
            NSLog("[TimeMdInputEventCollector] Failed to append input events: \(error.localizedDescription)")
        }
    }

    private func drainBuffers() -> ([PendingKeyEvent], [PendingCursorEvent], TimeMdCollectorContext?) {
        os_unfair_lock_lock(&bufferLock)
        let keys = keystrokes
        let cursors = cursorEvents
        let collectorContext = context
        keystrokes.removeAll(keepingCapacity: true)
        cursorEvents.removeAll(keepingCapacity: true)
        os_unfair_lock_unlock(&bufferLock)
        return (keys, cursors, collectorContext)
    }

    private static func character(from event: CGEvent) -> String? {
        var unicodeStringLength = 0
        var buffer: [UniChar] = Array(repeating: 0, count: 8)
        event.keyboardGetUnicodeString(
            maxStringLength: buffer.count,
            actualStringLength: &unicodeStringLength,
            unicodeString: &buffer
        )
        guard unicodeStringLength > 0 else { return nil }
        let result = String(utf16CodeUnits: buffer, count: unicodeStringLength)
        if result.unicodeScalars.contains(where: { $0.value < 32 }) { return nil }
        return result
    }

    private func cursorKind(for type: CGEventType) -> TimeMdCursorEventKind {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: return .buttonDown
        case .leftMouseUp, .rightMouseUp, .otherMouseUp: return .buttonUp
        case .leftMouseDragged, .rightMouseDragged: return .dragged
        default: return .moved
        }
    }

    private func mouseButton(for type: CGEventType, event: CGEvent) -> Int? {
        switch type {
        case .leftMouseDown, .leftMouseUp: return 1
        case .rightMouseDown, .rightMouseUp: return 2
        case .otherMouseDown, .otherMouseUp: return Int(event.getIntegerValueField(.mouseEventButtonNumber))
        default: return nil
        }
    }

    private func clickCount(for type: CGEventType, event: CGEvent) -> Int? {
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return Int(event.getIntegerValueField(.mouseEventClickState))
        default:
            return nil
        }
    }

    @MainActor
    private static func frontmostAppContext() -> TimeMdEventContext {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return TimeMdEventContext(metadata: ["collector": "vnext.input-events"])
        }
        return TimeMdEventContext(
            bundleIdentifier: app.bundleIdentifier,
            appName: app.localizedName,
            processIdentifier: app.processIdentifier,
            executablePath: app.executableURL?.path,
            metadata: ["collector": "vnext.input-events"]
        )
    }

    @MainActor
    private static func screenSnapshot() -> [(id: Int, frame: CGRect)] {
        NSScreen.screens.enumerated().map { ($0.offset, $0.element.frame) }
    }

    private static func screenID(for point: TimeMdPoint, screens: [(id: Int, frame: CGRect)]) -> Int {
        let cgPoint = CGPoint(x: point.x, y: point.y)
        return screens.first(where: { $0.frame.contains(cgPoint) })?.id ?? 0
    }
}

nonisolated private struct PendingKeyEvent: Sendable {
    var timestamp: TimeInterval
    var phase: TimeMdKeyPhase
    var keyCode: Int64
    var modifiers: UInt64
    var character: String?
    var secureInput: Bool
    var isAutoRepeat: Bool
    var performancePolicyNotes: [String]
}

nonisolated private struct PendingCursorEvent: Sendable {
    var timestamp: TimeInterval
    var kind: TimeMdCursorEventKind
    var location: TimeMdPoint
    var button: Int?
    var clickCount: Int?
    var scrollDeltaX: Double?
    var scrollDeltaY: Double?
    var preciseScroll: Bool
    var performancePolicyNotes: [String]
}

nonisolated private extension TimeMdEventContext {
    func withScreen(screenID: Int, screens: [(id: Int, frame: CGRect)]) -> TimeMdEventContext {
        var copy = self
        copy.screenID = screenID
        if let frame = screens.first(where: { $0.id == screenID })?.frame {
            copy.displayBounds = TimeMdRect(
                origin: TimeMdPoint(x: frame.origin.x, y: frame.origin.y),
                size: TimeMdSize(width: frame.size.width, height: frame.size.height)
            )
        }
        return copy
    }
}
