import Foundation

/// User-facing cadence for background refreshes that read from local data
/// sources and mirror them into time.md's own stores/snapshots.
enum DataSourceRefreshInterval: String, CaseIterable, Identifiable {
    static let storageKey = "dataSourceRefreshInterval"
    static let defaultValue: DataSourceRefreshInterval = .fiveMinutes

    case thirtySeconds = "30s"
    case oneMinute = "1m"
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case thirtyMinutes = "30m"

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .thirtySeconds: return 30
        case .oneMinute: return 60
        case .fiveMinutes: return 5 * 60
        case .fifteenMinutes: return 15 * 60
        case .thirtyMinutes: return 30 * 60
        }
    }

    var timerToleranceSeconds: TimeInterval {
        min(max(seconds * 0.15, 5), 60)
    }

    var dispatchLeeway: DispatchTimeInterval {
        .milliseconds(Int(timerToleranceSeconds * 1_000))
    }

    var title: String {
        switch self {
        case .thirtySeconds: return "30 sec"
        case .oneMinute: return "1 min"
        case .fiveMinutes: return "5 min"
        case .fifteenMinutes: return "15 min"
        case .thirtyMinutes: return "30 min"
        }
    }

    var summary: String {
        switch self {
        case .thirtySeconds: return "Near real-time; more disk and CPU activity"
        case .oneMinute: return "Fast updates while keeping overhead modest"
        case .fiveMinutes: return "Balanced default for most Macs"
        case .fifteenMinutes: return "Lower background activity"
        case .thirtyMinutes: return "Battery saver; freshest data after manual refresh"
        }
    }

    var systemImage: String {
        switch self {
        case .thirtySeconds: return "bolt.fill"
        case .oneMinute: return "speedometer"
        case .fiveMinutes: return "timer"
        case .fifteenMinutes: return "leaf.fill"
        case .thirtyMinutes: return "battery.75"
        }
    }

    static func storedValue(_ rawValue: String?) -> DataSourceRefreshInterval {
        guard let rawValue, let value = DataSourceRefreshInterval(rawValue: rawValue) else {
            return defaultValue
        }
        return value
    }

    static var current: DataSourceRefreshInterval {
        storedValue(UserDefaults.standard.string(forKey: storageKey))
    }
}
