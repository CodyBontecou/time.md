import Foundation

// MARK: - Shared models for cross-platform use

/// A single entry in a lightweight sparkline series.
struct SparklinePoint: Identifiable, Sendable {
    var id: Date { date }
    let date: Date
    let totalSeconds: Double
}

/// Summary of app usage for display
struct AppUsageSummary: Identifiable, Sendable {
    var id: String { appName }
    let appName: String
    let totalSeconds: Double
    let sessionCount: Int
}

/// Category usage summary
struct CategoryUsageSummary: Identifiable, Sendable {
    var id: String { category }
    let category: String
    let totalSeconds: Double
}

/// Focus day data
struct FocusDay: Identifiable, Sendable {
    var id: Date { date }
    let date: Date
    let focusBlocks: Int
    let totalSeconds: Double
}

/// Dashboard summary
struct DashboardSummary: Sendable {
    let totalSeconds: Double
    let averageDailySeconds: Double
    let focusBlocks: Int
}

/// Trend point for charts
struct TrendPoint: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let totalSeconds: Double
}

/// Heatmap cell
struct HeatmapCell: Identifiable, Sendable {
    var id: String { "\(weekday)-\(hour)" }
    let weekday: Int
    let hour: Int
    let totalSeconds: Double
}

/// Session distribution bucket
struct SessionBucket: Identifiable, Sendable {
    let id = UUID()
    let label: String
    let sessionCount: Int
}

/// Heatmap cell coordinate for filtering
struct HeatmapCellCoordinate: Hashable, Sendable {
    let weekday: Int
    let hour: Int
}

/// Time granularity for aggregation
enum TimeGranularity: String, CaseIterable, Identifiable, Sendable {
    case day
    case week
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: return String(localized: "Day")
        case .week: return String(localized: "Week")
        case .month: return String(localized: "Month")
        case .year: return String(localized: "Year")
        }
    }

    /// Number of calendar days represented when this granularity is used as a
    /// rolling dashboard range.
    var rollingWindowDayCount: Int {
        switch self {
        case .day: return 1
        case .week: return 7
        case .month: return 30
        case .year: return 365
        }
    }

    var rollingWindowTitle: String {
        switch self {
        case .day: return String(localized: "Today")
        case .week: return String(localized: "Last 7 Days")
        case .month: return String(localized: "Last 30 Days")
        case .year: return String(localized: "Last 365 Days")
        }
    }
}

/// Usage origins available to analytics and exports.
///
/// Web takes precedence over device: browser/domain activity is classified as
/// Web whether it was observed on this Mac or synced from iOS.
enum UsageSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case mac
    case web
    case mobile

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mac: return "Mac"
        case .web: return "Web"
        case .mobile: return "iOS"
        }
    }

    var systemImage: String {
        switch self {
        case .mac: return "desktopcomputer"
        case .web: return "globe"
        case .mobile: return "iphone"
        }
    }

    var description: String {
        switch self {
        case .mac: return "Mac application activity"
        case .web: return "Browser and domain activity"
        case .mobile: return "iPhone, iPad, and Android application activity"
        }
    }

    static let all: Set<UsageSource> = Set(allCases)
}

/// Filter snapshot for querying data
struct FilterSnapshot: Sendable {
    var startDate: Date
    var endDate: Date
    var granularity: TimeGranularity
    var selectedApps: Set<String>
    var selectedCategories: Set<String>
    var selectedHeatmapCells: Set<HeatmapCellCoordinate>

    /// Empty preserves legacy callers and means all sources. The export UI
    /// writes an explicit non-empty selection so every source combination can
    /// be represented.
    var selectedUsageSources: Set<UsageSource>
    
    // Advanced time filters
    var timeOfDayRanges: [TimeOfDayRange]
    var weekdayFilter: Set<Int>
    var minDurationSeconds: Double?
    var maxDurationSeconds: Double?
    
    init(
        startDate: Date,
        endDate: Date,
        granularity: TimeGranularity,
        selectedApps: Set<String> = [],
        selectedCategories: Set<String> = [],
        selectedHeatmapCells: Set<HeatmapCellCoordinate> = [],
        selectedUsageSources: Set<UsageSource> = [],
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
        self.selectedUsageSources = selectedUsageSources
        self.timeOfDayRanges = timeOfDayRanges
        self.weekdayFilter = weekdayFilter
        self.minDurationSeconds = minDurationSeconds
        self.maxDurationSeconds = maxDurationSeconds
    }
    
    var effectiveUsageSources: Set<UsageSource> {
        selectedUsageSources.isEmpty ? UsageSource.all : selectedUsageSources
    }

    var hasAdvancedFilters: Bool {
        !timeOfDayRanges.isEmpty || !weekdayFilter.isEmpty || minDurationSeconds != nil || maxDurationSeconds != nil
    }
}

/// A time-of-day range (e.g., 9am-5pm work hours)
struct TimeOfDayRange: Hashable, Codable, Identifiable, Sendable {
    let id: UUID
    var startHour: Int
    var endHour: Int
    
    init(startHour: Int = 9, endHour: Int = 17) {
        self.id = UUID()
        self.startHour = max(0, min(23, startHour))
        self.endHour = max(0, min(23, endHour))
    }
    
    var displayName: String {
        let startStr = formatHour(startHour)
        let endStr = formatHour(endHour)
        if startHour == endHour {
            return startStr
        }
        return "\(startStr) – \(endStr)"
    }
    
    private func formatHour(_ hour: Int) -> String {
        let h12 = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        let ampm = hour < 12 ? "AM" : "PM"
        return "\(h12) \(ampm)"
    }
    
    func contains(hour: Int) -> Bool {
        if startHour <= endHour {
            return hour >= startHour && hour < endHour
        } else {
            return hour >= startHour || hour < endHour
        }
    }
}
