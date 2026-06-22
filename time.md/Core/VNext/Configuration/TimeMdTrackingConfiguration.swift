import Foundation

/// User-controlled vNext tracking configuration.
///
/// Keep this model Codable so the app, agent, and CLI can share the same file
/// without linking UI code. Defaults favor transparency and safety over maximum
/// collection depth: sensitive/raw streams are opt-in.
nonisolated struct TimeMdTrackingConfiguration: Codable, Hashable, Sendable {
    var storage: TimeMdStorageConfiguration
    var appActivity: TimeMdAppActivityTrackingConfiguration
    var browser: TimeMdBrowserTrackingConfiguration
    var keystrokes: TimeMdKeystrokeTrackingConfiguration
    var cursor: TimeMdCursorTrackingConfiguration
    var privacy: TimeMdPrivacyPolicyConfiguration
    var performance: TimeMdPerformancePolicyConfiguration
    var exports: TimeMdScheduledExportConfiguration
    var hotkeys: TimeMdHotkeyConfiguration

    init(
        storage: TimeMdStorageConfiguration = .defaultManaged,
        appActivity: TimeMdAppActivityTrackingConfiguration = .init(),
        browser: TimeMdBrowserTrackingConfiguration = .init(),
        keystrokes: TimeMdKeystrokeTrackingConfiguration = .init(),
        cursor: TimeMdCursorTrackingConfiguration = .init(),
        privacy: TimeMdPrivacyPolicyConfiguration = .init(),
        performance: TimeMdPerformancePolicyConfiguration = .init(),
        exports: TimeMdScheduledExportConfiguration = .init(),
        hotkeys: TimeMdHotkeyConfiguration = .init()
    ) {
        self.storage = storage
        self.appActivity = appActivity
        self.browser = browser
        self.keystrokes = keystrokes
        self.cursor = cursor
        self.privacy = privacy
        self.performance = performance
        self.exports = exports
        self.hotkeys = hotkeys
    }
}

nonisolated struct TimeMdStorageConfiguration: Codable, Hashable, Sendable {
    var directoryMode: TimeMdStorageDirectoryMode
    var customDirectoryPath: String?
    var databaseFilename: String
    var enableWAL: Bool
    var checkpointIntervalSeconds: Int

    init(
        directoryMode: TimeMdStorageDirectoryMode = .managed,
        customDirectoryPath: String? = nil,
        databaseFilename: String = "timemd.db",
        enableWAL: Bool = true,
        checkpointIntervalSeconds: Int = 300
    ) {
        self.directoryMode = directoryMode
        self.customDirectoryPath = customDirectoryPath
        self.databaseFilename = databaseFilename
        self.enableWAL = enableWAL
        self.checkpointIntervalSeconds = checkpointIntervalSeconds
    }

    static let defaultManaged = TimeMdStorageConfiguration()
}

nonisolated enum TimeMdStorageDirectoryMode: String, Codable, CaseIterable, Hashable, Sendable {
    case managed
    case userSelected
}

nonisolated struct TimeMdAppActivityTrackingConfiguration: Codable, Hashable, Sendable {
    var mode: TimeMdCollectorRunMode
    var detailLevel: TimeMdAppActivityDetailLevel
    var includeBackgroundAppSnapshots: Bool
    var backgroundSnapshotIntervalSeconds: Int
    var minimumFocusDurationSeconds: Double

    init(
        mode: TimeMdCollectorRunMode = .whileAppOrAgentRuns,
        detailLevel: TimeMdAppActivityDetailLevel = .frontmostAppAndWindowTitle,
        includeBackgroundAppSnapshots: Bool = false,
        backgroundSnapshotIntervalSeconds: Int = 60,
        minimumFocusDurationSeconds: Double = 1
    ) {
        self.mode = mode
        self.detailLevel = detailLevel
        self.includeBackgroundAppSnapshots = includeBackgroundAppSnapshots
        self.backgroundSnapshotIntervalSeconds = backgroundSnapshotIntervalSeconds
        self.minimumFocusDurationSeconds = minimumFocusDurationSeconds
    }
}

nonisolated enum TimeMdCollectorRunMode: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case whileAppOpen
    case whileAppOrAgentRuns
    case continuousAtLogin
}

nonisolated enum TimeMdAppActivityDetailLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case frontmostAppOnly
    case frontmostAppAndWindowTitle
    case includeBackgroundSnapshots
}

nonisolated struct TimeMdBrowserTrackingConfiguration: Codable, Hashable, Sendable {
    var mode: TimeMdCollectorRunMode
    var browsers: Set<TimeMdBrowser>
    var detailLevel: TimeMdBrowserDetailLevel
    var pollIntervalSeconds: Int
    var persistBrowserHistoryArchive: Bool

    init(
        mode: TimeMdCollectorRunMode = .whileAppOrAgentRuns,
        browsers: Set<TimeMdBrowser> = [.safari, .chrome, .arc, .firefox, .brave],
        detailLevel: TimeMdBrowserDetailLevel = .fullNative,
        pollIntervalSeconds: Int = 15,
        persistBrowserHistoryArchive: Bool = true
    ) {
        self.mode = mode
        self.browsers = browsers
        self.detailLevel = detailLevel
        self.pollIntervalSeconds = pollIntervalSeconds
        self.persistBrowserHistoryArchive = persistBrowserHistoryArchive
    }
}

nonisolated enum TimeMdBrowserDetailLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case domainOnly
    case urlAndTitle
    case fullNative
}

nonisolated struct TimeMdKeystrokeTrackingConfiguration: Codable, Hashable, Sendable {
    var mode: TimeMdCollectorRunMode
    var captureLevel: TimeMdKeystrokeCaptureLevel
    var requiresExplicitRawContentConsent: Bool
    var rawContentConsentGranted: Bool
    var flushIntervalSeconds: Double

    init(
        mode: TimeMdCollectorRunMode = .off,
        captureLevel: TimeMdKeystrokeCaptureLevel = .off,
        requiresExplicitRawContentConsent: Bool = true,
        rawContentConsentGranted: Bool = false,
        flushIntervalSeconds: Double = 2
    ) {
        self.mode = mode
        self.captureLevel = captureLevel
        self.requiresExplicitRawContentConsent = requiresExplicitRawContentConsent
        self.rawContentConsentGranted = rawContentConsentGranted
        self.flushIntervalSeconds = flushIntervalSeconds
    }

    enum CodingKeys: String, CodingKey {
        case mode
        case captureLevel
        case requiresExplicitRawContentConsent
        case rawContentConsentGranted
        case flushIntervalSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decodeIfPresent(TimeMdCollectorRunMode.self, forKey: .mode) ?? .off
        captureLevel = try container.decodeIfPresent(TimeMdKeystrokeCaptureLevel.self, forKey: .captureLevel) ?? .off
        requiresExplicitRawContentConsent = try container.decodeIfPresent(Bool.self, forKey: .requiresExplicitRawContentConsent) ?? true
        rawContentConsentGranted = try container.decodeIfPresent(Bool.self, forKey: .rawContentConsentGranted) ?? false
        flushIntervalSeconds = try container.decodeIfPresent(Double.self, forKey: .flushIntervalSeconds) ?? 2
    }
}

nonisolated enum TimeMdKeystrokeCaptureLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case countsOnly
    case keyCodesAndModifiers
    case rawCharacters

    var capturesRawContent: Bool { self == .rawCharacters }
}

nonisolated struct TimeMdCursorTrackingConfiguration: Codable, Hashable, Sendable {
    var mode: TimeMdCollectorRunMode
    var captureLevel: TimeMdCursorCaptureLevel
    var heatmapSampleIntervalMilliseconds: Int
    var fullTrailSampleIntervalMilliseconds: Int
    var flushIntervalSeconds: Double

    init(
        mode: TimeMdCollectorRunMode = .off,
        captureLevel: TimeMdCursorCaptureLevel = .off,
        heatmapSampleIntervalMilliseconds: Int = 250,
        fullTrailSampleIntervalMilliseconds: Int = 50,
        flushIntervalSeconds: Double = 2
    ) {
        self.mode = mode
        self.captureLevel = captureLevel
        self.heatmapSampleIntervalMilliseconds = heatmapSampleIntervalMilliseconds
        self.fullTrailSampleIntervalMilliseconds = fullTrailSampleIntervalMilliseconds
        self.flushIntervalSeconds = flushIntervalSeconds
    }
}

nonisolated enum TimeMdCursorCaptureLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case off
    case heatmapSamples
    case clicksAndScrolls
    case fullTrail
}

nonisolated struct TimeMdPrivacyPolicyConfiguration: Codable, Hashable, Sendable {
    var respectSecureInput: Bool
    var suppressPrivateBrowsingWhenDetectable: Bool
    var redactSensitiveWindowTitles: Bool
    var excludedBundleIdentifiers: Set<String>
    var excludedAppNameSubstrings: Set<String>
    var excludedExecutablePathSubstrings: Set<String>
    var excludedDomains: Set<String>
    var excludedURLSubstrings: Set<String>
    var sensitiveWindowTitleSubstrings: Set<String>

    init(
        respectSecureInput: Bool = true,
        suppressPrivateBrowsingWhenDetectable: Bool = true,
        redactSensitiveWindowTitles: Bool = true,
        excludedBundleIdentifiers: Set<String> = TimeMdPrivacyPolicyConfiguration.defaultExcludedBundleIdentifiers,
        excludedAppNameSubstrings: Set<String> = TimeMdPrivacyPolicyConfiguration.defaultExcludedAppNameSubstrings,
        excludedExecutablePathSubstrings: Set<String> = TimeMdPrivacyPolicyConfiguration.defaultExcludedExecutablePathSubstrings,
        excludedDomains: Set<String> = [],
        excludedURLSubstrings: Set<String> = [],
        sensitiveWindowTitleSubstrings: Set<String> = TimeMdPrivacyPolicyConfiguration.defaultSensitiveWindowTitleSubstrings
    ) {
        self.respectSecureInput = respectSecureInput
        self.suppressPrivateBrowsingWhenDetectable = suppressPrivateBrowsingWhenDetectable
        self.redactSensitiveWindowTitles = redactSensitiveWindowTitles
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
        self.excludedAppNameSubstrings = excludedAppNameSubstrings
        self.excludedExecutablePathSubstrings = excludedExecutablePathSubstrings
        self.excludedDomains = excludedDomains
        self.excludedURLSubstrings = excludedURLSubstrings
        self.sensitiveWindowTitleSubstrings = sensitiveWindowTitleSubstrings
    }

    enum CodingKeys: String, CodingKey {
        case respectSecureInput
        case suppressPrivateBrowsingWhenDetectable
        case redactSensitiveWindowTitles
        case excludedBundleIdentifiers
        case excludedAppNameSubstrings
        case excludedExecutablePathSubstrings
        case excludedDomains
        case excludedURLSubstrings
        case sensitiveWindowTitleSubstrings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        respectSecureInput = try container.decodeIfPresent(Bool.self, forKey: .respectSecureInput) ?? true
        suppressPrivateBrowsingWhenDetectable = try container.decodeIfPresent(Bool.self, forKey: .suppressPrivateBrowsingWhenDetectable) ?? true
        redactSensitiveWindowTitles = try container.decodeIfPresent(Bool.self, forKey: .redactSensitiveWindowTitles) ?? true
        excludedBundleIdentifiers = try container.decodeIfPresent(Set<String>.self, forKey: .excludedBundleIdentifiers) ?? Self.defaultExcludedBundleIdentifiers
        excludedAppNameSubstrings = try container.decodeIfPresent(Set<String>.self, forKey: .excludedAppNameSubstrings) ?? Self.defaultExcludedAppNameSubstrings
        excludedExecutablePathSubstrings = try container.decodeIfPresent(Set<String>.self, forKey: .excludedExecutablePathSubstrings) ?? Self.defaultExcludedExecutablePathSubstrings
        excludedDomains = try container.decodeIfPresent(Set<String>.self, forKey: .excludedDomains) ?? []
        excludedURLSubstrings = try container.decodeIfPresent(Set<String>.self, forKey: .excludedURLSubstrings) ?? []
        sensitiveWindowTitleSubstrings = try container.decodeIfPresent(Set<String>.self, forKey: .sensitiveWindowTitleSubstrings) ?? Self.defaultSensitiveWindowTitleSubstrings
    }

    static let defaultExcludedBundleIdentifiers: Set<String> = [
        "com.1password.1password",
        "com.1password.1password7",
        "com.agilebits.onepassword4",
        "com.agilebits.onepassword7",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.bitwarden.desktop",
        "com.dashlane.dashlane",
        "com.lastpass.LastPass",
        "com.lastpass.LastPassHelper",
        "com.keepersecurity.KeeperPasswordManager",
        "com.nordpass.NordPass",
        "com.protonpass.desktop"
    ]

    static let defaultExcludedAppNameSubstrings: Set<String> = [
        "1password",
        "bitwarden",
        "dashlane",
        "keychain access",
        "keeper",
        "lastpass",
        "nordpass",
        "passwords",
        "proton pass"
    ]

    static let defaultExcludedExecutablePathSubstrings: Set<String> = [
        "/1password",
        "/bitwarden",
        "/dashlane",
        "/keychain access",
        "/keeper",
        "/lastpass",
        "/nordpass",
        "/passwords",
        "/proton pass"
    ]

    static let defaultSensitiveWindowTitleSubstrings: Set<String> = [
        "2fa",
        "api key",
        "backup code",
        "card number",
        "credit card",
        "mfa",
        "one-time code",
        "passcode",
        "password",
        "private key",
        "recovery key",
        "security code",
        "seed phrase",
        "secret",
        "ssn",
        "token",
        "verification code"
    ]
}

nonisolated struct TimeMdPerformancePolicyConfiguration: Codable, Hashable, Sendable {
    var reduceHighVolumeTrackingOnBattery: Bool
    var pauseHighVolumeTrackingOnLowPowerMode: Bool
    var maximumBufferedEventsPerCollector: Int
    var writeBatchSize: Int
    var batterySamplingIntervalMultiplier: Double
    var lowPowerSamplingIntervalMultiplier: Double

    init(
        reduceHighVolumeTrackingOnBattery: Bool = true,
        pauseHighVolumeTrackingOnLowPowerMode: Bool = true,
        maximumBufferedEventsPerCollector: Int = 10_000,
        writeBatchSize: Int = 500,
        batterySamplingIntervalMultiplier: Double = 4,
        lowPowerSamplingIntervalMultiplier: Double = 8
    ) {
        self.reduceHighVolumeTrackingOnBattery = reduceHighVolumeTrackingOnBattery
        self.pauseHighVolumeTrackingOnLowPowerMode = pauseHighVolumeTrackingOnLowPowerMode
        self.maximumBufferedEventsPerCollector = maximumBufferedEventsPerCollector
        self.writeBatchSize = writeBatchSize
        self.batterySamplingIntervalMultiplier = max(batterySamplingIntervalMultiplier, 1)
        self.lowPowerSamplingIntervalMultiplier = max(lowPowerSamplingIntervalMultiplier, 1)
    }

    enum CodingKeys: String, CodingKey {
        case reduceHighVolumeTrackingOnBattery
        case pauseHighVolumeTrackingOnLowPowerMode
        case maximumBufferedEventsPerCollector
        case writeBatchSize
        case batterySamplingIntervalMultiplier
        case lowPowerSamplingIntervalMultiplier
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reduceHighVolumeTrackingOnBattery = try container.decodeIfPresent(Bool.self, forKey: .reduceHighVolumeTrackingOnBattery) ?? true
        pauseHighVolumeTrackingOnLowPowerMode = try container.decodeIfPresent(Bool.self, forKey: .pauseHighVolumeTrackingOnLowPowerMode) ?? true
        maximumBufferedEventsPerCollector = try container.decodeIfPresent(Int.self, forKey: .maximumBufferedEventsPerCollector) ?? 10_000
        writeBatchSize = try container.decodeIfPresent(Int.self, forKey: .writeBatchSize) ?? 500
        batterySamplingIntervalMultiplier = max(try container.decodeIfPresent(Double.self, forKey: .batterySamplingIntervalMultiplier) ?? 4, 1)
        lowPowerSamplingIntervalMultiplier = max(try container.decodeIfPresent(Double.self, forKey: .lowPowerSamplingIntervalMultiplier) ?? 8, 1)
    }

    func effectiveHighVolumeTrackingPolicy(for powerState: TimeMdPowerStateSnapshot) -> TimeMdEffectiveHighVolumeTrackingPolicy {
        var isPaused = false
        var multiplier: Double = 1
        var reasons: [String] = []

        if powerState.isLowPowerModeEnabled == true {
            if pauseHighVolumeTrackingOnLowPowerMode {
                isPaused = true
                reasons.append("lowPowerModePaused")
            } else {
                multiplier = max(multiplier, lowPowerSamplingIntervalMultiplier)
                reasons.append("lowPowerModeReducedSampling")
            }
        }

        if reduceHighVolumeTrackingOnBattery, powerState.isOnBattery == true {
            multiplier = max(multiplier, batterySamplingIntervalMultiplier)
            reasons.append("batteryReducedSampling")
        }

        if powerState.thermalState == "serious" || powerState.thermalState == "critical" {
            multiplier = max(multiplier, lowPowerSamplingIntervalMultiplier)
            reasons.append("thermalReducedSampling")
        }

        return TimeMdEffectiveHighVolumeTrackingPolicy(
            isPaused: isPaused,
            samplingIntervalMultiplier: multiplier,
            reasons: reasons
        )
    }
}

nonisolated struct TimeMdScheduledExportConfiguration: Codable, Hashable, Sendable {
    var isEnabled: Bool
    var cadence: TimeMdExportCadence
    var formats: [TimeMdExportFormat]
    var destinationPath: String?
    var includeRawEventStream: Bool

    init(
        isEnabled: Bool = false,
        cadence: TimeMdExportCadence = .manualOnly,
        formats: [TimeMdExportFormat] = [.json, .csv, .markdown],
        destinationPath: String? = nil,
        includeRawEventStream: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.cadence = cadence
        self.formats = formats
        self.destinationPath = destinationPath
        self.includeRawEventStream = includeRawEventStream
    }
}

nonisolated enum TimeMdExportCadence: Codable, Hashable, Sendable {
    case manualOnly
    case hourly(minute: Int)
    case daily(hour: Int, minute: Int)
    case weekly(weekday: Int, hour: Int, minute: Int)
    case everyMinutes(Int)
}

nonisolated enum TimeMdExportFormat: String, Codable, CaseIterable, Hashable, Sendable {
    case csv
    case json
    case jsonl
    case yaml
    case markdown
    case obsidianMarkdown
    case sqliteDump

    var fileExtension: String {
        switch self {
        case .csv: "csv"
        case .json: "json"
        case .jsonl: "jsonl"
        case .yaml: "yaml"
        case .markdown, .obsidianMarkdown: "md"
        case .sqliteDump: "sqlite"
        }
    }
}

nonisolated struct TimeMdHotkeyConfiguration: Codable, Hashable, Sendable {
    var pauseResumeHotkey: TimeMdHotkey?

    init(pauseResumeHotkey: TimeMdHotkey? = .defaultPauseResume) {
        self.pauseResumeHotkey = pauseResumeHotkey
    }
}

nonisolated struct TimeMdHotkey: Codable, Hashable, Sendable {
    var keyCode: UInt16
    var modifiers: Set<TimeMdHotkeyModifier>

    static let defaultPauseResume = TimeMdHotkey(
        keyCode: 35,
        modifiers: [.command, .option]
    )
}

nonisolated enum TimeMdHotkeyModifier: String, Codable, CaseIterable, Hashable, Sendable {
    case command
    case option
    case control
    case shift
}
