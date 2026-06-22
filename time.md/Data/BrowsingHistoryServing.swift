import Foundation

// MARK: - Public protocol

nonisolated protocol BrowsingHistoryServing: Sendable {
    func fetchVisits(
        browser: BrowserSource,
        startDate: Date,
        endDate: Date,
        searchText: String,
        limit: Int
    ) async throws -> [BrowsingVisit]

    func fetchTopDomains(
        browser: BrowserSource,
        startDate: Date,
        endDate: Date,
        limit: Int
    ) async throws -> [DomainSummary]

    func fetchDailyVisitCounts(
        browser: BrowserSource,
        startDate: Date,
        endDate: Date
    ) async throws -> [DailyVisitCount]

    func fetchHourlyVisitCounts(
        browser: BrowserSource,
        startDate: Date,
        endDate: Date
    ) async throws -> [HourlyVisitCount]

    func fetchPagesForDomain(
        domain: String,
        browser: BrowserSource,
        startDate: Date,
        endDate: Date,
        limit: Int
    ) async throws -> [PageSummary]

    func availableBrowsers() -> [BrowserSource]
}

// MARK: - Errors

nonisolated enum BrowsingHistoryError: LocalizedError {
    case databaseNotFound(browser: String)
    case permissionDenied(path: String)
    case sqlite(path: String, message: String)

    var errorDescription: String? {
        switch self {
        case .databaseNotFound(let browser):
            return "\(browser) history database not found."
        case .permissionDenied(let path):
            return "Permission denied reading \(path). Grant Full Disk Access in System Settings → Privacy & Security."
        case .sqlite(let path, let message):
            return "SQLite error (\(path)): \(message)"
        }
    }
}
