import AppKit
import Observation
import SwiftUI

struct RootSplitView: View {
    let filters: GlobalFilterStore
    @Bindable var navigation: NavigationCoordinator
    @AppStorage(InputEventTracker.enabledKey) private var inputTrackingEnabled: Bool = false

    private var visibleDestinations: [NavigationDestination] {
        NavigationDestination.allCases.filter {
            $0 != .input || inputTrackingEnabled
        }
    }

    var body: some View {
        ZStack {
            NavigationSplitView(columnVisibility: $navigation.sidebarVisibility) {
                List(selection: $navigation.selectedDestination) {
                    ForEach(NavigationSection.visibleSections) { section in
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
                    Group {
                        switch navigation.selectedDestination ?? .overview {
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
                        case .reports:
                            tracedDestination(.reports) { TimingReportsView(filters: filters) }
                        case .export:
                            tracedDestination(.export) { ExportsView(filters: filters) }
                        case .settings:
                            tracedDestination(.settings) { SettingsScaffoldView(filters: filters) }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .onChange(of: filters.granularity) { _, newValue in
                    PerformanceTrace.event("RootSplitView granularity changed: \(newValue.rawValue)")
                    filters.adjustDateRange(for: newValue)
                }
                .onChange(of: navigation.selectedDestination) { _, newValue in
                    PerformanceTrace.event("RootSplitView selected destination: \(newValue?.rawValue ?? "nil")")
                }
            }
            .toolbar(removing: .sidebarToggle)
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
                ToolbarItem(placement: .primaryAction) {
                    GranularityPickerToolbar(filters: filters)
                }
            }

        }
    }

    @ViewBuilder
    private func tracedDestination<Content: View>(
        _ destination: NavigationDestination,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .onAppear {
                PerformanceTrace.event("Destination appear: \(destination.rawValue)")
            }
            .onDisappear {
                PerformanceTrace.event("Destination disappear: \(destination.rawValue)")
            }
    }

}

// MARK: - Settings

private struct SettingsScaffoldView: View {
    let filters: GlobalFilterStore
    @AppStorage("appNameDisplayMode") private var appNameDisplayModeRaw: String = AppNameDisplayMode.short.rawValue
    @AppStorage("insightTickerAutoScroll") private var insightTickerAutoScroll: Bool = true
    @AppStorage(AppVisibilityMode.storageKey) private var visibilityModeRaw: String = AppVisibilityMode.dockAndMenuBar.rawValue
    @AppStorage(MenuBarStyle.storageKey) private var menuBarStyleRaw: String = MenuBarStyle.clockAndTime.rawValue
    @AppStorage(MCPIntegrationService.serverEnabledDefaultsKey) private var mcpServerEnabled: Bool = true

    private var visibilityMode: AppVisibilityMode {
        AppVisibilityMode(rawValue: visibilityModeRaw) ?? .dockAndMenuBar
    }

    private var menuBarStyle: MenuBarStyle {
        MenuBarStyle(rawValue: menuBarStyleRaw) ?? .clockAndTime
    }

    @State private var browserSettings = BrowserSettingsStore.shared
    @State private var webHistoryArchiveDeleteConfirmation = false
    @State private var webHistoryArchiveStatus: String?
    @State private var isDeletingWebHistoryArchive = false
    @State private var mcpStatuses: [MCPIntegrationService.Agent: MCPIntegrationService.Status] = [:]
    @State private var mcpSnippetCopied: Bool = false
    @State private var mcpAvailableTools: [MCPIntegrationService.ToolInfo] = []
    @State private var mcpDisabledTools: Set<String> = []
    @State private var mcpToolsExpanded: Bool = false
    @State private var cliInstallStatus: CLIIntegrationService.InstallStatus = .notInstalled
    @State private var cliStatusMessage: String?
    @State private var cliPathSnippetCopied: Bool = false
    @State private var agentStatusSnapshot = TimeMdAgentIntegrationService.StatusSnapshot(status: .notInstalled, plistPath: nil, databasePath: nil)
    @State private var agentStatusMessage: String?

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
            HStack(spacing: 12) {
                Image(systemName: mode.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isSelected ? .white : BrutalTheme.textSecondary)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelected ? .white : BrutalTheme.textPrimary)
                    Text(mode.summary)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(isSelected ? Color.white.opacity(0.85) : BrutalTheme.textTertiary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 12)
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
            HStack(spacing: 12) {
                Image(systemName: style.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isSelected ? .white : BrutalTheme.textSecondary)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(style.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelected ? .white : BrutalTheme.textPrimary)
                    Text(style.summary)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(isSelected ? Color.white.opacity(0.85) : BrutalTheme.textTertiary)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 12)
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

    var body: some View {
        let _ = filters

        ScrollView {
            VStack(alignment: .leading, spacing: BrutalTheme.sectionSpacing) {
                Text("Settings")
                    .font(.system(size: 26, weight: .bold, design: .default))
                    .foregroundColor(BrutalTheme.textPrimary)

                // ─── App Name Display ───
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(BrutalTheme.sectionLabel(1, "APP NAME DISPLAY"))
                            .font(BrutalTheme.headingFont)
                            .foregroundColor(BrutalTheme.textSecondary)
                            .tracking(1.5)

                        Text("Choose how app names appear throughout time.md.")
                            .font(BrutalTheme.bodyMono)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .lineSpacing(3)

                        HStack(spacing: 8) {
                            ForEach(AppNameDisplayMode.allCases) { mode in
                                let isSelected = displayMode == mode
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        appNameDisplayModeRaw = mode.rawValue
                                    }
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(mode.title)
                                            .font(BrutalTheme.captionMono)
                                            .tracking(1)
                                        Text("e.g. \(mode.description)")
                                            .font(.system(size: 9, weight: .regular, design: .monospaced))
                                            .opacity(isSelected ? 0.85 : 0.7)
                                    }
                                    .foregroundColor(isSelected ? .white : BrutalTheme.textSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(isSelected ? BrutalTheme.accent : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: 420)

                        Text("Short name extracts the last component of a bundle identifier (com.apple.Safari → Safari).")
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // ─── Insight Ticker ───
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(BrutalTheme.sectionLabel(2, "INSIGHT TICKER"))
                            .font(BrutalTheme.headingFont)
                            .foregroundColor(BrutalTheme.textSecondary)
                            .tracking(1.5)

                        Text("Control how the insight bar scrolls on the Overview screen.")
                            .font(BrutalTheme.bodyMono)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .lineSpacing(3)

                        HStack(spacing: 16) {
                            Toggle(isOn: $insightTickerAutoScroll) {
                                HStack(spacing: 8) {
                                    Image(systemName: insightTickerAutoScroll ? "play.fill" : "hand.draw.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(insightTickerAutoScroll ? .green : .orange)
                                    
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
                            .tint(.green)
                            
                            Spacer()
                        }

                        Text("When auto-scroll is enabled, hover over the ticker to pause it.")
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // ─── Visibility ───
                GlassCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(BrutalTheme.sectionLabel(3, "VISIBILITY"))
                            .font(BrutalTheme.headingFont)
                            .foregroundColor(BrutalTheme.textSecondary)
                            .tracking(1.5)

                        Text("Choose where time.md appears. macOS controls the Dock icon and Cmd-Tab entry together.")
                            .font(BrutalTheme.bodyMono)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .lineSpacing(3)

                        VStack(spacing: 8) {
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

                // ─── Menu Bar ───
                if visibilityMode.showsMenuBar {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(BrutalTheme.sectionLabel(4, "MENU BAR"))
                                .font(BrutalTheme.headingFont)
                                .foregroundColor(BrutalTheme.textSecondary)
                                .tracking(1.5)

                            Text("Choose what appears in the menu bar.")
                                .font(BrutalTheme.bodyMono)
                                .foregroundColor(BrutalTheme.textPrimary)
                                .lineSpacing(3)

                            VStack(spacing: 8) {
                                ForEach(MenuBarStyle.allCases) { style in
                                    menuBarStyleRow(style)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                // ─── Web Browsers ───
                browserSettingsSection

                settingsBlock(
                    number: 6,
                    title: "DATA SOURCE",
                    body: "Screen time is automatically saved to ~/Library/Application Support/time.md/screentime.db",
                    footnote: "A readable JSON snapshot is also kept at ~/Library/Application Support/time.md/screen-time-snapshot.json. The Export screen maintains screen-time-auto in your chosen CSV/JSON/Markdown/Obsidian format."
                )

                settingsBlock(
                    number: 7,
                    title: "CATEGORY MAPPING",
                    body: "Mappings are edited from the Apps & Categories view. Single source of truth — no conflicting state.",
                    footnote: nil
                )

                settingsBlock(
                    number: 8,
                    title: "PRIVACY",
                    body: "time.md is local-first. Your raw screen time, browser history, input tracking, and exports never leave this Mac.",
                    footnote: "Trial and license checks send only entitlement data, app version, and a random device ID. They never include Screen Time records."
                )

                // ─── License ───
                LicenseSettingsSection()

                // ─── Input Tracking (opt-in keystrokes + cursor) ───
                InputTrackingSettingsSection()

                // ─── vNext shared local telemetry config ───
                VNextTrackingSettingsSection()

                // ─── Background Agent ───
                backgroundAgentSection

                // ─── CLI Access ───
                cliIntegrationSection

                // ─── MCP Integration ───
                mcpIntegrationSection

                // Device info
                deviceInfoSection
            }
        }
        .scrollClipDisabled()
        .scrollIndicators(.never)
        .alert("Delete persisted web history?", isPresented: $webHistoryArchiveDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                Task { await deletePersistedWebHistoryArchive() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes only time.md's local web history archive. It does not change any browser's own history.")
        }
    }
    
    // MARK: - Browser Settings Section
    
    private var browserSettingsSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(5, "WEB BROWSERS"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)
                
                Text("Choose which browsers to include in Web History tracking. Only installed browsers can be enabled.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)
                
                // Browser toggles grid
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ], spacing: 10) {
                    ForEach(browserSettings.allBrowsersStatus(), id: \.browser) { status in
                        browserToggleRow(
                            browser: status.browser,
                            isInstalled: status.isInstalled,
                            isEnabled: status.isEnabled
                        )
                    }
                }
                .frame(maxWidth: 500)
                
                // Summary of enabled browsers
                let enabledCount = browserSettings.allBrowsersStatus().filter { $0.isInstalled && $0.isEnabled }.count
                let installedCount = browserSettings.allBrowsersStatus().filter { $0.isInstalled }.count
                
                HStack(spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundColor(BrutalTheme.textTertiary)
                    
                    Text("\(enabledCount) of \(installedCount) installed browser\(installedCount == 1 ? "" : "s") enabled for tracking")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                }
                .padding(.top, 4)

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
                            set: { browserSettings.setWebHistoryPersistenceEnabled($0) }
                        ))
                        .toggleStyle(.switch)
                        .tint(.green)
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

                    Text("Stored only at ~/Library/Application Support/time.md/screentime.db. Disable this any time to stop future snapshots; use Delete to remove the archive.")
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
                    .foregroundColor(isInstalled ? (isEnabled ? .green : .orange) : BrutalTheme.textTertiary)
            }
            
            Spacer()
            
            // Toggle
            if isInstalled {
                Toggle("", isOn: Binding(
                    get: { browserSettings.isEnabled(browser) },
                    set: { browserSettings.setEnabled(browser, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .tint(.green)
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
    
    // MARK: - Background Agent Section

    private var backgroundAgentSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(10, "BACKGROUND AGENT"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Install the headless vNext tracker so app, browser, keyboard, and cursor collectors can keep writing to the local SQLite event stream after the dashboard quits.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                backgroundAgentStatusRow

                if let plistPath = agentStatusSnapshot.plistPath {
                    Text(verbatim: plistPath)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            refreshAgentStatus()
        }
    }

    private var backgroundAgentStatusRow: some View {
        HStack(spacing: 12) {
            Image(systemName: agentStatusIcon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(agentStatusColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("timemd-agent")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text(agentStatusText)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(agentStatusColor)
                    .lineLimit(2)
                    .truncationMode(.middle)

                if let agentHeartbeatText {
                    Text(agentHeartbeatText)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }

                if let agentStatusMessage {
                    Text(agentStatusMessage)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                switch agentStatusSnapshot.status {
                case .running:
                    Button("Reload config") { reloadAgentConfiguration() }
                        .buttonStyle(.bordered)
                    Button("Stop") { stopAgent() }
                        .buttonStyle(.bordered)
                    Button("Uninstall") { uninstallAgent() }
                        .buttonStyle(.bordered)
                case .installedStopped:
                    Button("Uninstall") { uninstallAgent() }
                        .buttonStyle(.bordered)
                    Button("Start") { startAgent() }
                        .buttonStyle(.borderedProminent)
                case .notInstalled, .unknown(_):
                    Button("Install") { installAgent() }
                        .buttonStyle(.borderedProminent)
                case .missingBinary:
                    Button("Install") {}
                        .buttonStyle(.borderedProminent)
                        .disabled(true)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.surface.opacity(0.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(agentStatusColor.opacity(0.35), lineWidth: 1)
                )
        )
    }

    private var agentStatusIcon: String {
        switch agentStatusSnapshot.status {
        case .running: return "checkmark.circle.fill"
        case .installedStopped: return "pause.circle.fill"
        case .notInstalled: return "powerplug"
        case .missingBinary, .unknown: return "exclamationmark.triangle.fill"
        }
    }

    private var agentStatusColor: Color {
        switch agentStatusSnapshot.status {
        case .running: return .green
        case .installedStopped, .notInstalled: return .orange
        case .missingBinary, .unknown: return .red
        }
    }

    private var agentStatusText: String {
        switch agentStatusSnapshot.status {
        case .running:
            return "Running · continuous local tracking is active"
        case .installedStopped:
            return "Installed · LaunchAgent is currently stopped"
        case .notInstalled:
            return "Not installed · dashboard-hosted vNext tracking only"
        case .missingBinary:
            return "Bundled timemd-agent binary missing"
        case .unknown(let message):
            return "Unknown · \(message)"
        }
    }

    private var agentHeartbeatText: String? {
        guard let heartbeat = agentStatusSnapshot.heartbeat, heartbeat.present else { return nil }
        let freshness = heartbeat.fresh && heartbeat.processAlive ? "healthy" : "stale"
        let state = heartbeat.state ?? "unknown"
        let pid = heartbeat.pid.map { "pid \($0)" } ?? "pid unknown"
        if let age = heartbeat.ageSeconds {
            return "Heartbeat \(freshness) · \(state) · \(pid) · \(Int(age))s ago"
        }
        return "Heartbeat \(freshness) · \(state) · \(pid)"
    }

    private func refreshAgentStatus() {
        agentStatusSnapshot = TimeMdAgentIntegrationService.shared.status()
    }

    private func installAgent() {
        do {
            try TimeMdAgentIntegrationService.shared.install()
            agentStatusMessage = "Installed LaunchAgent."
        } catch {
            agentStatusMessage = error.localizedDescription
        }
        refreshAgentStatus()
    }

    private func uninstallAgent() {
        do {
            try TimeMdAgentIntegrationService.shared.uninstall()
            agentStatusMessage = "Removed LaunchAgent."
        } catch {
            agentStatusMessage = error.localizedDescription
        }
        refreshAgentStatus()
    }

    private func startAgent() {
        do {
            try TimeMdAgentIntegrationService.shared.start()
            agentStatusMessage = "Started LaunchAgent."
        } catch {
            agentStatusMessage = error.localizedDescription
        }
        refreshAgentStatus()
    }

    private func stopAgent() {
        do {
            try TimeMdAgentIntegrationService.shared.stop()
            agentStatusMessage = "Stopped LaunchAgent."
        } catch {
            agentStatusMessage = error.localizedDescription
        }
        refreshAgentStatus()
    }

    private func reloadAgentConfiguration() {
        do {
            try TimeMdAgentIntegrationService.shared.reloadConfiguration()
            agentStatusMessage = "Requested agent config reload."
        } catch {
            agentStatusMessage = error.localizedDescription
        }
        refreshAgentStatus()
    }

    // MARK: - CLI Integration Section

    private var cliIntegrationSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(11, "CLI ACCESS"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Install the bundled time.md command line tool so Terminal, scripts, and non-MCP agents can query your local screen-time database directly.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                cliInstallRow

                if !CLIIntegrationService.shared.isInstallDirectoryOnPATH {
                    cliPathWarningRow
                }

                cliExampleBlock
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
                .foregroundColor(.orange)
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
                .fill(Color.orange.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.orange.opacity(0.25), lineWidth: 1)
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

    private var cliIsInstalled: Bool {
        switch cliInstallStatus {
        case .installed, .partial:
            return true
        case .missingBinary, .notInstalled, .conflict:
            return false
        }
    }

    private var cliStatusIcon: String {
        switch cliInstallStatus {
        case .installed: return "checkmark.circle.fill"
        case .partial: return "exclamationmark.circle.fill"
        case .conflict, .missingBinary: return "exclamationmark.triangle.fill"
        case .notInstalled: return "terminal"
        }
    }

    private var cliStatusColor: Color {
        switch cliInstallStatus {
        case .installed: return .green
        case .partial, .notInstalled: return .orange
        case .conflict, .missingBinary: return .red
        }
    }

    private var cliStatusText: String {
        switch cliInstallStatus {
        case .installed:
            return "Installed · `timemd` and `timemd-mcp` point to ~/.local/bin"
        case .partial(let installedCommands):
            return "Partially installed · found \(installedCommands.joined(separator: ", "))"
        case .notInstalled:
            return "Not installed · will create ~/.local/bin/timemd"
        case .missingBinary:
            return "Bundled timemd-mcp binary missing"
        case .conflict(let path):
            return "Conflict at \(path)"
        }
    }

    private func refreshCLIStatus() {
        cliInstallStatus = CLIIntegrationService.shared.status()
    }

    private func installCLI() {
        do {
            try CLIIntegrationService.shared.install()
            cliStatusMessage = "Installed at \(CLIIntegrationService.shared.primaryCommandPath.path)"
        } catch {
            cliStatusMessage = error.localizedDescription
        }
        refreshCLIStatus()
    }

    private func uninstallCLI() {
        do {
            try CLIIntegrationService.shared.uninstall()
            cliStatusMessage = "Removed timemd and timemd-mcp from ~/.local/bin."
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

    // MARK: - MCP Integration Section

    private var mcpIntegrationSection: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(12, "MCP INTEGRATION"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)

                Text("Expose your time.md data to any MCP-compatible coding agent. The bundled timemd-mcp server speaks standard MCP, so you can query your screen time data through natural conversation without exporting files.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineSpacing(3)

                if MCPIntegrationService.shared.bundledBinaryPath == nil {
                    mcpMissingBinaryRow
                } else {
                    mcpServerToggleRow
                    mcpQuickInstallRows
                    mcpToolPickerSection
                    mcpBinaryPathRow
                    mcpManualConfigBlock
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            refreshMCPStatuses()
            mcpServerEnabled = MCPIntegrationService.shared.isServerEnabled()
            MCPIntegrationService.shared.syncRuntimeSettings()
            mcpAvailableTools = MCPIntegrationService.shared.availableTools()
            mcpDisabledTools = MCPIntegrationService.shared.disabledTools()
        }
    }

    private var mcpServerToggleRow: some View {
        HStack(spacing: 12) {
            Image(systemName: mcpServerEnabled ? "power.circle.fill" : "power.circle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(mcpServerEnabled ? .green : .orange)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("MCP server")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                Text(mcpServerEnabled ? "On · registered agents can query local time.md data" : "Off · new MCP requests return no tools and skip data access")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(mcpServerEnabled ? .green : .orange)
                    .lineLimit(2)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { mcpServerEnabled },
                set: { newValue in
                    mcpServerEnabled = newValue
                    let updates = MCPIntegrationService.shared.setServerEnabled(newValue)
                    for (agent, status) in updates {
                        mcpStatuses[agent] = status
                    }
                }
            ))
            .toggleStyle(.switch)
            .tint(.green)
            .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.surface.opacity(0.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(mcpServerEnabled ? BrutalTheme.accent.opacity(0.3) : Color.orange.opacity(0.35), lineWidth: 1)
                )
        )
    }

    // MARK: - MCP tool picker

    private var mcpToolPickerSection: some View {
        let total = mcpAvailableTools.count
        let enabled = total - mcpDisabledTools.intersection(mcpAvailableTools.map(\.name)).count

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    mcpToolsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(BrutalTheme.textSecondary)
                        .rotationEffect(.degrees(mcpToolsExpanded ? 90 : 0))

                    Text("TOOLS")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundColor(BrutalTheme.textTertiary)

                    Text("\(enabled) of \(total) enabled")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)

            if mcpToolsExpanded {
                mcpToolPickerControls
                mcpToolPickerList
            }
        }
    }

    private var mcpToolPickerControls: some View {
        HStack(spacing: 8) {
            Button {
                applyDisabledTools([])
            } label: {
                Text("All on")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(BrutalTheme.surface.opacity(0.6))
                    )
            }
            .buttonStyle(.plain)

            Button {
                applyDisabledTools(Set(mcpAvailableTools.map(\.name)))
            } label: {
                Text("All off")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(BrutalTheme.surface.opacity(0.6))
                    )
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.bottom, 4)
    }

    private var mcpToolPickerList: some View {
        VStack(spacing: 4) {
            ForEach(mcpAvailableTools) { tool in
                mcpToolRow(tool)
            }
        }
    }

    private func mcpToolRow(_ tool: MCPIntegrationService.ToolInfo) -> some View {
        let isEnabled = !mcpDisabledTools.contains(tool.name)
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tool.name)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(isEnabled ? BrutalTheme.textPrimary : BrutalTheme.textTertiary)

                Text(tool.description)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("", isOn: Binding(
                get: { isEnabled },
                set: { newValue in
                    var next = mcpDisabledTools
                    if newValue {
                        next.remove(tool.name)
                    } else {
                        next.insert(tool.name)
                    }
                    applyDisabledTools(next)
                }
            ))
            .toggleStyle(.switch)
            .tint(.green)
            .labelsHidden()
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(BrutalTheme.surface.opacity(isEnabled ? 0.5 : 0.2))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(BrutalTheme.border.opacity(0.25), lineWidth: 1)
                )
        )
    }

    private func applyDisabledTools(_ next: Set<String>) {
        mcpDisabledTools = next
        let updates = MCPIntegrationService.shared.setDisabledTools(next)
        for (agent, status) in updates {
            mcpStatuses[agent] = status
        }
    }

    private var mcpQuickInstallRows: some View {
        VStack(spacing: 6) {
            Text("QUICK INSTALL")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .tracking(1.5)
                .foregroundColor(BrutalTheme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)

            ForEach(MCPIntegrationService.Agent.allCases) { agent in
                mcpAgentRow(agent)
            }
        }
    }

    private func mcpAgentRow(_ agent: MCPIntegrationService.Agent) -> some View {
        let status = mcpStatuses[agent] ?? .inactive
        let isRegistered: Bool = {
            if case .registered = status { return true }
            return false
        }()

        let registeredColor: Color = mcpServerEnabled ? .green : .orange

        return HStack(spacing: 12) {
            Image(systemName: isRegistered ? "terminal.fill" : "terminal")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(isRegistered ? registeredColor : BrutalTheme.textTertiary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(agent.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)

                mcpAgentStatusLabel(agent: agent, status: status)
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { isRegistered },
                set: { newValue in
                    if newValue {
                        mcpStatuses[agent] = MCPIntegrationService.shared.register(agent: agent)
                    } else {
                        mcpStatuses[agent] = MCPIntegrationService.shared.unregister(agent: agent)
                    }
                }
            ))
            .toggleStyle(.switch)
            .tint(.green)
            .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(BrutalTheme.surface.opacity(0.5))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isRegistered ? registeredColor.opacity(0.35) : BrutalTheme.border.opacity(0.3), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func mcpAgentStatusLabel(
        agent: MCPIntegrationService.Agent,
        status: MCPIntegrationService.Status
    ) -> some View {
        switch status {
        case .registered:
            Text(mcpServerEnabled ? "Registered · \(agent.displayConfigPath)" : "Registered · server off")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(mcpServerEnabled ? .green : .orange)
                .lineLimit(1)
                .truncationMode(.middle)
        case .inactive:
            Text("Writes to \(agent.displayConfigPath)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        case .missingBinary:
            Text("timemd-mcp binary missing")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(.orange)
        case .error(let message):
            Text(verbatim: message)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(.red)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private var mcpBinaryPathRow: some View {
        if let path = MCPIntegrationService.shared.bundledBinaryPath {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                Text(verbatim: path)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var mcpManualConfigBlock: some View {
        if let snippet = MCPIntegrationService.shared.configSnippet() {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("MANUAL CONFIG")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .tracking(1.5)
                        .foregroundColor(BrutalTheme.textTertiary)

                    Spacer()

                    Button {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(snippet, forType: .string)
                        mcpSnippetCopied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            mcpSnippetCopied = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: mcpSnippetCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                            Text(mcpSnippetCopied ? "Copied" : "Copy")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        }
                        .foregroundColor(mcpSnippetCopied ? .green : BrutalTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(BrutalTheme.surface.opacity(0.6))
                        )
                    }
                    .buttonStyle(.plain)
                }

                Text("For agents we don't auto-install (Zed, Cline, Continue, Codex, etc.), paste this into their MCP config:")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)

                ScrollView(.horizontal, showsIndicators: false) {
                    Text(verbatim: snippet)
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .textSelection(.enabled)
                        .padding(10)
                }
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
    }

    private var mcpMissingBinaryRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            Text("Bundled timemd-mcp binary not found. Rebuild time.md to include it.")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(.orange)
        }
    }

    private func refreshMCPStatuses() {
        var next: [MCPIntegrationService.Agent: MCPIntegrationService.Status] = [:]
        for agent in MCPIntegrationService.Agent.allCases {
            next[agent] = MCPIntegrationService.shared.status(for: agent)
        }
        mcpStatuses = next
    }

    // MARK: - Device Info Section

    private var deviceInfoSection: some View {
        let device = DeviceInfo.current()
        
        return GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(BrutalTheme.sectionLabel(11, "THIS DEVICE"))
                    .font(BrutalTheme.headingFont)
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)
                
                HStack(spacing: 12) {
                    Image(systemName: device.platform.icon)
                        .font(.system(size: 24))
                        .foregroundColor(BrutalTheme.accent)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: device.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(BrutalTheme.textPrimary)
                        
                        Text("\(device.model) • \(device.platform.displayName) \(device.osVersion)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textSecondary)
                    }
                }
                
                Text("Device ID: \(device.id.prefix(8))...")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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

// MARK: - Granularity Picker Toolbar

private struct GranularityPickerToolbar: View {
    let filters: GlobalFilterStore

    var body: some View {
        HStack(spacing: 12) {
            // Time Navigation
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
                        .frame(minWidth: 100)
                }
                .buttonStyle(.plain)
                .help(filters.isCurrentPeriod ? "Viewing current period" : "Jump to today")
                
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
                .help(filters.isCurrentPeriod ? "Already at current period" : "Next \(filters.granularity.title)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(BrutalTheme.surface.opacity(0.5))
            )
            
            Divider()
                .frame(height: 20)
            
            // Granularity picker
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
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
