import Foundation
import Observation

@Observable
final class GlobalFilterStore {
    var startDate: Date
    var endDate: Date
    var granularity: TimeGranularity
    var selectedApps: Set<String>
    var selectedCategories: Set<String>
    var selectedHeatmapCells: Set<HeatmapCellCoordinate>
    var selectedUsageSources: Set<UsageSource>

    /// Monotonically increasing token that forces views to re-query data.
    /// Increment via `triggerRefresh()` after syncing new data into screentime.db.
    var refreshToken: Int = 0

    /// True when the user is pinned to the latest rolling period ("Today", "Last 7 Days", etc.).
    /// Flips off when they step backward to inspect a past period, and back on when
    /// they return to the latest period. Used by `syncToCurrentPeriodIfFollowing()`
    /// to auto-advance the range on day-change / app-activation without yanking users
    /// away from a past date they're deliberately viewing.
    private(set) var isFollowingCurrent: Bool = true

    // Advanced time filters
    var timeOfDayRanges: [TimeOfDayRange]
    var weekdayFilter: Set<Int>
    var minDurationSeconds: Double?
    var maxDurationSeconds: Double?

    init(
        startDate: Date = Calendar.current.startOfDay(for: .now),
        endDate: Date = .now,
        granularity: TimeGranularity = .day,
        selectedApps: Set<String> = [],
        selectedCategories: Set<String> = [],
        selectedHeatmapCells: Set<HeatmapCellCoordinate> = [],
        selectedUsageSources: Set<UsageSource> = UsageSource.all,
        timeOfDayRanges: [TimeOfDayRange] = [],
        weekdayFilter: Set<Int> = [],
        minDurationSeconds: Double? = nil,
        maxDurationSeconds: Double? = nil
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.granularity = granularity
        self.selectedApps = selectedApps
        self.selectedCategories = selectedCategories
        self.selectedHeatmapCells = selectedHeatmapCells
        self.selectedUsageSources = selectedUsageSources.isEmpty ? UsageSource.all : selectedUsageSources
        self.timeOfDayRanges = timeOfDayRanges
        self.weekdayFilter = weekdayFilter
        self.minDurationSeconds = minDurationSeconds
        self.maxDurationSeconds = maxDurationSeconds
    }

    var rangeLabel: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return "\(formatter.string(from: startDate)) – \(formatter.string(from: endDate))"
    }

    var snapshot: FilterSnapshot {
        FilterSnapshot(
            startDate: startDate,
            endDate: endDate,
            granularity: granularity,
            selectedApps: selectedApps,
            selectedCategories: selectedCategories,
            selectedHeatmapCells: selectedHeatmapCells,
            selectedUsageSources: selectedUsageSources,
            timeOfDayRanges: timeOfDayRanges,
            weekdayFilter: weekdayFilter,
            minDurationSeconds: minDurationSeconds,
            maxDurationSeconds: maxDurationSeconds
        )
    }
    
    /// Check if any advanced time filters are active
    var hasAdvancedFilters: Bool {
        !timeOfDayRanges.isEmpty || !weekdayFilter.isEmpty || minDurationSeconds != nil || maxDurationSeconds != nil
    }
    
    /// Short label describing active advanced filters
    var advancedFiltersLabel: String? {
        var parts: [String] = []
        
        if !timeOfDayRanges.isEmpty {
            let rangeCount = timeOfDayRanges.count
            parts.append(rangeCount == 1 ? "1 time range" : "\(rangeCount) time ranges")
        }
        
        if !weekdayFilter.isEmpty {
            let dayCount = weekdayFilter.count
            parts.append(dayCount == 1 ? "1 day" : "\(dayCount) days")
        }
        
        if minDurationSeconds != nil || maxDurationSeconds != nil {
            parts.append("duration filter")
        }
        
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    func clearSelections() {
        selectedApps.removeAll()
        selectedCategories.removeAll()
        selectedHeatmapCells.removeAll()
    }
    
    func clearAdvancedFilters() {
        timeOfDayRanges.removeAll()
        weekdayFilter.removeAll()
        minDurationSeconds = nil
        maxDurationSeconds = nil
    }
    
    func clearAllFilters() {
        clearSelections()
        clearAdvancedFilters()
        selectedUsageSources = UsageSource.all
    }

    func toggleUsageSource(_ source: UsageSource) {
        if selectedUsageSources.contains(source) {
            guard selectedUsageSources.count > 1 else { return }
            selectedUsageSources.remove(source)
        } else {
            selectedUsageSources.insert(source)
        }
        triggerRefresh()
    }

    func selectAllUsageSources() {
        guard selectedUsageSources != UsageSource.all else { return }
        selectedUsageSources = UsageSource.all
        triggerRefresh()
    }

    /// Bump the refresh token to force all views to re-query data.
    func triggerRefresh() {
        refreshToken += 1
    }

    /// Snap the date range to the latest rolling period matching the given granularity.
    func adjustDateRange(for granularity: TimeGranularity) {
        let range = currentRollingRange(for: granularity)
        isFollowingCurrent = true
        startDate = range.start
        endDate = range.end
    }

    // MARK: - Time Navigation

    /// Step backward by one rolling period (1, 7, 30, or 365 days).
    func stepBackward() {
        let calendar = Calendar.current
        let dayCount = granularity.rollingWindowDayCount
        isFollowingCurrent = false

        guard let newStart = calendar.date(byAdding: .day, value: -dayCount, to: startDate) else { return }
        startDate = calendar.startOfDay(for: newStart)
        endDate = completedRollingRangeEnd(startingAt: startDate, dayCount: dayCount)
    }
    
    /// Step forward by one rolling period (1, 7, 30, or 365 days).
    func stepForward() {
        let calendar = Calendar.current
        let dayCount = granularity.rollingWindowDayCount
        let currentRange = currentRollingRange(for: granularity)

        guard let newStart = calendar.date(byAdding: .day, value: dayCount, to: startDate) else { return }
        let newStartOfDay = calendar.startOfDay(for: newStart)

        if newStartOfDay >= currentRange.start {
            startDate = currentRange.start
            endDate = currentRange.end
        } else {
            startDate = newStartOfDay
            endDate = completedRollingRangeEnd(startingAt: startDate, dayCount: dayCount)
        }

        isFollowingCurrent = isCurrentPeriod
    }

    /// Jump back to the latest rolling period.
    func goToToday() {
        adjustDateRange(for: granularity)
    }

    /// Re-anchor the displayed range to the latest rolling period when the user is
    /// pinned to "latest". Called when the calendar day changes or the app
    /// becomes active, so leaving the window open overnight doesn't leave
    /// "Today" showing yesterday's data. No-op when the user has navigated
    /// to a past period.
    func syncToCurrentPeriodIfFollowing() {
        guard isFollowingCurrent, !isCurrentPeriod else { return }
        adjustDateRange(for: granularity)
        triggerRefresh()
    }
    
    /// Whether the current view is showing the latest rolling period.
    var isCurrentPeriod: Bool {
        let calendar = Calendar.current
        let currentRange = currentRollingRange(for: granularity)
        return calendar.isDate(startDate, inSameDayAs: currentRange.start)
    }
    
    /// Human-readable label for the selected period.
    var periodLabel: String {
        let calendar = Calendar.current
        let now = Date.now
        
        switch granularity {
        case .day:
            if calendar.isDateInToday(startDate) {
                return "Today"
            } else if calendar.isDateInYesterday(startDate) {
                return "Yesterday"
            } else {
                let formatter = DateFormatter()
                if calendar.isDate(startDate, equalTo: now, toGranularity: .year) {
                    formatter.dateFormat = "E, MMM d"
                } else {
                    formatter.dateFormat = "E, MMM d, yyyy"
                }
                return formatter.string(from: startDate)
            }
            
        case .week, .month, .year:
            if isCurrentPeriod {
                return granularity.rollingWindowTitle
            }
            return rollingRangeLabel
        }
    }

    private func currentRollingRange(for granularity: TimeGranularity, now: Date = Date.now) -> (start: Date, end: Date) {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let dayOffset = -(granularity.rollingWindowDayCount - 1)
        let start = calendar.date(byAdding: .day, value: dayOffset, to: todayStart) ?? todayStart
        return (start, now)
    }

    private func completedRollingRangeEnd(startingAt start: Date, dayCount: Int) -> Date {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: dayCount, to: start)?.addingTimeInterval(-1) ?? start
    }

    private var rollingRangeLabel: String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        let currentYear = calendar.component(.year, from: Date.now)
        let startYear = calendar.component(.year, from: startDate)
        let endYear = calendar.component(.year, from: endDate)

        if startYear == endYear {
            if startYear == currentYear {
                formatter.dateFormat = "MMM d"
                return "\(formatter.string(from: startDate)) – \(formatter.string(from: endDate))"
            }

            formatter.dateFormat = "MMM d"
            let startText = formatter.string(from: startDate)
            formatter.dateFormat = "MMM d, yyyy"
            return "\(startText) – \(formatter.string(from: endDate))"
        }

        formatter.dateFormat = "MMM d, yyyy"
        return "\(formatter.string(from: startDate)) – \(formatter.string(from: endDate))"
    }
}
