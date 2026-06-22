import Foundation

/// App-side adapter that lets legacy Overview UI consume the vNext local event
/// stream while the rest of the dashboard is migrated piece-by-piece.
///
/// It deliberately maps into the existing `OverviewScreenData` view model so the
/// SwiftUI screen can switch to vNext data without a parallel dashboard tree.
nonisolated enum TimeMdVNextOverviewAdapter {
    struct Snapshot: Sendable {
        var overviewData: OverviewScreenData
        var summary: TimeMdVNextUsageSummary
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
        limit: Int = 100_000,
        calendar: Calendar = .current
    ) async throws -> Snapshot? {
        guard canRepresent(filters: filters) else { return nil }

        let boundedLimit = max(1, min(limit, 100_000))
        let service = TimeMdEventSummaryService(store: store)
        let summary = try await service.summary(
            startDate: filters.startDate,
            endDate: filters.endDate,
            limit: boundedLimit
        )
        let appUsage = filteredAppUsage(summary.appUsage, selectedApps: filters.selectedApps)
        let totalSeconds = appUsage.reduce(0) { $0 + $1.durationSeconds }

        guard summary.totalEventCount > 0 || totalSeconds > 0 else {
            return nil
        }

        let previousPeriod = previousPeriodFilters(for: filters, calendar: calendar)
        let previousPeriodSummary = try await service.summary(
            startDate: previousPeriod.startDate,
            endDate: previousPeriod.endDate,
            limit: boundedLimit
        )
        let previousPeriodApps = filteredAppUsage(previousPeriodSummary.appUsage, selectedApps: filters.selectedApps)
        let previousPeriodTotal = previousPeriodApps.reduce(0) { $0 + $1.durationSeconds }

        let intervals = try await service.appFocusIntervals(
            startDate: filters.startDate,
            endDate: filters.endDate,
            limit: boundedLimit
        )
        let filteredIntervals = intervals.filter { matchesSelection($0, selectedApps: filters.selectedApps) }
        let hourlyUsage = hourlyAppUsage(
            from: filteredIntervals,
            rangeStart: filters.startDate,
            rangeEnd: filters.endDate,
            calendar: calendar
        )
        let hourTotals = Dictionary(grouping: hourlyUsage, by: { $0.hour })
            .mapValues { rows in rows.reduce(0.0) { $0 + $1.totalSeconds } }
        let peak = hourTotals.max(by: { $0.value < $1.value })
        let topApp = appUsage.first

        let periodSummary = PeriodSummary(
            granularity: filters.granularity,
            totalSeconds: totalSeconds,
            previousTotalSeconds: previousPeriodTotal,
            peakHour: peak?.key ?? 0,
            peakHourSeconds: peak?.value ?? 0,
            appsUsedCount: appUsage.count,
            topAppName: topApp.map { appIdentifier(for: $0) } ?? "None",
            topAppSeconds: topApp?.durationSeconds ?? 0
        )

        let periodDelta = buildPeriodDelta(
            currentApps: appUsage,
            previousApps: previousPeriodApps,
            currentTotal: totalSeconds,
            previousTotal: previousPeriodTotal
        )

        let overviewData = OverviewScreenData(
            topApps: appUsage.prefix(max(topAppsLimit, 1)).map { app in
                AppUsageSummary(
                    appName: appIdentifier(for: app),
                    totalSeconds: app.durationSeconds,
                    sessionCount: app.focusIntervalCount
                )
            },
            hourlyUsage: hourlyUsage,
            periodSummary: periodSummary,
            periodDelta: periodDelta
        )

        return Snapshot(
            overviewData: overviewData,
            summary: summary,
            intervals: filteredIntervals
        )
    }

    private static func filteredAppUsage(
        _ appUsage: [TimeMdVNextAppUsageSummary],
        selectedApps: Set<String>
    ) -> [TimeMdVNextAppUsageSummary] {
        guard !selectedApps.isEmpty else { return appUsage }
        return appUsage.filter { matchesSelection($0, selectedApps: selectedApps) }
    }

    private static func matchesSelection(_ app: TimeMdVNextAppUsageSummary, selectedApps: Set<String>) -> Bool {
        guard !selectedApps.isEmpty else { return true }
        let candidates = [
            app.key,
            app.bundleIdentifier,
            app.appName,
            app.executablePath,
            app.displayName,
            appIdentifier(for: app)
        ].compactMap { $0?.lowercased() }
        let normalizedSelection = Set(selectedApps.map { $0.lowercased() })
        return candidates.contains { normalizedSelection.contains($0) }
    }

    private static func matchesSelection(_ interval: TimeMdVNextAppFocusInterval, selectedApps: Set<String>) -> Bool {
        guard !selectedApps.isEmpty else { return true }
        let candidates = [
            interval.key,
            interval.bundleIdentifier,
            interval.appName,
            interval.executablePath,
            interval.displayName,
            appIdentifier(for: interval)
        ].compactMap { $0?.lowercased() }
        let normalizedSelection = Set(selectedApps.map { $0.lowercased() })
        return candidates.contains { normalizedSelection.contains($0) }
    }

    private static func hourlyAppUsage(
        from intervals: [TimeMdVNextAppFocusInterval],
        rangeStart: Date,
        rangeEnd: Date,
        calendar: Calendar
    ) -> [HourlyAppUsage] {
        struct Key: Hashable {
            var hour: Int
            var appName: String
        }

        var totals: [Key: Double] = [:]
        for interval in intervals {
            let clippedStart = max(interval.startedAt, rangeStart)
            let clippedEnd = min(interval.endedAt, rangeEnd)
            guard clippedEnd > clippedStart else { continue }

            var cursor = clippedStart
            while cursor < clippedEnd {
                let hour = calendar.component(.hour, from: cursor)
                let hourEnd = calendar.dateInterval(of: .hour, for: cursor)?.end
                    ?? cursor.addingTimeInterval(3_600)
                let segmentEnd = min(hourEnd, clippedEnd)
                let seconds = max(0, segmentEnd.timeIntervalSince(cursor))
                if seconds > 0 {
                    totals[Key(hour: hour, appName: appIdentifier(for: interval)), default: 0] += seconds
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
            if $0.hour == $1.hour { return $0.totalSeconds > $1.totalSeconds }
            return $0.hour < $1.hour
        }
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
        return replacingRange(in: filters, start: previousStart, end: filters.startDate)
    }

    private static func replacingRange(in filters: FilterSnapshot, start startDate: Date, end endDate: Date) -> FilterSnapshot {
        FilterSnapshot(
            startDate: startDate,
            endDate: endDate,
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

    private static func buildPeriodDelta(
        currentApps: [TimeMdVNextAppUsageSummary],
        previousApps: [TimeMdVNextAppUsageSummary],
        currentTotal: Double,
        previousTotal: Double
    ) -> PeriodDelta {
        let currentByID = totalsByAppIdentifier(currentApps)
        let previousByID = totalsByAppIdentifier(previousApps)
        let appIDs = Set(currentByID.keys).union(previousByID.keys)
        let appDeltas = appIDs.map { appID in
            AppDelta(
                appName: appID,
                currentSeconds: currentByID[appID] ?? 0,
                previousSeconds: previousByID[appID] ?? 0
            )
        }
        .sorted { abs($0.currentSeconds - $0.previousSeconds) > abs($1.currentSeconds - $1.previousSeconds) }

        let percentChange: Double
        if previousTotal > 0 {
            percentChange = ((currentTotal - previousTotal) / previousTotal) * 100
        } else {
            percentChange = currentTotal > 0 ? 100 : 0
        }

        return PeriodDelta(
            currentTotalSeconds: currentTotal,
            previousTotalSeconds: previousTotal,
            percentChange: percentChange,
            currentAppsUsed: currentApps.count,
            previousAppsUsed: previousApps.count,
            appDeltas: appDeltas
        )
    }

    private static func appIdentifier(for app: TimeMdVNextAppUsageSummary) -> String {
        app.bundleIdentifier ?? app.appName ?? app.executablePath ?? app.key
    }

    private static func appIdentifier(for interval: TimeMdVNextAppFocusInterval) -> String {
        interval.bundleIdentifier ?? interval.appName ?? interval.executablePath ?? interval.key
    }

    private static func totalsByAppIdentifier(_ apps: [TimeMdVNextAppUsageSummary]) -> [String: Double] {
        apps.reduce(into: [:]) { totals, app in
            totals[appIdentifier(for: app), default: 0] += app.durationSeconds
        }
    }
}
