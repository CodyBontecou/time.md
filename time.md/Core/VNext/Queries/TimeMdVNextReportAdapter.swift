import Foundation

/// App-side adapter for the Reports screen while the UI migrates from the
/// legacy normalized Screen Time database to the vNext local event stream.
///
/// It maps completed vNext app-focus intervals into the existing
/// `ReportScreenData` model so Reports can read from SQLite rollups without a
/// parallel SwiftUI implementation.
nonisolated enum TimeMdVNextReportAdapter {
    typealias CategoryResolver = @Sendable (String) -> String?

    struct Snapshot: Sendable {
        var reportData: ReportScreenData
        var intervals: [TimeMdVNextAppFocusInterval]
    }

    static func canRepresent(filters: FilterSnapshot) -> Bool {
        filters.selectedCategories.isEmpty
            && filters.selectedHeatmapCells.isEmpty
            && filters.timeOfDayRanges.isEmpty
            && filters.weekdayFilter.isEmpty
            && filters.minDurationSeconds == nil
            && filters.maxDurationSeconds == nil
    }

    static func snapshot(
        store: any TimeMdEventStore,
        filters: FilterSnapshot,
        topAppsLimit: Int,
        topCategoriesLimit: Int,
        intervalLimit: Int = 100_000,
        calendar: Calendar = .current,
        categoryResolver: CategoryResolver? = nil
    ) async throws -> Snapshot? {
        guard canRepresent(filters: filters) else { return nil }

        let boundedIntervalLimit = max(1, min(intervalLimit, 100_000))
        let service = TimeMdEventSummaryService(store: store)
        let rawIntervals = try await service.appFocusIntervals(
            startDate: filters.startDate,
            endDate: filters.endDate,
            limit: boundedIntervalLimit
        )
        let intervals = preparedIntervals(
            rawIntervals,
            filters: filters
        )

        guard !intervals.isEmpty else { return nil }

        let previousFilters = previousPeriodFilters(for: filters, calendar: calendar)
        let previousRawIntervals = try await service.appFocusIntervals(
            startDate: previousFilters.startDate,
            endDate: previousFilters.endDate,
            limit: boundedIntervalLimit
        )
        let previousIntervals = preparedIntervals(
            previousRawIntervals,
            filters: previousFilters
        )

        let resolver = categoryResolver ?? defaultCategoryResolver()
        let topApps = appUsageSummaries(from: intervals, limit: topAppsLimit)
        let topCategories = categoryUsageSummaries(
            from: intervals,
            limit: topCategoriesLimit,
            resolver: resolver
        )
        let trendPoints = trendPoints(from: intervals, filters: filters, calendar: calendar)
        let periodSummary = buildPeriodSummary(
            filters: filters,
            currentIntervals: intervals,
            previousIntervals: previousIntervals,
            topApps: topApps,
            calendar: calendar
        )
        let weekdayAverages = weekdayAverages(from: intervals, calendar: calendar)

        return Snapshot(
            reportData: ReportScreenData(
                topApps: topApps,
                topCategories: topCategories,
                trendPoints: trendPoints,
                periodSummary: periodSummary,
                weekdayAverages: weekdayAverages
            ),
            intervals: intervals
        )
    }

    private static func preparedIntervals(
        _ intervals: [TimeMdVNextAppFocusInterval],
        filters: FilterSnapshot
    ) -> [TimeMdVNextAppFocusInterval] {
        intervals
            .filter { matchesSelection($0, selectedApps: filters.selectedApps) }
            .compactMap { clippedInterval($0, rangeStart: filters.startDate, rangeEnd: filters.endDate) }
            .sorted { lhs, rhs in
                if lhs.startedAt == rhs.startedAt { return lhs.endedAt < rhs.endedAt }
                return lhs.startedAt < rhs.startedAt
            }
    }

    private static func clippedInterval(
        _ interval: TimeMdVNextAppFocusInterval,
        rangeStart: Date,
        rangeEnd: Date
    ) -> TimeMdVNextAppFocusInterval? {
        let clippedStart = max(interval.startedAt, rangeStart)
        let clippedEnd = min(interval.endedAt, rangeEnd)
        guard clippedEnd > clippedStart else { return nil }

        var clipped = interval
        clipped.startedAt = clippedStart
        clipped.endedAt = clippedEnd
        clipped.durationSeconds = clippedEnd.timeIntervalSince(clippedStart)
        return clipped
    }

    private static func appUsageSummaries(
        from intervals: [TimeMdVNextAppFocusInterval],
        limit: Int
    ) -> [AppUsageSummary] {
        struct Accumulator {
            var appName: String
            var totalSeconds: Double = 0
            var sessionCount: Int = 0
        }

        var accumulators: [String: Accumulator] = [:]
        for interval in intervals {
            let identifier = appIdentifier(for: interval)
            var accumulator = accumulators[identifier] ?? Accumulator(appName: identifier)
            accumulator.totalSeconds += interval.durationSeconds
            accumulator.sessionCount += 1
            accumulators[identifier] = accumulator
        }

        return accumulators.values
            .sorted {
                if $0.totalSeconds == $1.totalSeconds { return $0.appName < $1.appName }
                return $0.totalSeconds > $1.totalSeconds
            }
            .prefix(max(limit, 1))
            .map { accumulator in
                AppUsageSummary(
                    appName: accumulator.appName,
                    totalSeconds: accumulator.totalSeconds,
                    sessionCount: accumulator.sessionCount
                )
            }
    }

    private static func categoryUsageSummaries(
        from intervals: [TimeMdVNextAppFocusInterval],
        limit: Int,
        resolver: CategoryResolver
    ) -> [CategoryUsageSummary] {
        var totals: [String: Double] = [:]
        for interval in intervals {
            let category = categoryName(for: interval, resolver: resolver)
            totals[category, default: 0] += interval.durationSeconds
        }

        return totals
            .map { CategoryUsageSummary(category: $0.key, totalSeconds: $0.value) }
            .sorted {
                if $0.totalSeconds == $1.totalSeconds { return $0.category < $1.category }
                return $0.totalSeconds > $1.totalSeconds
            }
            .prefix(max(limit, 1))
            .map { $0 }
    }

    private static func trendPoints(
        from intervals: [TimeMdVNextAppFocusInterval],
        filters: FilterSnapshot,
        calendar: Calendar
    ) -> [TrendPoint] {
        let dayTotals = dailyTotals(from: intervals, calendar: calendar)
        let start = calendar.startOfDay(for: filters.startDate)
        let end = calendar.startOfDay(for: filters.endDate)
        guard start <= end else { return [] }

        var points: [TrendPoint] = []
        var cursor = start
        while cursor <= end {
            points.append(TrendPoint(date: cursor, totalSeconds: dayTotals[cursor] ?? 0))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else {
                break
            }
            cursor = next
        }
        return points
    }

    private static func dailyTotals(
        from intervals: [TimeMdVNextAppFocusInterval],
        calendar: Calendar
    ) -> [Date: Double] {
        var totals: [Date: Double] = [:]
        for segment in daySegments(from: intervals, calendar: calendar) {
            totals[segment.day, default: 0] += segment.seconds
        }
        return totals
    }

    private static func buildPeriodSummary(
        filters: FilterSnapshot,
        currentIntervals: [TimeMdVNextAppFocusInterval],
        previousIntervals: [TimeMdVNextAppFocusInterval],
        topApps: [AppUsageSummary],
        calendar: Calendar
    ) -> PeriodSummary {
        let totalSeconds = currentIntervals.reduce(0) { $0 + $1.durationSeconds }
        let previousTotalSeconds = previousIntervals.reduce(0) { $0 + $1.durationSeconds }
        let hourTotals = hourlyTotals(from: currentIntervals, calendar: calendar)
        let peak = hourTotals.max(by: { $0.value < $1.value })
        let topApp = topApps.first

        return PeriodSummary(
            granularity: filters.granularity,
            totalSeconds: totalSeconds,
            previousTotalSeconds: previousTotalSeconds,
            peakHour: peak?.key ?? 0,
            peakHourSeconds: peak?.value ?? 0,
            appsUsedCount: Set(currentIntervals.map(appIdentifier(for:))).count,
            topAppName: topApp?.appName ?? "None",
            topAppSeconds: topApp?.totalSeconds ?? 0
        )
    }

    private static func hourlyTotals(
        from intervals: [TimeMdVNextAppFocusInterval],
        calendar: Calendar
    ) -> [Int: Double] {
        var totals: [Int: Double] = [:]
        for interval in intervals {
            var cursor = interval.startedAt
            while cursor < interval.endedAt {
                let hour = calendar.component(.hour, from: cursor)
                let hourEnd = calendar.dateInterval(of: .hour, for: cursor)?.end
                    ?? cursor.addingTimeInterval(3_600)
                let segmentEnd = min(hourEnd, interval.endedAt)
                let seconds = max(0, segmentEnd.timeIntervalSince(cursor))
                if seconds > 0 {
                    totals[hour, default: 0] += seconds
                }
                if segmentEnd <= cursor {
                    cursor = cursor.addingTimeInterval(60)
                } else {
                    cursor = segmentEnd
                }
            }
        }
        return totals
    }

    private struct DaySegment {
        var day: Date
        var appName: String
        var seconds: Double
    }

    private static func daySegments(
        from intervals: [TimeMdVNextAppFocusInterval],
        calendar: Calendar
    ) -> [DaySegment] {
        var segments: [DaySegment] = []
        for interval in intervals {
            var cursor = interval.startedAt
            while cursor < interval.endedAt {
                let day = calendar.startOfDay(for: cursor)
                let dayEnd = calendar.dateInterval(of: .day, for: cursor)?.end
                    ?? calendar.date(byAdding: .day, value: 1, to: day)
                    ?? cursor.addingTimeInterval(86_400)
                let segmentEnd = min(dayEnd, interval.endedAt)
                let seconds = max(0, segmentEnd.timeIntervalSince(cursor))
                if seconds > 0 {
                    segments.append(DaySegment(
                        day: day,
                        appName: appIdentifier(for: interval),
                        seconds: seconds
                    ))
                }
                if segmentEnd <= cursor {
                    cursor = cursor.addingTimeInterval(60)
                } else {
                    cursor = segmentEnd
                }
            }
        }
        return segments
    }

    private static func weekdayAverages(
        from intervals: [TimeMdVNextAppFocusInterval],
        calendar: Calendar
    ) -> [WeekdayAverage] {
        struct Key: Hashable {
            var weekday: Int
            var appName: String
        }

        struct Accumulator {
            var totalSeconds: Double = 0
            var days: Set<Date> = []
        }

        var accumulators: [Key: Accumulator] = [:]
        for segment in daySegments(from: intervals, calendar: calendar) {
            let weekday = calendar.component(.weekday, from: segment.day) - 1
            let key = Key(weekday: weekday, appName: segment.appName)
            var accumulator = accumulators[key] ?? Accumulator()
            accumulator.totalSeconds += segment.seconds
            accumulator.days.insert(segment.day)
            accumulators[key] = accumulator
        }

        let groupedByWeekday = Dictionary(grouping: accumulators) { $0.key.weekday }
        return groupedByWeekday.compactMap { weekday, rows -> WeekdayAverage? in
            guard let top = rows.max(by: { lhs, rhs in
                if lhs.value.totalSeconds == rhs.value.totalSeconds {
                    return lhs.key.appName > rhs.key.appName
                }
                return lhs.value.totalSeconds < rhs.value.totalSeconds
            }) else {
                return nil
            }
            let dayCount = max(top.value.days.count, 1)
            return WeekdayAverage(
                weekday: weekday,
                averageSeconds: top.value.totalSeconds / Double(dayCount),
                topApp: top.key.appName
            )
        }
        .sorted { $0.weekday < $1.weekday }
    }

    private static func previousPeriodFilters(for filters: FilterSnapshot, calendar: Calendar) -> FilterSnapshot {
        let previousStart: Date
        switch filters.granularity {
        case .day:
            previousStart = calendar.date(byAdding: .day, value: -1, to: filters.startDate) ?? filters.startDate
        case .week:
            previousStart = calendar.date(byAdding: .weekOfYear, value: -1, to: filters.startDate) ?? filters.startDate
        case .month:
            previousStart = calendar.date(byAdding: .month, value: -1, to: filters.startDate) ?? filters.startDate
        case .year:
            previousStart = calendar.date(byAdding: .year, value: -1, to: filters.startDate) ?? filters.startDate
        }

        return FilterSnapshot(
            startDate: previousStart,
            endDate: filters.startDate,
            granularity: filters.granularity,
            selectedApps: filters.selectedApps,
            selectedCategories: filters.selectedCategories,
            selectedHeatmapCells: filters.selectedHeatmapCells,
            timeOfDayRanges: filters.timeOfDayRanges,
            weekdayFilter: filters.weekdayFilter,
            minDurationSeconds: filters.minDurationSeconds,
            maxDurationSeconds: filters.maxDurationSeconds
        )
    }

    private static func categoryName(
        for interval: TimeMdVNextAppFocusInterval,
        resolver: CategoryResolver
    ) -> String {
        for candidate in candidateIdentifiers(for: interval) {
            if let category = resolver(candidate), !category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return category
            }
        }
        return "Uncategorized"
    }

    private static func defaultCategoryResolver() -> CategoryResolver {
        let mappings = (try? CategoryMappingStore.fetchAll()) ?? []
        let byIdentifier = mappings.reduce(into: [String: String]()) { result, mapping in
            let appName = mapping.appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let category = mapping.category.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !appName.isEmpty, !category.isEmpty else { return }
            result[appName] = category
        }

        return { candidate in
            byIdentifier[candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
        }
    }

    private static func matchesSelection(_ interval: TimeMdVNextAppFocusInterval, selectedApps: Set<String>) -> Bool {
        guard !selectedApps.isEmpty else { return true }
        let normalizedSelection = Set(selectedApps.map { $0.lowercased() })
        return candidateIdentifiers(for: interval).contains { normalizedSelection.contains($0.lowercased()) }
    }

    private static func candidateIdentifiers(for interval: TimeMdVNextAppFocusInterval) -> [String] {
        [
            interval.key,
            interval.bundleIdentifier,
            interval.appName,
            interval.executablePath,
            interval.displayName,
            appIdentifier(for: interval)
        ]
        .compactMap { value in
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    private static func appIdentifier(for interval: TimeMdVNextAppFocusInterval) -> String {
        interval.bundleIdentifier ?? interval.appName ?? interval.executablePath ?? interval.key
    }
}
