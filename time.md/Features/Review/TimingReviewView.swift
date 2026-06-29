import Charts
import SwiftUI

// MARK: - Timing-style Review View
// Detailed breakdown of tracked time with charts, filterable lists, and drill-down.

struct TimingReviewView: View {
    let filters: GlobalFilterStore

    @Environment(\.appEnvironment) private var appEnvironment
    @Environment(\.appNameDisplayMode) private var appNameDisplayMode

    @State private var topApps: [AppUsageSummary] = []
    @State private var topCategories: [CategoryUsageSummary] = []
    @State private var trendPoints: [TrendPoint] = []
    @State private var dailyBreakdown: [DailyAppBreakdown] = []
    @State private var heatmapCells: [HeatmapCell] = []
    @State private var periodSummary: PeriodSummary?
    @State private var isLoading = true
    @State private var loadError: Error?
    @State private var groupBy: GroupByMode = .app
    @State private var isDetailTableExpanded = false

    enum GroupByMode: String, CaseIterable {
        case app = "Apps"
        case category = "Categories"

        var displayName: String {
            switch self {
            case .app: return String(localized: "Apps")
            case .category: return String(localized: "Categories")
            }
        }
    }

    private var totalSeconds: Double {
        periodSummary?.totalSeconds ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                controlBar

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if let loadError {
                    DataLoadErrorView(error: loadError)
                } else {
                    visualizationDashboard
                    detailDisclosure
                }
            }
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .onScreenTask(.review, id: "\(filters.rangeLabel)\(filters.granularity.rawValue)\(filters.refreshToken)") {
            await loadData()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Review")
                .geistPageTitle()

            HStack(spacing: 8) {
                Text(filters.rangeLabel)
                    .geistMetadata()

                if totalSeconds > 0 {
                    Text("—")
                        .foregroundColor(BrutalTheme.textTertiary)
                    Text(DurationFormatter.short(totalSeconds))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(BrutalTheme.accent)
                }
            }
        }
    }

    // MARK: - Control Bar

    private var controlBar: some View {
        HStack(spacing: 16) {
            // Group by picker
            Picker("Group by", selection: $groupBy) {
                ForEach(GroupByMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()

            Text("Trend, distribution, top items, and heatmap stay visible together")
                .font(BrutalTheme.captionMono)
                .foregroundColor(BrutalTheme.textTertiary)
                .lineLimit(1)

            Spacer()
        }
    }

    // MARK: - Visualization Dashboard

    private var visualizationDashboard: some View {
        ViewThatFits(in: .horizontal) {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    trendCard
                    distributionCard
                }
                HStack(spacing: 16) {
                    topBreakdownCard
                    heatmapCard
                }
            }

            VStack(spacing: 16) {
                trendCard
                HStack(spacing: 16) {
                    distributionCard
                    heatmapCard
                }
                topBreakdownCard
            }

            VStack(spacing: 16) {
                trendCard
                distributionCard
                topBreakdownCard
                heatmapCard
            }
        }
    }

    private var trendCard: some View {
        visualizationCard(
            title: BrutalTheme.sectionLabel(1, "Time Trend"),
            subtitle: "When tracked time rises and falls"
        ) {
            trendChart
                .frame(height: 170)
        }
    }

    private var distributionCard: some View {
        visualizationCard(
            title: BrutalTheme.sectionLabel(2, "Distribution"),
            subtitle: "Share by \(groupBy.displayName.lowercased())"
        ) {
            distributionChart
                .frame(height: 170)
        }
    }

    private var topBreakdownCard: some View {
        visualizationCard(
            title: BrutalTheme.sectionLabel(3, "Top \(groupBy.rawValue)"),
            subtitle: "Largest contributors in this period"
        ) {
            compactBarChart
                .frame(height: 170)
        }
    }

    private var heatmapCard: some View {
        visualizationCard(
            title: BrutalTheme.sectionLabel(4, "Activity Heatmap"),
            subtitle: "Weekday and hour concentration"
        ) {
            heatmapGrid
                .frame(height: 170, alignment: .center)
        }
    }

    private func visualizationCard<Content: View>(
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
        .frame(minWidth: 320, maxWidth: .infinity, minHeight: 246)
    }

    private var compactBarChart: some View {
        Group {
            if groupBy == .app {
                let display = Array(topApps.prefix(6))
                Chart(display) { app in
                    BarMark(
                        x: .value("Hours", app.totalSeconds / 3600),
                        y: .value("App", AppNameDisplay.displayName(for: app.appName, mode: appNameDisplayMode))
                    )
                    .foregroundStyle(BrutalTheme.color(for: app.appName))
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
                            }
                        }
                    }
                }
                .chartXAxis(.hidden)
            } else {
                let display = Array(topCategories.prefix(6))
                Chart(display) { cat in
                    BarMark(
                        x: .value("Hours", cat.totalSeconds / 3600),
                        y: .value("Category", cat.category)
                    )
                    .foregroundStyle(BrutalTheme.color(for: cat.category))
                    .cornerRadius(4)
                    .annotation(position: .trailing, alignment: .leading, spacing: 4) {
                        Text(DurationFormatter.short(cat.totalSeconds))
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
                            }
                        }
                    }
                }
                .chartXAxis(.hidden)
            }
        }
    }

    private var distributionChart: some View {
        Group {
            if groupBy == .app {
                let display = Array(topApps.prefix(6))
                let otherSeconds = topApps.dropFirst(6).reduce(0) { $0 + $1.totalSeconds }
                distributionLayout(items: display.map { ($0.appName, $0.totalSeconds) }, otherSeconds: otherSeconds)
            } else {
                let display = Array(topCategories.prefix(6))
                let otherSeconds = topCategories.dropFirst(6).reduce(0) { $0 + $1.totalSeconds }
                distributionLayout(items: display.map { ($0.category, $0.totalSeconds) }, otherSeconds: otherSeconds)
            }
        }
    }

    private func distributionLayout(items: [(String, Double)], otherSeconds: Double) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                donutChart(items: items, otherSeconds: otherSeconds)
                    .frame(width: 150, height: 150)
                pieLegend(items: items, otherSeconds: otherSeconds)
                    .frame(maxWidth: 180)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 10) {
                donutChart(items: items, otherSeconds: otherSeconds)
                    .frame(width: 126, height: 126)
                pieLegend(items: items, otherSeconds: otherSeconds)
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func donutChart(items: [(String, Double)], otherSeconds: Double) -> some View {
        Chart {
            ForEach(items, id: \.0) { name, seconds in
                SectorMark(
                    angle: .value("Time", seconds),
                    innerRadius: .ratio(0.58),
                    angularInset: 0
                )
                .foregroundStyle(BrutalTheme.color(for: name))
            }
            if otherSeconds > 0 {
                SectorMark(
                    angle: .value("Time", otherSeconds),
                    innerRadius: .ratio(0.58),
                    angularInset: 0
                )
                .foregroundStyle(BrutalTheme.appColorOther)
            }
        }
    }

    private func pieLegend(items: [(String, Double)], otherSeconds: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.0) { name, seconds in
                HStack(spacing: 6) {
                    Circle()
                        .fill(BrutalTheme.color(for: name))
                        .frame(width: 8, height: 8)
                    Text(AppNameDisplay.displayName(for: name, mode: appNameDisplayMode))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(BrutalTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text(DurationFormatter.short(seconds))
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textSecondary)
                }
            }
            if otherSeconds > 0 {
                HStack(spacing: 6) {
                    Circle()
                        .fill(BrutalTheme.appColorOther)
                        .frame(width: 8, height: 8)
                    Text("Other")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(BrutalTheme.textPrimary)
                    Spacer()
                    Text(DurationFormatter.short(otherSeconds))
                        .font(BrutalTheme.captionMono)
                        .foregroundColor(BrutalTheme.textSecondary)
                }
            }
        }
    }

    private var trendChart: some View {
        Chart(trendPoints) { point in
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
    }

    private var heatmapGrid: some View {
        let maxSeconds = heatmapCells.map(\.totalSeconds).max() ?? 1
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                Text("")
                    .frame(width: 32)
                ForEach(0..<24, id: \.self) { hour in
                    if hour % 4 == 0 {
                        Text(formatHourShort(hour))
                            .font(.system(size: 8, weight: .medium, design: .monospaced))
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
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(width: 32, alignment: .trailing)

                    ForEach(0..<24, id: \.self) { hour in
                        let cell = heatmapCells.first { $0.weekday == weekday && $0.hour == hour }
                        let intensity = (cell?.totalSeconds ?? 0) / maxSeconds

                        RoundedRectangle(cornerRadius: 2)
                            .fill(BrutalTheme.heatmapColor(intensity: intensity))
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1.0, contentMode: .fit)
                            .help(cell.map { "\(weekdays[$0.weekday]) \(formatHourShort($0.hour)): \(DurationFormatter.short($0.totalSeconds))" } ?? "No data")
                    }
                }
            }
        }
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
                            Text(BrutalTheme.sectionLabel(5, "Detailed Breakdown"))
                                .geistSectionTitle()
                            Text("Full ranked table kept below the visualization dashboard")
                                .font(BrutalTheme.captionMono)
                                .foregroundColor(BrutalTheme.textTertiary)
                        }

                        Spacer()

                        Text(detailCountLabel)
                            .font(BrutalTheme.captionMono)
                            .foregroundColor(BrutalTheme.textTertiary)

                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(BrutalTheme.textTertiary)
                            .rotationEffect(.degrees(isDetailTableExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isDetailTableExpanded {
                    if groupBy == .app {
                        appDetailTable
                    } else {
                        categoryDetailTable
                    }
                }
            }
        }
    }

    private var detailCountLabel: String {
        switch groupBy {
        case .app:
            return "\(topApps.count) apps"
        case .category:
            return "\(topCategories.count) categories"
        }
    }

    private var appDetailTable: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("#")
                    .frame(width: 28, alignment: .leading)
                Text("APP")
                Spacer()
                Text("TIME")
                    .frame(width: 80, alignment: .trailing)
                Text("SESSIONS")
                    .frame(width: 70, alignment: .trailing)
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

                        Spacer(minLength: 8)

                        Text(DurationFormatter.short(app.totalSeconds))
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .frame(width: 80, alignment: .trailing)

                        Text("\(app.sessionCount)")
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: 70, alignment: .trailing)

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

    private var categoryDetailTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("#")
                    .frame(width: 28, alignment: .leading)
                Text("CATEGORY")
                Spacer()
                Text("TIME")
                    .frame(width: 80, alignment: .trailing)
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

            let catTotal = topCategories.reduce(0) { $0 + $1.totalSeconds }

            ForEach(Array(topCategories.enumerated()), id: \.element.id) { index, cat in
                let pct = catTotal > 0 ? cat.totalSeconds / catTotal * 100 : 0

                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Text(String(format: "%02d", index + 1))
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: 28, alignment: .leading)

                        Circle()
                            .fill(BrutalTheme.color(for: cat.category))
                            .frame(width: 8, height: 8)
                            .padding(.trailing, 6)

                        Text(verbatim: cat.category)
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Text(DurationFormatter.short(cat.totalSeconds))
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textPrimary)
                            .frame(width: 80, alignment: .trailing)

                        Text(String(format: "%.1f%%", pct))
                            .font(BrutalTheme.tableBody)
                            .foregroundColor(BrutalTheme.textTertiary)
                            .frame(width: 48, alignment: .trailing)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)

                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(BrutalTheme.color(for: cat.category).opacity(0.25))
                            .frame(width: geo.size.width * max(pct / 100, 0), height: 3)
                    }
                    .frame(height: 3)

                    if index < topCategories.count - 1 {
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
        let trace = PerformanceTrace.begin("TimingReviewView.loadData")
        isLoading = true
        defer {
            isLoading = false
            PerformanceTrace.end("TimingReviewView.loadData", startedAt: trace)
        }

        do {
            loadError = nil
            let snapshot = filters.snapshot

            let review = try await appEnvironment.dataService.fetchReviewData(
                filters: snapshot,
                topAppsLimit: 30,
                topCategoriesLimit: 20,
                dailyTopN: 5
            )

            topApps = review.topApps
            topCategories = review.topCategories
            trendPoints = review.trendPoints
            heatmapCells = review.heatmapCells
            periodSummary = review.periodSummary
            dailyBreakdown = review.dailyBreakdown

            #if os(macOS)
            AppIconProvider.shared.preload(bundleIDs: topApps.map(\.appName), size: 16, limit: 30)
            #endif
        } catch {
            loadError = error
        }
    }

    private func formatHourShort(_ hour: Int) -> String {
        if hour == 0 { return "12a" }
        if hour < 12 { return "\(hour)a" }
        if hour == 12 { return "12p" }
        return "\(hour - 12)p"
    }
}
