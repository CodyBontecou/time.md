import Foundation

/// App-side adapter for the Trends screen while it migrates from the legacy
/// normalized Screen Time database to the vNext local event stream.
///
/// The adapter maps completed vNext app-focus intervals into the existing
/// `TrendScreenData` model so the SwiftUI chart can keep its current rendering
/// path while reading from SQLite rollups.
nonisolated enum TimeMdVNextTrendAdapter {
    struct Snapshot: Sendable {
        var trendData: TrendScreenData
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
        topN: Int,
        intervalLimit: Int = 100_000,
        calendar: Calendar = .current
    ) async throws -> Snapshot? {
        guard canRepresent(filters: filters) else { return nil }

        let boundedIntervalLimit = max(1, min(intervalLimit, 100_000))
        let service = TimeMdEventSummaryService(store: store)
        let rawIntervals = try await service.appFocusIntervals(
            startDate: filters.startDate,
            endDate: filters.endDate,
            limit: boundedIntervalLimit
        )
        let intervals = preparedIntervals(rawIntervals, filters: filters)
        guard !intervals.isEmpty else { return nil }

        let trendData: TrendScreenData
        if filters.granularity == .day {
            let hourly = hourlyAppUsage(from: intervals, filters: filters, calendar: calendar)
            let trend = hourlyTrendPoints(from: hourly, filters: filters, calendar: calendar)
            let breakdown = hourly.compactMap { entry -> DailyAppBreakdown? in
                guard let hourDate = calendar.date(
                    bySettingHour: entry.hour,
                    minute: 0,
                    second: 0,
                    of: calendar.startOfDay(for: filters.startDate)
                ) else {
                    return nil
                }
                return DailyAppBreakdown(
                    date: hourDate,
                    appName: entry.appName,
                    totalSeconds: entry.totalSeconds
                )
            }
            trendData = TrendScreenData(
                trend: trend,
                dailyBreakdown: breakdown,
                hourlyAppData: hourly
            )
        } else {
            let daySegments = daySegments(from: intervals, calendar: calendar)
            trendData = TrendScreenData(
                trend: dailyTrendPoints(from: daySegments, filters: filters, calendar: calendar),
                dailyBreakdown: dailyAppBreakdown(
                    from: daySegments,
                    filters: filters,
                    topN: topN,
                    calendar: calendar
                ),
                hourlyAppData: []
            )
        }

        return Snapshot(trendData: trendData, intervals: intervals)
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

    private struct HourAppKey: Hashable {
        var hour: Int
        var appName: String
    }

    private static func hourlyAppUsage(
        from intervals: [TimeMdVNextAppFocusInterval],
        filters: FilterSnapshot,
        calendar: Calendar
    ) -> [HourlyAppUsage] {
        let rangeStart = filters.startDate
        let rangeEnd = filters.endDate
        var totals: [HourAppKey: Double] = [:]

        for interval in intervals {
            var cursor = max(interval.startedAt, rangeStart)
            let end = min(interval.endedAt, rangeEnd)
            while cursor < end {
                let hour = calendar.component(.hour, from: cursor)
                let hourEnd = calendar.dateInterval(of: .hour, for: cursor)?.end
                    ?? cursor.addingTimeInterval(3_600)
                let segmentEnd = min(hourEnd, end)
                let seconds = max(0, segmentEnd.timeIntervalSince(cursor))
                if seconds > 0 {
                    totals[HourAppKey(hour: hour, appName: appIdentifier(for: interval)), default: 0] += seconds
                }
                if segmentEnd <= cursor {
                    cursor = cursor.addingTimeInterval(60)
                } else {
                    cursor = segmentEnd
                }
            }
        }

        return totals.map { key, seconds in
            HourlyAppUsage(hour: key.hour, appName: key.appName, totalSeconds: seconds)
        }
        .sorted {
            if $0.hour == $1.hour {
                if $0.totalSeconds == $1.totalSeconds { return $0.appName < $1.appName }
                return $0.totalSeconds > $1.totalSeconds
            }
            return $0.hour < $1.hour
        }
    }

    private static func hourlyTrendPoints(
        from hourly: [HourlyAppUsage],
        filters: FilterSnapshot,
        calendar: Calendar
    ) -> [TrendPoint] {
        let dayStart = calendar.startOfDay(for: filters.startDate)
        let hourlyTotals = Dictionary(grouping: hourly, by: { $0.hour })
            .mapValues { rows in rows.reduce(0.0) { $0 + $1.totalSeconds } }

        return (0..<24).compactMap { hour -> TrendPoint? in
            guard let hourDate = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: dayStart) else {
                return nil
            }
            return TrendPoint(date: hourDate, totalSeconds: hourlyTotals[hour, default: 0])
        }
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

    private static func dailyTrendPoints(
        from segments: [DaySegment],
        filters: FilterSnapshot,
        calendar: Calendar
    ) -> [TrendPoint] {
        var dayTotals: [Date: Double] = [:]
        for segment in segments {
            dayTotals[segment.day, default: 0] += segment.seconds
        }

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

    private static func dailyAppBreakdown(
        from segments: [DaySegment],
        filters: FilterSnapshot,
        topN: Int,
        calendar: Calendar
    ) -> [DailyAppBreakdown] {
        let boundedTopN = max(topN, 1)
        var appTotals: [String: Double] = [:]
        for segment in segments {
            appTotals[segment.appName, default: 0] += segment.seconds
        }
        let topAppNames = Set(
            appTotals.sorted {
                if $0.value == $1.value { return $0.key < $1.key }
                return $0.value > $1.value
            }
            .prefix(boundedTopN)
            .map(\.key)
        )

        var dayAppMap: [Date: [String: Double]] = [:]
        for segment in segments {
            let appName = topAppNames.contains(segment.appName) ? segment.appName : "Other"
            dayAppMap[segment.day, default: [:]][appName, default: 0] += segment.seconds
        }

        let allNames = topAppNames.sorted()
            + (dayAppMap.values.contains { $0.keys.contains("Other") } ? ["Other"] : [])

        let start = calendar.startOfDay(for: filters.startDate)
        let end = calendar.startOfDay(for: filters.endDate)
        guard start <= end else { return [] }

        var result: [DailyAppBreakdown] = []
        var cursor = start
        while cursor <= end {
            let dayData = dayAppMap[cursor] ?? [:]
            for name in allNames {
                result.append(DailyAppBreakdown(
                    date: cursor,
                    appName: name,
                    totalSeconds: dayData[name] ?? 0
                ))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else {
                break
            }
            cursor = next
        }
        return result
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
