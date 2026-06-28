import Foundation

/// Top-level runtime mode for swapping live local data/effects with safe demo data.
enum AppMode: Sendable, Equatable {
    case live
    case demo
}

// MARK: - Demo screen-time data

final class DemoScreenTimeDataService: ScreenTimeDataServing {
    fileprivate struct DemoUsageSession: Sendable {
        let appName: String
        let startTime: Date
        let durationSeconds: Double

        var endTime: Date { startTime.addingTimeInterval(durationSeconds) }
    }

    private let calendar: Calendar
    private let sessions: [DemoUsageSession]
    private let categoryByApp: [String: String]

    init(now: Date = Date(), calendar: Calendar = .current) {
        self.calendar = calendar
        self.categoryByApp = [
            "com.apple.Terminal": "Development",
            "com.apple.Safari": "Research",
            "com.apple.mail": "Communication",
            "com.apple.MobileSMS": "Communication",
            "com.apple.Notes": "Planning",
            "com.apple.iCal": "Planning",
            "com.apple.reminders": "Planning",
            "com.apple.Preview": "Productivity",
            "com.apple.Photos": "Creative",
            "com.apple.Music": "Entertainment",
            "com.apple.finder": "System"
        ]
        self.sessions = Self.makeSessions(now: now, calendar: calendar)
    }

    func fetchOverviewData(filters: FilterSnapshot, topAppsLimit: Int) async throws -> OverviewScreenData {
        let filtered = filteredSessions(filters)
        return OverviewScreenData(
            topApps: topApps(from: filtered, limit: topAppsLimit),
            hourlyUsage: hourlyAppUsage(from: filtered),
            periodSummary: periodSummary(filters: filters),
            periodDelta: periodDelta(filters: filters)
        )
    }

    func fetchDashboardComposite(filters: FilterSnapshot, topAppsLimit: Int) async throws -> DashboardCompositeData {
        let filtered = filteredSessions(filters)
        let heatmap = heatmap(from: filtered)
        return DashboardCompositeData(
            summary: dashboardSummary(filters: filters),
            topApps: topApps(from: filtered, limit: topAppsLimit),
            longestSession: longestSession(from: filtered),
            periodSummary: periodSummary(filters: filters),
            sparklinePoints: sparkline(filters: filters, maxPoints: 30),
            hourlyTrendPoints: hourlyTrend(filters: filters),
            heatmapCells: heatmap,
            heatmapMax: heatmap.map(\.totalSeconds).max() ?? 0,
            insights: insights(filters: filters),
            periodDelta: periodDelta(filters: filters)
        )
    }

    func fetchReportData(filters: FilterSnapshot, topAppsLimit: Int, topCategoriesLimit: Int) async throws -> ReportScreenData {
        let filtered = filteredSessions(filters)
        return ReportScreenData(
            topApps: topApps(from: filtered, limit: topAppsLimit),
            topCategories: topCategories(from: filtered, limit: topCategoriesLimit),
            trendPoints: trend(filters: filters),
            periodSummary: periodSummary(filters: filters),
            weekdayAverages: weekdayAverages(from: filtered)
        )
    }

    func fetchReviewData(filters: FilterSnapshot, topAppsLimit: Int, topCategoriesLimit: Int, dailyTopN: Int) async throws -> ReviewScreenData {
        let filtered = filteredSessions(filters)
        return ReviewScreenData(
            topApps: topApps(from: filtered, limit: topAppsLimit),
            topCategories: topCategories(from: filtered, limit: topCategoriesLimit),
            trendPoints: trend(filters: filters),
            heatmapCells: heatmap(from: filtered),
            periodSummary: periodSummary(filters: filters),
            dailyBreakdown: dailyBreakdown(from: filtered, topNPerDay: dailyTopN)
        )
    }

    func fetchTrendData(filters: FilterSnapshot, topN: Int) async throws -> TrendScreenData {
        let filtered = filteredSessions(filters)
        return TrendScreenData(
            trend: trend(filters: filters),
            dailyBreakdown: dailyBreakdown(from: filtered, topNPerDay: topN),
            hourlyAppData: hourlyAppUsage(from: filtered)
        )
    }

    func fetchCalendarMonthData(filters: FilterSnapshot, topN: Int) async throws -> CalendarMonthData {
        let filtered = filteredSessions(filters)
        var totals: [Date: Double] = [:]
        for session in filtered {
            totals[calendar.startOfDay(for: session.startTime), default: 0] += session.durationSeconds
        }
        return CalendarMonthData(dailyTotals: totals, dailyApps: Dictionary(grouping: dailyBreakdown(from: filtered, topNPerDay: topN), by: { calendar.startOfDay(for: $0.date) }))
    }

    func fetchCalendarDayData(date: Date) async throws -> CalendarDayData {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? date
        let filter = FilterSnapshot(startDate: start, endDate: end, granularity: .day)
        let filtered = filteredSessions(filter)
        return CalendarDayData(hourlyData: hourlyAppUsage(from: filtered), sessions: rawSessions(from: filtered, limit: filtered.count))
    }

    func fetchCalendarWeekData(weekStart: Date) async throws -> CalendarWeekData {
        let start = calendar.startOfDay(for: weekStart)
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? weekStart
        let filtered = filteredSessions(FilterSnapshot(startDate: start, endDate: end, granularity: .week))
        let byDay = Dictionary(grouping: filtered) { calendar.startOfDay(for: $0.startTime) }
        return CalendarWeekData(
            hourlyByDay: byDay.mapValues { hourlyAppUsage(from: $0) },
            rawSessionsByDay: byDay.mapValues { rawSessions(from: $0, limit: $0.count) }
        )
    }

    func fetchDetailsData(filters: FilterSnapshot, selectedApp: String?, sessionLimit: Int) async throws -> DetailsScreenData {
        var filtered = filteredSessions(filters)
        if let selectedApp, !selectedApp.isEmpty {
            filtered = filtered.filter { $0.appName == selectedApp }
        }
        let allForFilters = filteredSessions(filters)
        return DetailsScreenData(
            sessions: rawSessions(from: filtered, limit: sessionLimit),
            totalSessionCount: filtered.count,
            totalSeconds: filtered.reduce(0) { $0 + $1.durationSeconds },
            uniqueAppCount: Set(filtered.map(\.appName)).count,
            appFilterOptions: topApps(from: allForFilters, limit: 100)
        )
    }

    func fetchDetailsAnalytics(filters: FilterSnapshot) async throws -> DetailsAnalyticsData {
        let filtered = filteredSessions(filters).sorted { $0.startTime < $1.startTime }
        return DetailsAnalyticsData(contextSwitches: contextSwitchRate(from: filtered), transitions: appTransitions(from: filtered, limit: 12))
    }

    func fetchDashboardSummary(filters: FilterSnapshot) async throws -> DashboardSummary { dashboardSummary(filters: filters) }
    func fetchTrend(filters: FilterSnapshot) async throws -> [TrendPoint] { trend(filters: filters) }
    func fetchDailyAppBreakdown(filters: FilterSnapshot, topN: Int) async throws -> [DailyAppBreakdown] { dailyBreakdown(from: filteredSessions(filters), topNPerDay: topN) }
    func fetchTopApps(filters: FilterSnapshot, limit: Int) async throws -> [AppUsageSummary] { topApps(from: filteredSessions(filters), limit: limit) }
    func fetchTopCategories(filters: FilterSnapshot, limit: Int) async throws -> [CategoryUsageSummary] { topCategories(from: filteredSessions(filters), limit: limit) }
    func fetchSessionBuckets(filters: FilterSnapshot) async throws -> [SessionBucket] { sessionBuckets(from: filteredSessions(filters)) }
    func fetchHeatmap(filters: FilterSnapshot) async throws -> [HeatmapCell] { heatmap(from: filteredSessions(filters)) }
    func fetchHeatmapCellAppUsage(filters: FilterSnapshot) async throws -> [HeatmapCellAppUsage] { heatmapAppUsage(from: filteredSessions(filters)) }
    func fetchFocusDays(filters: FilterSnapshot) async throws -> [FocusDay] { focusDays(from: filteredSessions(filters)) }
    func fetchHourlyAppUsage(for date: Date) async throws -> [HourlyAppUsage] { try await fetchCalendarDayData(date: date).hourlyData }
    func fetchCategoryMappings() async throws -> [AppCategoryMapping] { categoryByApp.map { AppCategoryMapping(appName: $0.key, category: $0.value) }.sorted { $0.appName < $1.appName } }
    func saveCategoryMapping(appName: String, category: String) async throws {}
    func deleteCategoryMapping(appName: String) async throws {}
    func fetchTodaySummary() async throws -> TodaySummary {
        let start = calendar.startOfDay(for: Date())
        let today = filteredSessions(FilterSnapshot(startDate: start, endDate: Date(), granularity: .day))
        let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: start) ?? start
        let yesterday = filteredSessions(FilterSnapshot(startDate: yesterdayStart, endDate: start, granularity: .day))
        let hourly = Dictionary(grouping: today) { calendar.component(.hour, from: $0.startTime) }.mapValues { $0.reduce(0) { $0 + $1.durationSeconds } }
        let peak = hourly.max { $0.value < $1.value }
        let apps = topApps(from: today, limit: 1)
        return TodaySummary(todayTotalSeconds: today.totalSeconds, yesterdayTotalSeconds: yesterday.totalSeconds, peakHour: peak?.key ?? 0, peakHourSeconds: peak?.value ?? 0, appsUsedCount: Set(today.map(\.appName)).count, topAppName: apps.first?.appName ?? "None", topAppSeconds: apps.first?.totalSeconds ?? 0)
    }
    func fetchPeriodSummary(filters: FilterSnapshot) async throws -> PeriodSummary { periodSummary(filters: filters) }
    func fetchRecentSparkline(days: Int) async throws -> [SparklinePoint] {
        let end = Date()
        let start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
        return sparkline(filters: FilterSnapshot(startDate: start, endDate: end, granularity: .day), maxPoints: days)
    }
    func fetchSparkline(filters: FilterSnapshot) async throws -> [SparklinePoint] { sparkline(filters: filters, maxPoints: 60) }
    func fetchLongestSession(filters: FilterSnapshot) async throws -> LongestSession? { longestSession(from: filteredSessions(filters)) }
    func fetchContextSwitchRate(filters: FilterSnapshot) async throws -> [ContextSwitchPoint] { contextSwitchRate(from: filteredSessions(filters)) }
    func fetchAppTransitions(filters: FilterSnapshot, limit: Int) async throws -> [AppTransition] { appTransitions(from: filteredSessions(filters), limit: limit) }
    func fetchWeekdayAverages(filters: FilterSnapshot) async throws -> [WeekdayAverage] { weekdayAverages(from: filteredSessions(filters)) }
    func fetchPeriodComparison(current: FilterSnapshot, previous: FilterSnapshot) async throws -> PeriodDelta { periodDelta(current: filteredSessions(current), previous: filteredSessions(previous)) }
    func generateInsights(filters: FilterSnapshot) async throws -> [Insight] { insights(filters: filters) }
    func fetchRawSessions(filters: FilterSnapshot) async throws -> [RawSession] { rawSessions(from: filteredSessions(filters), limit: Int.max) }
    func fetchRawSessionCount(filters: FilterSnapshot) async throws -> Int { filteredSessions(filters).count }

    func fetchCursorHeatmap(startDate: Date, endDate: Date, screenID: Int?, bundleID: String?) async throws -> [CursorHeatmapBin] {
        (0..<28).map { CursorHeatmapBin(screenID: screenID ?? 1, binX: 18 + ($0 % 7), binY: 10 + ($0 / 7), samples: 20 + (($0 * 13) % 80)) }
    }
    func fetchTopTypedWords(startDate: Date, endDate: Date, bundleID: String?, limit: Int) async throws -> [TypedWordRow] {
        ["refactor", "timeline", "focus", "design", "query", "export", "demo", "review"].prefix(limit).enumerated().map { TypedWordRow(word: $0.element, count: 86 - ($0.offset * 7)) }
    }
    func fetchTopTypedKeys(startDate: Date, endDate: Date, limit: Int) async throws -> [TypedKeyRow] {
        [(49, "Space"), (36, "Return"), (51, "Delete"), (0, "A"), (1, "S")].prefix(limit).enumerated().map { TypedKeyRow(keyCode: $0.element.0, label: $0.element.1, count: 420 - ($0.offset * 45)) }
    }
    func fetchTypingIntensity(startDate: Date, endDate: Date, granularity: IntensityGranularity) async throws -> [IntensityPoint] {
        (0..<24).compactMap { offset in calendar.date(byAdding: .hour, value: -offset, to: endDate).map { IntensityPoint(date: $0, count: 80 + ((offset * 17) % 140)) } }.reversed()
    }
    func fetchInputTrackingScreenIDs(startDate: Date, endDate: Date) async throws -> [Int] { [1] }
    func fetchInputTrackingBundleIDs(startDate: Date, endDate: Date) async throws -> [String] { ["com.apple.Terminal", "com.apple.Safari", "com.apple.Notes"] }
    func fetchClickLocations(startDate: Date, endDate: Date, screenID: Int?, bundleID: String?, limit: Int) async throws -> [ClickLocation] {
        (0..<min(limit, 80)).map { ClickLocation(x: 420 + Double(($0 * 31) % 900), y: 180 + Double(($0 * 47) % 520), screenID: screenID ?? 1) }
    }
    func fetchRawKeystrokeEvents(startDate: Date, endDate: Date, limit: Int) async throws -> [RawKeystrokeEvent] { [] }
    func fetchRawKeystrokeEventCount(startDate: Date, endDate: Date) async throws -> Int { 2840 }
    func fetchRawMouseEvents(startDate: Date, endDate: Date, limit: Int) async throws -> [RawMouseEvent] { [] }
    func fetchRawMouseEventCount(startDate: Date, endDate: Date) async throws -> Int { 960 }

    private static func makeSessions(now: Date, calendar: Calendar) -> [DemoUsageSession] {
        let apps = [
            "com.apple.Terminal",
            "com.apple.Safari",
            "com.apple.mail",
            "com.apple.MobileSMS",
            "com.apple.Notes",
            "com.apple.iCal",
            "com.apple.reminders",
            "com.apple.Preview",
            "com.apple.Photos",
            "com.apple.Music",
            "com.apple.finder"
        ]
        var result: [DemoUsageSession] = []
        let today = calendar.startOfDay(for: now)
        for dayOffset in -89...0 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            let workdayMultiplier = (weekday == 1 || weekday == 7) ? 0.45 : 1.0
            for index in 0..<apps.count {
                let baseHour = [9, 10, 11, 13, 14, 15, 16, 19, 20, 17, 21][index]
                guard let start = calendar.date(bySettingHour: baseHour, minute: (index * 11 + abs(dayOffset)) % 50, second: 0, of: day) else { continue }
                let wave = Double((abs(dayOffset) * (index + 3)) % 9) / 10.0
                let baseMinutes = [72, 34, 48, 26, 52, 31, 24, 38, 12, 22, 18][index]
                let duration = Double(baseMinutes) * 60 * workdayMultiplier * (0.75 + wave)
                if duration > 7 * 60 {
                    result.append(DemoUsageSession(appName: apps[index], startTime: start, durationSeconds: duration))
                }
            }
        }

        // The live "Today" filter ends at the current time, so a demo opened in
        // the morning should still look rich instead of waiting for fake 9–5
        // sessions to begin. Backfill a believable current-day trail ending a
        // few minutes ago.
        var cursor = now.addingTimeInterval(-5 * 60)
        let recentTodaySessions: [(app: String, minutes: Double)] = [
            ("com.apple.Terminal", 48),
            ("com.apple.Safari", 18),
            ("com.apple.mail", 31),
            ("com.apple.MobileSMS", 12),
            ("com.apple.Notes", 36),
            ("com.apple.iCal", 20),
            ("com.apple.reminders", 24),
            ("com.apple.Preview", 8),
            ("com.apple.Photos", 22),
            ("com.apple.Music", 16)
        ]
        for (index, item) in recentTodaySessions.enumerated() {
            var duration = item.minutes * 60
            var start = cursor.addingTimeInterval(-duration)
            if start < today {
                start = today.addingTimeInterval(Double(index + 1) * 4 * 60)
                duration = min(duration, max(0, cursor.timeIntervalSince(start) - 60))
            }
            if duration >= 5 * 60, start >= today, start <= now {
                result.append(DemoUsageSession(appName: item.app, startTime: start, durationSeconds: duration))
            }
            cursor = start.addingTimeInterval(-Double(4 + (index % 3) * 3) * 60)
            if cursor <= today { break }
        }

        return result.sorted { $0.startTime < $1.startTime }
    }

    private func filteredSessions(_ filters: FilterSnapshot) -> [DemoUsageSession] {
        sessions.filter { session in
            guard session.startTime >= filters.startDate && session.startTime <= filters.endDate else { return false }
            guard filters.selectedApps.isEmpty || filters.selectedApps.contains(session.appName) else { return false }
            let category = categoryByApp[session.appName] ?? "Other"
            guard filters.selectedCategories.isEmpty || filters.selectedCategories.contains(category) else { return false }
            if let min = filters.minDurationSeconds, session.durationSeconds < min { return false }
            if let max = filters.maxDurationSeconds, session.durationSeconds > max { return false }
            let weekday = calendar.component(.weekday, from: session.startTime) - 1
            guard filters.weekdayFilter.isEmpty || filters.weekdayFilter.contains(weekday) else { return false }
            let hour = calendar.component(.hour, from: session.startTime)
            guard filters.timeOfDayRanges.isEmpty || filters.timeOfDayRanges.contains(where: { $0.contains(hour: hour) }) else { return false }
            guard filters.selectedHeatmapCells.isEmpty || filters.selectedHeatmapCells.contains(HeatmapCellCoordinate(weekday: weekday, hour: hour)) else { return false }
            return true
        }
    }

    private func topApps(from sessions: [DemoUsageSession], limit: Int) -> [AppUsageSummary] {
        Dictionary(grouping: sessions, by: \.appName)
            .map { AppUsageSummary(appName: $0.key, totalSeconds: $0.value.totalSeconds, sessionCount: $0.value.count) }
            .sorted { $0.totalSeconds > $1.totalSeconds }
            .prefix(max(0, limit)).map { $0 }
    }

    private func topCategories(from sessions: [DemoUsageSession], limit: Int) -> [CategoryUsageSummary] {
        Dictionary(grouping: sessions) { categoryByApp[$0.appName] ?? "Other" }
            .map { CategoryUsageSummary(category: $0.key, totalSeconds: $0.value.totalSeconds) }
            .sorted { $0.totalSeconds > $1.totalSeconds }
            .prefix(max(0, limit)).map { $0 }
    }

    private func hourlyAppUsage(from sessions: [DemoUsageSession]) -> [HourlyAppUsage] {
        Dictionary(grouping: sessions) { "\(calendar.component(.hour, from: $0.startTime))|\($0.appName)" }
            .compactMap { _, group in group.first.map { HourlyAppUsage(hour: calendar.component(.hour, from: $0.startTime), appName: $0.appName, totalSeconds: group.totalSeconds) } }
            .sorted { $0.hour == $1.hour ? $0.totalSeconds > $1.totalSeconds : $0.hour < $1.hour }
    }

    private func dashboardSummary(filters: FilterSnapshot) -> DashboardSummary {
        let filtered = filteredSessions(filters)
        let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: filters.startDate), to: calendar.startOfDay(for: filters.endDate)).day ?? 1)
        return DashboardSummary(totalSeconds: filtered.totalSeconds, averageDailySeconds: filtered.totalSeconds / Double(days), focusBlocks: filtered.filter { $0.durationSeconds >= 25 * 60 }.count)
    }

    private func periodSummary(filters: FilterSnapshot) -> PeriodSummary {
        let filtered = filteredSessions(filters)
        let previous = previousFilter(for: filters).map(filteredSessions) ?? []
        let top = topApps(from: filtered, limit: 1).first
        let hourly = Dictionary(grouping: filtered) { calendar.component(.hour, from: $0.startTime) }.mapValues { $0.totalSeconds }
        let peak = hourly.max { $0.value < $1.value }
        return PeriodSummary(granularity: filters.granularity, totalSeconds: filtered.totalSeconds, previousTotalSeconds: previous.totalSeconds, peakHour: peak?.key ?? 0, peakHourSeconds: peak?.value ?? 0, appsUsedCount: Set(filtered.map(\.appName)).count, topAppName: top?.appName ?? "None", topAppSeconds: top?.totalSeconds ?? 0)
    }

    private func periodDelta(filters: FilterSnapshot) -> PeriodDelta? {
        guard let previous = previousFilter(for: filters) else { return nil }
        return periodDelta(current: filteredSessions(filters), previous: filteredSessions(previous))
    }

    private func periodDelta(current: [DemoUsageSession], previous: [DemoUsageSession]) -> PeriodDelta {
        let currentApps = Dictionary(grouping: current, by: \.appName).mapValues(\.totalSeconds)
        let previousApps = Dictionary(grouping: previous, by: \.appName).mapValues(\.totalSeconds)
        let appDeltas = Set(currentApps.keys).union(previousApps.keys).map {
            AppDelta(appName: $0, currentSeconds: currentApps[$0] ?? 0, previousSeconds: previousApps[$0] ?? 0)
        }.sorted { abs($0.currentSeconds - $0.previousSeconds) > abs($1.currentSeconds - $1.previousSeconds) }
        let previousTotal = previous.totalSeconds
        let currentTotal = current.totalSeconds
        let pct = previousTotal > 0 ? ((currentTotal - previousTotal) / previousTotal) * 100 : (currentTotal > 0 ? 100 : 0)
        return PeriodDelta(currentTotalSeconds: currentTotal, previousTotalSeconds: previousTotal, percentChange: pct, currentAppsUsed: Set(current.map(\.appName)).count, previousAppsUsed: Set(previous.map(\.appName)).count, appDeltas: Array(appDeltas.prefix(8)))
    }

    private func previousFilter(for filters: FilterSnapshot) -> FilterSnapshot? {
        let interval = filters.endDate.timeIntervalSince(filters.startDate)
        guard interval > 0 else { return nil }
        let previousEnd = filters.startDate
        let previousStart = previousEnd.addingTimeInterval(-interval)
        var copy = filters
        copy.startDate = previousStart
        copy.endDate = previousEnd
        return copy
    }

    private func trend(filters: FilterSnapshot) -> [TrendPoint] {
        sparkline(filters: filters, maxPoints: 366).map { TrendPoint(date: $0.date, totalSeconds: $0.totalSeconds) }
    }

    private func sparkline(filters: FilterSnapshot, maxPoints: Int) -> [SparklinePoint] {
        let filtered = filteredSessions(filters)
        let component: Calendar.Component = filters.granularity == .year ? .month : .day
        var grouped: [Date: Double] = [:]
        for session in filtered {
            let date: Date
            if component == .month {
                let comps = calendar.dateComponents([.year, .month], from: session.startTime)
                date = calendar.date(from: comps) ?? calendar.startOfDay(for: session.startTime)
            } else {
                date = calendar.startOfDay(for: session.startTime)
            }
            grouped[date, default: 0] += session.durationSeconds
        }
        return grouped.map { SparklinePoint(date: $0.key, totalSeconds: $0.value) }.sorted { $0.date < $1.date }.suffix(maxPoints).map { $0 }
    }

    private func hourlyTrend(filters: FilterSnapshot) -> [SparklinePoint] {
        let filtered = filteredSessions(filters)
        var grouped: [Date: Double] = [:]
        for session in filtered {
            let comps = calendar.dateComponents([.year, .month, .day, .hour], from: session.startTime)
            if let hour = calendar.date(from: comps) { grouped[hour, default: 0] += session.durationSeconds }
        }
        return grouped.map { SparklinePoint(date: $0.key, totalSeconds: $0.value) }.sorted { $0.date < $1.date }
    }

    private func heatmap(from sessions: [DemoUsageSession]) -> [HeatmapCell] {
        Dictionary(grouping: sessions) { "\(calendar.component(.weekday, from: $0.startTime) - 1)|\(calendar.component(.hour, from: $0.startTime))" }
            .compactMap { _, group in group.first.map { HeatmapCell(weekday: calendar.component(.weekday, from: $0.startTime) - 1, hour: calendar.component(.hour, from: $0.startTime), totalSeconds: group.totalSeconds) } }
            .sorted { $0.weekday == $1.weekday ? $0.hour < $1.hour : $0.weekday < $1.weekday }
    }

    private func heatmapAppUsage(from sessions: [DemoUsageSession]) -> [HeatmapCellAppUsage] {
        Dictionary(grouping: sessions) { "\(calendar.component(.weekday, from: $0.startTime) - 1)|\(calendar.component(.hour, from: $0.startTime))|\($0.appName)" }
            .compactMap { _, group in group.first.map { HeatmapCellAppUsage(weekday: calendar.component(.weekday, from: $0.startTime) - 1, hour: calendar.component(.hour, from: $0.startTime), appName: $0.appName, totalSeconds: group.totalSeconds) } }
    }

    private func dailyBreakdown(from sessions: [DemoUsageSession], topNPerDay: Int) -> [DailyAppBreakdown] {
        let byDay = Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.startTime) }
        return byDay.flatMap { day, group in
            topApps(from: group, limit: topNPerDay).map { DailyAppBreakdown(date: day, appName: $0.appName, totalSeconds: $0.totalSeconds) }
        }.sorted { $0.date < $1.date }
    }

    private func rawSessions(from sessions: [DemoUsageSession], limit: Int) -> [RawSession] {
        sessions.sorted { $0.startTime > $1.startTime }.prefix(limit).map { RawSession(appName: $0.appName, startTime: $0.startTime, endTime: $0.endTime, durationSeconds: $0.durationSeconds) }
    }

    private func longestSession(from sessions: [DemoUsageSession]) -> LongestSession? {
        sessions.max { $0.durationSeconds < $1.durationSeconds }.map { LongestSession(appName: $0.appName, durationSeconds: $0.durationSeconds, startDate: $0.startTime) }
    }

    private func weekdayAverages(from sessions: [DemoUsageSession]) -> [WeekdayAverage] {
        (0..<7).map { weekday in
            let group = sessions.filter { calendar.component(.weekday, from: $0.startTime) - 1 == weekday }
            let days = max(1, Set(group.map { calendar.startOfDay(for: $0.startTime) }).count)
            return WeekdayAverage(weekday: weekday, averageSeconds: group.totalSeconds / Double(days), topApp: topApps(from: group, limit: 1).first?.appName ?? "—")
        }
    }

    private func sessionBuckets(from sessions: [DemoUsageSession]) -> [SessionBucket] {
        [
            SessionBucket(label: "< 15m", sessionCount: sessions.filter { $0.durationSeconds < 15 * 60 }.count),
            SessionBucket(label: "15–30m", sessionCount: sessions.filter { $0.durationSeconds >= 15 * 60 && $0.durationSeconds < 30 * 60 }.count),
            SessionBucket(label: "30–60m", sessionCount: sessions.filter { $0.durationSeconds >= 30 * 60 && $0.durationSeconds < 60 * 60 }.count),
            SessionBucket(label: "1h+", sessionCount: sessions.filter { $0.durationSeconds >= 60 * 60 }.count)
        ]
    }

    private func focusDays(from sessions: [DemoUsageSession]) -> [FocusDay] {
        Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.startTime) }.map { day, group in
            FocusDay(date: day, focusBlocks: group.filter { $0.durationSeconds >= 25 * 60 }.count, totalSeconds: group.totalSeconds)
        }.sorted { $0.date < $1.date }
    }

    private func contextSwitchRate(from sessions: [DemoUsageSession]) -> [ContextSwitchPoint] {
        let sorted = sessions.sorted { $0.startTime < $1.startTime }
        var counts: [String: Int] = [:]
        for pair in zip(sorted, sorted.dropFirst()) where pair.0.appName != pair.1.appName {
            let day = calendar.startOfDay(for: pair.1.startTime)
            let hour = calendar.component(.hour, from: pair.1.startTime)
            counts["\(day.timeIntervalSince1970)|\(hour)", default: 0] += 1
        }
        return counts.compactMap { key, count in
            let parts = key.split(separator: "|")
            guard parts.count == 2, let timestamp = TimeInterval(parts[0]), let hour = Int(parts[1]) else { return nil }
            return ContextSwitchPoint(date: Date(timeIntervalSince1970: timestamp), hour: hour, switchCount: count)
        }.sorted { $0.date == $1.date ? $0.hour < $1.hour : $0.date < $1.date }
    }

    private func appTransitions(from sessions: [DemoUsageSession], limit: Int) -> [AppTransition] {
        let sorted = sessions.sorted { $0.startTime < $1.startTime }
        var counts: [String: (String, String, Int)] = [:]
        for pair in zip(sorted, sorted.dropFirst()) where pair.0.appName != pair.1.appName {
            let key = "\(pair.0.appName)|\(pair.1.appName)"
            let current = counts[key] ?? (pair.0.appName, pair.1.appName, 0)
            counts[key] = (current.0, current.1, current.2 + 1)
        }
        return counts.values.map { AppTransition(fromApp: $0.0, toApp: $0.1, count: $0.2) }.sorted { $0.count > $1.count }.prefix(limit).map { $0 }
    }

    private func insights(filters: FilterSnapshot) -> [Insight] {
        let summary = periodSummary(filters: filters)
        return [
            Insight(icon: "sparkles", text: "Demo data suggests your deepest work happens around \(summary.peakHour):00, mostly in \(summary.topAppName).", sentiment: .positive),
            Insight(icon: "arrow.left.arrow.right", text: "Context switching clusters after lunch; try blocking communication apps for one focus block.", sentiment: .neutral),
            Insight(icon: "chart.line.uptrend.xyaxis", text: "Development time is up compared with the previous period.", sentiment: .positive)
        ]
    }
}

private extension Array where Element == DemoScreenTimeDataService.DemoUsageSession {
    var totalSeconds: Double { reduce(0) { $0 + $1.durationSeconds } }
}

// MARK: - Demo browser history

final class DemoBrowsingHistoryService: BrowsingHistoryServing {
    private let calendar: Calendar = .current
    private let domains = ["healthmd.app", "timemd.app", "isolated.tech", "isome.app", "voxmd.app"]

    func fetchVisits(browser: BrowserSource, startDate: Date, endDate: Date, searchText: String, limit: Int) async throws -> [BrowsingVisit] {
        makeVisits(startDate: startDate, endDate: endDate, browser: browser)
            .filter { searchText.isEmpty || $0.title.localizedCaseInsensitiveContains(searchText) || $0.domain.localizedCaseInsensitiveContains(searchText) }
            .prefix(limit).map { $0 }
    }

    func fetchTopDomains(browser: BrowserSource, startDate: Date, endDate: Date, limit: Int) async throws -> [DomainSummary] {
        let visits = makeVisits(startDate: startDate, endDate: endDate, browser: browser)
        return Dictionary(grouping: visits, by: \.domain).map { domain, visits in
            DomainSummary(domain: domain, visitCount: visits.count, totalDurationSeconds: visits.compactMap(\.durationSeconds).reduce(0, +), lastVisitTime: visits.map(\.visitTime).max() ?? endDate)
        }.sorted { lhs, rhs in
            if lhs.visitCount == rhs.visitCount {
                return domainRank(lhs.domain) < domainRank(rhs.domain)
            }
            return lhs.visitCount > rhs.visitCount
        }.prefix(limit).map { $0 }
    }

    func fetchDailyVisitCounts(browser: BrowserSource, startDate: Date, endDate: Date) async throws -> [DailyVisitCount] {
        Dictionary(grouping: makeVisits(startDate: startDate, endDate: endDate, browser: browser)) { calendar.startOfDay(for: $0.visitTime) }
            .map { DailyVisitCount(date: $0.key, visitCount: $0.value.count) }
            .sorted { $0.date < $1.date }
    }

    func fetchHourlyVisitCounts(browser: BrowserSource, startDate: Date, endDate: Date) async throws -> [HourlyVisitCount] {
        Dictionary(grouping: makeVisits(startDate: startDate, endDate: endDate, browser: browser)) { calendar.component(.hour, from: $0.visitTime) }
            .map { HourlyVisitCount(hour: $0.key, visitCount: $0.value.count) }
            .sorted { $0.hour < $1.hour }
    }

    func fetchPagesForDomain(domain: String, browser: BrowserSource, startDate: Date, endDate: Date, limit: Int) async throws -> [PageSummary] {
        let visits = makeVisits(startDate: startDate, endDate: endDate, browser: browser).filter { $0.domain == domain }
        return Dictionary(grouping: visits) { URL(string: $0.url)?.path.isEmpty == false ? URL(string: $0.url)!.path : "/" }
            .map { path, visits in
                let pageVisits = visits.map { PageVisit(id: $0.id, url: $0.url, path: path, title: $0.title, visitTime: $0.visitTime, durationSeconds: $0.durationSeconds, browser: $0.browser) }
                return PageSummary(path: path, title: visits.first?.title ?? domain, visitCount: visits.count, visits: pageVisits, lastVisitTime: visits.map(\.visitTime).max() ?? endDate, totalDurationSeconds: visits.compactMap(\.durationSeconds).reduce(0, +))
            }.sorted { $0.visitCount > $1.visitCount }.prefix(limit).map { $0 }
    }

    func availableBrowsers() -> [BrowserSource] { [.safari, .chrome, .arc] }

    private func makeVisits(startDate: Date, endDate: Date, browser: BrowserSource) -> [BrowsingVisit] {
        let browserForRows: BrowserSource = browser == .all ? .arc : browser
        let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: startDate), to: calendar.startOfDay(for: endDate)).day ?? 1)
        return (0..<min(days * 64, 420)).compactMap { index in
            guard let visitTime = calendar.date(byAdding: .minute, value: -index * 28, to: endDate), visitTime >= startDate else { return nil }
            let domain = domains[index % domains.count]
            let path = ["/dashboard", "/pricing", "/docs", "/features", "/updates", "/support", "/blog"][index % 7]
            return BrowsingVisit(id: "demo-\(index)", url: "https://\(domain)\(path)", title: demoTitle(domain: domain, path: path), domain: domain, visitTime: visitTime, durationSeconds: Double(90 + ((index * 37) % 720)), browser: browserForRows)
        }
    }

    private func domainRank(_ domain: String) -> Int {
        domains.firstIndex(of: domain) ?? domains.count
    }

    private func demoTitle(domain: String, path: String) -> String {
        switch domain {
        case "healthmd.app": return "Health.md patient dashboard"
        case "timemd.app": return "time.md web history overview"
        case "isolated.tech": return "isolated.tech apps"
        case "isome.app": return "Isome workspace"
        case "voxmd.app": return "Vox.md notes"
        default: return "Product page"
        }
    }
}

// MARK: - Demo blocking

final class DemoBlockingRuleStore: BlockingRuleStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var rules: [BlockRule]
    private var states: [BlockState]

    init(now: Date = Date()) {
        let youtube = try? BlockRule(target: BlockTarget(type: .domain, value: "youtube.com", displayName: "YouTube"), policy: BlockPolicy(baseDurationSeconds: 60, multiplier: 2, maxDurationSeconds: 4 * 60 * 60), enabled: true, enforcementMode: .domainNetwork, priority: 0, createdAt: now, updatedAt: now)
        let messages = try? BlockRule(target: BlockTarget(type: .app, value: "com.apple.MobileSMS", displayName: "Messages"), policy: BlockPolicy(baseDurationSeconds: 5 * 60, multiplier: 2, maxDurationSeconds: 8 * 60 * 60), enabled: false, enforcementMode: .appFocus, priority: 0, createdAt: now, updatedAt: now)
        self.rules = [youtube, messages].compactMap { $0 }
        self.states = []
        if let youtube {
            self.states = [(try? ManualBlockStateSynchronizer.manualState(for: youtube, now: now))].compactMap { $0 }
        }
    }

    func fetchRules(includeDisabled: Bool) throws -> [BlockRule] {
        lock.withLock { includeDisabled ? rules : rules.filter(\.enabled) }
    }

    func fetchStates() throws -> [BlockState] {
        lock.withLock { states }
    }

    func upsert(rule: BlockRule) throws {
        lock.withLock {
            if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = rule } else { rules.append(rule) }
        }
    }

    func deleteRule(id: UUID, deleteState: Bool) throws {
        lock.withLock {
            let target = rules.first(where: { $0.id == id })?.target
            rules.removeAll { $0.id == id }
            if deleteState, let target { states.removeAll { $0.target == target } }
        }
    }

    func deleteState(for target: BlockTarget) throws {
        lock.withLock { states.removeAll { $0.target == target } }
    }

    func upsert(state: BlockState) throws {
        lock.withLock {
            if let index = states.firstIndex(where: { $0.target == state.target }) { states[index] = state } else { states.append(state) }
        }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}
