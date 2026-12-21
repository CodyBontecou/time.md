import Charts
import SwiftUI

// MARK: - Timing-style Overview

struct TimingOverviewView: View {
    let filters: GlobalFilterStore

    @Environment(\.appEnvironment) private var appEnvironment
    @Environment(\.appNameDisplayMode) private var appNameDisplayMode
    @Environment(NavigationCoordinator.self) private var navigation
    @AppStorage("insightTickerAutoScroll") private var insightTickerAutoScroll: Bool = true

    @State private var summary = DashboardSummary(totalSeconds: 0, averageDailySeconds: 0, focusBlocks: 0)
    @State private var topApps: [AppUsageSummary] = []
    @State private var periodSummary: PeriodSummary?
    @State private var periodDelta: PeriodDelta?
    @State private var sparklinePoints: [SparklinePoint] = []
    @State private var hourlyTrendPoints: [SparklinePoint] = []
    @State private var heatmapCellLookup: [String: HeatmapCell] = [:]
    @State private var heatmapMax: Double = 0
    @State private var longestSession: LongestSession?
    @State private var insights: [Insight] = []
    @State private var webTopDomains: [DomainSummary] = []
    @State private var webHourlyCounts: [HourlyVisitCount] = []
    @State private var webHistoryError: Error?
    @State private var webHistoryLoadID = UUID()
    @State private var isWebHistoryLoading = false
    @State private var isWebHistoryDeferred = false
    @State private var isLoading = true
    @State private var hasLoadedOnce = false
    @State private var loadError: Error?
    @State private var isDetailTableExpanded = false
    @State private var hoveredTrendPoint: SparklinePoint?
    @State private var hoveredTopAppName: String?
    @State private var hoveredWebHour: HourlyVisitCount?

    private var totalSeconds: Double {
        periodSummary?.totalSeconds ?? summary.totalSeconds
    }

    private var trendPoints: [SparklinePoint] {
        if filters.granularity == .day, !hourlyTrendPoints.isEmpty {
            return hourlyTrendPoints
        }
        return sparklinePoints
    }

    private var trendTitle: String {
        filters.granularity == .day ? "Hourly Trend" : "Time Trend"
    }

    private var trendYScaleUpperBound: Double {
        let maxHours = trendPoints.map { $0.totalSeconds / 3600 }.max() ?? 0
        return max(maxHours * 1.15, 1)
    }

    private var webVisitCount: Int {
        webTopDomains.reduce(0) { $0 + $1.visitCount }
    }

    private var webHourlyYScaleUpperBound: Double {
        let maxVisits = webHourlyCounts.map(\.visitCount).max() ?? 0
        return max(Double(maxVisits) * 1.15, 1)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                headerSection

                if isLoading && !hasLoadedOnce {
                    OverviewSkeletonView()
                } else if let loadError {
                    DataLoadErrorView(error: loadError)
                } else {
                    if !insights.isEmpty {
                        insightBar
                    }

                    overviewDashboard
                    webHistoryOverview
                        .onScreenTask(.overview, id: "\(webHistoryLoadID.uuidString)-\(isLoading)") {
                            guard !isLoading, loadError == nil else { return }
                            let requestID = webHistoryLoadID
                            await loadWebHistoryOverview(
                                startDate: filters.startDate,
                                endDate: filters.endDate,
                                requestID: requestID
                            )
                        }
                    detailDisclosure
                }
            }
            .padding(.vertical, 8)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .onScreenTask(.overview, id: "\(filters.rangeLabel)\(filters.granularity.rawValue)\(filters.refreshToken)") {
            await loadData()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                headerTitleBlock
                    .frame(minWidth: 250, alignment: .leading)

                summaryCards
            }

            VStack(alignment: .leading, spacing: 12) {
                headerTitleBlock
                summaryCards
            }
        }
    }

    private var headerTitleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Overview")
                    .geistPageTitle()

                if let delta = periodDelta, delta.previousTotalSeconds > 0 {
                    deltaBadge(delta)
                }
            }

            HStack(spacing: 8) {
                Text(filters.rangeLabel)
                    .geistMetadata()

                if totalSeconds > 0 {
                    Text("—")
                        .foregroundColor(BrutalTheme.textTertiary)
                    Text(DurationFormatter.short(totalSeconds))
                        .font(ScaledFont(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.accent)
                }
            }
        }
    }

    private func deltaBadge(_ delta: PeriodDelta) -> some View {
        let pct = delta.percentChange
        let isUp = pct > 0

        return HStack(spacing: 4) {
            Image(systemName: isUp ? "arrow.up.right" : "arrow.down.right")
                .font(ScaledFont(size: 10, weight: .bold))
            Text(String(format: "%.0f%%", abs(pct)))
                .font(ScaledFont(size: 11, weight: .bold, design: .monospaced))
        }
        .foregroundColor(isUp ? BrutalTheme.danger : BrutalTheme.positive)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill((isUp ? BrutalTheme.danger : BrutalTheme.positive).opacity(0.12)))
        .help("vs. previous period")
    }

    // MARK: - Summary Cards

    private var summaryCards: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                summaryCardContent
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                summaryCardContent
            }
        }
    }

    @ViewBuilder
    private var summaryCardContent: some View {
        TimingStatCard(
            title: "TOTAL TIME",
            value: DurationFormatter.short(totalSeconds),
            detail: filters.periodLabel.uppercased(),
            icon: "clock.fill",
            color: BrutalTheme.accent
        )

        TimingStatCard(
            title: "DAILY AVG",
            value: DurationFormatter.short(summary.averageDailySeconds),
            detail: "AVG PER DAY",
            icon: "chart.line.uptrend.xyaxis",
            color: BrutalTheme.positive
        )

        TimingStatCard(
            title: "PEAK HOUR",
            value: formatHour(periodSummary?.peakHour ?? 0),
            detail: DurationFormatter.short(periodSummary?.peakHourSeconds ?? 0),
            icon: "flame.fill",
            color: BrutalTheme.warning
        )

        TimingStatCard(
            title: "TOP APP",
            value: DurationFormatter.short(periodSummary?.topAppSeconds ?? 0),
            detail: AppNameDisplay.displayName(for: periodSummary?.topAppName ?? "None", mode: appNameDisplayMode),
            icon: "square.grid.2x2.fill",
            color: BrutalTheme.appColors[4]
        )
    }

    // MARK: - Overview Dashboard

    private var overviewDashboard: some View {
        ViewThatFits(in: .horizontal) {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    trendCard
                    distributionCard
                }
                HStack(spacing: 16) {
                    topAppsCard
                    heatmapCard
                }
            }

            VStack(spacing: 16) {
                trendCard
                HStack(spacing: 16) {
                    distributionCard
                    heatmapCard
                }
                topAppsCard
            }

            VStack(spacing: 16) {
                trendCard
                distributionCard
                topAppsCard
                heatmapCard
            }
        }
    }

    private var trendCard: some View {
        overviewCard(
            title: BrutalTheme.sectionLabel(1, trendTitle),
            subtitle: "Hover points for detail · click for sessions"
        ) {
            trendChart
                .frame(height: 150)
        }
        .contentShape(Rectangle())
        .onTapGesture { navigate(to: .details) }
        .help("Open Details for this period")
    }

    private var distributionCard: some View {
        overviewCard(
            title: BrutalTheme.sectionLabel(2, "Distribution"),
            subtitle: "Hover slices for app share · click for apps"
        ) {
            distributionChart
                .frame(height: 150)
        }
        .contentShape(Rectangle())
        .onTapGesture { navigate(to: .projects) }
        .help("Open Projects / app breakdown")
    }

    private var topAppsCard: some View {
        overviewCard(
            title: BrutalTheme.sectionLabel(3, "Top Apps"),
            subtitle: "Hover bars for share · click for apps"
        ) {
            compactBarChart
                .frame(height: 150)
        }
        .contentShape(Rectangle())
        .onTapGesture { navigate(to: .projects) }
        .help("Open Projects / app breakdown")
    }

    private var heatmapCard: some View {
        overviewCard(
            title: BrutalTheme.sectionLabel(4, "Activity Heatmap"),
            subtitle: "Hover cells for exact time · click for sessions"
        ) {
            heatmapGrid
                .frame(height: 150, alignment: .center)
        }
        .contentShape(Rectangle())
        .onTapGesture { navigate(to: .details) }
        .help("Open Details for this period")
    }

    private func overviewCard<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .geistSectionTitle()
                    Text(subtitle)
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(1)
                }

                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 226)
    }

    // MARK: - Dashboard Charts

    private var trendChart: some View {
        Group {
            if trendPoints.isEmpty {
                emptyChartLabel("No trend data for this period.")
            } else {
                Chart {
                    ForEach(trendPoints) { point in
                        AreaMark(
                            x: .value("Date", point.date),
                            y: .value("Hours", point.totalSeconds / 3600)
                        )
                        .foregroundStyle(BrutalTheme.accent.opacity(0.15))

                        LineMark(
                            x: .value("Date", point.date),
                            y: .value("Hours", point.totalSeconds / 3600)
                        )
                        .foregroundStyle(BrutalTheme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    }

                    if let hoveredTrendPoint {
                        RuleMark(x: .value("Selected", hoveredTrendPoint.date))
                            .foregroundStyle(BrutalTheme.textTertiary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .annotation(position: .top, alignment: .leading) {
                                hoverAnnotation(
                                    title: trendDateLabel(hoveredTrendPoint.date),
                                    value: DurationFormatter.short(hoveredTrendPoint.totalSeconds)
                                )
                            }

                        PointMark(
                            x: .value("Date", hoveredTrendPoint.date),
                            y: .value("Hours", hoveredTrendPoint.totalSeconds / 3600)
                        )
                        .foregroundStyle(BrutalTheme.accent)
                        .symbolSize(42)
                    }
                }
                .chartYScale(domain: 0...trendYScaleUpperBound)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let hours = value.as(Double.self) {
                                Text(String(format: "%.0fh", hours))
                                    .font(BrutalTheme.captionMono)
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            #if os(macOS)
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    let plotFrame = geometry[proxy.plotAreaFrame]
                                    guard plotFrame.contains(location),
                                          let date: Date = proxy.value(atX: location.x - plotFrame.origin.x) else {
                                        updateHoveredTrendPoint(nil)
                                        return
                                    }
                                    updateHoveredTrendPoint(nearestTrendPoint(to: date))
                                case .ended:
                                    updateHoveredTrendPoint(nil)
                                }
                            }
                            #endif
                    }
                }
                .accessibilityLabel(ChartAccessibility.trendSummary(
                    points: trendPoints.map { ($0.date, $0.totalSeconds) },
                    label: "Screen time trend"
                ))
                .accessibilityValue(hoveredTrendPoint.map {
                    "Selected \(trendDateLabel($0.date)): \(DurationFormatter.short($0.totalSeconds))"
                } ?? "")
            }
        }
    }

    private var distributionChart: some View {
        let display = Array(topApps.prefix(6))
        let otherSeconds = topApps.dropFirst(6).reduce(0) { $0 + $1.totalSeconds }

        return Group {
            if display.isEmpty {
                emptyChartLabel("No app data for this period.")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        donutChart(items: display.map { ($0.appName, $0.totalSeconds) }, otherSeconds: otherSeconds)
                            .frame(width: 118, height: 118)
                        appLegend(items: display.map { ($0.appName, $0.totalSeconds) }, otherSeconds: otherSeconds)
                            .frame(maxWidth: 180)
                    }
                    .frame(maxWidth: .infinity)

                    VStack(spacing: 8) {
                        donutChart(items: display.map { ($0.appName, $0.totalSeconds) }, otherSeconds: otherSeconds)
                            .frame(width: 100, height: 100)
                        appLegend(items: display.map { ($0.appName, $0.totalSeconds) }, otherSeconds: otherSeconds)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func donutChart(items: [(String, Double)], otherSeconds: Double) -> some View {
        let appSlices = items.compactMap { name, seconds -> DonutSlice? in
            guard seconds.isFinite, seconds > 0 else { return nil }
            return DonutSlice(id: name, value: seconds, color: BrutalTheme.color(for: name))
        }
        let otherSlices = otherSeconds.isFinite && otherSeconds > 0
            ? [DonutSlice(id: "__other", value: otherSeconds, color: BrutalTheme.appColorOther)]
            : []

        return DonutChartView(slices: appSlices + otherSlices)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ChartAccessibility.shareSummary(
                items: items + (otherSeconds > 0 ? [("Other", otherSeconds)] : []),
                label: "App share"
            ))
    }

    private func appLegend(items: [(String, Double)], otherSeconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(items, id: \.0) { name, seconds in
                HStack(spacing: 6) {
                    Circle()
                        .fill(BrutalTheme.color(for: name))
                        .frame(width: 7, height: 7)
                    Text(AppNameDisplay.displayName(for: name, mode: appNameDisplayMode))
                        .font(ScaledFont(size: 10, weight: .medium))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.75)
                        .help(AppNameDisplay.displayName(for: name, mode: .full))
                    Spacer(minLength: 4)
                    Text(DurationFormatter.short(seconds))
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textSecondary)
                }
            }
            if otherSeconds > 0 {
                HStack(spacing: 6) {
                    Circle()
                        .fill(BrutalTheme.appColorOther)
                        .frame(width: 7, height: 7)
                    Text("Other")
                        .font(ScaledFont(size: 10, weight: .medium))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Spacer()
                    Text(DurationFormatter.short(otherSeconds))
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textSecondary)
                }
            }
        }
    }

    private var compactBarChart: some View {
        let display = Array(topApps.prefix(5))

        return Group {
            if display.isEmpty {
                emptyChartLabel("No app data for this period.")
            } else {
                Chart(display) { app in
                    let label = AppNameDisplay.displayName(for: app.appName, mode: appNameDisplayMode)
                    BarMark(
                        x: .value("Hours", app.totalSeconds / 3600),
                        y: .value("App", label)
                    )
                    .foregroundStyle(BrutalTheme.color(for: app.appName))
                    .opacity(hoveredTopAppName == nil || hoveredTopAppName == label ? 1 : 0.28)
                    .cornerRadius(4)
                    .annotation(position: .trailing, alignment: .leading, spacing: 4) {
                        Text(DurationFormatter.short(app.totalSeconds))
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisValueLabel {
                            if let name = value.as(String.self) {
                                Text(verbatim: name)
                                    .font(BrutalTheme.captionMono)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .minimumScaleFactor(0.75)
                                    .frame(maxWidth: 140, alignment: .trailing)
                            }
                        }
                    }
                }
                .chartXAxis(.hidden)
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            #if os(macOS)
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    let plotFrame = geometry[proxy.plotAreaFrame]
                                    guard plotFrame.contains(location),
                                          let name: String = proxy.value(atY: location.y - plotFrame.origin.y) else {
                                        updateHoveredTopAppName(nil)
                                        return
                                    }
                                    updateHoveredTopAppName(name)
                                case .ended:
                                    updateHoveredTopAppName(nil)
                                }
                            }
                            #endif
                    }
                }
                .accessibilityLabel(ChartAccessibility.shareSummary(
                    items: display.map { (AppNameDisplay.displayName(for: $0.appName, mode: appNameDisplayMode), $0.totalSeconds) },
                    label: "Top apps"
                ))
            }
        }
    }

    private var heatmapGrid: some View {
        let maxSeconds = max(heatmapMax, 1)
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                Text("")
                    .frame(width: 32)
                ForEach(0..<24, id: \.self) { hour in
                    if hour % 4 == 0 {
                        Text(formatHourShort(hour))
                            .font(ScaledFont(size: 8, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(maxWidth: .infinity)
                    } else {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 12)

            ForEach(0..<7, id: \.self) { weekday in
                HStack(spacing: 2) {
                    Text(weekdays[weekday])
                        .font(ScaledFont(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(width: 32, alignment: .trailing)

                    ForEach(0..<24, id: \.self) { hour in
                        let cell = heatmapCell(weekday: weekday, hour: hour)
                        let intensity = (cell?.totalSeconds ?? 0) / maxSeconds

                        RoundedRectangle(cornerRadius: 2)
                            .fill(BrutalTheme.heatmapColor(intensity: intensity))
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1.0, contentMode: .fit)
                            .help(cell.map { "\(weekdays[$0.weekday]) \(formatHourShort($0.hour)): \(DurationFormatter.short($0.totalSeconds))" } ?? "No data")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(weekdays[weekday]) \(formatHourShort(hour))")
                            .accessibilityValue(cell.map { "\(DurationFormatter.short($0.totalSeconds)), \(ChartAccessibility.intensityName(value: $0.totalSeconds, max: maxSeconds)) activity" } ?? "No activity")
                    }
                }
            }
        }
    }

    private func emptyChartLabel(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(ScaledFont(size: 13, weight: .medium))
            .foregroundColor(BrutalTheme.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    // MARK: - Insight Bar

    private var insightBar: some View {
        TickerScrollView(speed: 35, scrollMode: insightTickerAutoScroll ? .automatic : .manual) {
            HStack(spacing: 12) {
                ForEach(insights) { insight in
                    HStack(spacing: 8) {
                        Image(systemName: insight.icon)
                            .font(ScaledFont(size: 11, weight: .semibold))
                            .foregroundColor(insightColor(insight.sentiment))
                            .frame(width: 20, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(insightColor(insight.sentiment).opacity(0.12))
                            )
                        Text(LocalizedStringKey(insight.text))
                            .font(ScaledFont(size: 12, weight: .medium))
                            .foregroundColor(BrutalTheme.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(.ultraThinMaterial)
                    )
                }
            }
            .padding(.trailing, insightTickerAutoScroll ? 40 : 0)
        }
        .frame(height: 36)
        // Counteract RootSplitView's page padding so the ticker bleeds to the
        // window edges and clips cards off-screen instead of leaving gutters.
        .padding(.horizontal, -BrutalTheme.space8)
    }

    private func insightColor(_ sentiment: InsightSentiment) -> Color {
        switch sentiment {
        case .positive: BrutalTheme.positive
        case .negative: BrutalTheme.danger
        case .neutral: .gray
        }
    }

    // MARK: - Web History Overview

    private var webHistoryOverview: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(BrutalTheme.sectionLabel(5, "Web History"))
                            .geistSectionTitle()
                        Text("Browsing activity for the selected period")
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Image(systemName: isWebHistoryLoading ? "clock.arrow.circlepath" : "globe")
                            .font(ScaledFont(size: 11, weight: .bold))
                        Text(isWebHistoryLoading ? "Loading…" : (isWebHistoryDeferred ? "Deferred" : "\(webVisitCount) visits"))
                            .font(BrutalTheme.captionMono)
                    }
                    .foregroundColor(BrutalTheme.accent)
                }

                if isWebHistoryLoading {
                    webHistoryLoadingPlaceholder
                } else if let webHistoryError {
                    Text(webHistoryError.localizedDescription)
                        .font(ScaledFont(size: 12, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else if isWebHistoryDeferred {
                    Text("Web history summary will appear after browser history warms in the background.")
                        .font(ScaledFont(size: 12, weight: .medium))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else if webTopDomains.isEmpty {
                    emptyChartLabel("No web history for this period.")
                        .frame(height: 110)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 18) {
                            webHistoryMetrics
                                .frame(maxWidth: 260, alignment: .leading)
                            webDomainList
                            webHourlyChart
                                .frame(minWidth: 280, maxWidth: .infinity, minHeight: 120)
                        }

                        VStack(alignment: .leading, spacing: 14) {
                            HStack(alignment: .top, spacing: 16) {
                                webHistoryMetrics
                                webDomainList
                            }
                            webHourlyChart
                                .frame(height: 120)
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { navigate(to: .webHistory) }
        .help("Open Web History for this period")
    }

    private var webHistoryLoadingPlaceholder: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonLoader(width: 72, height: 30, cornerRadius: 6)
                    SkeletonLoader(width: 120, height: 12, cornerRadius: 4)
                    SkeletonLoader(width: 170, height: 12, cornerRadius: 4)
                }
                .frame(maxWidth: 260, alignment: .leading)

                VStack(alignment: .leading, spacing: 9) {
                    ForEach(0..<5, id: \.self) { index in
                        HStack(spacing: 8) {
                            SkeletonLoader(width: 24, height: 12, cornerRadius: 3)
                            SkeletonLoader(width: CGFloat(140 - index * 12), height: 12, cornerRadius: 3)
                            Spacer(minLength: 8)
                            SkeletonLoader(width: 28, height: 12, cornerRadius: 3)
                        }
                        SkeletonLoader(height: 3, cornerRadius: 2)
                    }
                }
                .frame(maxWidth: .infinity)

                SkeletonBarChart(barCount: 12)
                    .frame(minWidth: 280, maxWidth: .infinity, minHeight: 120)
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        SkeletonLoader(width: 72, height: 30, cornerRadius: 6)
                        SkeletonLoader(width: 150, height: 12, cornerRadius: 4)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(0..<5, id: \.self) { index in
                            HStack(spacing: 8) {
                                SkeletonLoader(width: 24, height: 12, cornerRadius: 3)
                                SkeletonLoader(width: CGFloat(130 - index * 10), height: 12, cornerRadius: 3)
                                Spacer(minLength: 8)
                            }
                        }
                    }
                }
                SkeletonBarChart(barCount: 12)
                    .frame(height: 120)
            }
        }
        .frame(height: 136)
        .transition(.opacity)
        .accessibilityLabel("Loading web history")
    }

    private var webHistoryMetrics: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(webVisitCount)")
                    .font(ScaledFont(size: 30, weight: .bold, design: .rounded))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .contentTransition(.numericText(value: Double(webVisitCount)))
                Text("visits")
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(BrutalTheme.textTertiary)
            }

            if let topDomain = webTopDomains.first {
                VStack(alignment: .leading, spacing: 3) {
                    Text("TOP DOMAIN")
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                    Text(topDomain.domain)
                        .font(ScaledFont(size: 13, weight: .semibold))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var webDomainList: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(webTopDomains.prefix(5).enumerated()), id: \.element.id) { index, domain in
                let pct = webVisitCount > 0 ? Double(domain.visitCount) / Double(webVisitCount) : 0

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(String(format: "%02d", index + 1))
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: 24, alignment: .leading)
                        Text(domain.domain)
                            .font(ScaledFont(size: 12, weight: .medium))
                            .foregroundColor(BrutalTheme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(domain.visitCount)")
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textSecondary)
                    }

                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(BrutalTheme.accent.opacity(0.28))
                            .frame(width: geo.size.width * max(pct, 0), height: 3)
                    }
                    .frame(height: 3)
                }
                .contentShape(Rectangle())
                .onTapGesture { navigate(to: .webHistory) }
                .help("Open Web History filtered context for \(domain.domain)")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var webHourlyChart: some View {
        Chart {
            ForEach(webHourlyCounts) { point in
                BarMark(
                    x: .value("Hour", point.hour),
                    y: .value("Visits", point.visitCount)
                )
                .foregroundStyle(BrutalTheme.accent.opacity(hoveredWebHour == nil || hoveredWebHour?.hour == point.hour ? 0.72 : 0.25))
                .cornerRadius(2)
            }

            if let hoveredWebHour {
                RuleMark(x: .value("Hour", hoveredWebHour.hour))
                    .foregroundStyle(BrutalTheme.textTertiary.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .center) {
                        hoverAnnotation(
                            title: formatHour(hoveredWebHour.hour),
                            value: "\(hoveredWebHour.visitCount) visits"
                        )
                    }
            }
        }
        .chartXScale(domain: -0.5...23.5)
        .chartYScale(domain: 0...webHourlyYScaleUpperBound)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18]) { value in
                AxisValueLabel {
                    if let hour = value.as(Int.self) {
                        Text(formatHourShort(hour))
                            .font(BrutalTheme.captionMono)
                    }
                }
            }
        }
        .chartYAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    #if os(macOS)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let plotFrame = geometry[proxy.plotAreaFrame]
                            guard plotFrame.contains(location),
                                  let hour: Int = proxy.value(atX: location.x - plotFrame.origin.x) else {
                                updateHoveredWebHour(nil)
                                return
                            }
                            updateHoveredWebHour(webHourlyCounts.min { abs($0.hour - hour) < abs($1.hour - hour) })
                        case .ended:
                            updateHoveredWebHour(nil)
                        }
                    }
                    #endif
                    .onTapGesture { navigate(to: .webHistory) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Web visits by hour")
        .accessibilityValue(ChartAccessibility.barChartSummary(items: webHourlyCounts.map { (formatHourShort($0.hour), $0.visitCount) }, label: "Web visits by hour"))
    }

    // MARK: - Detail Table

    private var detailDisclosure: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isDetailTableExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(BrutalTheme.sectionLabel(6, "Detailed Breakdown"))
                                .geistSectionTitle()
                            Text(detailSubtitle)
                                .font(BrutalTheme.captionMono)
                                .foregroundColor(BrutalTheme.textTertiary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Text("\(topApps.count) apps")
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)

                        Image(systemName: "chevron.down")
                            .font(ScaledFont(size: 11, weight: .bold))
                            .foregroundColor(BrutalTheme.textTertiary)
                            .rotationEffect(.degrees(isDetailTableExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isDetailTableExpanded {
                    appUsageTable
                }
            }
        }
    }

    private var detailSubtitle: String {
        if let longestSession {
            return "Longest session: \(AppNameDisplay.displayName(for: longestSession.appName, mode: appNameDisplayMode)) · \(DurationFormatter.short(longestSession.durationSeconds))"
        }
        return "Full ranked table kept below the visualization dashboard"
    }

    private var appUsageTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("#")
                    .frame(width: 28, alignment: .leading)
                Text("APP")
                Spacer()
                Text("TIME")
                    .frame(width: 80, alignment: .trailing)
                Text("SESS")
                    .frame(width: 52, alignment: .trailing)
                Text("%")
                    .frame(width: 48, alignment: .trailing)
            }
            .font(BrutalTheme.tableHeader)
            .foregroundColor(BrutalTheme.textTertiary)
            .tracking(0.5)
            .padding(.horizontal, 4)
            .padding(.bottom, 8)

            Rectangle()
                .fill(BrutalTheme.borderStrong)
                .frame(height: 1)

            ForEach(Array(topApps.enumerated()), id: \.element.id) { index, app in
                let pct = totalSeconds > 0 ? app.totalSeconds / totalSeconds * 100 : 0

                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text(String(format: "%02d", index + 1))
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: 28, alignment: .leading)

                        Circle()
                            .fill(BrutalTheme.color(for: app.appName))
                            .frame(width: 8, height: 8)
                            .padding(.trailing, 6)

                        #if os(macOS)
                        AppIconView(bundleID: app.appName, size: 16)
                        #endif

                        AppNameText(app.appName)
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 8)

                        Text(DurationFormatter.short(app.totalSeconds))
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .frame(width: 80, alignment: .trailing)

                        Text("\(app.sessionCount)")
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: 52, alignment: .trailing)

                        Text(String(format: "%.1f%%", pct))
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: 48, alignment: .trailing)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)

                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(BrutalTheme.color(for: app.appName).opacity(0.25))
                            .frame(width: geo.size.width * max(pct / 100, 0), height: 3)
                    }
                    .frame(height: 3)

                    if index < topApps.count - 1 {
                        Rectangle()
                            .fill(BrutalTheme.border)
                            .frame(height: 0.5)
                    }
                }
            }
        }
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

        let webRequestID = UUID()
        webHistoryLoadID = webRequestID
        webTopDomains = []
        webHourlyCounts = []
        webHistoryError = nil
        isWebHistoryDeferred = false
        isWebHistoryLoading = true

        do {
            loadError = nil
            let snapshot = filters.snapshot
            let data = try await appEnvironment.dataService.fetchDashboardComposite(filters: snapshot, topAppsLimit: 30)

            summary = data.summary
            topApps = data.topApps
            periodSummary = data.periodSummary
            periodDelta = data.periodDelta
            sparklinePoints = data.sparklinePoints
            hourlyTrendPoints = data.hourlyTrendPoints
            heatmapCellLookup = Dictionary(data.heatmapCells.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            heatmapMax = data.heatmapMax
            longestSession = data.longestSession
            insights = data.insights

            #if os(macOS)
            AppIconProvider.shared.preload(bundleIDs: topApps.map(\.appName), size: 16, limit: 30)
            #endif
        } catch {
            loadError = error
            summary = DashboardSummary(totalSeconds: 0, averageDailySeconds: 0, focusBlocks: 0)
            topApps = []
            periodSummary = nil
            periodDelta = nil
            sparklinePoints = []
            hourlyTrendPoints = []
            heatmapCellLookup = [:]
            heatmapMax = 0
            longestSession = nil
            insights = []
            webTopDomains = []
            webHourlyCounts = []
            webHistoryError = nil
            isWebHistoryDeferred = false
            isWebHistoryLoading = false
        }
    }

    private func loadWebHistoryOverview(startDate: Date, endDate: Date, requestID: UUID) async {
        guard webHistoryLoadID == requestID else { return }
        isWebHistoryLoading = true

        do {
            try await Task.sleep(nanoseconds: 750_000_000)
            guard webHistoryLoadID == requestID else { return }

            let service = appEnvironment.browsingHistoryService
            let data = try await service.fetchCompositeHistory(
                browser: .all,
                startDate: startDate,
                endDate: endDate,
                searchText: "",
                visitsLimit: 0,
                topDomainsLimit: 8
            )

            guard webHistoryLoadID == requestID else { return }
            webHistoryError = nil
            webTopDomains = data.topDomains
            webHourlyCounts = data.hourlyCounts
            isWebHistoryDeferred = false
            isWebHistoryLoading = false
        } catch is CancellationError {
            guard webHistoryLoadID == requestID else { return }
            isWebHistoryLoading = false
        } catch {
            guard webHistoryLoadID == requestID else { return }
            webTopDomains = []
            webHourlyCounts = []
            webHistoryError = error
            isWebHistoryDeferred = false
            isWebHistoryLoading = false
        }
    }

    private func navigate(to destination: NavigationDestination) {
        withAnimation(.easeInOut(duration: 0.2)) {
            navigation.selectedDestination = destination
        }
    }

    private func nearestTrendPoint(to date: Date) -> SparklinePoint? {
        trendPoints.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }
    }

    private func heatmapCell(weekday: Int, hour: Int) -> HeatmapCell? {
        heatmapCellLookup["\(weekday)-\(hour)"]
    }

    private func updateHoveredTrendPoint(_ point: SparklinePoint?) {
        guard hoveredTrendPoint?.id != point?.id else { return }
        withoutHoverAnimation {
            hoveredTrendPoint = point
        }
    }

    private func updateHoveredTopAppName(_ name: String?) {
        guard hoveredTopAppName != name else { return }
        withoutHoverAnimation {
            hoveredTopAppName = name
        }
    }

    private func updateHoveredWebHour(_ hour: HourlyVisitCount?) {
        guard hoveredWebHour?.id != hour?.id else { return }
        withoutHoverAnimation {
            hoveredWebHour = hour
        }
    }

    private func withoutHoverAnimation(_ update: () -> Void) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            update()
        }
    }

    private func trendDateLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = filters.granularity == .day ? "ha" : "MMM d"
        return formatter.string(from: date)
    }

    private func hoverAnnotation(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textTertiary)
            Text(value)
                .font(ScaledFont(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(BrutalTheme.textPrimary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(BrutalTheme.surface)
                .shadow(color: Color.black.opacity(0.12), radius: 4, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
        )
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
    let detail: String
    let icon: String
    let color: Color

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: icon)
                .font(ScaledFont(size: 13, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(color.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: value)
                        .font(ScaledFont(size: 17, weight: .bold, design: .rounded))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)

                    Text(title)
                        .font(ScaledFont(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .lineLimit(1)
                }

                Text(verbatim: detail)
                    .font(ScaledFont(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(BrutalTheme.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                .fill(BrutalTheme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: BrutalTheme.cardCornerRadius, style: .continuous)
                .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
        )
        .shadow(color: BrutalTheme.textPrimary.opacity(0.04), radius: 2, x: 0, y: 2)
    }
}

private struct DonutSlice: Identifiable {
    let id: String
    let value: Double
    let color: Color
}

private struct DonutChartView: View {
    let slices: [DonutSlice]

    private var finiteSlices: [DonutSlice] {
        slices.filter { $0.value.isFinite && $0.value > 0 }
    }

    var body: some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let safeSlices = finiteSlices
                let total = safeSlices.reduce(0) { $0 + $1.value }
                let side = min(size.width, size.height)

                guard total.isFinite, total > 0, side.isFinite, side > 0 else { return }

                let outerRadius = side / 2
                let lineWidth = outerRadius * 0.42
                let radius = outerRadius - (lineWidth / 2)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)

                if safeSlices.count == 1, let slice = safeSlices.first {
                    let rect = CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    context.stroke(
                        Path(ellipseIn: rect),
                        with: .color(slice.color),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt, lineJoin: .round)
                    )
                    return
                }

                var startAngle = -Double.pi / 2
                for slice in safeSlices {
                    let sweep = (slice.value / total) * (Double.pi * 2)
                    guard sweep.isFinite, sweep > 0 else { continue }
                    let endAngle = startAngle + sweep

                    var path = Path()
                    path.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .radians(startAngle),
                        endAngle: .radians(endAngle),
                        clockwise: false
                    )
                    context.stroke(
                        path,
                        with: .color(slice.color),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt, lineJoin: .round)
                    )
                    startAngle = endAngle
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
