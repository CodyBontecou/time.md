import Foundation

/// App-side adapter for Calendar month/week views while they migrate from the
/// legacy normalized Screen Time database to the vNext local event stream.
nonisolated enum TimeMdVNextCalendarAdapter {
    struct MonthSnapshot: Sendable {
        var monthData: CalendarMonthData
        var intervals: [TimeMdVNextAppFocusInterval]
    }

    struct WeekSnapshot: Sendable {
        var weekData: CalendarWeekData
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

    static func monthSnapshot(
        store: any TimeMdEventStore,
        filters: FilterSnapshot,
        topN: Int,
        intervalLimit: Int = 100_000,
        calendar: Calendar = .current
    ) async throws -> MonthSnapshot? {
        guard canRepresent(filters: filters) else { return nil }
        let intervals = try await fetchPreparedIntervals(
            store: store,
            startDate: filters.startDate,
            endDate: filters.endDate,
            selectedApps: filters.selectedApps,
            limit: intervalLimit
        )
        guard !intervals.isEmpty else { return nil }

        let daySegments = daySegments(from: intervals, calendar: calendar)
        let dailyTotals = dailyTotals(from: daySegments)
        let breakdown = dailyAppBreakdown(
            from: daySegments,
            startDate: filters.startDate,
            endDate: filters.endDate,
            topN: topN,
            calendar: calendar
        )

        var apps: [Date: [DailyAppBreakdown]] = [:]
        for entry in breakdown {
            let dayStart = calendar.startOfDay(for: entry.date)
            apps[dayStart, default: []].append(entry)
        }
        for key in apps.keys {
            apps[key]?.sort {
                if $0.totalSeconds == $1.totalSeconds { return $0.appName < $1.appName }
                return $0.totalSeconds > $1.totalSeconds
            }
        }

        return MonthSnapshot(
            monthData: CalendarMonthData(dailyTotals: dailyTotals, dailyApps: apps),
            intervals: intervals
        )
    }

    static func weekSnapshot(
        store: any TimeMdEventStore,
        weekStart: Date,
        filters: FilterSnapshot? = nil,
        intervalLimit: Int = 100_000,
        calendar: Calendar = .current
    ) async throws -> WeekSnapshot? {
        let start = calendar.startOfDay(for: weekStart)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
        guard let endDay = days.last,
              let end = calendar.date(byAdding: .day, value: 1, to: endDay) else {
            return nil
        }

        if let filters, !canRepresent(filters: filters) {
            return nil
        }

        let selectedApps = filters?.selectedApps ?? []
        let intervals = try await fetchPreparedIntervals(
            store: store,
            startDate: start,
            endDate: end,
            selectedApps: selectedApps,
            limit: intervalLimit
        )
        guard !intervals.isEmpty else { return nil }

        var hourlyByDay: [Date: [HourlyAppUsage]] = [:]
        var rawSessionsByDay: [Date: [RawSession]] = [:]
        hourlyByDay.reserveCapacity(days.count)
        rawSessionsByDay.reserveCapacity(days.count)

        for day in days {
            let dayStart = calendar.startOfDay(for: day)
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
            let dayIntervals = intervals.compactMap {
                clippedInterval($0, rangeStart: dayStart, rangeEnd: dayEnd)
            }
            hourlyByDay[dayStart] = hourlyAppUsage(from: dayIntervals, calendar: calendar)
            rawSessionsByDay[dayStart] = dayIntervals.map { interval in
                RawSession(
                    appName: appIdentifier(for: interval),
                    startTime: interval.startedAt,
                    endTime: interval.endedAt,
                    durationSeconds: interval.durationSeconds
                )
            }
        }

        return WeekSnapshot(
            weekData: CalendarWeekData(
                hourlyByDay: hourlyByDay,
                rawSessionsByDay: rawSessionsByDay
            ),
            intervals: intervals
        )
    }

    private static func fetchPreparedIntervals(
        store: any TimeMdEventStore,
        startDate: Date,
        endDate: Date,
        selectedApps: Set<String>,
        limit: Int
    ) async throws -> [TimeMdVNextAppFocusInterval] {
        let boundedLimit = max(1, min(limit, 100_000))
        let service = TimeMdEventSummaryService(store: store)
        let intervals = try await service.appFocusIntervals(
            startDate: startDate,
            endDate: endDate,
            limit: boundedLimit
        )
        return intervals
            .filter { matchesSelection($0, selectedApps: selectedApps) }
            .compactMap { clippedInterval($0, rangeStart: startDate, rangeEnd: endDate) }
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

    private static func dailyTotals(from segments: [DaySegment]) -> [Date: Double] {
        var totals: [Date: Double] = [:]
        for segment in segments {
            totals[segment.day, default: 0] += segment.seconds
        }
        return totals
    }

    private static func dailyAppBreakdown(
        from segments: [DaySegment],
        startDate: Date,
        endDate: Date,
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

        let start = calendar.startOfDay(for: startDate)
        let end = calendar.startOfDay(for: endDate)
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

    private struct HourAppKey: Hashable {
        var hour: Int
        var appName: String
    }

    private static func hourlyAppUsage(
        from intervals: [TimeMdVNextAppFocusInterval],
        calendar: Calendar
    ) -> [HourlyAppUsage] {
        var totals: [HourAppKey: Double] = [:]
        for interval in intervals {
            var cursor = interval.startedAt
            while cursor < interval.endedAt {
                let hour = calendar.component(.hour, from: cursor)
                let hourEnd = calendar.dateInterval(of: .hour, for: cursor)?.end
                    ?? cursor.addingTimeInterval(3_600)
                let segmentEnd = min(hourEnd, interval.endedAt)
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
