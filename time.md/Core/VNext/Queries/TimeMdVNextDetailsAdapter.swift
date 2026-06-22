import Foundation

/// App-side adapter for the Details screen while the UI migrates from the
/// legacy normalized Screen Time database to the vNext local event stream.
///
/// The adapter intentionally maps vNext app-focus intervals into the existing
/// `DetailsScreenData` view model so the SwiftUI screen can switch data sources
/// without duplicating its timeline/sidebar UI.
nonisolated enum TimeMdVNextDetailsAdapter {
    struct Snapshot: Sendable {
        var detailsData: DetailsScreenData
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
        selectedApp: String?,
        sessionLimit: Int,
        intervalLimit: Int = 100_000,
        appFilterLimit: Int = 50,
        transitionLimit: Int = 10,
        calendar: Calendar = .current
    ) async throws -> Snapshot? {
        guard canRepresent(filters: filters) else { return nil }

        let boundedIntervalLimit = max(1, min(intervalLimit, 100_000))
        let service = TimeMdEventSummaryService(store: store)
        let allIntervals = try await service.appFocusIntervals(
            startDate: filters.startDate,
            endDate: filters.endDate,
            limit: boundedIntervalLimit
        )
        guard !allIntervals.isEmpty else { return nil }

        let globallyFilteredIntervals = allIntervals
            .filter { matchesSelection($0, selectedApps: filters.selectedApps) }
            .compactMap { clippedInterval($0, rangeStart: filters.startDate, rangeEnd: filters.endDate) }
            .sorted { lhs, rhs in
                if lhs.startedAt == rhs.startedAt { return lhs.endedAt < rhs.endedAt }
                return lhs.startedAt < rhs.startedAt
            }

        let selectedAppFilter = normalizedSelection(selectedApp)
        let detailIntervals = globallyFilteredIntervals.filter { interval in
            guard let selectedAppFilter else { return true }
            return matchesSelection(interval, selectedApp: selectedAppFilter)
        }

        let boundedSessionLimit = max(1, min(sessionLimit, boundedIntervalLimit))
        let sessions = detailIntervals.prefix(boundedSessionLimit).map { interval in
            RawSession(
                appName: appIdentifier(for: interval),
                startTime: interval.startedAt,
                endTime: interval.endedAt,
                durationSeconds: interval.durationSeconds
            )
        }

        let appFilterOptions = appUsageSummaries(from: globallyFilteredIntervals, limit: appFilterLimit)
        let contextSwitches = contextSwitches(from: globallyFilteredIntervals, calendar: calendar)
        let transitions = appTransitions(from: globallyFilteredIntervals, limit: transitionLimit)

        return Snapshot(
            detailsData: DetailsScreenData(
                sessions: sessions,
                totalSessionCount: detailIntervals.count,
                totalSeconds: detailIntervals.reduce(0) { $0 + $1.durationSeconds },
                uniqueAppCount: Set(detailIntervals.map(appIdentifier(for:))).count,
                appFilterOptions: appFilterOptions,
                contextSwitches: contextSwitches,
                transitions: transitions
            ),
            intervals: detailIntervals
        )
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

    private static func contextSwitches(
        from intervals: [TimeMdVNextAppFocusInterval],
        calendar: Calendar
    ) -> [ContextSwitchPoint] {
        struct Key: Hashable {
            var day: Date
            var hour: Int
        }

        var counts: [Key: Int] = [:]
        var previousApp: String?
        for interval in intervals {
            let currentApp = appIdentifier(for: interval)
            defer { previousApp = currentApp }
            guard let previousApp, previousApp != currentApp else { continue }

            let day = calendar.startOfDay(for: interval.startedAt)
            let hour = calendar.component(.hour, from: interval.startedAt)
            counts[Key(day: day, hour: hour), default: 0] += 1
        }

        return counts.map { key, count in
            ContextSwitchPoint(date: key.day, hour: key.hour, switchCount: count)
        }
        .sorted {
            if $0.date == $1.date { return $0.hour < $1.hour }
            return $0.date < $1.date
        }
    }

    private static func appTransitions(
        from intervals: [TimeMdVNextAppFocusInterval],
        limit: Int
    ) -> [AppTransition] {
        struct Key: Hashable {
            var fromApp: String
            var toApp: String
        }

        var counts: [Key: Int] = [:]
        var previousApp: String?
        for interval in intervals {
            let currentApp = appIdentifier(for: interval)
            defer { previousApp = currentApp }
            guard let previousApp, previousApp != currentApp else { continue }
            counts[Key(fromApp: previousApp, toApp: currentApp), default: 0] += 1
        }

        return counts.map { key, count in
            AppTransition(fromApp: key.fromApp, toApp: key.toApp, count: count)
        }
        .sorted {
            if $0.count == $1.count {
                if $0.fromApp == $1.fromApp { return $0.toApp < $1.toApp }
                return $0.fromApp < $1.fromApp
            }
            return $0.count > $1.count
        }
        .prefix(max(limit, 1))
        .map { $0 }
    }

    private static func normalizedSelection(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed.lowercased()
    }

    private static func matchesSelection(_ interval: TimeMdVNextAppFocusInterval, selectedApps: Set<String>) -> Bool {
        guard !selectedApps.isEmpty else { return true }
        let normalizedSelection = Set(selectedApps.map { $0.lowercased() })
        return candidateIdentifiers(for: interval).contains { normalizedSelection.contains($0) }
    }

    private static func matchesSelection(_ interval: TimeMdVNextAppFocusInterval, selectedApp: String) -> Bool {
        candidateIdentifiers(for: interval).contains(selectedApp)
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
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        }
    }

    private static func appIdentifier(for interval: TimeMdVNextAppFocusInterval) -> String {
        interval.bundleIdentifier ?? interval.appName ?? interval.executablePath ?? interval.key
    }
}
