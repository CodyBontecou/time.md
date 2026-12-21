import Charts
import SwiftUI

struct HerdrTelemetryView: View {
    let filters: GlobalFilterStore

    @AppStorage(HerdrTelemetryIngestor.enabledKey) private var herdrTelemetryEnabled: Bool = false

    @State private var data: HerdrTelemetryDashboardData?
    @State private var status: HerdrTelemetryStatus?
    @State private var isLoading = true
    @State private var isSyncing = false
    @State private var didEnsureBridgeConfig = false
    @State private var loadError: Error?
    @State private var statusMessage: String?

    private var maxRepoSeconds: Double {
        data?.repoFocus.map(\.totalSeconds).max() ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection

                if isLoading && data == nil {
                    loadingProgressCard
                } else if let loadError {
                    DataLoadErrorView(error: loadError)
                } else if let data {
                    summaryCards(data)

                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 20) {
                            repoFocusCard(data)
                            dailyFocusCard(data)
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 20) {
                            connectionCard
                        }
                        .frame(width: 360)
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .onScreenTask(.herdr, id: taskID) {
            await autoRefreshLoop()
        }
    }

    private var taskID: String {
        [
            herdrTelemetryEnabled ? "enabled" : "disabled",
            filters.rangeLabel,
            filters.granularity.rawValue,
            String(filters.refreshToken)
        ].joined(separator: "|")
    }

    private var headerSection: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                headerTitleBlock
                    .frame(minWidth: 280, alignment: .leading)
                Spacer()
                headerActions
            }

            VStack(alignment: .leading, spacing: 12) {
                headerTitleBlock
                headerActions
            }
        }
    }

    private var headerTitleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Herdr")
                .geistPageTitle()
            Text("Lightweight Ghostty/Herdr work-time tracking by focused app or repo.")
                .geistMetadata()
        }
    }

    private var headerActions: some View {
        HStack(spacing: 10) {
            Text(herdrTelemetryEnabled ? (isSyncing ? "Syncing…" : "Auto-syncs every 30s") : "Off")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(herdrTelemetryEnabled ? BrutalTheme.textTertiary : BrutalTheme.warning)

            Toggle("Enabled", isOn: Binding(
                get: { herdrTelemetryEnabled },
                set: { newValue in
                    Task { await setEnabled(newValue) }
                }
            ))
            .toggleStyle(.switch)
            .tint(BrutalTheme.positive)
        }
    }

    private var loadingProgressCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(0.75)
                    Text(statusMessage ?? "Loading cached Herdr data…")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textSecondary)
                }

                Text("time.md stores only small focus intervals: start, end, duration, and app/repo metadata. No transcripts or trace payloads are imported.")
                    .font(BrutalTheme.bodyMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
        }
    }

    private func summaryCards(_ data: HerdrTelemetryDashboardData) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { summaryCardContent(data) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                summaryCardContent(data)
            }
        }
    }

    @ViewBuilder
    private func summaryCardContent(_ data: HerdrTelemetryDashboardData) -> some View {
        herdrStatCard(
            title: "FOCUS TIME",
            value: DurationFormatter.short(data.totalFocusSeconds),
            detail: "HERDR PANES",
            icon: "timer",
            color: BrutalTheme.accent
        )
        herdrStatCard(
            title: "APPS / REPOS",
            value: "\(data.repoFocus.count)",
            detail: "WITH WORK TIME",
            icon: "folder.fill",
            color: themedSummaryIconColor(4, fallback: BrutalTheme.accentHover)
        )
        herdrStatCard(
            title: "INTERVALS",
            value: "\(data.focusIntervalCount)",
            detail: "FOCUS SWITCHES",
            icon: "arrow.left.arrow.right",
            color: BrutalTheme.positive
        )
        herdrStatCard(
            title: "CACHE",
            value: "LIGHT",
            detail: "FOCUS ONLY",
            icon: "internaldrive.fill",
            color: BrutalTheme.warning
        )
    }

    private func themedSummaryIconColor(_ index: Int, fallback: Color) -> Color {
        let colors = BrutalTheme.appColors
        guard colors.indices.contains(index) else { return fallback }
        return colors[index]
    }

    private func herdrStatCard(title: String, value: String, detail: String, icon: String, color: Color) -> some View {
        GlassCard {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(color)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                    Text(value)
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Text(detail)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 180)
    }

    private func repoFocusCard(_ data: HerdrTelemetryDashboardData) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                cardHeader("APP / REPO WORK TIME", icon: "folder.fill")

                if data.repoFocus.isEmpty {
                    emptyState("No completed Ghostty/Herdr focus intervals yet.")
                } else {
                    VStack(spacing: 10) {
                        ForEach(data.repoFocus) { repo in
                            repoRow(repo)
                        }
                    }
                }
            }
        }
    }

    private func repoRow(_ repo: HerdrRepoFocusSummary) -> some View {
        let pct = maxRepoSeconds > 0 ? repo.totalSeconds / maxRepoSeconds : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(shortRepoPath(repo.repoRoot))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(DurationFormatter.short(repo.totalSeconds))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textPrimary)
                Text("\(repo.intervalCount)x")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(BrutalTheme.surface.opacity(0.5))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(BrutalTheme.accent.opacity(0.75))
                        .frame(width: geo.size.width * pct)
                }
            }
            .frame(height: 6)
        }
    }

    private func dailyFocusCard(_ data: HerdrTelemetryDashboardData) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                cardHeader("DAILY FOCUS", icon: "chart.bar.fill")

                if data.dailyFocus.isEmpty {
                    emptyState("Daily work time will appear after focus intervals are imported.")
                } else {
                    Chart(data.dailyFocus) { day in
                        BarMark(
                            x: .value("Day", shortDay(day.day)),
                            y: .value("Hours", day.totalSeconds / 3600)
                        )
                        .foregroundStyle(BrutalTheme.accent.gradient)
                    }
                    .chartYAxisLabel("Hours")
                    .frame(height: 220)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Daily focus")
                    .accessibilityValue(ChartAccessibility.durationBarSummary(items: data.dailyFocus.map { (shortDay($0.day), $0.totalSeconds) }, label: "Daily focus"))
                }
            }
        }
    }

    private var connectionCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader("CONNECTION", icon: "dot.radiowaves.left.and.right")

                if let status {
                    statusRow("State", status.isEnabled ? "Enabled" : "Disabled", status.isEnabled ? BrutalTheme.positive : BrutalTheme.warning)
                    statusRow("Event file", status.eventFileExists ? "Ready · \(ByteCountFormatter.string(fromByteCount: status.eventFileSize, countStyle: .file))" : "Waiting", status.eventFileExists ? BrutalTheme.positive : BrutalTheme.warning)
                    statusRow("Intervals", "\(status.totalImportedEvents) imported", BrutalTheme.textTertiary)
                    statusRow("Last sync", lastSyncText(status), BrutalTheme.textTertiary)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(4)
                }
            }
        }
    }

    private func recentTracesCard(_ data: HerdrTelemetryDashboardData) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader("RECENT AGENT TRACES", icon: "sparkles")

                if data.recentTraces.isEmpty {
                    emptyState("Agent trace summaries will appear after Herdr snapshots run.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(data.recentTraces) { trace in
                            traceRow(trace)
                            if trace.id != data.recentTraces.last?.id {
                                Divider().overlay(BrutalTheme.border.opacity(0.4))
                            }
                        }
                    }
                }
            }
        }
    }

    private func traceRow(_ trace: HerdrRecentTraceSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(trace.agent ?? "agent")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(BrutalTheme.textPrimary)
                Spacer()
                Text(relativeTraceTime(trace.emittedAt))
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }
            Text([trace.provider, trace.model].compactMap { $0 }.joined(separator: " · "))
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textTertiary)
                .lineLimit(1)
            Text("\(trace.messageCount ?? 0) messages · \(trace.toolCallCount ?? 0) tool calls · \(compactNumber(trace.tokenCount ?? 0)) tokens")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .lineLimit(1)
            if let repoRoot = trace.repoRoot {
                Text(shortRepoPath(repoRoot))
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 9)
    }

    private func cardHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(BrutalTheme.accent)
            Text(title)
                .font(BrutalTheme.headingFont)
                .foregroundColor(BrutalTheme.textSecondary)
                .tracking(1)
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(BrutalTheme.bodyMono)
            .foregroundColor(BrutalTheme.textTertiary)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .center)
    }

    private func statusRow(_ label: String, _ value: String, _ color: Color) -> some View {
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
        }
    }

    @MainActor
    private func setEnabled(_ enabled: Bool) async {
        herdrTelemetryEnabled = enabled
        statusMessage = enabled ? "Turning on lightweight Herdr work tracking…" : "Herdr work tracking is off."
        if HerdrIntegrationService.shared.isHerdrAvailable {
            let result = await HerdrIntegrationService.shared.configureForTimeMd(enabled: enabled, startDaemon: false)
            didEnsureBridgeConfig = enabled && result.succeeded
            statusMessage = result.succeeded ? result.output : result.output
        } else {
            didEnsureBridgeConfig = false
        }
        await syncAndLoad(importFirst: enabled)
    }

    @MainActor
    private func autoRefreshLoop() async {
        await syncAndLoad(importFirst: herdrTelemetryEnabled)
        guard herdrTelemetryEnabled else { return }

        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                return
            }
            await syncAndLoad(importFirst: true)
        }
    }

    @MainActor
    private func syncAndLoad(importFirst: Bool) async {
        guard !isSyncing || !importFirst else { return }
        isSyncing = importFirst
        isLoading = data == nil
        if data == nil {
            statusMessage = "Loading cached Herdr data…"
        }

        do {
            try await loadCachedDashboard()
            isLoading = false

            guard importFirst, herdrTelemetryEnabled else {
                isSyncing = false
                return
            }

            if HerdrIntegrationService.shared.isHerdrAvailable {
                if !didEnsureBridgeConfig {
                    statusMessage = "Ensuring Herdr bridge config…"
                    let configuration = await HerdrIntegrationService.shared.configureForTimeMd(enabled: true, startDaemon: false)
                    guard configuration.succeeded else {
                        statusMessage = "Herdr setup needs attention: \(configuration.output)"
                        isSyncing = false
                        return
                    }
                    didEnsureBridgeConfig = true
                }

                statusMessage = "Collecting latest Herdr snapshot…"
                let snapshot = await HerdrIntegrationService.shared.emitSnapshot()
                if !snapshot.succeeded {
                    statusMessage = "Could not collect latest snapshot: \(snapshot.output)"
                    isSyncing = false
                    return
                }
            }

            statusMessage = "Importing new focus intervals…"
            let result = try await HerdrTelemetryIngestor.shared.importNewEvents()
            if result.insertedEvents > 0 {
                statusMessage = "Auto-synced \(result.insertedEvents) focus intervals."
            } else if result.readLines == 0 {
                statusMessage = "Waiting for the first completed Herdr focus interval · auto-syncs every 30s"
            } else {
                statusMessage = "Up to date · auto-syncs every 30s"
            }
            try await loadCachedDashboard()
            loadError = nil
        } catch {
            loadError = error
        }

        isSyncing = false
        isLoading = false
    }

    @MainActor
    private func loadCachedDashboard() async throws {
        let snapshot = currentFilterSnapshot()
        async let statusLoad = HerdrTelemetryIngestor.shared.status(isEnabled: herdrTelemetryEnabled)
        async let dashboardLoad: HerdrTelemetryDashboardData = Task.detached(priority: .userInitiated) {
            try HerdrTelemetryStore.dashboardData(filters: snapshot)
        }.value
        status = await statusLoad
        data = try await dashboardLoad
        loadError = nil
    }

    private func currentFilterSnapshot() -> FilterSnapshot {
        var snapshot = filters.snapshot
        if filters.isCurrentPeriod {
            snapshot.endDate = Date.now
        }
        return snapshot
    }

    private func shortRepoPath(_ path: String) -> String {
        let home = realHomeDirectory().path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return URL(fileURLWithPath: path).lastPathComponent.isEmpty ? path : URL(fileURLWithPath: path).lastPathComponent
    }

    private func shortDay(_ day: String) -> String {
        let suffix = day.suffix(5)
        return String(suffix)
    }

    private func compactNumber(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 1_000 { return String(format: "%.1fk", Double(value) / 1_000) }
        return "\(value)"
    }

    private func lastSyncText(_ status: HerdrTelemetryStatus) -> String {
        guard let date = status.lastImportDate else { return "Never" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func relativeTraceTime(_ emittedAt: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: emittedAt) ?? ISO8601DateFormatter().date(from: emittedAt)
        guard let date else { return emittedAt }
        return date.formatted(date: .omitted, time: .shortened)
    }
}
