import AppKit
import Observation
import SwiftUI

private enum DiscordCommunityInvite {
    static let url = URL(string: "https://discord.gg/csmFAs9eZF")!
    static let dismissedToastStorageKey = "hasDismissedDiscordCommunityInviteToast"
}

struct RootSplitView: View {
    let filters: GlobalFilterStore
    @Bindable var navigation: NavigationCoordinator
    var onExitDemo: (() -> Void)? = nil
    var onStartTrialFromDemo: (() -> Void)? = nil
    @Environment(\.appEnvironment) private var appEnvironment
    @AppStorage(InputEventTracker.enabledKey) private var inputTrackingEnabled: Bool = false
    @AppStorage(HerdrTelemetryIngestor.enabledKey) private var herdrTelemetryEnabled: Bool = false
    @AppStorage(MacOnboardingView.completionStorageKey) private var hasCompletedMacOnboarding: Bool = false
    @State private var pendingNavigationDestination: NavigationDestination?
    @State private var navigationSelectionStartedAt: CFAbsoluteTime?
    @State private var showDiscordInviteToast = false
    @State private var didQueueDiscordInviteToast = false
    @AppStorage(DiscordCommunityInvite.dismissedToastStorageKey) private var hasDismissedDiscordInviteToast: Bool = false

    private var herdrIntegrationEnabled: Bool {
        appEnvironment.featureFlags.enableHerdrIntegration
    }

    private var visibleDestinations: [NavigationDestination] {
        NavigationDestination.allCases.filter {
            $0 != .review
                && ($0 != .input || inputTrackingEnabled)
                && ($0 != .herdr || (herdrIntegrationEnabled && herdrTelemetryEnabled))
        }
    }

    private var visibleSections: [NavigationSection] {
        NavigationSection.visibleSections.filter { section in
            visibleDestinations.contains { $0.section == section }
        }
    }

    private var activeDestination: NavigationDestination {
        let destination = navigation.selectedDestination ?? .overview
        return visibleDestinations.contains(destination) ? destination : .overview
    }

    private var detailUsesFullBleedLayout: Bool {
        activeDestination == .settings || activeDestination == .export
    }

    private var showsUsageSourceFilter: Bool {
        switch activeDestination {
        case .overview, .review, .details, .projects, .rules, .reports:
            return true
        case .blocking, .webHistory, .input, .herdr, .export, .settings:
            return false
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationSplitView(columnVisibility: $navigation.sidebarVisibility) {
                List(selection: $navigation.selectedDestination) {
                    ForEach(visibleSections) { section in
                        Section(section.rawValue) {
                            ForEach(visibleDestinations.filter { $0.section == section }) { destination in
                                Label {
                                    Text(destination.title)
                                        .font(.system(size: 13, weight: .semibold, design: .default))
                                } icon: {
                                    Image(systemName: destination.systemImage)
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .tag(destination)
                            }
                        }
                    }
                }
                .navigationTitle("time.md")
                .listStyle(.sidebar)
                .toolbar(removing: .sidebarToggle)
            } detail: {
                VStack(spacing: 0) {
                    if appEnvironment.mode == .demo {
                        demoModeBanner
                    }

                    Group {
                        switch activeDestination {
                        case .overview:
                            tracedDestination(.overview) { TimingOverviewView(filters: filters) }
                        case .review:
                            tracedDestination(.review) { TimingReviewView(filters: filters) }
                        case .details:
                            tracedDestination(.details) { TimingDetailsView(filters: filters) }
                        case .projects:
                            tracedDestination(.projects) { TimingProjectsView(filters: filters) }
                        case .rules:
                            tracedDestination(.rules) { TimingRulesView(filters: filters) }
                        case .blocking:
                            tracedDestination(.blocking) { BlockingView() }
                        case .webHistory:
                            tracedDestination(.webHistory) { WebHistoryView(filters: filters) }
                        case .input:
                            tracedDestination(.input) { InputTrackingView(filters: filters) }
                        case .herdr:
                            tracedDestination(.herdr) { HerdrTelemetryView(filters: filters) }
                        case .reports:
                            tracedDestination(.reports) { TimingReportsView(filters: filters) }
                        case .export:
                            tracedDestination(.export) { ExportsView(filters: filters) }
                        case .settings:
                            tracedDestination(.settings) { SettingsScaffoldView(filters: filters) }
                        }
                    }
                    .padding(.horizontal, detailUsesFullBleedLayout ? 0 : BrutalTheme.space8)
                    .padding(.vertical, detailUsesFullBleedLayout ? 0 : BrutalTheme.space6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(BrutalTheme.background.ignoresSafeArea())
                }
                .onChange(of: filters.granularity) { _, newValue in
                    PerformanceTrace.event("RootSplitView granularity changed: \(newValue.rawValue)")
                    filters.adjustDateRange(for: newValue)
                }
                .onChange(of: navigation.selectedDestination) { oldValue, newValue in
                    navigationSelectionStartedAt = CFAbsoluteTimeGetCurrent()
                    pendingNavigationDestination = newValue
                    PerformanceTrace.event("Navigation selected from=\(oldValue?.rawValue ?? "nil") to=\(newValue?.rawValue ?? "nil")")
                }
            }
            .toolbar(removing: .sidebarToggle)
            .tint(BrutalTheme.accent)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button {
                        navigation.toggleSidebar()
                    } label: {
                        Image(systemName: "sidebar.leading")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .help("Toggle Sidebar ⌘B")
                }
                if showsUsageSourceFilter {
                    ToolbarItem(placement: .primaryAction) {
                        UsageSourcePickerToolbar(filters: filters)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    GranularityPickerToolbar(filters: filters)
                }
            }

            if shouldShowDiscordInviteToast {
                DiscordInviteToast(
                    onJoin: openDiscordInviteFromToast,
                    onClose: dismissDiscordInviteToast
                )
                .padding(.trailing, BrutalTheme.space6)
                .padding(.bottom, BrutalTheme.space6)
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .opacity.combined(with: .scale(scale: 0.96))
                ))
                .zIndex(10)
            }
        }
        .onAppear(perform: queueDiscordInviteToastIfNeeded)
        .onChange(of: appEnvironment.mode) { _, _ in
            queueDiscordInviteToastIfNeeded()
        }
        .onChange(of: hasCompletedMacOnboarding) { _, _ in
            queueDiscordInviteToastIfNeeded()
        }
        .onChange(of: hasDismissedDiscordInviteToast) { _, dismissed in
            if dismissed {
                showDiscordInviteToast = false
            }
        }
    }

    private var shouldShowDiscordInviteToast: Bool {
        canShowDiscordInviteToast && !hasDismissedDiscordInviteToast && showDiscordInviteToast
    }

    private var canShowDiscordInviteToast: Bool {
        switch appEnvironment.mode {
        case .demo:
            return true
        case .live:
            return hasCompletedMacOnboarding
        }
    }

    private func queueDiscordInviteToastIfNeeded() {
        guard canShowDiscordInviteToast,
              !hasDismissedDiscordInviteToast,
              !showDiscordInviteToast,
              !didQueueDiscordInviteToast else { return }

        didQueueDiscordInviteToast = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard canShowDiscordInviteToast,
                  !hasDismissedDiscordInviteToast,
                  !showDiscordInviteToast else { return }

            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                showDiscordInviteToast = true
            }
        }
    }

    private func openDiscordInviteFromToast() {
        NSWorkspace.shared.open(DiscordCommunityInvite.url)
        dismissDiscordInviteToast()
    }

    private func dismissDiscordInviteToast() {
        hasDismissedDiscordInviteToast = true
        withAnimation(.easeInOut(duration: 0.18)) {
            showDiscordInviteToast = false
        }
    }

    private var demoModeBanner: some View {
        HStack(spacing: 12) {
            Label("Demo Mode", systemImage: "play.circle.fill")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
            Text("Sample data only. No tracking, blocking, helper setup, or browser files are touched.")
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textSecondary)
            Spacer(minLength: 0)
            Button("Start Trial") {
                onStartTrialFromDemo?()
            }
            .buttonStyle(.borderedProminent)
            Button("Exit Demo") {
                onExitDemo?()
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, BrutalTheme.space8)
        .padding(.vertical, 10)
        .background(BrutalTheme.surface.opacity(0.82))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(BrutalTheme.border.opacity(0.6))
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private func tracedDestination<Content: View>(
        _ destination: NavigationDestination,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .onAppear {
                if pendingNavigationDestination == destination,
                   let startedAt = navigationSelectionStartedAt {
                    let elapsedMS = (CFAbsoluteTimeGetCurrent() - startedAt) * 1_000
                    PerformanceTrace.event(String(format: "Navigation appeared destination=%@ %.1fms", destination.rawValue, elapsedMS))
                    pendingNavigationDestination = nil
                    navigationSelectionStartedAt = nil
                } else {
                    PerformanceTrace.event("Destination appear: \(destination.rawValue)")
                }
            }
            .onDisappear {
                PerformanceTrace.event("Destination disappear: \(destination.rawValue)")
            }
    }

}

private struct DiscordInviteToast: View {
    private static let discordBlurple = Color(red: 88.0 / 255.0, green: 101.0 / 255.0, blue: 242.0 / 255.0)

    let onJoin: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            discordIcon

            VStack(alignment: .leading, spacing: 7) {
                Text("COMMUNITY")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundColor(Self.discordBlurple)

                Text("Join the time.md Discord")
                    .font(.system(size: 15, weight: .bold, design: .default))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text("Ask questions, share feedback, and follow product updates with other time.md users.")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: onJoin) {
                    HStack(spacing: 7) {
                        Text("Join Discord")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .bold, design: .default))
                    .foregroundColor(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Capsule(style: .continuous).fill(Self.discordBlurple))
                }
                .buttonStyle(.plain)
                .padding(.top, 3)
            }

            Spacer(minLength: 2)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(BrutalTheme.neutralSurface.opacity(0.7)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss Discord invite")
        }
        .padding(16)
        .frame(width: 430, alignment: .leading)
        .background(toastBackground)
        .overlay(toastBorder)
        .shadow(color: Self.discordBlurple.opacity(0.16), radius: 28, x: 0, y: 16)
        .shadow(color: Color.black.opacity(0.16), radius: 20, x: 0, y: 10)
    }

    private var discordIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Self.discordBlurple.opacity(0.14))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Self.discordBlurple.opacity(0.24), lineWidth: 1)

            Image("DiscordSymbolBlurple")
                .resizable()
                .scaledToFit()
                .padding(9)
        }
        .frame(width: 54, height: 54)
    }

    private var toastBackground: some View {
        RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
            .fill(BrutalTheme.surface)
            .overlay(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Self.discordBlurple.opacity(0.16), Self.discordBlurple.opacity(0.04), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
    }

    private var toastBorder: some View {
        RoundedRectangle(cornerRadius: BrutalTheme.largeCornerRadius, style: .continuous)
            .stroke(
                LinearGradient(
                    colors: [Self.discordBlurple.opacity(0.55), BrutalTheme.borderStrong.opacity(0.6)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
    }
}

// MARK: - Settings

private enum SettingsPaneGroup: String, CaseIterable, Identifiable, Hashable {
    case interface = "Interface"
    case dataCollection = "Data Collection"
    case automation = "Automation"
    case system = "System"

    var id: String { rawValue }
}

private enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case appearance
    case appMenus
    case insightTicker
    case visibility
    case webBrowsers
    case dataRefresh
    case webHistory
    case blocking
    case cliAccess
    case inputTracking
    case iCloudSync
    case herdrTelemetry
    case integrations
    case support
    case licenseTrial

    var id: String { rawValue }

    var group: SettingsPaneGroup {
        switch self {
        case .appearance, .appMenus, .insightTicker, .visibility:
            return .interface
        case .webBrowsers, .dataRefresh, .webHistory, .blocking:
            return .dataCollection
        case .cliAccess, .inputTracking, .iCloudSync, .herdrTelemetry:
            return .automation
        case .integrations, .support, .licenseTrial:
            return .system
        }
    }

    var title: String {
        switch self {
        case .appearance: return "Appearance"
        case .appMenus: return "App & Menus"
        case .insightTicker: return "Insight Ticker"
        case .visibility: return "Visibility"
        case .webBrowsers: return "Web Browsers"
        case .dataRefresh: return "Data Refresh"
        case .webHistory: return "Web History"
        case .blocking: return "Blocking"
        case .cliAccess: return "CLI Access"
        case .inputTracking: return "Input Tracking"
        case .iCloudSync: return "Device Sync"
        case .herdrTelemetry: return "Herd Telemetry"
        case .integrations: return "Integrations"
        case .support: return "Support"
        case .licenseTrial: return "License & Trial"
        }
    }

    var subtitle: String {
        switch self {
        case .appearance: return "Customize how time.md looks and behaves."
        case .appMenus: return "Control app names and menu bar presentation."
        case .insightTicker: return "Set how overview insights move."
        case .visibility: return "Choose where time.md appears in macOS."
        case .webBrowsers: return "Choose browsers and local history archiving."
        case .dataRefresh: return "Tune background data refresh cadence."
        case .webHistory: return "Manage persisted browser visit snapshots."
        case .blocking: return "Open blocking controls and policy status."
        case .cliAccess: return "Install command line access for scripts and agents."
        case .inputTracking: return "Configure opt-in keyboard and cursor capture."
        case .iCloudSync: return "Sync usage with iPhone and iPad through your private iCloud database."
        case .herdrTelemetry: return "Import coding telemetry from Herd."
        case .integrations: return "Review connected local integrations."
        case .support: return "Get help from Discord or email support."
        case .licenseTrial: return "Manage activation, trial, and seats."
        }
    }

    var systemImage: String {
        switch self {
        case .appearance: return "paintpalette"
        case .appMenus: return "menubar.rectangle"
        case .insightTicker: return "sparkles"
        case .visibility: return "eye"
        case .webBrowsers: return "globe"
        case .dataRefresh: return "arrow.triangle.2.circlepath"
        case .webHistory: return "clock.arrow.circlepath"
        case .blocking: return "hand.raised"
        case .cliAccess: return "terminal"
        case .inputTracking: return "keyboard"
        case .iCloudSync: return "icloud"
        case .herdrTelemetry: return "point.3.connected.trianglepath.dotted"
        case .integrations: return "puzzlepiece.extension"
        case .support: return "questionmark.bubble"
        case .licenseTrial: return "lock"
        }
    }
}

private struct SettingsScaffoldView: View {
    private static let supportEmailAddress = "cody@isolated.tech"
    private static let discordSupportURL = DiscordCommunityInvite.url

    let filters: GlobalFilterStore
    @Environment(\.appEnvironment) private var appEnvironment
    @Environment(NavigationCoordinator.self) private var navigation
    @Environment(LicenseActivationStore.self) private var activationStore
    @AppStorage("appNameDisplayMode") private var appNameDisplayModeRaw: String = AppNameDisplayMode.short.rawValue
    @AppStorage("insightTickerAutoScroll") private var insightTickerAutoScroll: Bool = true
    @AppStorage("insightTickerPauseOnHover") private var insightTickerPauseOnHover: Bool = true
    @AppStorage(AppVisibilityMode.storageKey) private var visibilityModeRaw: String = AppVisibilityMode.dockAndMenuBar.rawValue
    @AppStorage(MenuBarStyle.storageKey) private var menuBarStyleRaw: String = MenuBarStyle.clockAndTime.rawValue
    @AppStorage(ThemePreset.storageKey) private var themePresetRaw: String = ThemePreset.timeMd.rawValue
    @AppStorage(HerdrTelemetryIngestor.enabledKey) private var herdrTelemetryEnabled: Bool = false
    @AppStorage(DataSourceRefreshInterval.storageKey) private var dataSourceRefreshIntervalRaw: String = DataSourceRefreshInterval.defaultValue.rawValue

    private var visibilityMode: AppVisibilityMode {
        AppVisibilityMode(rawValue: visibilityModeRaw) ?? .dockAndMenuBar
    }

    private var menuBarStyle: MenuBarStyle {
        MenuBarStyle(rawValue: menuBarStyleRaw) ?? .clockAndTime
    }

    private var themePreset: ThemePreset {
        ThemePreset.storedValue(themePresetRaw)
    }

    private var dataSourceRefreshInterval: DataSourceRefreshInterval {
        DataSourceRefreshInterval.storedValue(dataSourceRefreshIntervalRaw)
    }

    private var herdrIntegrationEnabled: Bool {
        appEnvironment.featureFlags.enableHerdrIntegration
    }

    @State private var browserSettings = BrowserSettingsStore.shared
    @State private var safariExtensionSupport = SafariWebExtensionSupport.shared
    @State private var installedBrowsers: Set<BrowserSource> = []
    @State private var webHistoryArchiveDeleteConfirmation = false
    @State private var webHistoryArchiveStatus: String?
    @State private var isDeletingWebHistoryArchive = false
    @State private var cliInstallStatus: CLIIntegrationService.InstallStatus = .notInstalled
    @State private var cliStatusMessage: String?
    @State private var cliPathSnippetCopied: Bool = false
    @State private var cliSkillsPathCopied: Bool = false
    @State private var cliSkillsPromptCopied: Bool = false
    @State private var cliInstallDirectoryOnPATH: Bool = false
    @State private var bundledSkillsDirectory: URL?
    @State private var herdrTelemetryStatus: HerdrTelemetryStatus?
    @State private var herdrExecutablePath: String?
    @State private var herdrStatusMessage: String?
    @State private var isImportingHerdrTelemetry = false
    @State private var isSettingUpHerdrPlugin = false
    @State private var isOpeningHerdrDaemon = false
    @State private var didEnsureHerdrPluginConfig = false
    @State private var selectedSettingsPane: SettingsPane = .appearance
    @State private var settingsSearchText: String = ""

    private var effectiveSelectedSettingsPane: SettingsPane {
        selectedSettingsPane == .herdrTelemetry && !herdrIntegrationEnabled ? .appearance : selectedSettingsPane
    }

    private var settingsOptionColumns: [GridItem] {
        [
            GridItem(.adaptive(minimum: 190), spacing: 8, alignment: .top)
        ]
    }

    private var displayMode: AppNameDisplayMode {
        AppNameDisplayMode(rawValue: appNameDisplayModeRaw) ?? .short
    }

    private var visibilityFootnote: String {
        switch visibilityMode {
        case .dockAndMenuBar:
            return "Default. Click \u{201C}Open time.md\u{201D} from the menu bar or use Cmd-Tab."
        case .menuBarOnly:
            return "No Dock icon or Cmd-Tab entry. Click the menu bar item to reveal the window."
        case .dockOnly:
            return "Use the Dock icon or Cmd-Tab to bring time.md forward."
        case .hidden:
            return "Fully hidden. Reopen time.md from Spotlight, Finder, or Launchpad to access it again."
        }
    }

    @ViewBuilder
    private func visibilityModeRow(_ mode: AppVisibilityMode) -> some View {
        let isSelected = visibilityMode == mode
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                visibilityModeRaw = mode.rawValue
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: mode.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isSelected ? .white : BrutalTheme.textSecondary)
                        .frame(width: 22, height: 22)

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelected ? .white : BrutalTheme.textPrimary)
                    Text(mode.summary)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(isSelected ? Color.white.opacity(0.85) : BrutalTheme.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? BrutalTheme.accent : Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.clear : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func menuBarStyleRow(_ style: MenuBarStyle) -> some View {
        let isSelected = menuBarStyle == style
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                menuBarStyleRaw = style.rawValue
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: style.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isSelected ? .white : BrutalTheme.textSecondary)
                        .frame(width: 22, height: 22)

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(style.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelected ? .white : BrutalTheme.textPrimary)
                    Text(style.summary)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(isSelected ? Color.white.opacity(0.85) : BrutalTheme.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? BrutalTheme.accent : Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.clear : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func themePresetRow(_ preset: ThemePreset) -> some View {
        let isSelected = themePreset == preset
        let previewColors = BrutalTheme.previewColors(for: preset)
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                themePresetRaw = preset.rawValue
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: preset.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isSelected ? BrutalTheme.activeButtonText : BrutalTheme.textSecondary)
                        .frame(width: 22, height: 22)

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(BrutalTheme.activeButtonText)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelected ? BrutalTheme.activeButtonText : BrutalTheme.textPrimary)
                    Text(preset.summary)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(isSelected ? BrutalTheme.activeButtonText.opacity(0.85) : BrutalTheme.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 4) {
                    ForEach(previewColors.indices, id: \.self) { index in
                        Circle()
                            .fill(previewColors[index])
                            .frame(width: 12, height: 12)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? BrutalTheme.activeButtonText.opacity(0.32) : BrutalTheme.borderStrong.opacity(0.5), lineWidth: 1)
                            )
                    }
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? BrutalTheme.accent : BrutalTheme.surfaceAlt.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.clear : BrutalTheme.border.opacity(0.75), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        let _ = filters

        HStack(spacing: 0) {
            settingsNavigationPane
                .frame(width: 252)

            Rectangle()
                .fill(BrutalTheme.border)
                .frame(width: 1)

            settingsDetailPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(BrutalTheme.background)
        .onAppear {
            refreshBrowserAvailability()
            safariExtensionSupport.refresh()
            refreshCLIStatus()
            if herdrIntegrationEnabled {
                Task { await refreshHerdrTelemetryStatus() }
            }
        }
        .alert("Delete persisted web history?", isPresented: $webHistoryArchiveDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                Task { await deletePersistedWebHistoryArchive() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes only time.md's local web history archive. It does not change any browser's own history.")
        }
    }

    private var filteredSettingsPaneGroups: [(group: SettingsPaneGroup, panes: [SettingsPane])] {
        let query = settingsSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return SettingsPaneGroup.allCases.compactMap { group in
            let panes = SettingsPane.allCases.filter { pane in
                pane.group == group
                    && (pane != .herdrTelemetry || herdrIntegrationEnabled)
                    && (query.isEmpty || pane.title.lowercased().contains(query) || pane.subtitle.lowercased().contains(query))
            }
            guard !panes.isEmpty else { return nil }
            return (group, panes)
        }
    }

    private var settingsNavigationPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Settings")
                    .font(.system(size: 24, weight: .semibold, design: .default))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .tracking(-0.7)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)

                    TextField("Search settings", text: $settingsSearchText)
                        .textFieldStyle(.plain)
                        .font(BrutalTheme.labelFont)
                        .foregroundColor(BrutalTheme.textPrimary)
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                        .fill(BrutalTheme.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                        .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
                )
            }
            .padding(.top, 22)
            .padding(.horizontal, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(filteredSettingsPaneGroups, id: \.group) { section in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(section.group.rawValue.uppercased())
                                .font(.system(size: 11, weight: .semibold, design: .default))
                                .foregroundColor(BrutalTheme.textTertiary)

                            VStack(spacing: 4) {
                                ForEach(section.panes) { pane in
                                    settingsNavigationButton(pane)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)

            Spacer(minLength: 0)

            Button {
                resetSettingsDefaults()
            } label: {
                Label("Reset to Defaults", systemImage: "arrow.counterclockwise")
                    .font(BrutalTheme.labelFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.bottom, 18)
        }
        .background(BrutalTheme.surfaceAlt.opacity(0.42))
    }

    private func settingsNavigationButton(_ pane: SettingsPane) -> some View {
        let isSelected = selectedSettingsPane == pane

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedSettingsPane = pane
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: pane.systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isSelected ? BrutalTheme.textPrimary : BrutalTheme.textSecondary)
                    .frame(width: 18)

                Text(pane.title)
                    .font(.system(size: 13, weight: .medium, design: .default))
                    .foregroundColor(isSelected ? BrutalTheme.textPrimary : BrutalTheme.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(isSelected ? BrutalTheme.neutralSurface : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var settingsDetailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsDetailHeader

                if appEnvironment.mode == .demo && effectiveSelectedSettingsPane != .appearance {
                    demoSettingsNoticeSection
                } else {
                    selectedSettingsContent
                }

                settingsDetailFooter
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scrollIndicators(.automatic)
    }

    private var settingsDetailHeader: some View {
        settingsPanel {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                        .fill(BrutalTheme.neutralSurface)
                    Image(systemName: effectiveSelectedSettingsPane.systemImage)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 4) {
                    Text(effectiveSelectedSettingsPane.title)
                        .font(.system(size: 16, weight: .semibold, design: .default))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text(effectiveSelectedSettingsPane.subtitle)
                        .font(BrutalTheme.copyFont)
                        .foregroundColor(BrutalTheme.textSecondary)
                }

                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private var selectedSettingsContent: some View {
        switch effectiveSelectedSettingsPane {
        case .appearance:
            appearanceOverviewContent
        case .appMenus:
            appMenuBarPanel
        case .insightTicker:
            insightTickerPanel
        case .visibility:
            visibilityListPanel
        case .webBrowsers:
            browserSettingsSection
        case .dataRefresh:
            dataSourceRefreshSection
        case .webHistory:
            webHistoryArchivePanel
        case .blocking:
            blockingSettingsPanel
        case .cliAccess:
            cliIntegrationSection
        case .inputTracking:
            InputTrackingSettingsSection()
        case .iCloudSync:
            TimeMdCloudSyncSettingsSection()
        case .herdrTelemetry:
            herdrTelemetrySection
        case .integrations:
            integrationsPanel
        case .support:
            supportPanel
        case .licenseTrial:
            LicenseSettingsSection()
        }
    }

    private var appearanceOverviewContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            colorThemePanel
            appMenuBarPanel
            insightTickerPanel
            visibilityListPanel
            statusPanel
            settingsRestartNotice
        }
    }

    private func settingsPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .fill(BrutalTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                    .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
            )
    }

    private var colorThemePanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Color Theme")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(BrutalTheme.textPrimary)
                        Text("Choose the color system used across surfaces, controls, charts, and heatmaps.")
                            .font(BrutalTheme.copyFont)
                            .foregroundColor(BrutalTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 250, alignment: .leading)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 12)], spacing: 12) {
                        ForEach(ThemePreset.allCases) { preset in
                            compactThemeTile(preset)
                        }
                    }
                }
            }
        }
    }

    private func compactThemeTile(_ preset: ThemePreset) -> some View {
        let isSelected = themePreset == preset
        let previewColors = BrutalTheme.previewColors(for: preset)

        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                themePresetRaw = preset.rawValue
            }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Text(preset.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    ForEach(previewColors.indices, id: \.self) { index in
                        Circle()
                            .fill(previewColors[index])
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(BrutalTheme.borderStrong.opacity(0.55), lineWidth: 1))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(isSelected ? BrutalTheme.accentMuted : BrutalTheme.surfaceAlt.opacity(0.62))
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .stroke(isSelected ? BrutalTheme.accent : BrutalTheme.border, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Use \(preset.displayName) theme")
    }

    private var appMenuBarPanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 0) {
                settingsSectionHeading("App & Menu Bar", subtitle: nil)
                    .padding(.bottom, 10)

                settingsControlRow(title: "App Name Display", subtitle: "Choose how app names appear throughout time.md.") {
                    Picker("App Name Display", selection: $appNameDisplayModeRaw) {
                        ForEach(AppNameDisplayMode.allCases) { mode in
                            Text(displayTitle(for: mode)).tag(mode.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                settingsDivider

                settingsControlRow(title: "Menu Bar Clock + Time", subtitle: "Choose what appears in the menu bar.") {
                    Picker("Menu Bar Style", selection: $menuBarStyleRaw) {
                        ForEach(MenuBarStyle.allCases) { style in
                            Text(style.title).tag(style.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .disabled(!visibilityMode.showsMenuBar)
                }
            }
        }
    }

    private var insightTickerPanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 0) {
                settingsSectionHeading("Insight Ticker", subtitle: "Control how the insight bar scrolls on the Overview screen.")
                    .padding(.bottom, 12)

                settingsToggleRow(
                    title: "Auto-scroll",
                    subtitle: "Continuously scroll insights",
                    isOn: $insightTickerAutoScroll
                )

                settingsDivider

                settingsToggleRow(
                    title: "Pause on Hover",
                    subtitle: "Pause auto-scroll when hovering",
                    isOn: $insightTickerPauseOnHover
                )
                .disabled(!insightTickerAutoScroll)
                .opacity(insightTickerAutoScroll ? 1 : 0.55)
            }
        }
    }

    private var visibilityListPanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 0) {
                settingsSectionHeading("Visibility", subtitle: "Choose where time.md appears in macOS.")
                    .padding(.bottom, 10)

                ForEach(AppVisibilityMode.allCases) { mode in
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            visibilityModeRaw = mode.rawValue
                        }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(BrutalTheme.textPrimary)
                                Text(mode.summary)
                                    .font(BrutalTheme.captionMono)
                                    .foregroundColor(BrutalTheme.textTertiary)
                            }

                            Spacer(minLength: 0)

                            Image(systemName: visibilityMode == mode ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundColor(visibilityMode == mode ? BrutalTheme.accent : BrutalTheme.borderStrong)
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 11)
                    }
                    .buttonStyle(.plain)

                    if mode != AppVisibilityMode.allCases.last {
                        settingsDivider
                    }
                }
            }
        }
    }

    private var statusPanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 0) {
                settingsSectionHeading("Status", subtitle: "Quick system and integration status.")
                    .padding(.bottom, 10)

                statusNavigationRow(
                    icon: "globe",
                    title: "Browsers",
                    subtitle: browserSummaryText,
                    value: browserStatusValue,
                    color: BrutalTheme.positive,
                    destination: .webBrowsers
                )

                settingsDivider

                statusNavigationRow(
                    icon: "arrow.triangle.2.circlepath",
                    title: "Data Refresh",
                    subtitle: "Next refresh uses the selected cadence",
                    value: "Every \(dataSourceRefreshInterval.title)",
                    color: BrutalTheme.positive,
                    destination: .dataRefresh
                )

                settingsDivider

                statusNavigationRow(
                    icon: "terminal",
                    title: "CLI Access",
                    subtitle: cliStatusSubtitle,
                    value: cliStatusBadge,
                    color: cliStatusColor,
                    destination: .cliAccess
                )

                if herdrIntegrationEnabled {
                    settingsDivider

                    statusNavigationRow(
                        icon: "point.3.connected.trianglepath.dotted",
                        title: "Telemetry",
                        subtitle: "Usage and error data collection",
                        value: herdrTelemetryEnabled ? "Enabled" : "Disabled",
                        color: herdrTelemetryEnabled ? BrutalTheme.positive : BrutalTheme.warning,
                        destination: .herdrTelemetry
                    )
                }

                settingsDivider

                statusNavigationRow(
                    icon: "lock",
                    title: "License",
                    subtitle: activationStore.entitlementDetail,
                    value: activationStore.entitlementTitle,
                    color: activationStore.isUnlockedForLaunch ? BrutalTheme.positive : BrutalTheme.warning,
                    destination: .licenseTrial
                )
            }
        }
    }

    private var settingsRestartNotice: some View {
        HStack(spacing: 12) {
            Text("Some changes may require a restart to take effect.")
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textSecondary)
            Spacer(minLength: 0)
            Button("Restart time.md…") {
                restartTimeMd()
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                .fill(BrutalTheme.warningMuted.opacity(0.42))
        )
        .overlay(
            RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                .stroke(BrutalTheme.warning.opacity(0.35), lineWidth: 1)
        )
    }

    private var settingsDetailFooter: some View {
        Text(appVersionString)
            .font(BrutalTheme.captionMono)
            .foregroundColor(BrutalTheme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 2)
    }

    private func settingsSectionHeading(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(BrutalTheme.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(BrutalTheme.copyFont)
                    .foregroundColor(BrutalTheme.textSecondary)
            }
        }
    }

    private func settingsControlRow<Accessory: View>(title: String, subtitle: String, @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)
                Text(subtitle)
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            Spacer(minLength: 16)
            accessory()
        }
        .padding(.vertical, 11)
    }

    private func settingsToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)
                Text(subtitle)
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            Spacer(minLength: 16)

            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .tint(BrutalTheme.accent)
                .labelsHidden()
        }
        .padding(.vertical, 11)
    }

    private var settingsDivider: some View {
        Rectangle()
            .fill(BrutalTheme.border)
            .frame(height: 1)
    }

    private func statusNavigationRow(icon: String, title: String, subtitle: String, value: String, color: Color, destination: SettingsPane) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                selectedSettingsPane = destination
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text(subtitle)
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 16)

                HStack(spacing: 8) {
                    Circle()
                        .fill(color)
                        .frame(width: 7, height: 7)
                    Text(value)
                        .font(BrutalTheme.labelFont)
                        .foregroundColor(BrutalTheme.textSecondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
    }

    private var webHistoryArchivePanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 12) {
                settingsSectionHeading("Web History", subtitle: "Archive browser visits in time.md’s local database.")

                settingsToggleRow(
                    title: "Persist Web History Locally",
                    subtitle: "Keep Web History available after a browser clears its own history.",
                    isOn: Binding(
                        get: { browserSettings.webHistoryPersistenceEnabled },
                        set: { enabled in
                            browserSettings.setWebHistoryPersistenceEnabled(enabled)
                            refreshBrowserAvailability()
                        }
                    )
                )

                HStack(spacing: 10) {
                    Button(role: .destructive) {
                        webHistoryArchiveDeleteConfirmation = true
                    } label: {
                        Label(isDeletingWebHistoryArchive ? "Deleting…" : "Delete Persisted Web History", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isDeletingWebHistoryArchive)

                    if let webHistoryArchiveStatus {
                        Text(webHistoryArchiveStatus)
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                }

                Text("Stored only at ~/Library/Application Support/time.md/web-history.db.")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
    }

    private var blockingSettingsPanel: some View {
        settingsPanel {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .frame(width: 32)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Blocking Rules Live in the Blocking View")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text("Use the dedicated Blocking section to manage app and domain rules, recovery, and helper diagnostics.")
                        .font(BrutalTheme.copyFont)
                        .foregroundColor(BrutalTheme.textSecondary)
                }

                Spacer(minLength: 0)

                Button("Open Blocking") {
                    navigation.selectedDestination = .blocking
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var integrationsPanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 0) {
                settingsSectionHeading("Integrations", subtitle: "Local services time.md can read from or expose data to.")
                    .padding(.bottom, 10)

                statusNavigationRow(icon: "globe", title: "Browsers", subtitle: browserSummaryText, value: browserStatusValue, color: BrutalTheme.positive, destination: .webBrowsers)
                settingsDivider
                statusNavigationRow(icon: "terminal", title: "CLI", subtitle: cliStatusSubtitle, value: cliStatusBadge, color: cliStatusColor, destination: .cliAccess)
                if herdrIntegrationEnabled {
                    settingsDivider
                    statusNavigationRow(icon: "point.3.connected.trianglepath.dotted", title: "Herd", subtitle: "Coding telemetry import", value: herdrTelemetryEnabled ? "Enabled" : "Disabled", color: herdrTelemetryEnabled ? BrutalTheme.positive : BrutalTheme.warning, destination: .herdrTelemetry)
                }
            }
        }
    }

    private var supportPanel: some View {
        settingsPanel {
            VStack(alignment: .leading, spacing: 14) {
                settingsSectionHeading("Support", subtitle: "Get help, report issues, or share feedback with the time.md community.")

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 12)], spacing: 12) {
                    supportActionCard(
                        title: "Join Discord",
                        subtitle: "Chat with users, ask questions, and follow updates.",
                        icon: "bubble.left.and.bubble.right.fill"
                    ) {
                        NSWorkspace.shared.open(Self.discordSupportURL)
                    }

                    supportActionCard(
                        title: "Email Support",
                        subtitle: "Open a pre-filled email with app and Mac diagnostics.",
                        icon: "envelope.fill"
                    ) {
                        openSupportEmail()
                    }
                }

                Text("Email goes to \(Self.supportEmailAddress). Diagnostics are inserted into the draft so you can review or remove anything before sending.")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
    }

    private func supportActionCard(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(BrutalTheme.neutralSurface)
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text(subtitle)
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(BrutalTheme.surfaceAlt.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .stroke(BrutalTheme.border.opacity(0.85), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func openSupportEmail() {
        guard let url = supportEmailURL else { return }
        NSWorkspace.shared.open(url)
    }

    private var supportEmailURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = Self.supportEmailAddress
        components.queryItems = [
            URLQueryItem(name: "subject", value: "time.md support request"),
            URLQueryItem(name: "body", value: supportEmailBody),
        ]
        return components.url
    }

    private var supportEmailBody: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Unknown"
        let bundleID = Bundle.main.bundleIdentifier ?? "Unknown"
        let device = DeviceInfo.current()
        let locale = Locale.current.identifier

        return """
        Hi Cody,

        I need help with time.md.

        Describe the issue:


        ---
        Support metadata
        App: time.md \(version) (Build \(build))
        Bundle ID: \(bundleID)
        macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)
        Device name: \(device.name)
        Device model: \(device.model)
        Architecture: \(processorArchitecture)
        Locale: \(locale)
        """
    }

    private var processorArchitecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }

    private var browserSummaryText: String {
        let installedCount = browserStatusRows.filter { $0.isInstalled }.count
        let enabledCount = browserStatusRows.filter { $0.isInstalled && $0.isEnabled }.count
        return "\(enabledCount) of \(installedCount) installed browser\(installedCount == 1 ? "" : "s") enabled for tracking"
    }

    private var browserStatusValue: String {
        let enabledCount = browserStatusRows.filter { $0.isInstalled && $0.isEnabled }.count
        return "\(enabledCount) enabled"
    }

    private var cliStatusSubtitle: String {
        switch cliInstallStatus {
        case .installed: return "Command line tools are installed"
        case .notInstalled: return "Install timemd for Terminal and agents"
        case .missingBinary: return "Bundled command line tool is missing"
        case .conflict: return "A different timemd binary is on disk"
        }
    }

    private var cliStatusBadge: String {
        switch cliInstallStatus {
        case .installed: return "Available"
        case .notInstalled: return "Not Installed"
        case .missingBinary: return "Missing"
        case .conflict: return "Conflict"
        }
    }

    private var appVersionString: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1234"
        return "time.md \(version) (Build \(build))"
    }

    private func displayTitle(for mode: AppNameDisplayMode) -> String {
        switch mode {
        case .short: return "Short Name"
        case .full: return "Bundle Identifier"
        }
    }

    private func resetSettingsDefaults() {
        themePresetRaw = ThemePreset.timeMd.rawValue
        appNameDisplayModeRaw = AppNameDisplayMode.short.rawValue
        insightTickerAutoScroll = true
        insightTickerPauseOnHover = true
        visibilityModeRaw = AppVisibilityMode.dockAndMenuBar.rawValue
        menuBarStyleRaw = MenuBarStyle.clockAndTime.rawValue
        dataSourceRefreshIntervalRaw = DataSourceRefreshInterval.defaultValue.rawValue
    }

    private func restartTimeMd() {
        let bundlePath = Bundle.main.bundlePath.replacingOccurrences(of: "'", with: "'\\''")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.5; /usr/bin/open '\(bundlePath)'"]
        try? process.run()
        NSApplication.shared.terminate(nil)
    }

    @ViewBuilder
    private var settingsMasonryLayout: some View {
        if appEnvironment.mode == .demo {
            HStack(alignment: .top, spacing: BrutalTheme.sectionSpacing) {
                settingsColumn {
                    themeSection
                    demoSettingsNoticeSection
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        } else {
            HStack(alignment: .top, spacing: BrutalTheme.sectionSpacing) {
                settingsColumn {
                    themeSection
                    appNameDisplaySection

                    if visibilityMode.showsMenuBar {
                        menuBarSection
                    }

                    InputTrackingSettingsSection()
                }

                settingsColumn {
                    insightTickerSection
                    browserSettingsSection

                    cliIntegrationSection
                    if herdrIntegrationEnabled {
                        herdrTelemetrySection
                    }
                }

                settingsColumn {
                    visibilitySection
                    dataSourceRefreshSection

                    LicenseSettingsSection()
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func settingsColumn<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: BrutalTheme.sectionSpacing) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var demoSettingsNoticeText: String {
        let herdrText = herdrIntegrationEnabled ? ", Herdr" : ""
        return "Theme switching stays enabled so users can preview the app's visual styles. Browser access, input tracking, CLI install, license\(herdrText), and data-source controls remain unavailable until live mode."
    }

    private var demoSettingsNoticeSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(2, "DEMO SETTINGS"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Label("Live-only settings are disabled in demo mode.", systemImage: "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text(demoSettingsNoticeText)
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineSpacing(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var themeSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(1, "COLOR THEME"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Choose the color system used across surfaces, controls, charts, and heatmaps.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                LazyVGrid(columns: settingsOptionColumns, spacing: 8) {
                    ForEach(ThemePreset.allCases) { preset in
                        themePresetRow(preset)
                    }
                }

                Text("Midnight, Graphite Violet, and Editor Dark use a dark appearance. Daybreak and Warm Console use a light appearance. Monochrome, System, and time.md follow your system setting.")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var appNameDisplaySection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(2, "APP NAME DISPLAY"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Choose how app names appear throughout time.md.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                LazyVGrid(columns: settingsOptionColumns, spacing: 8) {
                    ForEach(AppNameDisplayMode.allCases) { mode in
                        let isSelected = displayMode == mode
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                appNameDisplayModeRaw = mode.rawValue
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mode.title)
                                    .font(BrutalTheme.captionMono)
                                    .tracking(1)
                                Text("e.g. \(mode.description)")
                                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                                    .opacity(isSelected ? 0.85 : 0.7)
                            }
                            .foregroundColor(isSelected ? .white : BrutalTheme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(isSelected ? BrutalTheme.accent : Color.white.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isSelected ? Color.clear : Color.white.opacity(0.08), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text("Short name extracts the last component of a bundle identifier (com.apple.Safari → Safari).")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var insightTickerSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(3, "INSIGHT TICKER"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Control how the insight bar scrolls on the Overview screen.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                Toggle(isOn: $insightTickerAutoScroll) {
                    HStack(spacing: 8) {
                        Image(systemName: insightTickerAutoScroll ? "play.fill" : "hand.draw.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(insightTickerAutoScroll ? BrutalTheme.positive : BrutalTheme.warning)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(insightTickerAutoScroll ? "Auto-scroll" : "Manual scroll")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(BrutalTheme.textPrimary)

                            Text(insightTickerAutoScroll ? "Insights scroll continuously, pause on hover" : "Drag to scroll through insights")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundColor(BrutalTheme.textTertiary)
                        }
                    }
                }
                .toggleStyle(.switch)
                .tint(BrutalTheme.positive)

                Text("When auto-scroll is enabled, hover over the ticker to pause it.")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var visibilitySection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(4, "VISIBILITY"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Choose where time.md appears. macOS controls the Dock icon and Cmd-Tab entry together.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                LazyVGrid(columns: settingsOptionColumns, spacing: 8) {
                    ForEach(AppVisibilityMode.allCases) { mode in
                        visibilityModeRow(mode)
                    }
                }

                Text(visibilityFootnote)
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dataSourceRefreshSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(7, "DATA REFRESH"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Choose how often time.md refreshes background data from local sources.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                LazyVGrid(columns: settingsOptionColumns, spacing: 8) {
                    ForEach(DataSourceRefreshInterval.allCases) { interval in
                        dataSourceRefreshIntervalRow(interval)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Label("Current: every \(dataSourceRefreshInterval.title)", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textSecondary)

                    Text("Applies to the automatic screen-time snapshot and persisted web-history sync. App-switch sessions are still recorded immediately; view refresh buttons continue to fetch on demand.")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func dataSourceRefreshIntervalRow(_ interval: DataSourceRefreshInterval) -> some View {
        let isSelected = dataSourceRefreshInterval == interval
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                dataSourceRefreshIntervalRaw = interval.rawValue
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: interval.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(isSelected ? BrutalTheme.activeButtonText : BrutalTheme.textSecondary)
                        .frame(width: 22, height: 22)

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(BrutalTheme.activeButtonText)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(interval.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelected ? BrutalTheme.activeButtonText : BrutalTheme.textPrimary)
                    Text(interval.summary)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(isSelected ? BrutalTheme.activeButtonText.opacity(0.85) : BrutalTheme.textTertiary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? BrutalTheme.accent : BrutalTheme.surfaceAlt.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected ? Color.clear : BrutalTheme.border.opacity(0.75), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var menuBarSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(5, "MENU BAR"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Choose what appears in the menu bar.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                LazyVGrid(columns: settingsOptionColumns, spacing: 8) {
                    ForEach(MenuBarStyle.allCases) { style in
                        menuBarStyleRow(style)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    
    // MARK: - Browser Settings Section
    
    private var browserSettingsSection: some View {
        let browserStatuses = browserStatusRows

        return GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(6, "WEB BROWSERS"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)
                
                Text(browserSettings.extensionOnlyEnabled
                     ? "Web History is reading only extension-fed visits from time.md's local archive."
                     : "Choose which browsers to include in Web History tracking. Only installed browsers can be enabled.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(browserSettings.extensionOnlyEnabled ? BrutalTheme.positive : BrutalTheme.textSecondary)
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Browser extensions only (experimental)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(BrutalTheme.textPrimary)
                        Text("Receive Chromium, Firefox, and Safari visits at 127.0.0.1:52781 and read only time.md's local web-history archive. Browser History files are not opened in this mode.")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    Toggle("", isOn: Binding(
                        get: { browserSettings.extensionOnlyEnabled },
                        set: { enabled in
                            browserSettings.setExtensionOnlyEnabled(enabled)
                            refreshBrowserAvailability()
                        }
                    ))
                    .toggleStyle(.switch)
                    .tint(BrutalTheme.positive)
                    .labelsHidden()
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(BrutalTheme.surface.opacity(0.35))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(browserSettings.extensionOnlyEnabled ? BrutalTheme.positive.opacity(0.4) : BrutalTheme.border.opacity(0.3), lineWidth: 1)
                        )
                )
                .frame(maxWidth: 500)
                
                if browserSettings.extensionOnlyEnabled {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(BrutalTheme.positive)

                            Text("Extension visits are included automatically. Direct browser database readers and their per-browser switches are disabled in this mode.")
                                .font(BrutalTheme.captionMono)
                                .foregroundColor(BrutalTheme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 10) {
                            Image(systemName: "safari")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(safariExtensionSupport.isEnabled ? BrutalTheme.positive : BrutalTheme.textSecondary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Safari Web Extension")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(BrutalTheme.textPrimary)
                                Text(safariExtensionSupport.statusText)
                                    .font(BrutalTheme.captionMono)
                                    .foregroundColor(safariExtensionSupport.isEnabled ? BrutalTheme.positive : BrutalTheme.textTertiary)
                            }

                            Spacer()

                            Button("Open Safari Settings") {
                                safariExtensionSupport.openPreferences()
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(BrutalTheme.surfaceAlt.opacity(0.5))
                        )
                        .frame(maxWidth: 500)
                    }
                    .padding(.top, 2)
                } else {
                    // Browser toggles grid
                    LazyVGrid(columns: [
                        GridItem(.adaptive(minimum: 210), spacing: 10, alignment: .top)
                    ], spacing: 10) {
                        ForEach(browserStatuses, id: \.browser) { status in
                            browserToggleRow(
                                browser: status.browser,
                                isInstalled: status.isInstalled,
                                isEnabled: status.isEnabled
                            )
                        }
                    }

                    // Summary of enabled browsers
                    let enabledCount = browserStatuses.filter { $0.isInstalled && $0.isEnabled }.count
                    let installedCount = browserStatuses.filter { $0.isInstalled }.count

                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 11))
                            .foregroundColor(BrutalTheme.textTertiary)

                        Text("\(enabledCount) of \(installedCount) installed browser\(installedCount == 1 ? "" : "s") enabled for tracking")
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                    .padding(.top, 4)
                }

                Divider()
                    .opacity(0.35)
                    .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: browserSettings.webHistoryPersistenceEnabled ? "archivebox.fill" : "archivebox")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(browserSettings.webHistoryPersistenceEnabled ? BrutalTheme.accent : BrutalTheme.textSecondary)
                            .frame(width: 24, height: 24)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Persist web history locally")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(BrutalTheme.textPrimary)

                            Text("Opt in to archive browser visits in time.md's local database so Web History can remain available after Safari or another browser clears its own history.")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundColor(BrutalTheme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer()

                        Toggle("", isOn: Binding(
                            get: { browserSettings.webHistoryPersistenceEnabled },
                            set: { enabled in
                                browserSettings.setWebHistoryPersistenceEnabled(enabled)
                                refreshBrowserAvailability()
                            }
                        ))
                        .toggleStyle(.switch)
                        .tint(BrutalTheme.positive)
                        .labelsHidden()
                    }

                    HStack(spacing: 10) {
                        Button(role: .destructive) {
                            webHistoryArchiveDeleteConfirmation = true
                        } label: {
                            Label(isDeletingWebHistoryArchive ? "Deleting…" : "Delete persisted web history", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .disabled(isDeletingWebHistoryArchive)

                        if let webHistoryArchiveStatus {
                            Text(webHistoryArchiveStatus)
                                .font(BrutalTheme.captionMono)
                                .foregroundColor(BrutalTheme.textTertiary)
                        }
                    }

                    Text("Stored only at ~/Library/Application Support/time.md/web-history.db. Disable this any time to stop future snapshots; use Delete to remove the archive.")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(BrutalTheme.surface.opacity(0.35))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(browserSettings.webHistoryPersistenceEnabled ? BrutalTheme.accent.opacity(0.35) : BrutalTheme.border.opacity(0.3), lineWidth: 1)
                        )
                )
                .frame(maxWidth: 500)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            refreshBrowserAvailability()
        }
    }

    private var browserStatusRows: [(browser: BrowserSource, isInstalled: Bool, isEnabled: Bool)] {
        let allBrowsers: [BrowserSource] = [.safari, .chrome, .firefox, .arc, .brave, .edge]
        return allBrowsers.map { browser in
            (
                browser: browser,
                isInstalled: installedBrowsers.contains(browser),
                isEnabled: browserSettings.isEnabled(browser)
            )
        }
    }

    private func refreshBrowserAvailability() {
        Task {
            let installed = await Task.detached(priority: .utility) {
                Set(SQLiteBrowsingHistoryService().availableBrowsers().filter { $0 != .all })
            }.value
            installedBrowsers = installed
        }
    }
    
    private func browserToggleRow(browser: BrowserSource, isInstalled: Bool, isEnabled: Bool) -> some View {
        HStack(spacing: 10) {
            // Browser icon
            Image(systemName: browser.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(isInstalled ? (isEnabled ? BrutalTheme.accent : BrutalTheme.textSecondary) : BrutalTheme.textTertiary.opacity(0.5))
                .frame(width: 24, height: 24)
            
            // Browser name and status
            VStack(alignment: .leading, spacing: 2) {
                Text(browser.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isInstalled ? BrutalTheme.textPrimary : BrutalTheme.textTertiary)
                
                Text(isInstalled ? (isEnabled ? "Tracking enabled" : "Tracking disabled") : "Not installed")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(isInstalled ? (isEnabled ? BrutalTheme.positive : BrutalTheme.warning) : BrutalTheme.textTertiary)
            }
            
            Spacer()
            
            // Toggle
            if isInstalled {
                Toggle("", isOn: Binding(
                    get: { browserSettings.isEnabled(browser) },
                    set: { browserSettings.setEnabled(browser, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .tint(BrutalTheme.positive)
                .labelsHidden()
            } else {
                // Show "N/A" for uninstalled browsers
                Text("N/A")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(BrutalTheme.surfaceAlt.opacity(0.5))
                    )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isInstalled ? BrutalTheme.surface.opacity(0.5) : BrutalTheme.surface.opacity(0.2))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isInstalled && isEnabled ? BrutalTheme.accent.opacity(0.3) : BrutalTheme.border.opacity(0.3), lineWidth: 1)
                )
        )
    }

    @MainActor
    private func deletePersistedWebHistoryArchive() async {
        isDeletingWebHistoryArchive = true
        defer { isDeletingWebHistoryArchive = false }

        do {
            try await WebHistoryArchiveStore.deleteAll()
            webHistoryArchiveStatus = "Archive deleted."
        } catch {
            webHistoryArchiveStatus = "Delete failed: \(error.localizedDescription)"
        }
    }
    
    // MARK: - CLI Integration Section

    private var cliIntegrationSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(9, "CLI ACCESS"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Install the bundled time.md command line tool so Terminal, scripts, and coding agents can query your local screen-time database directly.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                cliInstallRow

                if !cliInstallDirectoryOnPATH {
                    cliPathWarningRow
                }

                cliExampleBlock
                agentSkillsBlock
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            refreshCLIStatus()
        }
    }

    private var cliInstallRow: some View {
        HStack(spacing: 12) {
            Image(systemName: cliStatusIcon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(cliStatusColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("Command line tool")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text(cliStatusText)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(cliStatusColor)
                    .lineLimit(2)
                    .truncationMode(.middle)

                if let cliStatusMessage {
                    Text(cliStatusMessage)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if cliIsInstalled {
                    Button("Uninstall") {
                        uninstallCLI()
                    }
                    .buttonStyle(.bordered)
                }

                Button(cliIsInstalled ? "Repair" : "Install") {
                    installCLI()
                }
                .buttonStyle(.borderedProminent)
                .disabled(cliInstallStatus == .missingBinary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.surface.opacity(0.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(cliStatusColor.opacity(0.35), lineWidth: 1)
                )
        )
    }

    private var cliPathWarningRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(BrutalTheme.warning)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 4) {
                Text("~/.local/bin may not be on your PATH")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text("If `timemd` is not found in Terminal, add the install directory to your shell profile:")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)

                Text(verbatim: CLIIntegrationService.shared.pathSnippet)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .textSelection(.enabled)
            }

            Spacer()

            Button {
                copyCLIPathSnippet()
            } label: {
                Label(cliPathSnippetCopied ? "Copied" : "Copy", systemImage: cliPathSnippetCopied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.warningMuted.opacity(0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(BrutalTheme.warning.opacity(0.25), lineWidth: 1)
                )
        )
    }

    private var cliExampleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TRY IT")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(1.5)
                .foregroundColor(BrutalTheme.textTertiary)

            Text(verbatim: "timemd today --limit 5\ntimemd top-apps --since 7d --limit 20\ntimemd sql 'SELECT COUNT(*) AS rows FROM usage'")
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundColor(BrutalTheme.textPrimary)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.25))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(BrutalTheme.border.opacity(0.3), lineWidth: 1)
                )
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var agentSkillsBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AGENT SKILLS")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(1.5)
                .foregroundColor(BrutalTheme.textTertiary)

            Text("Bundled SKILL.md guides teach coding agents how to use the timemd CLI for reports, SQL, input tracking, and troubleshooting. They are docs you can copy into any agent that supports skills or custom instructions.")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .lineSpacing(2)

            if let skillsDirectory = bundledSkillsDirectory {
                let installPrompt = CLIIntegrationService.shared.agentSkillsInstallPrompt(skillsDirectory: skillsDirectory)

                HStack(spacing: 8) {
                    Text(verbatim: skillsDirectory.path)
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)

                    Spacer()

                    Button {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(skillsDirectory.path, forType: .string)
                        cliSkillsPathCopied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            cliSkillsPathCopied = false
                        }
                    } label: {
                        Label(cliSkillsPathCopied ? "Copied" : "Copy Path", systemImage: cliSkillsPathCopied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    Button("Reveal") {
                        NSWorkspace.shared.activateFileViewerSelecting([skillsDirectory])
                    }
                    .buttonStyle(.bordered)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.25))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(BrutalTheme.border.opacity(0.3), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("COPY-PASTE AGENT PROMPT")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(1.5)
                            .foregroundColor(BrutalTheme.textTertiary)

                        Spacer()

                        Button {
                            let pasteboard = NSPasteboard.general
                            pasteboard.clearContents()
                            pasteboard.setString(installPrompt, forType: .string)
                            cliSkillsPromptCopied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                cliSkillsPromptCopied = false
                            }
                        } label: {
                            Label(cliSkillsPromptCopied ? "Copied" : "Copy Prompt", systemImage: cliSkillsPromptCopied ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                    }

                    Text(verbatim: installPrompt)
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .textSelection(.enabled)
                        .lineLimit(8)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.black.opacity(0.25))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(BrutalTheme.border.opacity(0.3), lineWidth: 1)
                        )
                }
            } else {
                Text("Bundled skills folder missing. Rebuild or reinstall time.md.")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.warning)
            }
        }
        .padding(.top, 4)
    }

    private var cliIsInstalled: Bool {
        switch cliInstallStatus {
        case .installed:
            return true
        case .missingBinary, .notInstalled, .conflict:
            return false
        }
    }

    private var cliStatusIcon: String {
        switch cliInstallStatus {
        case .installed: return "checkmark.circle.fill"
        case .conflict, .missingBinary: return "exclamationmark.triangle.fill"
        case .notInstalled: return "terminal"
        }
    }

    private var cliStatusColor: Color {
        switch cliInstallStatus {
        case .installed: return BrutalTheme.positive
        case .notInstalled: return BrutalTheme.warning
        case .conflict, .missingBinary: return BrutalTheme.danger
        }
    }

    private var cliStatusText: String {
        switch cliInstallStatus {
        case .installed:
            return "Installed · `timemd` points to ~/.local/bin"
        case .notInstalled:
            return "Not installed · will create ~/.local/bin/timemd"
        case .missingBinary:
            return "Bundled timemd binary missing"
        case .conflict(let path):
            return "Conflict at \(path)"
        }
    }

    private func refreshCLIStatus() {
        cliInstallStatus = CLIIntegrationService.shared.status()
        cliInstallDirectoryOnPATH = CLIIntegrationService.shared.isInstallDirectoryOnPATH
        bundledSkillsDirectory = CLIIntegrationService.shared.bundledSkillsDirectory
    }

    private func installCLI() {
        do {
            try CLIIntegrationService.shared.install()
            cliStatusMessage = "Installed at \(CLIIntegrationService.shared.commandPath.path)"
        } catch {
            cliStatusMessage = error.localizedDescription
        }
        refreshCLIStatus()
    }

    private func uninstallCLI() {
        do {
            try CLIIntegrationService.shared.uninstall()
            cliStatusMessage = "Removed timemd from ~/.local/bin."
        } catch {
            cliStatusMessage = error.localizedDescription
        }
        refreshCLIStatus()
    }

    private func copyCLIPathSnippet() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(CLIIntegrationService.shared.pathSnippet, forType: .string)
        cliPathSnippetCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            cliPathSnippetCopied = false
        }
    }

    // MARK: - Herdr Telemetry Section

    private var herdrTelemetrySection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(10, "HERDR TELEMETRY"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Track Herdr coding work in time.md. Data stays on this Mac and may include repo paths, model names, tool names, agent status, and token estimates. Raw transcript text is not imported by the default Herdr bridge config.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                herdrTelemetryToggleRow
                herdrTelemetryStatusBlock
                herdrTelemetryActions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            if herdrIntegrationEnabled {
                Task { await refreshHerdrTelemetryStatus() }
            }
        }
    }

    private var herdrTelemetryToggleRow: some View {
        HStack(spacing: 12) {
            Image(systemName: herdrTelemetryEnabled ? "dot.radiowaves.left.and.right" : "dot.radiowaves.left.and.right")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(herdrTelemetryEnabled ? BrutalTheme.positive : BrutalTheme.warning)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("Herdr work tracking")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text(herdrTelemetryEnabled ? "On · Herdr activity is imported automatically" : "Off · time.md will not consume Herdr activity")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(herdrTelemetryEnabled ? BrutalTheme.positive : BrutalTheme.warning)
                    .lineLimit(2)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { herdrTelemetryEnabled },
                set: { newValue in
                    Task { await setHerdrTelemetryEnabled(newValue) }
                }
            ))
            .toggleStyle(.switch)
            .tint(BrutalTheme.positive)
            .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.surface.opacity(0.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(herdrTelemetryEnabled ? BrutalTheme.accent.opacity(0.3) : BrutalTheme.warning.opacity(0.35), lineWidth: 1)
                )
        )
    }

    private var herdrTelemetryStatusBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("STATUS")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(1.5)
                .foregroundColor(BrutalTheme.textTertiary)

            if let status = herdrTelemetryStatus {
                VStack(alignment: .leading, spacing: 4) {
                    herdrStatusLine(label: "State", value: status.isEnabled ? "Enabled" : "Disabled", color: status.isEnabled ? BrutalTheme.positive : BrutalTheme.warning)
                    herdrStatusLine(label: "Herdr", value: herdrCLIStatusText, color: herdrExecutablePath == nil ? BrutalTheme.warning : BrutalTheme.positive)
                    herdrStatusLine(label: "Events", value: status.eventFileExists ? "Ready · \(byteCountString(status.eventFileSize)) available" : "Waiting for Herdr activity", color: status.eventFileExists ? BrutalTheme.positive : BrutalTheme.warning)
                    herdrStatusLine(label: "Imported", value: "\(status.totalImportedEvents) total events", color: BrutalTheme.textTertiary)
                    herdrStatusLine(label: "Last sync", value: herdrLastImportText(status), color: BrutalTheme.textTertiary)

                    if !status.recentRepoFocus.isEmpty {
                        Divider().overlay(BrutalTheme.border.opacity(0.4))
                            .padding(.vertical, 2)
                        ForEach(status.recentRepoFocus.prefix(3)) { repo in
                            herdrStatusLine(
                                label: "Repo time",
                                value: "\(shortRepoPath(repo.repoRoot)) · \(durationString(repo.totalSeconds)) across \(repo.intervalCount) intervals",
                                color: BrutalTheme.textTertiary
                            )
                        }
                    }
                }
            } else {
                Text("Loading Herdr telemetry status…")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            if let herdrStatusMessage {
                Text(herdrStatusMessage)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(herdrStatusMessage.lowercased().contains("failed") || herdrStatusMessage.lowercased().contains("not found") ? BrutalTheme.danger : BrutalTheme.textTertiary)
                    .textSelection(.enabled)
                    .lineLimit(5)
                    .truncationMode(.middle)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.black.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(BrutalTheme.border.opacity(0.3), lineWidth: 1)
        )
    }

    private func herdrStatusLine(label: String, value: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(color)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var herdrTelemetryActions: some View {
        HStack(spacing: 8) {
            if herdrTelemetryEnabled {
                Label(isImportingHerdrTelemetry ? "Syncing…" : "Auto-syncs every 30s", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)

                Spacer(minLength: 0)

                Button("Open Herdr dashboard") {
                    if herdrIntegrationEnabled {
                        navigation.selectedDestination = .herdr
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var herdrCLIStatusText: String {
        if let path = herdrExecutablePath {
            return "Found at \(path)"
        }
        return "Not found · install Herdr to enable automatic setup"
    }

    private var herdrTelemetryDaemonBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("DAEMON")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(1.5)
                .foregroundColor(BrutalTheme.textTertiary)

            Text("For continuous events, run the Herdr bridge daemon. time.md never starts a long-running Herdr pane unless you click Start daemon pane.")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .lineSpacing(2)

            Text(verbatim: HerdrIntegrationService.shared.daemonCommand)
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.25)))
        }
    }

    @MainActor
    private func refreshHerdrTelemetryStatus() async {
        guard herdrIntegrationEnabled else {
            herdrExecutablePath = nil
            herdrTelemetryStatus = nil
            return
        }
        herdrExecutablePath = HerdrIntegrationService.shared.herdrExecutablePath
        herdrTelemetryStatus = await HerdrTelemetryIngestor.shared.status(isEnabled: herdrTelemetryEnabled)
    }

    @MainActor
    private func setHerdrTelemetryEnabled(_ enabled: Bool) async {
        guard herdrIntegrationEnabled else {
            herdrTelemetryEnabled = false
            HerdrTelemetryAutoImporter.shared.stop()
            herdrStatusMessage = nil
            await refreshHerdrTelemetryStatus()
            return
        }
        herdrTelemetryEnabled = enabled
        if enabled {
            HerdrTelemetryAutoImporter.shared.start()
        } else {
            HerdrTelemetryAutoImporter.shared.stop()
        }
        herdrStatusMessage = enabled ? "Turning on Herdr work tracking…" : "Turning off Herdr work tracking…"
        await refreshHerdrTelemetryStatus()

        if HerdrIntegrationService.shared.isHerdrAvailable {
            let result = await HerdrIntegrationService.shared.configureForTimeMd(enabled: enabled, startDaemon: false)
            didEnsureHerdrPluginConfig = enabled && result.succeeded
            herdrStatusMessage = result.succeeded ? result.output : "Herdr setup needs attention: \(result.output)"
        } else if enabled {
            didEnsureHerdrPluginConfig = false
            herdrStatusMessage = "Herdr work tracking is on in time.md, but Herdr was not found for automatic setup."
        } else {
            didEnsureHerdrPluginConfig = false
            herdrStatusMessage = "Herdr work tracking is off."
        }

        if enabled {
            await importHerdrTelemetry()
            navigation.selectedDestination = .herdr
        } else {
            await refreshHerdrTelemetryStatus()
        }
    }

    @MainActor
    private func importHerdrTelemetry() async {
        guard herdrIntegrationEnabled else {
            HerdrTelemetryAutoImporter.shared.stop()
            return
        }
        guard herdrTelemetryEnabled else {
            herdrStatusMessage = "Enable Herdr telemetry before importing."
            await refreshHerdrTelemetryStatus()
            return
        }

        isImportingHerdrTelemetry = true
        defer { isImportingHerdrTelemetry = false }

        do {
            if HerdrIntegrationService.shared.isHerdrAvailable {
                if !didEnsureHerdrPluginConfig {
                    let configuration = await HerdrIntegrationService.shared.configureForTimeMd(enabled: true, startDaemon: false)
                    guard configuration.succeeded else {
                        herdrStatusMessage = "Herdr setup needs attention: \(configuration.output)"
                        await refreshHerdrTelemetryStatus()
                        return
                    }
                    didEnsureHerdrPluginConfig = true
                }
                _ = await HerdrIntegrationService.shared.emitSnapshot()
            }
            let result = try await HerdrTelemetryIngestor.shared.importNewEvents()
            if result.insertedEvents > 0 {
                herdrStatusMessage = "Auto-synced \(result.insertedEvents) new events (\(result.insertedFocusIntervals) focus intervals, \(result.insertedTraceSummaries) trace summaries)."
            } else if result.readLines == 0 {
                herdrStatusMessage = "Waiting for the first completed Herdr focus interval. Switch Herdr panes or keep the bridge daemon running for continuous collection."
            } else {
                herdrStatusMessage = "Up to date · no new Herdr focus intervals."
            }
        } catch {
            herdrStatusMessage = "Import failed: \(error.localizedDescription)"
        }
        await refreshHerdrTelemetryStatus()
    }

    @MainActor
    private func setupHerdrPlugin() async {
        guard herdrIntegrationEnabled else { return }
        isSettingUpHerdrPlugin = true
        defer { isSettingUpHerdrPlugin = false }

        let result = await HerdrIntegrationService.shared.setupPlugin()
        herdrStatusMessage = result.succeeded ? "Herdr plugin setup complete. \(result.output)" : "Herdr plugin setup failed: \(result.output)"
        await refreshHerdrTelemetryStatus()
    }

    @MainActor
    private func openHerdrDaemonPane() async {
        guard herdrIntegrationEnabled else { return }
        isOpeningHerdrDaemon = true
        defer { isOpeningHerdrDaemon = false }

        let result = await HerdrIntegrationService.shared.openDaemonPane()
        herdrStatusMessage = result.succeeded ? "Herdr daemon pane opened. \(result.output)" : "Could not open Herdr daemon pane: \(result.output)"
        await refreshHerdrTelemetryStatus()
    }

    private func herdrLastImportText(_ status: HerdrTelemetryStatus) -> String {
        guard let date = status.lastImportDate else { return "Never" }
        return "\(status.lastImportCount) new events · \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    private func byteCountString(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func durationString(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(total)s"
    }

    private func shortRepoPath(_ path: String) -> String {
        let home = realHomeDirectory().path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return URL(fileURLWithPath: path).lastPathComponent.isEmpty ? path : URL(fileURLWithPath: path).lastPathComponent
    }

    private func settingsBlock(number: Int, title: String, body: LocalizedStringKey, footnote: LocalizedStringKey?) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(number, title))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text(body)
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                if let footnote {
                    Text(footnote)
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Usage Source Picker Toolbar

private struct UsageSourcePickerToolbar: View {
    let filters: GlobalFilterStore

    var body: some View {
        Menu {
            ForEach(UsageSource.allCases) { source in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        filters.toggleUsageSource(source)
                    }
                } label: {
                    Label(
                        source.displayName,
                        systemImage: filters.selectedUsageSources.contains(source)
                            ? "checkmark.circle.fill"
                            : "circle"
                    )
                }
                .disabled(filters.selectedUsageSources.count == 1 && filters.selectedUsageSources.contains(source))
            }

            Divider()

            Button("Select All Sources") {
                filters.selectAllUsageSources()
            }
            .disabled(filters.selectedUsageSources == UsageSource.all)
        } label: {
            Label(sourceSummary, systemImage: sourceIcon)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(BrutalTheme.surface.opacity(0.5))
                )
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Filter analytics by Mac, Web, or iOS source")
    }

    private var sourceSummary: String {
        if filters.selectedUsageSources == UsageSource.all { return "All Sources" }
        return UsageSource.allCases
            .filter { filters.selectedUsageSources.contains($0) }
            .map(\.displayName)
            .joined(separator: " + ")
    }

    private var sourceIcon: String {
        guard filters.selectedUsageSources.count == 1,
              let source = filters.selectedUsageSources.first else {
            return "square.stack.3d.up"
        }
        return source.systemImage
    }
}

// MARK: - Granularity Picker Toolbar

private struct GranularityPickerToolbar: View {
    let filters: GlobalFilterStore

    private let toolbarHeight: CGFloat = 36
    private let dateNavigatorHeight: CGFloat = 30
    private let dateLabelWidth: CGFloat = 112

    var body: some View {
        HStack(spacing: 12) {
            dateNavigator

            Divider()
                .frame(height: 20)

            granularityPicker
        }
        .frame(height: toolbarHeight)
        .fixedSize(horizontal: true, vertical: true)
    }

    private var dateNavigator: some View {
        HStack(spacing: 4) {
            // Previous period
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    filters.stepBackward()
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("Previous \(filters.granularity.title)")

            // Period label / Today button
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    filters.goToToday()
                }
            } label: {
                Text(LocalizedStringKey(filters.periodLabel))
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(filters.isCurrentPeriod ? BrutalTheme.textPrimary : BrutalTheme.accent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: dateLabelWidth, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(filters.isCurrentPeriod ? "Viewing latest period" : "Jump to latest period")

            // Next period
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    filters.stepForward()
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(filters.isCurrentPeriod ? BrutalTheme.textTertiary.opacity(0.5) : BrutalTheme.textSecondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(filters.isCurrentPeriod)
            .help(filters.isCurrentPeriod ? "Already at latest period" : "Next \(filters.granularity.title)")
        }
        .padding(.horizontal, 8)
        .frame(height: dateNavigatorHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(BrutalTheme.surface.opacity(0.5))
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var granularityPicker: some View {
        HStack(spacing: 12) {
            ForEach(TimeGranularity.allCases) { granularity in
                let isActive = filters.granularity == granularity

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        filters.granularity = granularity
                    }
                } label: {
                    Text(granularity.title)
                        .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                        .foregroundColor(isActive ? BrutalTheme.textPrimary : BrutalTheme.textTertiary)
                        .lineLimit(1)
                        .frame(minWidth: 42, minHeight: 24)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
