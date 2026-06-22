import AppKit
import SwiftUI

/// User-facing editor for the shared vNext configuration file consumed by the
/// app process, `timemd-agent`, and export tooling.
struct VNextTrackingSettingsSection: View {
    @State private var configuration = TimeMdTrackingConfigurationStore.load()
    @State private var statusMessage: String?
    @State private var isExporting = false
    @State private var rawKeystrokeWarningAccepted = false
    @State private var pendingRawKeystrokeRequest = false
    @State private var sharedPauseState = TimeMdPauseStateStore.load()

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                header
                storageBlock
                collectorBlock
                privacyBlock
                exportBlock
                actionBlock
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { reloadConfiguration() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(BrutalTheme.sectionLabel(9, "VNEXT LOCAL TELEMETRY"))
                .font(BrutalTheme.headingFont)
                .foregroundColor(BrutalTheme.textSecondary)
                .tracking(1.5)

            Text("Configure the new append-only SQLite event stream used by the dashboard, headless agent, CLI, and exports. All activity data stays on this Mac.")
                .font(BrutalTheme.bodyMono)
                .foregroundColor(BrutalTheme.textPrimary)
                .lineSpacing(3)
        }
    }

    private var storageBlock: some View {
        block(title: "Storage") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Button(configuration.storage.directoryMode == .managed ? "Managed location" : "Use managed location") {
                        configuration.storage.directoryMode = .managed
                        configuration.storage.customDirectoryPath = nil
                        persistConfiguration("Using managed vNext storage.")
                    }
                    .buttonStyle(.bordered)

                    Button("Choose data folder…") {
                        chooseStorageDirectory()
                    }
                    .buttonStyle(.bordered)
                }

                Text(verbatim: currentDatabasePath)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                Toggle("Use SQLite WAL for concurrent app/agent/CLI reads", isOn: binding(\.storage.enableWAL))
                    .toggleStyle(.switch)
                    .tint(.green)
            }
        }
    }

    private var collectorBlock: some View {
        block(title: "Collectors") {
            VStack(alignment: .leading, spacing: 12) {
                pickerRow("App activity", selection: binding(\.appActivity.mode))
                pickerRow("App detail", selection: binding(\.appActivity.detailLevel))
                Stepper("Minimum focus duration: \(configuration.appActivity.minimumFocusDurationSeconds, specifier: "%.1f")s", value: binding(\.appActivity.minimumFocusDurationSeconds), in: 0...60, step: 0.5)

                Divider().opacity(0.35)

                pickerRow("Browser history", selection: binding(\.browser.mode))
                pickerRow("Browser detail", selection: binding(\.browser.detailLevel))
                Stepper("Browser poll interval: \(configuration.browser.pollIntervalSeconds)s", value: binding(\.browser.pollIntervalSeconds), in: 5...3_600, step: 5)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(TimeMdBrowser.allCases.filter { $0 != .other }, id: \.self) { browser in
                        Toggle(browser.displayName, isOn: browserBinding(browser))
                            .toggleStyle(.checkbox)
                    }
                }

                Divider().opacity(0.35)

                pickerRow("Keystrokes", selection: binding(\.keystrokes.mode))
                pickerRow("Keystroke capture", selection: keystrokeCaptureBinding)
                if pendingRawKeystrokeRequest || configuration.keystrokes.captureLevel == .rawCharacters {
                    rawKeystrokeWarning
                }

                pickerRow("Cursor", selection: binding(\.cursor.mode))
                pickerRow("Cursor capture", selection: binding(\.cursor.captureLevel))
                Stepper("Heatmap sample interval: \(configuration.cursor.heatmapSampleIntervalMilliseconds)ms", value: binding(\.cursor.heatmapSampleIntervalMilliseconds), in: 25...10_000, step: 25)
                Stepper("Full trail sample interval: \(configuration.cursor.fullTrailSampleIntervalMilliseconds)ms", value: binding(\.cursor.fullTrailSampleIntervalMilliseconds), in: 10...5_000, step: 10)
            }
        }
    }

    private var rawKeystrokeWarning: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                Text("Raw typed characters can include private messages, secrets, and personal information. Secure Input still suppresses capture, and denylisted apps should be excluded, but this mode is inherently sensitive.")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("I understand and explicitly opt in to raw keystroke content", isOn: $rawKeystrokeWarningAccepted)
                .toggleStyle(.checkbox)
                .onChange(of: rawKeystrokeWarningAccepted) { _, accepted in
                    if accepted {
                        pendingRawKeystrokeRequest = false
                        configuration.keystrokes.rawContentConsentGranted = true
                        configuration.keystrokes.captureLevel = .rawCharacters
                        configuration.keystrokes.mode = configuration.keystrokes.mode == .off ? .whileAppOrAgentRuns : configuration.keystrokes.mode
                        persistConfiguration("Raw keystroke capture enabled after explicit warning acknowledgement.")
                    } else {
                        pendingRawKeystrokeRequest = false
                        configuration.keystrokes.rawContentConsentGranted = false
                        configuration.keystrokes.captureLevel = .keyCodesAndModifiers
                        persistConfiguration("Raw keystroke capture disabled.")
                    }
                }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.orange.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.orange.opacity(0.25), lineWidth: 1))
        )
        .onAppear {
            rawKeystrokeWarningAccepted = configuration.keystrokes.captureLevel == .rawCharacters
                && configuration.keystrokes.rawContentConsentGranted
                && !pendingRawKeystrokeRequest
        }
    }

    private var privacyBlock: some View {
        block(title: "Privacy policy") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Respect Secure Input and redact typed characters", isOn: binding(\.privacy.respectSecureInput))
                    .toggleStyle(.switch)
                    .tint(.green)
                Toggle("Suppress private browsing when detectable", isOn: binding(\.privacy.suppressPrivateBrowsingWhenDetectable))
                    .toggleStyle(.switch)
                    .tint(.green)
                Toggle("Redact sensitive app/browser titles", isOn: binding(\.privacy.redactSensitiveWindowTitles))
                    .toggleStyle(.switch)
                    .tint(.green)

                denylistField("Excluded bundle identifiers", keyPath: \.privacy.excludedBundleIdentifiers, placeholder: "com.1password.1password, com.apple.keychainaccess")
                denylistField("Excluded app name substrings", keyPath: \.privacy.excludedAppNameSubstrings, placeholder: "1Password, Passwords, Keychain Access")
                denylistField("Excluded executable path substrings", keyPath: \.privacy.excludedExecutablePathSubstrings, placeholder: "/1Password, /Keychain Access")
                denylistField("Excluded domains", keyPath: \.privacy.excludedDomains, placeholder: "bank.example.com, health.example")
                denylistField("Excluded URL substrings", keyPath: \.privacy.excludedURLSubstrings, placeholder: "token=, /account/security")
                denylistField("Sensitive title substrings to redact", keyPath: \.privacy.sensitiveWindowTitleSubstrings, placeholder: "password, api key, recovery key")

                Toggle("Reduce high-volume tracking on battery", isOn: binding(\.performance.reduceHighVolumeTrackingOnBattery))
                    .toggleStyle(.switch)
                    .tint(.green)
                Toggle("Pause high-volume tracking in Low Power Mode", isOn: binding(\.performance.pauseHighVolumeTrackingOnLowPowerMode))
                    .toggleStyle(.switch)
                    .tint(.green)
                Stepper("Battery sampling multiplier: \(configuration.performance.batterySamplingIntervalMultiplier, specifier: "%.0f")×", value: binding(\.performance.batterySamplingIntervalMultiplier), in: 1...20, step: 1)
                Stepper("Low-power sampling multiplier: \(configuration.performance.lowPowerSamplingIntervalMultiplier, specifier: "%.0f")×", value: binding(\.performance.lowPowerSamplingIntervalMultiplier), in: 1...40, step: 1)
                Stepper("Max buffered input/cursor events: \(configuration.performance.maximumBufferedEventsPerCollector)", value: binding(\.performance.maximumBufferedEventsPerCollector), in: 100...100_000, step: 100)
            }
        }
    }

    private var exportBlock: some View {
        block(title: "Raw event exports") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Enable scheduled vNext raw-event exports", isOn: binding(\.exports.isEnabled))
                    .toggleStyle(.switch)
                    .tint(.green)

                HStack(spacing: 12) {
                    Text("Cadence")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(BrutalTheme.textSecondary)
                        .frame(width: 150, alignment: .leading)
                    Picker("Cadence", selection: cadencePresetBinding) {
                        ForEach(VNextExportCadencePreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)
                }

                if case .everyMinutes(let minutes) = configuration.exports.cadence {
                    Stepper("Every \(minutes) minutes", value: everyMinutesBinding, in: 1...1_440, step: 5)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(TimeMdExportFormat.allCases, id: \.self) { format in
                        Toggle(format.displayName, isOn: exportFormatBinding(format))
                            .toggleStyle(.checkbox)
                    }
                }

                HStack(spacing: 8) {
                    Button("Choose export folder…") { chooseExportDirectory() }
                        .buttonStyle(.bordered)
                    Button("Use Downloads default") {
                        configuration.exports.destinationPath = nil
                        persistConfiguration("Using default export destination.")
                    }
                    .buttonStyle(.bordered)
                }

                Text(verbatim: exportDestinationText)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
    }

    private var actionBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Reload from disk") { reloadConfiguration() }
                    .buttonStyle(.bordered)

                Button(sharedPauseState?.isCurrentlyPaused() == true ? "Paused" : "Pause 30m") { pauseTracking() }
                    .buttonStyle(.bordered)
                    .disabled(sharedPauseState?.isCurrentlyPaused() == true)

                Button("Resume") { resumeTracking() }
                    .buttonStyle(.bordered)
                    .disabled(sharedPauseState?.isCurrentlyPaused() != true)

                Button("Restart dashboard runtime") { restartDashboardRuntime() }
                    .buttonStyle(.bordered)

                Button("Reload agent config") { reloadBackgroundAgentConfiguration() }
                    .buttonStyle(.bordered)

                Button("Restart background agent") { restartBackgroundAgent() }
                    .buttonStyle(.bordered)

                Button(isExporting ? "Exporting…" : "Export now") { exportNow() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isExporting || configuration.exports.formats.isEmpty)
            }

            if let pauseText = sharedPauseText {
                Text(pauseText)
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(3)
                    .truncationMode(.middle)
            }
        }
    }

    private func block<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(1.4)
                .foregroundColor(BrutalTheme.textTertiary)
            content()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.surface.opacity(0.35))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(BrutalTheme.border.opacity(0.3), lineWidth: 1))
        )
    }

    private func pickerRow<Value: Hashable & CaseIterable & VNextSettingsDisplayable>(_ title: String, selection: Binding<Value>) -> some View where Value.AllCases: RandomAccessCollection {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(BrutalTheme.textSecondary)
                .frame(width: 150, alignment: .leading)
            Picker(title, selection: selection) {
                ForEach(Array(Value.allCases), id: \.self) { value in
                    Text(value.displayName).tag(value)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 300)
        }
    }

    private func denylistField(_ title: String, keyPath: WritableKeyPath<TimeMdTrackingConfiguration, Set<String>>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
            TextField(placeholder, text: stringSetBinding(keyPath))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, weight: .regular, design: .monospaced))
            Text("Separate entries with commas. Changes apply after the app/agent runtime restarts.")
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textTertiary)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<TimeMdTrackingConfiguration, Value>) -> Binding<Value> {
        Binding(
            get: { configuration[keyPath: keyPath] },
            set: { newValue in
                configuration[keyPath: keyPath] = newValue
                persistConfiguration()
            }
        )
    }

    private func stringSetBinding(_ keyPath: WritableKeyPath<TimeMdTrackingConfiguration, Set<String>>) -> Binding<String> {
        Binding(
            get: { configuration[keyPath: keyPath].sorted().joined(separator: ", ") },
            set: { newValue in
                configuration[keyPath: keyPath] = Set(
                    newValue
                        .split(whereSeparator: { $0 == "," || $0 == "\n" })
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                )
                persistConfiguration()
            }
        )
    }

    private func browserBinding(_ browser: TimeMdBrowser) -> Binding<Bool> {
        Binding(
            get: { configuration.browser.browsers.contains(browser) },
            set: { enabled in
                if enabled { configuration.browser.browsers.insert(browser) }
                else { configuration.browser.browsers.remove(browser) }
                persistConfiguration()
            }
        )
    }

    private func exportFormatBinding(_ format: TimeMdExportFormat) -> Binding<Bool> {
        Binding(
            get: { configuration.exports.formats.contains(format) },
            set: { enabled in
                var formats = configuration.exports.formats
                if enabled, !formats.contains(format) {
                    formats.append(format)
                } else if !enabled, formats.count > 1 {
                    formats.removeAll { $0 == format }
                }
                configuration.exports.formats = formats
                persistConfiguration()
            }
        )
    }

    private var keystrokeCaptureBinding: Binding<TimeMdKeystrokeCaptureLevel> {
        Binding(
            get: { pendingRawKeystrokeRequest ? .rawCharacters : configuration.keystrokes.captureLevel },
            set: { newValue in
                if newValue == .rawCharacters {
                    pendingRawKeystrokeRequest = true
                    rawKeystrokeWarningAccepted = false
                    statusMessage = "Review and acknowledge the raw keystroke warning before enabling character capture."
                } else {
                    pendingRawKeystrokeRequest = false
                    rawKeystrokeWarningAccepted = false
                    configuration.keystrokes.rawContentConsentGranted = false
                    configuration.keystrokes.captureLevel = newValue
                    persistConfiguration()
                }
            }
        )
    }

    private var cadencePresetBinding: Binding<VNextExportCadencePreset> {
        Binding(
            get: { VNextExportCadencePreset(cadence: configuration.exports.cadence) },
            set: { preset in
                configuration.exports.cadence = preset.cadence
                configuration.exports.isEnabled = preset != .manualOnly
                persistConfiguration()
            }
        )
    }

    private var everyMinutesBinding: Binding<Int> {
        Binding(
            get: {
                if case .everyMinutes(let minutes) = configuration.exports.cadence { return minutes }
                return 60
            },
            set: { minutes in
                configuration.exports.cadence = .everyMinutes(max(minutes, 1))
                configuration.exports.isEnabled = true
                persistConfiguration()
            }
        )
    }

    private var currentDatabasePath: String {
        (try? TimeMdStoragePaths.databaseURL(for: configuration.storage).path)
            ?? "Unable to resolve database path"
    }

    private var exportDestinationText: String {
        if let destination = configuration.exports.destinationPath, !destination.isEmpty {
            return destination
        }
        return (try? TimeMdScheduledExportRunner.destinationDirectory(for: configuration.exports).path)
            ?? "~/Downloads/time.md vNext Exports"
    }

    private var sharedPauseText: String? {
        guard let state = sharedPauseState, state.isCurrentlyPaused() else { return nil }
        if let remaining = state.remainingSeconds() {
            return "vNext tracking paused — resumes in \(max(1, Int(ceil(remaining / 60)))) min."
        }
        return "vNext tracking paused indefinitely."
    }

    private func reloadConfiguration() {
        configuration = TimeMdTrackingConfigurationStore.load()
        sharedPauseState = TimeMdPauseStateStore.load()
        rawKeystrokeWarningAccepted = configuration.keystrokes.captureLevel == .rawCharacters
            && configuration.keystrokes.rawContentConsentGranted
        pendingRawKeystrokeRequest = false
        statusMessage = "Loaded vNext config from tracking-config.json."
    }

    private func persistConfiguration(_ message: String = "Saved vNext config.") {
        do {
            try TimeMdTrackingConfigurationStore.save(configuration)
            statusMessage = message
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
        }
    }

    private func chooseStorageDirectory() {
        if let url = chooseDirectory(title: "Choose time.md vNext data folder") {
            configuration.storage.directoryMode = .userSelected
            configuration.storage.customDirectoryPath = url.path
            persistConfiguration("Saved vNext storage folder.")
        }
    }

    private func chooseExportDirectory() {
        if let url = chooseDirectory(title: "Choose vNext export folder") {
            configuration.exports.destinationPath = url.path
            persistConfiguration("Saved vNext export folder.")
        }
    }

    private func chooseDirectory(title: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func pauseTracking() {
        do {
            let state = try TimeMdPauseStateStore.pause(reason: .manual, duration: 30 * 60, source: .app, note: "Paused from vNext Settings.")
            sharedPauseState = state
            statusMessage = "Paused vNext app/agent collectors for 30 minutes."
            Task { await TimeMdVNextService.shared.pause(reason: .manual, duration: 30 * 60) }
        } catch {
            statusMessage = "Failed to pause vNext tracking: \(error.localizedDescription)"
        }
    }

    private func resumeTracking() {
        do {
            let state = try TimeMdPauseStateStore.resume(source: .app, note: "Resumed from vNext Settings.")
            sharedPauseState = state
            statusMessage = "Resumed vNext app/agent collectors."
            Task { await TimeMdVNextService.shared.resume() }
        } catch {
            statusMessage = "Failed to resume vNext tracking: \(error.localizedDescription)"
        }
    }

    private func restartDashboardRuntime() {
        Task {
            await TimeMdVNextService.shared.restart()
            await MainActor.run { statusMessage = "Restarted dashboard vNext runtime." }
        }
    }

    private func reloadBackgroundAgentConfiguration() {
        do {
            try TimeMdAgentIntegrationService.shared.reloadConfiguration()
            statusMessage = "Requested background agent configuration reload."
        } catch {
            statusMessage = "Agent reload failed: \(error.localizedDescription)"
        }
    }

    private func restartBackgroundAgent() {
        do {
            try TimeMdAgentIntegrationService.shared.restart()
            statusMessage = "Restarted background agent."
        } catch {
            statusMessage = "Agent restart failed: \(error.localizedDescription)"
        }
    }

    private func exportNow() {
        isExporting = true
        statusMessage = "Exporting vNext raw events…"
        Task {
            do {
                let databaseURL = try TimeMdStoragePaths.databaseURL(for: configuration.storage)
                let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: configuration.storage.enableWAL)
                let exporter = TimeMdEventExporter(store: store, databaseURL: databaseURL)
                let destination = try TimeMdScheduledExportRunner.destinationDirectory(for: configuration.exports)
                let result = try await exporter.export(TimeMdEventExportRequest(
                    formats: configuration.exports.formats,
                    destinationDirectory: destination,
                    query: TimeMdEventQuery(limit: 100_000, ascending: true),
                    filenamePrefix: "timemd-vnext-manual",
                    source: .app,
                    deviceID: DeviceInfo.current().id,
                    recordsExportRunEvent: true
                ))
                await store.close()
                await MainActor.run {
                    isExporting = false
                    statusMessage = "Exported \(result.rowCount) vNext events to \(destination.path)."
                }
            } catch {
                await MainActor.run {
                    isExporting = false
                    statusMessage = "Export failed: \(error.localizedDescription)"
                }
            }
        }
    }
}

private enum VNextExportCadencePreset: String, CaseIterable, Identifiable {
    case manualOnly
    case every15Minutes
    case hourly
    case daily
    case weekly

    var id: String { rawValue }

    init(cadence: TimeMdExportCadence) {
        switch cadence {
        case .manualOnly: self = .manualOnly
        case .everyMinutes: self = .every15Minutes
        case .hourly: self = .hourly
        case .daily: self = .daily
        case .weekly: self = .weekly
        }
    }

    var cadence: TimeMdExportCadence {
        switch self {
        case .manualOnly: return .manualOnly
        case .every15Minutes: return .everyMinutes(15)
        case .hourly: return .hourly(minute: 0)
        case .daily: return .daily(hour: 18, minute: 0)
        case .weekly: return .weekly(weekday: 2, hour: 9, minute: 0)
        }
    }

    var displayName: String {
        switch self {
        case .manualOnly: return "Manual only"
        case .every15Minutes: return "Every N minutes"
        case .hourly: return "Hourly"
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        }
    }
}

private protocol VNextSettingsDisplayable {
    var displayName: String { get }
}

extension TimeMdCollectorRunMode: VNextSettingsDisplayable {
    var displayName: String {
        switch self {
        case .off: return "Off"
        case .whileAppOpen: return "While app is open"
        case .whileAppOrAgentRuns: return "App or agent"
        case .continuousAtLogin: return "Continuous at login"
        }
    }
}

extension TimeMdAppActivityDetailLevel: VNextSettingsDisplayable {
    var displayName: String {
        switch self {
        case .frontmostAppOnly: return "Frontmost app only"
        case .frontmostAppAndWindowTitle: return "App + window title"
        case .includeBackgroundSnapshots: return "Include background snapshots"
        }
    }
}

extension TimeMdBrowserDetailLevel: VNextSettingsDisplayable {
    var displayName: String {
        switch self {
        case .domainOnly: return "Domain only"
        case .urlAndTitle: return "URL + title"
        case .fullNative: return "Full native history"
        }
    }
}

extension TimeMdKeystrokeCaptureLevel: VNextSettingsDisplayable {
    var displayName: String {
        switch self {
        case .off: return "Off"
        case .countsOnly: return "Counts only"
        case .keyCodesAndModifiers: return "Key codes + modifiers"
        case .rawCharacters: return "Raw characters"
        }
    }
}

extension TimeMdCursorCaptureLevel: VNextSettingsDisplayable {
    var displayName: String {
        switch self {
        case .off: return "Off"
        case .heatmapSamples: return "Heatmap samples"
        case .clicksAndScrolls: return "Clicks + scrolls"
        case .fullTrail: return "Full trail"
        }
    }
}

private extension TimeMdBrowser {
    var displayName: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Chrome"
        case .arc: return "Arc"
        case .firefox: return "Firefox"
        case .brave: return "Brave"
        case .edge: return "Edge"
        case .other: return "Other"
        }
    }
}

private extension TimeMdExportFormat {
    var displayName: String {
        switch self {
        case .csv: return "CSV"
        case .json: return "JSON"
        case .jsonl: return "JSONL"
        case .yaml: return "YAML"
        case .markdown: return "Markdown"
        case .obsidianMarkdown: return "Obsidian"
        case .sqliteDump: return "SQLite"
        }
    }
}
