import Charts
import SwiftUI

// MARK: - Timing-style Overview

struct TimingOverviewView: View {
    let filters: GlobalFilterStore

    @Environment(\.appEnvironment) private var appEnvironment
    @Environment(\.appNameDisplayMode) private var appNameDisplayMode

    @State private var topApps: [AppUsageSummary] = []
    @State private var hourlyUsage: [HourlyAppUsage] = []
    @State private var periodSummary: PeriodSummary?
    @State private var periodDelta: PeriodDelta?
    @State private var isLoading = true
    @State private var hasLoadedOnce = false
    @State private var loadError: Error?
    @State private var vNextSummary: TimeMdVNextUsageSummary?
    @State private var vNextLoadError: Error?
    @State private var overviewDataSourceLabel = "Legacy database"
    @State private var selectedApp: String?
    @State private var hoveredApp: String?

    private let topAppsLimit = 10

    private var focusedApp: String? {
        selectedApp ?? hoveredApp
    }

    private var totalSeconds: Double {
        periodSummary?.totalSeconds ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                headerSection

                if isLoading && !hasLoadedOnce {
                    OverviewSkeletonView()
                } else if let loadError {
                    DataLoadErrorView(error: loadError)
                } else {
                    summaryCards
                    vNextLocalSummarySection
                    timelineSection
                    topAppsSection
                }
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .task(id: "\(filters.rangeLabel)\(filters.granularity.rawValue)\(filters.refreshToken)") {
            await loadData()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Overview")
                .font(.system(size: 32, weight: .bold, design: .default))
                .foregroundColor(BrutalTheme.textPrimary)

            Text(overviewDataSourceLabel)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.06)))

            if let delta = periodDelta, delta.previousTotalSeconds > 0 {
                let pct = delta.percentChange
                let isUp = pct > 0
                HStack(spacing: 4) {
                    Image(systemName: isUp ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 13, weight: .bold))
                    Text(String(format: "%.0f%%", abs(pct)))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                }
                .foregroundColor(isUp ? .red : .green)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill((isUp ? Color.red : Color.green).opacity(0.12)))
            }

            Spacer()
        }
    }

    // MARK: - Summary Cards

    private var summaryCards: some View {
        let columns = [
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16),
            GridItem(.flexible(), spacing: 16),
        ]

        return LazyVGrid(columns: columns, spacing: 16) {
            TimingStatCard(
                title: "TOTAL TIME",
                value: DurationFormatter.short(totalSeconds),
                icon: "clock.fill",
                color: .blue
            )
            TimingStatCard(
                title: "DAILY AVG",
                value: DurationFormatter.short(periodSummary?.totalSeconds ?? 0),
                icon: "chart.line.uptrend.xyaxis",
                color: .green
            )
            TimingStatCard(
                title: "PEAK HOUR",
                value: formatHour(periodSummary?.peakHour ?? 0),
                icon: "flame.fill",
                color: .orange
            )
            TimingStatCard(
                title: "APPS USED",
                value: "\(periodSummary?.appsUsedCount ?? 0)",
                icon: "square.grid.2x2.fill",
                color: .purple
            )
        }
    }

    // MARK: - vNext Local Summary

    private var vNextLocalSummarySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("VNEXT LOCAL STREAM")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .tracking(1.5)
                Text(overviewDataSourceLabel == "vNext SQLite" ? "powering Overview" : "SQLite raw events")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                Spacer()
            }

            if let vNextLoadError {
                Text("vNext summary unavailable: \(vNextLoadError.localizedDescription)")
                    .font(.system(size: 13))
                    .foregroundColor(BrutalTheme.textTertiary)
            } else if let summary = vNextSummary {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        vNextMetricPill(title: "RAW EVENTS", value: "\(summary.totalEventCount)", icon: "tray.full.fill", color: .blue)
                        vNextMetricPill(title: "APP FOCUS", value: DurationFormatter.short(summary.totalAppFocusSeconds), icon: "macwindow", color: .green)
                        vNextMetricPill(title: "KEYS", value: "\(summary.inputSummary.keyEventCount)", icon: "keyboard", color: .orange)
                        vNextMetricPill(title: "CURSOR", value: "\(summary.inputSummary.cursorMoveCount + summary.inputSummary.cursorClickCount + summary.inputSummary.scrollEventCount)", icon: "cursorarrow.motionlines", color: .purple)
                        vNextMetricPill(title: "REDACTED", value: "\(summary.redactedEventCount)", icon: "eye.slash.fill", color: .red)
                    }

                    if summary.totalEventCount == 0 {
                        Text("No vNext raw events for this filter range yet. Enable collectors in Settings → vNext Local Telemetry or start the background agent.")
                            .font(.system(size: 13))
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(alignment: .top, spacing: 24) {
                            vNextTopAppsList(summary.appUsage)
                            vNextTopDomainsList(summary.browserUsage)
                        }
                    }
                }
            } else {
                Text("Loading vNext raw event summary…")
                    .font(.system(size: 13))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(BrutalTheme.surface.opacity(0.3))
        )
    }

    private func vNextMetricPill(title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: value)
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textPrimary)
                Text(verbatim: title)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
        )
    }

    private func vNextTopAppsList(_ apps: [TimeMdVNextAppUsageSummary]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Raw app focus")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
            ForEach(Array(apps.prefix(5).enumerated()), id: \.element.id) { index, app in
                HStack(spacing: 8) {
                    Text("#\(index + 1)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(width: 28, alignment: .leading)
                    Text(app.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text(DurationFormatter.short(app.durationSeconds))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textSecondary)
                }
            }
            if apps.isEmpty {
                Text("No app focus intervals yet.")
                    .font(.system(size: 12))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func vNextTopDomainsList(_ domains: [TimeMdVNextBrowserUsageSummary]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Raw browser visits")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
            ForEach(Array(domains.prefix(5).enumerated()), id: \.element.id) { index, domain in
                HStack(spacing: 8) {
                    Text("#\(index + 1)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(width: 28, alignment: .leading)
                    Text(domain.domain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text("\(domain.visitCount) visits")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textSecondary)
                }
            }
            if domains.isEmpty {
                Text("No browser visits yet.")
                    .font(.system(size: 12))
                    .foregroundColor(BrutalTheme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Timeline

    private var timelineSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("TIMELINE")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .tracking(1.5)

            if hourlyUsage.isEmpty {
                Text("No activity recorded for this period.")
                    .font(.system(size: 14))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else {
                // Hour labels
                timelineHourLabels

                // The timeline bar
                timelineBarContent

                // Legend
                timelineLegend
            }
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(BrutalTheme.surface.opacity(0.3))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedApp = nil
            }
        }
    }

    private var timelineHourLabels: some View {
        GeometryReader { geo in
            let width = geo.size.width
            HStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    if hour % 3 == 0 {
                        Text(formatHourShort(hour))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: width / 8, alignment: .leading)
                    }
                }
            }
        }
        .frame(height: 18)
    }

    private var timelineBarContent: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let barHeight: CGFloat = 48

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(BrutalTheme.surface.opacity(0.4))
                    .frame(height: barHeight)

                ForEach(hourlyUsage) { entry in
                    let startX = CGFloat(entry.hour) / 24.0 * width
                    let blockWidth = max(entry.totalSeconds / 3600.0 * (width / 24.0), 3)
                    let isFocused = focusedApp == nil || focusedApp == entry.appName

                    RoundedRectangle(cornerRadius: 4)
                        .fill(BrutalTheme.color(for: entry.appName))
                        .frame(width: blockWidth, height: barHeight - 6)
                        .opacity(isFocused ? 1.0 : 0.15)
                        .offset(x: startX)
                        .onHover { isHovering in
                            if selectedApp == nil {
                                hoveredApp = isHovering ? entry.appName : nil
                            }
                        }
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if selectedApp == entry.appName {
                                    selectedApp = nil
                                } else {
                                    selectedApp = entry.appName
                                }
                            }
                        }
                        .help("\(AppNameDisplay.displayName(for: entry.appName, mode: appNameDisplayMode)): \(DurationFormatter.short(entry.totalSeconds))")
                }
            }
        }
        .frame(height: 48)
        .onHover { isHovering in
            if !isHovering && selectedApp == nil {
                hoveredApp = nil
            }
        }
    }

    private var timelineLegend: some View {
        let topAppNames = Array(
            Dictionary(grouping: hourlyUsage, by: \.appName)
                .mapValues { $0.reduce(0) { $0 + $1.totalSeconds } }
                .sorted { $0.value > $1.value }
                .prefix(6)
                .map(\.key)
        )

        return HStack(spacing: 16) {
            ForEach(topAppNames, id: \.self) { appName in
                let isFocused = focusedApp == nil || focusedApp == appName
                HStack(spacing: 6) {
                    Circle()
                        .fill(BrutalTheme.color(for: appName))
                        .frame(width: 10, height: 10)
                    AppNameText(appName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(isFocused ? BrutalTheme.textPrimary : BrutalTheme.textTertiary)
                }
                .opacity(isFocused ? 1.0 : 0.4)
                .onHover { isHovering in
                    if selectedApp == nil {
                        hoveredApp = isHovering ? appName : nil
                    }
                }
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if selectedApp == appName {
                            selectedApp = nil
                        } else {
                            selectedApp = appName
                        }
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Top Apps

    private var topAppsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("TOP APPS")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textSecondary)
                .tracking(1.5)

            if topApps.isEmpty {
                Text("No app data for this period.")
                    .font(.system(size: 14))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(topApps.prefix(topAppsLimit).enumerated()), id: \.element.id) { index, app in
                        appRow(app: app, index: index)
                        if index < min(topApps.count, topAppsLimit) - 1 {
                            Divider()
                                .padding(.leading, 44)
                        }
                    }
                }
            }
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(BrutalTheme.surface.opacity(0.3))
        )
    }

    private func appRow(app: AppUsageSummary, index: Int) -> some View {
        let pct = totalSeconds > 0 ? app.totalSeconds / totalSeconds : 0

        return HStack(spacing: 14) {
            #if os(macOS)
            AppIconView(bundleID: app.appName, size: 28)
            #endif

            AppNameText(app.appName)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(BrutalTheme.textPrimary)
                .lineLimit(1)
                .frame(minWidth: 120, alignment: .leading)

            Spacer()

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(BrutalTheme.surface.opacity(0.4))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(BrutalTheme.color(for: app.appName))
                        .frame(width: geo.size.width * pct)
                }
            }
            .frame(width: 160, height: 8)

            Text(DurationFormatter.short(app.totalSeconds))
                .font(.system(size: 14, weight: .medium, design: .monospaced))
                .foregroundColor(BrutalTheme.textPrimary)
                .frame(width: 70, alignment: .trailing)

            Text(String(format: "%.0f%%", pct * 100))
                .font(.system(size: 13, weight: .regular, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.vertical, 10)
    }

    // MARK: - Data Loading

    private func loadData() async {
        let trace = PerformanceTrace.begin("TimingOverviewView.loadData")
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
            PerformanceTrace.end("TimingOverviewView.loadData", startedAt: trace)
        }

        let snapshot = filters.snapshot
        let vNextResult = await loadVNextOverviewSnapshot(filters: snapshot)
        let vNextSnapshot: TimeMdVNextOverviewAdapter.Snapshot?
        switch vNextResult {
        case .success(let candidate):
            vNextSnapshot = candidate
            if let candidate {
                vNextSummary = candidate.summary
                vNextLoadError = nil
            } else {
                await loadVNextSummary(startDate: snapshot.startDate, endDate: snapshot.endDate)
            }
        case .failure(let error):
            vNextSnapshot = nil
            vNextSummary = nil
            vNextLoadError = error
        }

        if let vNextSnapshot {
            loadError = nil
            applyOverviewData(vNextSnapshot.overviewData, source: "vNext SQLite")
            preloadTopAppIcons()
            return
        }

        do {
            loadError = nil
            let legacyOverview = try await appEnvironment.dataService.fetchOverviewData(filters: snapshot, topAppsLimit: 30)
            applyOverviewData(legacyOverview, source: "Legacy database")
            preloadTopAppIcons()
        } catch {
            loadError = error
            overviewDataSourceLabel = "Legacy database"
        }
    }

    private func applyOverviewData(_ overview: OverviewScreenData, source: String) {
        topApps = overview.topApps
        periodSummary = overview.periodSummary
        hourlyUsage = overview.hourlyUsage
        periodDelta = overview.periodDelta
        overviewDataSourceLabel = source
    }

    private func preloadTopAppIcons() {
        #if os(macOS)
        AppIconProvider.shared.preload(bundleIDs: topApps.map(\.appName), size: 28, limit: topAppsLimit)
        #endif
    }

    private func loadVNextOverviewSnapshot(filters: FilterSnapshot) async -> Result<TimeMdVNextOverviewAdapter.Snapshot?, Error> {
        do {
            let configuration = TimeMdTrackingConfigurationStore.load()
            let store = try SQLiteTimeMdEventStore(configuration: configuration.storage)
            do {
                let snapshot = try await TimeMdVNextOverviewAdapter.snapshot(
                    store: store,
                    filters: filters,
                    topAppsLimit: 30,
                    limit: 100_000
                )
                await store.close()
                return .success(snapshot)
            } catch {
                await store.close()
                throw error
            }
        } catch {
            return .failure(error)
        }
    }

    private func loadVNextSummary(startDate: Date, endDate: Date) async {
        do {
            let configuration = TimeMdTrackingConfigurationStore.load()
            let store = try SQLiteTimeMdEventStore(configuration: configuration.storage)
            do {
                let service = TimeMdEventSummaryService(store: store)
                let summary = try await service.summary(startDate: startDate, endDate: endDate, limit: 100_000)
                await store.close()
                vNextSummary = summary
                vNextLoadError = nil
            } catch {
                await store.close()
                throw error
            }
        } catch {
            vNextSummary = nil
            vNextLoadError = error
        }
    }

    // MARK: - Helpers

    private func formatHour(_ hour: Int) -> String {
        let h12 = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        let ampm = hour < 12 ? "AM" : "PM"
        return "\(h12) \(ampm)"
    }

    private func formatHourShort(_ hour: Int) -> String {
        if hour == 0 { return "12a" }
        if hour < 12 { return "\(hour)a" }
        if hour == 12 { return "12p" }
        return "\(hour - 12)p"
    }
}

// MARK: - Stat Card

private struct TimingStatCard: View {
    let title: LocalizedStringKey
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(color)

            Text(verbatim: value)
                .font(.system(size: 32, weight: .bold, design: .default))
                .foregroundColor(BrutalTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(BrutalTheme.textTertiary)
                .tracking(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(BrutalTheme.surface.opacity(0.3))
        )
    }
}
