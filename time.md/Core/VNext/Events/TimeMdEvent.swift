import Foundation

/// Append-only event envelope for the vNext local telemetry store.
///
/// The envelope intentionally keeps raw source data close to the event while
/// normalizing the fields that every query/export path needs: identity, time,
/// source, device, privacy annotations, context, and a typed payload.
nonisolated struct TimeMdEvent: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var kind: TimeMdEventKind
    var occurredAt: Date
    var observedAt: Date
    var source: TimeMdEventSource
    var deviceID: String
    var privacy: TimeMdPrivacyAnnotation
    var context: TimeMdEventContext
    var payload: TimeMdEventPayload

    init(
        id: UUID = UUID(),
        kind: TimeMdEventKind,
        occurredAt: Date,
        observedAt: Date = Date(),
        source: TimeMdEventSource,
        deviceID: String,
        privacy: TimeMdPrivacyAnnotation = .init(),
        context: TimeMdEventContext = .init(),
        payload: TimeMdEventPayload
    ) {
        self.id = id
        self.kind = kind
        self.occurredAt = occurredAt
        self.observedAt = observedAt
        self.source = source
        self.deviceID = deviceID
        self.privacy = privacy
        self.context = context
        self.payload = payload
    }
}

nonisolated enum TimeMdEventKind: String, Codable, CaseIterable, Hashable, Sendable {
    case appFocusStarted
    case appFocusEnded
    case appSnapshot
    case browserVisit
    case browserTabFocusStarted
    case browserTabFocusEnded
    case keystroke
    case cursor
    case scroll
    case powerState
    case permissionState
    case trackingState
    case exportRun
    case consent
    case custom
}

nonisolated struct TimeMdEventSource: Codable, Hashable, Sendable {
    var name: String
    var version: String?
    var channel: TimeMdSourceChannel

    init(name: String, version: String? = nil, channel: TimeMdSourceChannel) {
        self.name = name
        self.version = version
        self.channel = channel
    }

    static let app = TimeMdEventSource(name: "time.md.app", channel: .app)
    static let agent = TimeMdEventSource(name: "timemd-agent", channel: .agent)
    static let cli = TimeMdEventSource(name: "timemd", channel: .cli)
}

nonisolated enum TimeMdSourceChannel: String, Codable, CaseIterable, Hashable, Sendable {
    case app
    case agent
    case cli
    case importJob
    case test
}

nonisolated struct TimeMdPrivacyAnnotation: Codable, Hashable, Sendable {
    var captureMode: TimeMdCaptureMode
    var consentScope: TimeMdConsentScope
    var containsSensitiveContent: Bool
    var contentRedacted: Bool
    var secureInputEnabled: Bool
    var privateBrowsingDetected: Bool
    var appliedExclusions: [String]
    var notes: [String]

    init(
        captureMode: TimeMdCaptureMode = .metadataOnly,
        consentScope: TimeMdConsentScope = .standardTelemetry,
        containsSensitiveContent: Bool = false,
        contentRedacted: Bool = false,
        secureInputEnabled: Bool = false,
        privateBrowsingDetected: Bool = false,
        appliedExclusions: [String] = [],
        notes: [String] = []
    ) {
        self.captureMode = captureMode
        self.consentScope = consentScope
        self.containsSensitiveContent = containsSensitiveContent
        self.contentRedacted = contentRedacted
        self.secureInputEnabled = secureInputEnabled
        self.privateBrowsingDetected = privateBrowsingDetected
        self.appliedExclusions = appliedExclusions
        self.notes = notes
    }
}

nonisolated enum TimeMdCaptureMode: String, Codable, CaseIterable, Hashable, Sendable {
    case aggregateOnly
    case metadataOnly
    case keyCodes
    case rawContent
}

nonisolated enum TimeMdConsentScope: String, Codable, CaseIterable, Hashable, Sendable {
    case standardTelemetry
    case browserHistory
    case inputMetadata
    case rawKeystrokeContent
    case cursorHeatmap
    case fullCursorTrail
    case exportAutomation
}

nonisolated struct TimeMdEventContext: Codable, Hashable, Sendable {
    var bundleIdentifier: String?
    var appName: String?
    var processIdentifier: Int32?
    var executablePath: String?
    var windowTitle: String?
    var browser: TimeMdBrowser?
    var url: String?
    var domain: String?
    var tabID: String?
    var windowID: String?
    var profileName: String?
    var screenID: Int?
    var displayBounds: TimeMdRect?
    var isBackground: Bool?
    var metadata: [String: String]

    init(
        bundleIdentifier: String? = nil,
        appName: String? = nil,
        processIdentifier: Int32? = nil,
        executablePath: String? = nil,
        windowTitle: String? = nil,
        browser: TimeMdBrowser? = nil,
        url: String? = nil,
        domain: String? = nil,
        tabID: String? = nil,
        windowID: String? = nil,
        profileName: String? = nil,
        screenID: Int? = nil,
        displayBounds: TimeMdRect? = nil,
        isBackground: Bool? = nil,
        metadata: [String: String] = [:]
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.processIdentifier = processIdentifier
        self.executablePath = executablePath
        self.windowTitle = windowTitle
        self.browser = browser
        self.url = url
        self.domain = domain
        self.tabID = tabID
        self.windowID = windowID
        self.profileName = profileName
        self.screenID = screenID
        self.displayBounds = displayBounds
        self.isBackground = isBackground
        self.metadata = metadata
    }
}

nonisolated enum TimeMdBrowser: String, Codable, CaseIterable, Hashable, Sendable {
    case safari
    case chrome
    case arc
    case firefox
    case brave
    case edge
    case other
}

nonisolated struct TimeMdPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
}

nonisolated struct TimeMdSize: Codable, Hashable, Sendable {
    var width: Double
    var height: Double
}

nonisolated struct TimeMdRect: Codable, Hashable, Sendable {
    var origin: TimeMdPoint
    var size: TimeMdSize
}

nonisolated enum TimeMdEventPayload: Codable, Hashable, Sendable {
    case appFocus(TimeMdAppFocusPayload)
    case appSnapshot(TimeMdAppSnapshotPayload)
    case webVisit(TimeMdWebVisitPayload)
    case browserTabFocus(TimeMdBrowserTabFocusPayload)
    case keystroke(TimeMdKeystrokePayload)
    case cursor(TimeMdCursorPayload)
    case scroll(TimeMdScrollPayload)
    case powerState(TimeMdPowerStatePayload)
    case permissionState(TimeMdPermissionStatePayload)
    case trackingState(TimeMdTrackingStatePayload)
    case exportRun(TimeMdExportRunPayload)
    case consent(TimeMdConsentPayload)
    case custom([String: String])
}

nonisolated struct TimeMdAppFocusPayload: Codable, Hashable, Sendable {
    var phase: TimeMdIntervalPhase
    var durationSeconds: Double?
}

nonisolated struct TimeMdAppSnapshotPayload: Codable, Hashable, Sendable {
    var frontmostBundleIdentifier: String?
    var runningApps: [TimeMdRunningAppSnapshot]
}

nonisolated struct TimeMdRunningAppSnapshot: Codable, Hashable, Sendable {
    var bundleIdentifier: String?
    var localizedName: String?
    var processIdentifier: Int32
    var executablePath: String?
    var isFrontmost: Bool
    var isTerminated: Bool
}

nonisolated struct TimeMdWebVisitPayload: Codable, Hashable, Sendable {
    /// Full URL when the user enabled URL-level tracking. Nil for domain-only mode.
    var url: String?
    var domain: String
    var title: String?
    var browser: TimeMdBrowser
    var visitTime: Date
    var durationSeconds: Double?
    var transition: String?
    var isPrivate: Bool?
}

nonisolated struct TimeMdBrowserTabFocusPayload: Codable, Hashable, Sendable {
    var phase: TimeMdIntervalPhase
    var browser: TimeMdBrowser
    var url: String?
    var domain: String?
    var title: String?
    var durationSeconds: Double?
    var isPrivate: Bool?
}

nonisolated struct TimeMdKeystrokePayload: Codable, Hashable, Sendable {
    var phase: TimeMdKeyPhase
    var keyCode: Int64
    var modifiers: UInt64
    var character: String?
    var secureInput: Bool
    var isAutoRepeat: Bool
}

nonisolated enum TimeMdKeyPhase: String, Codable, CaseIterable, Hashable, Sendable {
    case down
    case up
    case flagsChanged
}

nonisolated struct TimeMdCursorPayload: Codable, Hashable, Sendable {
    var kind: TimeMdCursorEventKind
    var location: TimeMdPoint
    var screenID: Int
    var button: Int?
    var clickCount: Int?
}

nonisolated enum TimeMdCursorEventKind: String, Codable, CaseIterable, Hashable, Sendable {
    case moved
    case dragged
    case buttonDown
    case buttonUp
}

nonisolated struct TimeMdScrollPayload: Codable, Hashable, Sendable {
    var location: TimeMdPoint
    var screenID: Int
    var deltaX: Double
    var deltaY: Double
    var precise: Bool
}

nonisolated struct TimeMdPowerStatePayload: Codable, Hashable, Sendable {
    var isCharging: Bool?
    var batteryLevel: Double?
    var isLowPowerModeEnabled: Bool?
    var thermalState: String?
    var isOnBattery: Bool?
    var powerSource: String?
}

nonisolated struct TimeMdPermissionStatePayload: Codable, Hashable, Sendable {
    var permission: TimeMdPermission
    var status: TimeMdPermissionGrantStatus
    var requiredByCollectors: [String]
    var message: String?
}

nonisolated enum TimeMdPermissionGrantStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case granted
    case denied
    case notDetermined
    case unavailable
    case unknown
}

nonisolated struct TimeMdTrackingStatePayload: Codable, Hashable, Sendable {
    var state: TimeMdTrackingStateName
    var reason: TimeMdPauseReason?
}

nonisolated enum TimeMdTrackingStateName: String, Codable, CaseIterable, Hashable, Sendable {
    case started
    case stopped
    case paused
    case resumed
    case configurationReloaded
}

nonisolated enum TimeMdPauseReason: String, Codable, CaseIterable, Hashable, Sendable {
    case manual
    case hotkey
    case schedule
    case battery
    case permissionMissing
    case entitlementLocked
    case privacyExclusion
}

nonisolated struct TimeMdExportRunPayload: Codable, Hashable, Sendable {
    var formats: [TimeMdExportFormat]
    var destinationPath: String
    var rowCount: Int?
    var status: String
}

nonisolated struct TimeMdConsentPayload: Codable, Hashable, Sendable {
    var action: TimeMdConsentAction
    var scope: TimeMdConsentScope
    var appVersion: String?
    var messageVersion: String?
}

nonisolated enum TimeMdConsentAction: String, Codable, CaseIterable, Hashable, Sendable {
    case granted
    case revoked
    case warningAcknowledged
}

nonisolated enum TimeMdIntervalPhase: String, Codable, CaseIterable, Hashable, Sendable {
    case started
    case ended
    case snapshot
}
