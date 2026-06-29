import Charts
import SwiftUI

private enum TrendChartMode: String, CaseIterable, Identifiable {
    case total = "Total"
    case stacked = "By App"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .total: return String(localized: "Total")
        case .stacked: return String(localized: "By App")
        }
    }
}

// MARK: - View

struct TrendsView: View {
    let filters: GlobalFilterStore

    @Environment(\.appEnvironment) private var appEnvironment
    @Environment(\.appNameDisplayMode) private var appNameDisplayMode
    @State private var trend: [TrendPoint] = []
    @State private var dailyBreakdown: [DailyAppBreakdown] = []
    @State private var hourlyAppData: [HourlyAppUsage] = []
    @State private var top5Apps: [String] = []
    @State private var appsForSelectedHour: [HourlyAppUsage] = []
    @State private var loadError: Error?
    @State private var hoveredDate: Date?
    @State private var selectedDate: Date?
    @State private var brushedRange: ClosedRange<Date>?
    @State private var chartMode: TrendChartMode = .total

    private static let hourlySelectionFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    private static let mediumDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter
    }()

    private static let hourlyAxisFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "ha"
        return formatter
    }()

    private static let dayAxisFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()
    
    // Loading state
    @State private var isLoading = true
    @State private var hasLoadedOnce = false
    
    /// Show skeleton only on initial load, not on subsequent filter changes
    private var showSkeleton: Bool {
        isLoading && !hasLoadedOnce
    }
    
    /// Whether we're showing hourly breakdown (Day granularity)
    private var isHourlyMode: Bool { filters.granularity == .day }
    
    /// The currently active date (selected takes priority over hovered)
    private var activeDate: Date? { selectedDate ?? hoveredDate }
    
    /// The selected hour (0-23) if in hourly mode
    private var selectedHour: Int? {
        guard isHourlyMode, let date = selectedDate else { return nil }
        return Calendar.current.component(.hour, from: date)
    }
    
    /// Deterministic color for an app name — consistent across all charts.
    private func colorForApp(_ app: String) -> Color {
        BrutalTheme.color(for: app, in: top5Apps)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Trends")
                            .geistPageTitle()
                        Text(filters.rangeLabel)
                            .geistMetadata()
                    }
                    Spacer()
                }

                if showSkeleton {
                    // Skeleton loader during initial load
                    TrendsSkeletonView()
                } else {
                    if let loadError {
                        DataLoadErrorView(error: loadError)
                    }

                    // Controls row
                    controlsRow

                    // Main chart
                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(isHourlyMode ? "HOURLY USAGE" : "\(filters.granularity.title.uppercased()) USAGE")
                                .font(BrutalTheme.headingFont)
                                .foregroundColor(BrutalTheme.textSecondary)
                                .tracking(1)

                            if chartMode == .total {
                                totalChart
                            } else {
                                stackedChart
                            }
                        }
                    }

                // Selection summary
                if let hoveredPoint {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 16) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("SELECTED")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundColor(BrutalTheme.textTertiary)
                                        .tracking(1)
                                    Text(label(for: hoveredPoint.date))
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(BrutalTheme.textPrimary)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("DURATION")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundColor(BrutalTheme.textTertiary)
                                        .tracking(1)
                                    Text(DurationFormatter.short(hoveredPoint.totalSeconds))
                                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                                        .foregroundColor(BrutalTheme.textPrimary)
                                }
                                Spacer()
                                
                                // Clear selection button (only if selected, not just hovered)
                                if selectedDate != nil {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            selectedDate = nil
                                        }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 16))
                                            .foregroundColor(BrutalTheme.textTertiary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            
                            // Detailed app breakdown table for hourly mode
                            if isHourlyMode, let selected = selectedDate, !appsForSelectedHour.isEmpty {
                                Divider()
                                    .background(BrutalTheme.border)
                                
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("APP BREAKDOWN")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundColor(BrutalTheme.textTertiary)
                                            .tracking(1)
                                        
                                        Spacer()
                                        
                                        Text(hourRangeLabel(for: selected))
                                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                                            .foregroundColor(BrutalTheme.textTertiary)
                                    }
                                    
                                    ForEach(appsForSelectedHour) { usage in
                                        HStack(spacing: 12) {
                                            // App icon placeholder
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(BrutalTheme.color(for: usage.appName, in: appsForSelectedHour.map(\.appName)))
                                                .frame(width: 24, height: 24)
                                            
                                            AppNameText(usage.appName)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundColor(BrutalTheme.textPrimary)
                                                .lineLimit(1)
                                            
                                            Spacer()
                                            
                                            Text(DurationFormatter.short(usage.totalSeconds))
                                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                                .foregroundColor(BrutalTheme.textSecondary)
                                            
                                            // Percentage of hour
                                            let percentage = (usage.totalSeconds / hoveredPoint.totalSeconds) * 100
                                            Text(String(format: "%.0f%%", percentage))
                                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                .foregroundColor(BrutalTheme.textTertiary)
                                                .frame(width: 40, alignment: .trailing)
                                        }
                                        .padding(.vertical, 4)
                                    }
                                }
                            }
                            
                            // Hint to click for details (only when hovering, not selected)
                            if isHourlyMode, selectedDate == nil {
                                Text("Click to see app breakdown")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(BrutalTheme.textTertiary)
                                    .italic()
                            }
                        }
                    }
                }

                // Brush selection (only for non-hourly modes)
                if let brushedRange, !isHourlyMode {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("BRUSH SELECTION")
                                .font(BrutalTheme.headingFont)
                                .foregroundColor(BrutalTheme.textSecondary)
                                .tracking(1)

                            Text("\(label(for: brushedRange.lowerBound)) → \(label(for: brushedRange.upperBound))")
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                                .foregroundColor(BrutalTheme.textPrimary)

                            HStack(spacing: 8) {
                                Button("Apply to Date Range") {
                                    applyBrushToGlobalFilters(brushedRange)
                                }
                                .buttonStyle(.bordered)
                                .tint(BrutalTheme.accent)

                                Button("Clear") {
                                    self.brushedRange = nil
                                }
                                .buttonStyle(.bordered)
                                .tint(BrutalTheme.danger)
                            }
                        }
                    }
                }

                // Stacked legend
                if chartMode == .stacked && !top5Apps.isEmpty {
                    GlassCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("TOP APPS")
                                .font(BrutalTheme.headingFont)
                                .foregroundColor(BrutalTheme.textSecondary)
                                .tracking(1)

                            HStack(spacing: 16) {
                                ForEach(top5Apps, id: \.self) { app in
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(colorForApp(app))
                                            .frame(width: 8, height: 8)
                                        AppNameText(app)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(BrutalTheme.textPrimary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }
                } // End of else block
            }
            .animation(.easeInOut(duration: 0.25), value: showSkeleton)
        }
        .scrollClipDisabled()
        .scrollIndicators(.never)
        .onScreenTask(.reports, id: reloadKey) {
            await loadTrend()
        }
        .onChange(of: selectedHour) { _, _ in
            refreshAppsForSelectedHour()
        }
    }

    // MARK: - Controls

    private var controlsRow: some View {
        HStack(spacing: 12) {
            // Chart mode toggle
            HStack(spacing: 6) {
                ForEach(TrendChartMode.allCases) { mode in
                    let isActive = chartMode == mode
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { chartMode = mode }
                    } label: {
                        Text(mode.displayName)
                    }
                    .buttonStyle(GeistSegmentedButtonStyle(isSelected: isActive))
                }
            }

            Spacer()
        }
    }

    // MARK: - Total chart

    private var totalChart: some View {
        Chart {
            ForEach(trend) { point in
                AreaMark(
                    x: .value("Date", point.date),
                    y: .value("Seconds", point.totalSeconds)
                )
                .foregroundStyle(BrutalTheme.neutralSignal.opacity(0.2).gradient)
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Seconds", point.totalSeconds)
                )
                .foregroundStyle(BrutalTheme.neutralSignal)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .interpolationMethod(.catmullRom)
            }

            // Selection indicator - use activeDate for precise positioning
            if let activeDate, let hoveredPoint {
                // Vertical rule at the precise selected position
                RuleMark(x: .value("Date", activeDate))
                    .foregroundStyle(BrutalTheme.textTertiary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))

                // Point on the curve at the hour's data point
                PointMark(
                    x: .value("Date", hoveredPoint.date),
                    y: .value("Seconds", hoveredPoint.totalSeconds)
                )
                .symbolSize(60)
                .foregroundStyle(BrutalTheme.neutralSignal)
            }
        }
        .chartYScale(domain: 0...(trend.map(\.totalSeconds).max() ?? 0) * 1.1)
        .animation(.easeInOut(duration: 0.4), value: trend.map(\.totalSeconds))
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(BrutalTheme.border)
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        Text(DurationFormatter.short(seconds))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.3))
                    .foregroundStyle(BrutalTheme.border)
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(shortAxisLabel(date))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case let .active(location):
                            // Only update hover if nothing is selected
                            if selectedDate == nil {
                                updateHoveredDate(locationX: location.x, proxy: proxy, geometry: geometry)
                            }
                        case .ended:
                            if selectedDate == nil {
                                hoveredDate = nil
                            }
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if isHourlyMode {
                                    // In hourly mode: drag to scrub through hours
                                    updateSelectedDate(locationX: value.location.x, proxy: proxy, geometry: geometry)
                                } else {
                                    // In other modes: brush selection
                                    updateBrush(
                                        startX: value.startLocation.x,
                                        currentX: value.location.x,
                                        proxy: proxy,
                                        geometry: geometry
                                    )
                                }
                            }
                            .onEnded { value in
                                if isHourlyMode {
                                    // Keep selection after drag ends
                                    updateSelectedDate(locationX: value.location.x, proxy: proxy, geometry: geometry)
                                }
                            }
                    )
                    .simultaneousGesture(
                        TapGesture()
                            .onEnded {
                                // Tap handling is done via drag gesture with minimumDistance: 0
                            }
                    )
            }
        }
        .frame(height: 340)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChartAccessibility.trendSummary(
            points: trend.map { ($0.date, $0.totalSeconds) },
            label: "Screen time trend"
        ))
    }

    // MARK: - Stacked area chart

    private var stackedChart: some View {
        let filtered = dailyBreakdown.filter { top5Apps.contains($0.appName) }

        return Chart(filtered) { entry in
            AreaMark(
                x: .value("Date", entry.date),
                y: .value("Seconds", entry.totalSeconds)
            )
            .foregroundStyle(by: .value("App", AppNameDisplay.displayName(for: entry.appName, mode: appNameDisplayMode)))
            .interpolationMethod(.catmullRom)
        }
        .chartForegroundStyleScale(
            domain: top5Apps.map { AppNameDisplay.displayName(for: $0, mode: appNameDisplayMode) },
            range: top5Apps.map { colorForApp($0) }
        )
        .animation(.easeInOut(duration: 0.4), value: dailyBreakdown.map(\.totalSeconds))
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    .foregroundStyle(BrutalTheme.border)
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        Text(DurationFormatter.short(seconds))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.3))
                    .foregroundStyle(BrutalTheme.border)
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(shortAxisLabel(date))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(BrutalTheme.textTertiary)
                    }
                }
            }
        }
        .frame(height: 340)
    }

    // MARK: - Helpers

    private var reloadKey: String {
        [
            String(filters.startDate.timeIntervalSince1970),
            String(filters.endDate.timeIntervalSince1970),
            filters.granularity.rawValue,
            String(filters.refreshToken),
        ].joined(separator: "::")
    }

    private var hoveredPoint: TrendPoint? {
        guard let activeDate else { return nil }
        
        if isHourlyMode {
            // In hourly mode, find the trend point for the hour containing the active date
            let calendar = Calendar.current
            let hour = calendar.component(.hour, from: activeDate)
            return trend.first { calendar.component(.hour, from: $0.date) == hour }
        } else {
            return trend.min { abs($0.date.timeIntervalSince(activeDate)) < abs($1.date.timeIntervalSince(activeDate)) }
        }
    }

    private func updateHoveredDate(locationX: CGFloat, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { hoveredDate = nil; return }
        let plotRect = geometry[plotFrame]
        let relativeX = locationX - plotRect.origin.x
        guard relativeX >= 0, relativeX <= plotRect.width,
              let date: Date = proxy.value(atX: relativeX) else { hoveredDate = nil; return }
        hoveredDate = date
    }
    
    private func updateSelectedDate(locationX: CGFloat, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let plotRect = geometry[plotFrame]
        let relativeX = locationX - plotRect.origin.x
        guard relativeX >= 0, relativeX <= plotRect.width else { return }
        
        // Calculate time directly from pixel position for precise minute-level control
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: filters.startDate)
        
        // Map pixel position to time of day (0-24 hours)
        let fraction = relativeX / plotRect.width
        let totalSecondsInDay: Double = 24 * 60 * 60
        let secondsFromMidnight = fraction * totalSecondsInDay
        
        // Create precise date from seconds
        let preciseDate = dayStart.addingTimeInterval(secondsFromMidnight)
        
        // Clamp to valid range
        let dayEnd = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: dayStart) ?? dayStart
        let clampedDate = min(max(preciseDate, dayStart), dayEnd)
        
        selectedDate = clampedDate
        hoveredDate = nil
    }

    private func updateBrush(startX: CGFloat, currentX: CGFloat, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let plotRect = geometry[plotFrame]
        guard let startDate: Date = proxy.value(atX: startX - plotRect.origin.x),
              let currentDate: Date = proxy.value(atX: currentX - plotRect.origin.x) else { return }
        let lower = min(startDate, currentDate)
        let upper = max(startDate, currentDate)
        brushedRange = abs(upper.timeIntervalSince(lower)) < 60 ? nil : lower...upper
    }

    private func applyBrushToGlobalFilters(_ range: ClosedRange<Date>) {
        let calendar = Calendar.current
        filters.startDate = calendar.startOfDay(for: range.lowerBound)
        filters.endDate = calendar.startOfDay(for: range.upperBound)
    }

    private func label(for date: Date) -> String {
        if isHourlyMode {
            // Show exact time with minutes for precise selection
            return Self.hourlySelectionFormatter.string(from: date)
        } else {
            return Self.mediumDateFormatter.string(from: date)
        }
    }
    
    /// Label showing the hour range for the breakdown (e.g., "7:00 AM - 8:00 AM")
    private func hourRangeLabel(for date: Date) -> String {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: date)
        
        let hourStart = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date) ?? date
        let hourEnd = calendar.date(bySettingHour: hour, minute: 59, second: 59, of: date) ?? date
        
        return "\(Self.hourlySelectionFormatter.string(from: hourStart)) – \(Self.hourlySelectionFormatter.string(from: hourEnd))"
    }

    private func shortAxisLabel(_ date: Date) -> String {
        (isHourlyMode ? Self.hourlyAxisFormatter : Self.dayAxisFormatter).string(from: date)
    }

    private func refreshTopApps() {
        var totals: [String: Double] = [:]
        for entry in dailyBreakdown {
            totals[entry.appName, default: 0] += entry.totalSeconds
        }
        top5Apps = totals.sorted { $0.value > $1.value }
            .prefix(5)
            .map(\.key)
    }

    private func refreshAppsForSelectedHour() {
        guard let hour = selectedHour else {
            appsForSelectedHour = []
            return
        }
        appsForSelectedHour = hourlyAppData
            .filter { $0.hour == hour }
            .sorted { $0.totalSeconds > $1.totalSeconds }
    }

    private func refreshDerivedData() {
        refreshTopApps()
        refreshAppsForSelectedHour()
    }

    private func loadTrend() async {
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
        }
        
        do {
            loadError = nil
            let snapshot = filters.snapshot
            
            // Clear selection when data changes
            selectedDate = nil
            hoveredDate = nil
            appsForSelectedHour = []

            let trendData = try await appEnvironment.dataService.fetchTrendData(filters: snapshot, topN: 5)
            trend = trendData.trend
            dailyBreakdown = trendData.dailyBreakdown
            hourlyAppData = trendData.hourlyAppData
            refreshDerivedData()

            #if os(macOS)
            AppIconProvider.shared.preload(
                bundleIDs: Array(Set(trendData.dailyBreakdown.map(\.appName) + trendData.hourlyAppData.map(\.appName))),
                size: 24,
                limit: 40
            )
            #endif
        } catch {
            loadError = error
            trend = []
            dailyBreakdown = []
            hourlyAppData = []
            refreshDerivedData()
        }
    }
}
