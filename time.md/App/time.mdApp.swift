import AppKit
import Combine
import Sparkle
import SwiftUI

@main
struct TimeMdApp: App {
    @NSApplicationDelegateAdaptor(TimeMdAppDelegate.self) private var appDelegate
    @State private var filters = GlobalFilterStore()
    @State private var navigation = NavigationCoordinator()
    @State private var activationStore = LicenseActivationStore.shared
    @State private var appServicesStarted = false
    @State private var isShowingDemo = false
    @State private var pendingDataRefreshWhileInactive = false
    @State private var dataRefreshTask: Task<Void, Never>?
    @State private var periodicDataRefreshTask: Task<Void, Never>?
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )
    @AppStorage("appNameDisplayMode") private var appNameDisplayMode: String = AppNameDisplayMode.short.rawValue
    @AppStorage(AppVisibilityMode.storageKey) private var visibilityModeRaw: String = AppVisibilityMode.dockAndMenuBar.rawValue
    @AppStorage(ThemePreset.storageKey) private var themePresetRaw: String = ThemePreset.timeMd.rawValue
    @AppStorage(DataSourceRefreshInterval.storageKey) private var dataSourceRefreshIntervalRaw: String = DataSourceRefreshInterval.defaultValue.rawValue
    @AppStorage(MacOnboardingView.completionStorageKey) private var hasCompletedMacOnboarding: Bool = false

    private var themePreset: ThemePreset {
        ThemePreset.storedValue(themePresetRaw)
    }

    private var visibilityMode: AppVisibilityMode {
        AppVisibilityMode(rawValue: visibilityModeRaw) ?? .dockAndMenuBar
    }

    private var dataSourceRefreshInterval: DataSourceRefreshInterval {
        DataSourceRefreshInterval.storedValue(dataSourceRefreshIntervalRaw)
    }

    private var currentAppEnvironment: AppEnvironment {
        isShowingDemo ? .demo : .live
    }

    private var menuBarVisibilityBinding: Binding<Bool> {
        Binding(
            get: { visibilityMode.showsMenuBar },
            set: { _ in /* read-only mirror of `visibilityMode` */ }
        )
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                if isShowingDemo {
                    RootSplitView(
                        filters: filters,
                        navigation: navigation,
                        onExitDemo: { isShowingDemo = false },
                        onStartTrialFromDemo: {
                            hasCompletedMacOnboarding = true
                            isShowingDemo = false
                        }
                    )
                } else if activationStore.isUnlockedForLaunch {
                    RootSplitView(filters: filters, navigation: navigation)
                } else if !hasCompletedMacOnboarding {
                    MacOnboardingView(
                        isPresented: .init(
                            get: { !hasCompletedMacOnboarding },
                            set: { if !$0 { hasCompletedMacOnboarding = true } }
                        ),
                        onStartDemo: { isShowingDemo = true }
                    )
                } else {
                    LicenseActivationGateView()
                }
            }
            .environment(\.appEnvironment, currentAppEnvironment)
            .environment(\.appNameDisplayMode, AppNameDisplayMode(rawValue: appNameDisplayMode) ?? .short)
            .environment(navigation)
            .environment(activationStore)
            .preferredColorScheme(themePreset.preferredColorScheme)
            .id(themePreset.rawValue)
            .task {
                let trace = PerformanceTrace.begin("TimeMdApp.prepareForLaunch")
                await activationStore.prepareForLaunch()
                PerformanceTrace.end("TimeMdApp.prepareForLaunch", startedAt: trace)
            }
            .task(id: "\(activationStore.isUnlockedForLaunch)-\(isShowingDemo)") {
                PerformanceTrace.event("TimeMdApp unlock state task: unlocked=\(activationStore.isUnlockedForLaunch) demo=\(isShowingDemo)")
                if isShowingDemo {
                    stopAppServicesIfNeeded()
                } else if activationStore.isUnlockedForLaunch {
                    await DataAccessContext.withScope(.background("app-services")) {
                        await startAppServicesIfNeeded()
                    }
                } else {
                    stopAppServicesIfNeeded()
                }
            }
            .onOpenURL { url in
                NSApplication.shared.activate(ignoringOtherApps: true)
                activationStore.handleDeepLink(url)
            }
            .onChange(of: visibilityModeRaw) { _, _ in
                visibilityMode.apply()
            }
            .onChange(of: dataSourceRefreshIntervalRaw) { _, _ in
                applyDataSourceRefreshInterval()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                stopAppServicesIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: ActiveAppTracker.didRecordSessionNotification)) { _ in
                handleRecordedSessionRefresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: .webHistoryCollectionModeDidChange)) { _ in
                applyWebHistoryCollectionMode()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                filters.syncToCurrentPeriodIfFollowing()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                filters.syncToCurrentPeriodIfFollowing()
                if pendingDataRefreshWhileInactive {
                    pendingDataRefreshWhileInactive = false
                    scheduleDataRefresh(after: .seconds(2))
                }
            }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 1360, height: 860)
        .commands {
            TimeMdCommands(
                navigation: navigation,
                filters: filters,
                updater: updaterController.updater
            )
        }

        // Menu bar extra for quick access to today's screen time
        MenuBarExtra(isInserted: menuBarVisibilityBinding) {
            Group {
                if activationStore.isUnlockedForLaunch {
                    TimeMdMenuBarExtra()
                } else {
                    LicenseMenuBarExtraView()
                }
            }
            .environment(\.appEnvironment, .live)
            .environment(activationStore)
        } label: {
            Group {
                if activationStore.isUnlockedForLaunch {
                    MenuBarLabel()
                } else {
                    LicenseMenuBarLabel()
                }
            }
            .environment(\.appEnvironment, .live)
            .environment(activationStore)
            .preferredColorScheme(themePreset.preferredColorScheme)
            .id(themePreset.rawValue)
        }
        .menuBarExtraStyle(.window)
    }

    /// Session writes can happen while the app is hidden (the tracker observes
    /// global app switches). Avoid making hidden SwiftUI charts reload on every
    /// switch, and don't start an expensive dashboard refresh immediately on
    /// activation while the user is trying to move the mouse around.
    private func handleRecordedSessionRefresh() {
        guard NSApplication.shared.isActive else {
            pendingDataRefreshWhileInactive = true
            return
        }

        scheduleDataRefresh(after: .milliseconds(1500))
    }

    private func scheduleDataRefresh(after delay: Duration) {
        dataRefreshTask?.cancel()
        dataRefreshTask = Task { [filters] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }

            guard !Task.isCancelled else { return }
            await MainActor.run {
                filters.triggerRefresh()
            }
        }
    }

    private func applyDataSourceRefreshInterval() {
        guard appServicesStarted else { return }
        ScreenTimeAutoSaveWriter.shared.updateRefreshInterval()
        WebHistoryArchiveScheduler.shared.updateForCurrentSettings()
        SQLiteBrowsingHistoryService.invalidateCache()
        restartPeriodicDataRefresh()
    }

    private func applyWebHistoryCollectionMode() {
        guard appServicesStarted else { return }
        SQLiteBrowsingHistoryService.invalidateCache()
        WebHistoryArchiveScheduler.shared.updateForCurrentSettings()

        if WebHistoryCollectionSettings.isExtensionOnly {
            WebsiteAccessEventSource.shared.stop()
        } else {
            WebsiteAccessEventSource.shared.start()
            if !ProcessInfo.processInfo.isLowPowerModeEnabled {
                SQLiteBrowsingHistoryService().prefetchDatabases()
            }
        }
        filters.triggerRefresh()
    }

    private func restartPeriodicDataRefresh() {
        periodicDataRefreshTask?.cancel()
        guard appServicesStarted else {
            periodicDataRefreshTask = nil
            return
        }

        let interval = dataSourceRefreshInterval.seconds
        periodicDataRefreshTask = Task { [filters] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                } catch {
                    return
                }

                guard !Task.isCancelled else { return }
                await MainActor.run {
                    if NSApplication.shared.isActive {
                        filters.triggerRefresh()
                    } else {
                        pendingDataRefreshWhileInactive = true
                    }
                }
            }
        }
        PerformanceTrace.event("TimeMdApp periodic data refresh interval set to \(Int(interval))s")
    }

    /// Starts local-only data collectors after trial/license activation has
    /// unlocked the app. Onboarding and the trial/license gate can render before this,
    /// but screen time/browser/input collection stays disabled until entitlement
    /// validation succeeds.
    private func startAppServicesIfNeeded() async {
        guard !appServicesStarted else { return }
        let trace = PerformanceTrace.begin("TimeMdApp.startAppServicesIfNeeded")
        defer { PerformanceTrace.end("TimeMdApp.startAppServicesIfNeeded", startedAt: trace) }
        appServicesStarted = true

        await initialSync()
        ActiveAppTracker.shared.start()
        TimeMdCloudSyncScheduler.shared.start()
        Task { await TimeMdCloudSyncScheduler.shared.importTodayIfEnabled() }
        ScreenTimeAutoSaveWriter.shared.start(dataService: AppEnvironment.live.dataService)
        restartPeriodicDataRefresh()
        ScheduledExportEnvironment.runner.start()
        synchronizeBlockingRulesOnLaunch()
        do {
            try await BrowserExtensionLoopbackServer.shared.start()
        } catch {
            NSLog("[TimeMdApp] Browser extension loopback failed to start: \(error.localizedDescription)")
        }
        if !WebHistoryCollectionSettings.isExtensionOnly {
            WebsiteAccessEventSource.shared.start()
        }
        AppBlockActivationWatcher.shared.start()
        BrowserPathBlockActivationWatcher.shared.start()
        if FeatureFlags.default.enableHerdrIntegration,
           UserDefaults.standard.bool(forKey: HerdrTelemetryIngestor.enabledKey) {
            HerdrTelemetryAutoImporter.shared.start()
        }
        reconcileDomainBlocksOnLaunch()
        Task.detached(priority: .utility) {
            AppCategorizer.autoPopulateCategories()
        }
        if UserDefaults.standard.bool(forKey: InputEventTracker.enabledKey) {
            InputEventTracker.shared.start()
            InputAggregator.shared.start()
            InputDataPruner.shared.start()
        }
    }

    private func stopAppServicesIfNeeded() {
        guard appServicesStarted else { return }
        ActiveAppTracker.shared.stop()
        TimeMdCloudSyncScheduler.shared.stop()
        ScreenTimeAutoSaveWriter.shared.stop()
        InputEventTracker.shared.stop()
        InputAggregator.shared.stop()
        InputDataPruner.shared.stop()
        WebsiteAccessEventSource.shared.stop()
        Task { await BrowserExtensionLoopbackServer.shared.stop() }
        AppBlockActivationWatcher.shared.stop()
        BrowserPathBlockActivationWatcher.shared.stop()
        HerdrTelemetryAutoImporter.shared.stop()
        dataRefreshTask?.cancel()
        dataRefreshTask = nil
        periodicDataRefreshTask?.cancel()
        periodicDataRefreshTask = nil
        appServicesStarted = false
    }

    /// Run immediately after activation so data is captured even if the user
    /// opens the app briefly and closes it without navigating anywhere.
    /// Fire-and-forget — don't block the UI waiting for sync to complete.
    private func initialSync() async {
        // Warm browser history databases only after launch has had time to render.
        // Browser history snapshots can be large, so keep them off the initial
        // Overview navigation path.
        if !ProcessInfo.processInfo.isLowPowerModeEnabled,
           !WebHistoryCollectionSettings.isExtensionOnly {
            Task.detached(priority: .background) {
                await DataAccessContext.withScope(.background("browser-history-prefetch")) {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    guard !WebHistoryCollectionSettings.isExtensionOnly else { return }
                    SQLiteBrowsingHistoryService().prefetchDatabases()
                }
            }
        }

        // Start periodic local snapshots for opt-in web history persistence.
        WebHistoryArchiveScheduler.shared.updateForCurrentSettings()

        // One-time: split input-tracking tables out of screentime.db into a
        // sibling DB so the dashboard temp-copy doesn't carry their bulk.
        // Idempotent — gated by a UserDefaults flag inside HistoryStore.
        Task.detached(priority: .utility) {
            await DataAccessContext.withScope(.background("input-database-migration")) {
                _ = try? HistoryStore.inputTrackingDatabaseURL()
            }
        }

        if FeatureFlags.default.enableHerdrIntegration,
           UserDefaults.standard.bool(forKey: HerdrTelemetryIngestor.enabledKey) {
            Task.detached(priority: .utility) {
                await DataAccessContext.withScope(.background("herdr-launch-import")) {
                    do {
                        _ = try await HerdrTelemetryIngestor.shared.importNewEvents()
                    } catch {
                        NSLog("[TimeMdApp] Failed to import Herdr telemetry on launch: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    /// Ensure the simplified on/off blocking model is reflected in persisted
    /// active state before browser/app watchers begin enforcing.
    private func synchronizeBlockingRulesOnLaunch() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        do {
            _ = try ManualBlockStateSynchronizer.synchronize(store: LiveBlockingRuleStore(), now: Date())
        } catch {
            NSLog("[TimeMdApp] Failed to synchronize blocking rules on launch: \(error.localizedDescription)")
        }
    }

    /// Re-publish active domain blocks on launch so helper state is repaired
    /// without requiring the user to open the Blocking screen first.
    private func reconcileDomainBlocksOnLaunch() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        Task(priority: .utility) {
            do {
                _ = try await DomainBlockEnforcer(helper: PrivilegedDomainBlockHelperClient.shared)
                    .reconcileActiveDomainBlocks(now: Date())
            } catch {
                NSLog("[TimeMdApp] Failed to reconcile domain blocks on launch: \(error.localizedDescription)")
            }
        }
    }
}

/// Applies the saved `AppVisibilityMode` at launch and routes reopen
/// events (Spotlight / Finder / Dock-clicks) back to the main window so
/// the app remains reachable in `.menuBarOnly` and `.hidden` modes.
final class TimeMdAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        PerformanceTrace.event("TimeMdAppDelegate.applicationDidFinishLaunching")
        AppVisibilityMode.current.applyImmediately()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        application.activate(ignoringOtherApps: true)
        Task { @MainActor in
            urls.forEach { LicenseActivationStore.shared.handleDeepLink($0) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let window = NSApplication.shared.windows.first(where: { $0.canBecomeMain }) {
                NSApplication.shared.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }
}
