import Charts
import SwiftUI

// MARK: - Timing-style Reports View
// Exportable time reports with date range selection, grouping, and chart visualizations.

struct TimingReportsView: View {
    let filters: GlobalFilterStore

    @Environment(\.appEnvironment) private var appEnvironment
    @Environment(\.appNameDisplayMode) private var appNameDisplayMode

    @State private var topApps: [AppUsageSummary] = []
    @State private var topCategories: [CategoryUsageSummary] = []
    @State private var trendPoints: [TrendPoint] = []
    @State private var periodSummary: PeriodSummary?
    @State private var weekdayAverages: [WeekdayAverage] = []
    @State private var isLoading = true
    @State private var loadError: Error?
    @State private var reportGrouping: ReportGrouping = .app
    @State private var selectedExportFormat: ExportFormat = .csv
    @State private var isExporting = false
    @State private var exportErrorMessage: String?

    enum ReportGrouping: String, CaseIterable {
        case app = "By App"
        case category = "By Category"
        case day = "By Day"

        var displayName: String {
            switch self {
            case .app: return String(localized: "By App")
            case .category: return String(localized: "By Category")
            case .day: return String(localized: "By Day")
            }
        }
    }

    private static let supportedFormats: [ExportFormat] = ExportFormat.allCases

    private var totalSeconds: Double {
        periodSummary?.totalSeconds ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                reportControls

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 200)
                } else if let loadError {
                    DataLoadErrorView(error: loadError)
                } else {
                    reportSummaryCards
                    reportChart
                    reportWeekdayChart
                    reportTable
                }
            }
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .onScreenTask(.reports, id: "\(filters.rangeLabel)\(filters.granularity.rawValue)\(filters.refreshToken)") {
            await loadData()
        }
        .alert("Export failed", isPresented: Binding(
            get: { exportErrorMessage != nil },
            set: { if !$0 { exportErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "Unknown error")
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reports")
                    .geistPageTitle()

                Text(filters.rangeLabel)
                    .geistMetadata()
            }

            Spacer()

            // Export button
            Button {
                exportReport()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                        .font(ScaledFont(size: 13, weight: .semibold))
                    Text(isExporting ? "Exporting…" : "Export")
                        .font(ScaledFont(size: 12, weight: .semibold))
                }
            }
            .buttonStyle(GeistPrimaryButtonStyle())
            .disabled(isExporting)
        }
    }

    // MARK: - Report Controls

    private var reportControls: some View {
        HStack(spacing: 16) {
            Picker("Group by", selection: $reportGrouping) {
                ForEach(ReportGrouping.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)

            Spacer()

            Picker("Format", selection: $selectedExportFormat) {
                ForEach(Self.supportedFormats) { format in
                    Text(format.displayName).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
        }
    }

    // MARK: - Summary Cards

    private var reportSummaryCards: some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12),
        ]

        return LazyVGrid(columns: columns, spacing: 12) {
            reportStatCard(
                title: "TOTAL TIME",
                value: DurationFormatter.short(totalSeconds),
                subtitle: filters.rangeLabel,
                color: BrutalTheme.accent
            )
            reportStatCard(
                title: "APPS TRACKED",
                value: "\(topApps.count)",
                subtitle: "\(topCategories.count) categories",
                color: BrutalTheme.accentHover
            )
            reportStatCard(
                title: "TOP APP",
                value: periodSummary.map { AppNameDisplay.displayName(for: $0.topAppName, mode: appNameDisplayMode) } ?? "N/A",
                subtitle: periodSummary.map { DurationFormatter.short($0.topAppSeconds) } ?? "",
                color: BrutalTheme.positive
            )
        }
    }

    private func reportStatCard(title: LocalizedStringKey, value: String, subtitle: String, color: Color) -> some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(ScaledFont(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textTertiary)
                    .tracking(1)

                Text(verbatim: value)
                    .font(ScaledFont(size: 18, weight: .bold, design: .monospaced))
                    .foregroundColor(BrutalTheme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)

                Text(verbatim: subtitle)
                    .font(BrutalTheme.captionMono)
                    .foregroundColor(color)
            }
        }
    }

    // MARK: - Report Chart

    private var reportChart: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(1, reportChartTitle))
                    .geistSectionTitle()

                reportChartContent
            }
        }
    }

    private var reportChartTitle: String {
        switch reportGrouping {
        case .app: return "App Distribution"
        case .category: return "Category Distribution"
        case .day: return "Daily Time"
        }
    }

    @ViewBuilder
    private var reportChartContent: some View {
        switch reportGrouping {
        case .app:
            if topApps.isEmpty {
                emptyChartMessage("No app data available.")
            } else {
                Chart(Array(topApps.prefix(10))) { app in
                    BarMark(
                        x: .value("Hours", app.totalSeconds / 3600),
                        y: .value("App", AppNameDisplay.displayName(for: app.appName, mode: appNameDisplayMode))
                    )
                    .foregroundStyle(BrutalTheme.accent.opacity(0.75))
                    .cornerRadius(4)
                }
                .chartXAxis { hoursXAxisMarks }
                .chartYAxis { truncatedLabelYAxisMarks }
                .frame(height: 240)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("App distribution")
                .accessibilityValue(ChartAccessibility.durationBarSummary(items: topApps.prefix(10).map { (AppNameDisplay.displayName(for: $0.appName, mode: appNameDisplayMode), $0.totalSeconds) }, label: "App distribution"))
            }

        case .category:
            if topCategories.isEmpty {
                emptyChartMessage("No category data available.")
            } else {
                Chart(Array(topCategories.prefix(10))) { category in
                    BarMark(
                        x: .value("Hours", category.totalSeconds / 3600),
                        y: .value("Category", category.category)
                    )
                    .foregroundStyle(BrutalTheme.color(for: category.category))
                    .cornerRadius(4)
                }
                .chartXAxis { hoursXAxisMarks }
                .chartYAxis { truncatedLabelYAxisMarks }
                .frame(height: 240)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Category distribution")
                .accessibilityValue(ChartAccessibility.durationBarSummary(items: topCategories.prefix(10).map { ($0.category, $0.totalSeconds) }, label: "Category distribution"))
            }

        case .day:
            if trendPoints.isEmpty {
                emptyChartMessage("No trend data available.")
            } else {
                Chart(trendPoints) { point in
                    BarMark(
                        x: .value("Date", point.date, unit: .day),
                        y: .value("Hours", point.totalSeconds / 3600)
                    )
                    .foregroundStyle(BrutalTheme.accent.opacity(0.7))
                    .cornerRadius(4)
                }
                .chartYAxis { hoursYAxisMarks }
                .frame(height: 200)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Daily time")
                .accessibilityValue(ChartAccessibility.trendSummary(points: trendPoints.map { ($0.date, $0.totalSeconds) }, label: "Daily time"))
            }
        }
    }

    /// Y-axis labels that truncate/scale instead of squeezing the plot area when names are long.
    @AxisContentBuilder
    private var truncatedLabelYAxisMarks: some AxisContent {
        AxisMarks(position: .leading) { value in
            AxisValueLabel {
                if let name = value.as(String.self) {
                    Text(verbatim: name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: 140, alignment: .trailing)
                }
            }
        }
    }

    private var hoursXAxisMarks: some AxisContent {
        AxisMarks(position: .bottom) { value in
            AxisGridLine()
            AxisValueLabel {
                if let hours = value.as(Double.self) {
                    Text(String(format: "%.0fh", hours))
                        .font(BrutalTheme.captionMono)
                }
            }
        }
    }

    private var hoursYAxisMarks: some AxisContent {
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

    private func emptyChartMessage(_ message: LocalizedStringKey) -> some View {
        Text(message)
            .font(BrutalTheme.bodyMono)
            .foregroundColor(BrutalTheme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 20)
    }

    // MARK: - Weekday Chart

    private var reportWeekdayChart: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(2, "Weekday Averages"))
                    .geistSectionTitle()

                if weekdayAverages.isEmpty {
                    Text("Not enough data for weekday averages.")
                        .font(BrutalTheme.bodyMono)
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 20)
                } else {
                    let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

                    Chart(weekdayAverages) { avg in
                        BarMark(
                            x: .value("Day", weekdays[avg.weekday]),
                            y: .value("Hours", avg.averageSeconds / 3600)
                        )
                        .foregroundStyle(BrutalTheme.accent.gradient)
                        .cornerRadius(4)
                        .annotation(position: .top, alignment: .center, spacing: 4) {
                            Text(DurationFormatter.short(avg.averageSeconds))
                                .font(ScaledFont(size: 8, weight: .medium, design: .monospaced))
                                .foregroundColor(BrutalTheme.textTertiary)
                        }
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
                    .frame(height: 180)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Weekday averages")
                    .accessibilityValue(ChartAccessibility.durationBarSummary(items: weekdayAverages.map { (weekdays[$0.weekday], $0.averageSeconds) }, label: "Weekday averages"))
                }
            }
        }
    }

    // MARK: - Report Table

    private var reportTable: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(BrutalTheme.sectionLabel(3, "Report Data"))
                    .geistSectionTitle()

                Group {
                    switch reportGrouping {
                    case .app:
                        appReportTable
                    case .category:
                        categoryReportTable
                    case .day:
                        dayReportTable
                    }
                }
            }
        }
    }

    private var appReportTable: some View {
        VStack(spacing: 0) {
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
            .padding(.bottom, 6)

            Rectangle()
                .fill(BrutalTheme.borderStrong)
                .frame(height: 1)

            ForEach(Array(topApps.enumerated()), id: \.element.id) { index, app in
                let pct = totalSeconds > 0 ? app.totalSeconds / totalSeconds * 100 : 0

                HStack(spacing: 0) {
                    Text(String(format: "%02d", index + 1))
                        .font(BrutalTheme.tableBody)
                        .foregroundColor(BrutalTheme.textTertiary)
                        .frame(width: 28, alignment: .leading)

                    #if os(macOS)
                    AppIconView(bundleID: app.appName, size: 14)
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
                .padding(.vertical, 6)

                if index < topApps.count - 1 {
                    Rectangle()
                        .fill(BrutalTheme.border)
                        .frame(height: 0.5)
                }
            }
        }
    }

    private var categoryReportTable: some View {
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
            .padding(.bottom, 6)

            Rectangle()
                .fill(BrutalTheme.borderStrong)
                .frame(height: 1)

            let catTotal = topCategories.reduce(0) { $0 + $1.totalSeconds }

            ForEach(Array(topCategories.enumerated()), id: \.element.id) { index, cat in
                let pct = catTotal > 0 ? cat.totalSeconds / catTotal * 100 : 0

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
                .padding(.vertical, 6)

                if index < topCategories.count - 1 {
                    Rectangle()
                        .fill(BrutalTheme.border)
                        .frame(height: 0.5)
                }
            }
        }
    }

    private var dayReportTable: some View {
        VStack(spacing: 0) {
            HStack {
                Text("DATE")
                Spacer()
                Text("TIME")
                    .frame(width: 80, alignment: .trailing)
            }
            .font(BrutalTheme.tableHeader)
            .foregroundColor(BrutalTheme.textTertiary)
            .tracking(0.5)
            .padding(.horizontal, 4)
            .padding(.bottom, 6)

            Rectangle()
                .fill(BrutalTheme.borderStrong)
                .frame(height: 1)

            let formatter = DateFormatter()

            ForEach(Array(trendPoints.enumerated()), id: \.element.id) { index, point in
                HStack(spacing: 0) {
                    Text({
                        formatter.dateStyle = .medium
                        return formatter.string(from: point.date)
                    }())
                        .font(BrutalTheme.tableBody)
                        .foregroundColor(BrutalTheme.textPrimary)

                    Spacer()

                    Text(DurationFormatter.short(point.totalSeconds))
                        .font(BrutalTheme.tableBody)
                        .foregroundColor(BrutalTheme.textPrimary)
                        .frame(width: 80, alignment: .trailing)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)

                if index < trendPoints.count - 1 {
                    Rectangle()
                        .fill(BrutalTheme.border)
                        .frame(height: 0.5)
                }
            }
        }
    }

    // MARK: - Export

    private func exportReport() {
        isExporting = true
        exportErrorMessage = nil

        Task {
            defer { isExporting = false }
            let snapshot = filters.snapshot

            do {
                let url = try await appEnvironment.exportCoordinator.export(
                    format: selectedExportFormat,
                    from: .reports,
                    filters: snapshot
                )

                #if os(macOS)
                NSWorkspace.shared.open(url.deletingLastPathComponent())
                #endif
            } catch {
                exportErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Data Loading

    private func loadData() async {
        let trace = PerformanceTrace.begin("TimingReportsView.loadData")
        isLoading = true
        defer {
            isLoading = false
            PerformanceTrace.end("TimingReportsView.loadData", startedAt: trace)
        }

        do {
            loadError = nil
            let snapshot = filters.snapshot

            let reportData = try await appEnvironment.dataService.fetchReportData(
                filters: snapshot,
                topAppsLimit: 50,
                topCategoriesLimit: 20
            )

            topApps = reportData.topApps
            topCategories = reportData.topCategories
            trendPoints = reportData.trendPoints
            periodSummary = reportData.periodSummary
            weekdayAverages = reportData.weekdayAverages

            #if os(macOS)
            AppIconProvider.shared.preload(bundleIDs: reportData.topApps.map(\.appName), size: 14, limit: 50)
            #endif
        } catch {
            loadError = error
        }
    }
}
