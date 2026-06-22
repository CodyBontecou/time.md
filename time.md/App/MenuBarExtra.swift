import Combine
import SwiftUI

#if os(macOS)
/// Menu bar extra showing today's screen time at a glance
struct TimeMdMenuBarExtra: View {
    @Environment(\.appEnvironment) private var appEnvironment
    @Environment(\.openWindow) private var openWindow
    @State private var todayTotal: TimeInterval = 0
    @State private var topApps: [AppUsageSummary] = []
    @State private var activeBlocks: [ActiveBlock] = []
    @State private var sharedPauseState: TimeMdSharedPauseState?
    @State private var isLoading = true
    @State private var hasRequestedInitialLoad = false

    private let refreshTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header with today's total
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "clock.fill")
                        .foregroundStyle(.tint)
                    
                    Text("Today")
                        .font(.headline)
                    
                    Spacer()
                    
                    Text(formatDuration(todayTotal))
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .monospacedDigit()
                }
            }
            .padding(.bottom, 4)
            
            Divider()

            if !activeBlocks.isEmpty {
                Text("Active Blocks")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(activeBlocks.prefix(3), id: \.state.target) { block in
                    HStack(spacing: 8) {
                        Image(systemName: block.state.target.type == .domain ? "globe" : "shield.fill")
                            .foregroundStyle(.orange)
                        Text(block.state.target.displayName ?? block.state.target.value)
                            .lineLimit(1)
                        Spacer()
                        Text(formatDuration(block.remainingSeconds))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.orange)
                    }
                    .font(.callout)
                }

                Divider()
            }
            
            // Top apps
            if topApps.isEmpty && !isLoading {
                Text("No screen time recorded yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if isLoading {
                ProgressView()
                    .scaleEffect(0.7)
            } else {
                Text("Top Apps")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                ForEach(topApps) { app in
                    HStack(spacing: 8) {
                        AppIconView(bundleID: app.appName, size: 18)

                        Text(AppNameDisplay.displayName(for: app.appName, mode: .short))
                            .lineLimit(1)

                        Spacer()

                        Text(formatDuration(app.totalSeconds))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }
            
            Divider()

            if let pauseText = vNextPauseText {
                Label(pauseText, systemImage: "pause.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)

                Button {
                    resumeVNextTracking()
                } label: {
                    Label("Resume vNext Tracking", systemImage: "play.circle.fill")
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    pauseVNextTracking()
                } label: {
                    Label("Pause vNext Tracking 30m", systemImage: "pause.circle")
                }
                .buttonStyle(.plain)
            }

            Divider()
            
            // Actions
            Button {
                openMainWindow()
            } label: {
                Label("Open time.md", systemImage: "macwindow")
            }
            .buttonStyle(.plain)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Label("Quit", systemImage: "power")
            }
            .buttonStyle(.plain)
        }
        .padding()
        .frame(width: 220)
        .task {
            guard !hasRequestedInitialLoad else { return }
            hasRequestedInitialLoad = true
            PerformanceTrace.event("TimeMdMenuBarExtra initial task scheduled")
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            await loadData(reason: "initial")
        }
        .onReceive(refreshTimer) { _ in
            Task {
                await loadData(reason: "timer")
            }
        }
    }
    
    private func loadData(reason: String) async {
        let trace = PerformanceTrace.begin("TimeMdMenuBarExtra.loadData", metadata: "reason=\(reason)")
        isLoading = true
        defer {
            isLoading = false
            PerformanceTrace.end("TimeMdMenuBarExtra.loadData", startedAt: trace, metadata: "reason=\(reason)")
        }

        do {
            // Fetch today's summary
            let summary = try await appEnvironment.dataService.fetchTodaySummary()
            todayTotal = summary.todayTotalSeconds
            
            // Fetch top apps for today
            let calendar = Calendar.current
            let startOfDay = calendar.startOfDay(for: Date())
            let filters = FilterSnapshot(
                startDate: startOfDay,
                endDate: Date(),
                granularity: .day,
                selectedApps: [],
                selectedCategories: [],
                selectedHeatmapCells: [],
                timeOfDayRanges: [],
                weekdayFilter: [],
                minDurationSeconds: nil,
                maxDurationSeconds: nil
            )
            
            topApps = try await appEnvironment.dataService.fetchTopApps(filters: filters, limit: 5)
            AppIconProvider.shared.preload(bundleIDs: topApps.map(\.appName), size: 18, limit: 5)
            activeBlocks = (try? BlockPolicyEngine().activeBlocks()) ?? []
            sharedPauseState = TimeMdPauseStateStore.load()
        } catch {
            print("[MenuBar] Failed to load data: \(error)")
        }
    }
    
    private var vNextPauseText: String? {
        guard let state = sharedPauseState, state.isCurrentlyPaused() else { return nil }
        if let remaining = state.remainingSeconds() {
            return "vNext paused — \(max(1, Int(ceil(remaining / 60))))m left"
        }
        return "vNext paused"
    }

    private func pauseVNextTracking() {
        do {
            sharedPauseState = try TimeMdPauseStateStore.pause(reason: .manual, duration: 30 * 60, source: .app, note: "Paused from menu bar.")
            Task { await TimeMdVNextService.shared.pause(reason: .manual, duration: 30 * 60) }
        } catch {
            print("[MenuBar] Failed to pause vNext tracking: \(error)")
        }
    }

    private func resumeVNextTracking() {
        do {
            sharedPauseState = try TimeMdPauseStateStore.resume(source: .app, note: "Resumed from menu bar.")
            Task { await TimeMdVNextService.shared.resume() }
        } catch {
            print("[MenuBar] Failed to resume vNext tracking: \(error)")
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60

        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        return "\(minutes)m"
    }

    private func openMainWindow() {
        // Honor the user's visibility mode — don't force a Dock icon on if
        // they've chosen `.menuBarOnly` or `.hidden`. The window can still
        // be focused under `.accessory` policy.
        AppVisibilityMode.current.apply()

        NSApplication.shared.activate(ignoringOtherApps: true)

        if let window = NSApplication.shared.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
    }
}

// MARK: - Menu Bar Style

/// Controls what the menu bar item displays.
enum MenuBarStyle: String, CaseIterable, Identifiable {
    case clockAndTime
    case clockOnly
    case timeOnly

    var id: String { rawValue }

    static let storageKey = "menuBarStyle"

    var title: String {
        switch self {
        case .clockAndTime: return "Clock + Time"
        case .clockOnly: return "Clock Only"
        case .timeOnly: return "Time Only"
        }
    }

    var summary: String {
        switch self {
        case .clockAndTime: return "Clock icon and today's accumulated time"
        case .clockOnly: return "Just the clock icon"
        case .timeOnly: return "Just today's accumulated time"
        }
    }

    var systemImage: String {
        switch self {
        case .clockAndTime: return "clock.badge"
        case .clockOnly: return "clock.fill"
        case .timeOnly: return "textformat.123"
        }
    }

    var showsIcon: Bool {
        self == .clockAndTime || self == .clockOnly
    }

    var showsTime: Bool {
        self == .clockAndTime || self == .timeOnly
    }
}

// MARK: - Menu Bar Label

struct MenuBarLabel: View {
    @Environment(\.appEnvironment) private var appEnvironment
    @AppStorage(MenuBarStyle.storageKey) private var menuBarStyleRaw: String = MenuBarStyle.clockAndTime.rawValue
    @State private var todayTotal: TimeInterval = 0

    private let refreshTimer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var style: MenuBarStyle {
        MenuBarStyle(rawValue: menuBarStyleRaw) ?? .clockAndTime
    }

    var body: some View {
        HStack(spacing: 4) {
            if style.showsIcon {
                Image(systemName: "clock.fill")
            }
            if style.showsTime {
                Text(formatCompact(todayTotal))
                    .monospacedDigit()
            }
        }
        .task(id: style.rawValue) {
            guard style.showsTime else { return }
            PerformanceTrace.event("MenuBarLabel initial total task scheduled")
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            await loadTotal(reason: "initial")
        }
        .onReceive(refreshTimer) { _ in
            guard style.showsTime else { return }
            Task {
                await loadTotal(reason: "timer")
            }
        }
    }

    private func loadTotal(reason: String) async {
        let trace = PerformanceTrace.begin("MenuBarLabel.loadTotal", metadata: "reason=\(reason)")
        defer {
            PerformanceTrace.end("MenuBarLabel.loadTotal", startedAt: trace, metadata: "reason=\(reason)")
        }

        do {
            let summary = try await appEnvironment.dataService.fetchTodaySummary()
            todayTotal = summary.todayTotalSeconds
        } catch {
            print("[MenuBar] Failed to load total: \(error)")
        }
    }

    private func formatCompact(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds) / 3600
        let minutes = (Int(seconds) % 3600) / 60

        if hours > 0 {
            return "\(hours):\(String(format: "%02d", minutes))"
        }
        return "\(minutes)m"
    }
}

#Preview("Menu Bar Content") {
    TimeMdMenuBarExtra()
        .environment(\.appEnvironment, .live)
        .frame(width: 220)
}
#endif
