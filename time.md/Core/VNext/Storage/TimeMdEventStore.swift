import Foundation

nonisolated protocol TimeMdEventStore: Sendable {
    func append(_ event: TimeMdEvent) async throws
    func append(_ events: [TimeMdEvent]) async throws
    func fetch(_ query: TimeMdEventQuery) async throws -> [TimeMdEvent]
    func close() async
}

extension TimeMdEventStore {
    func append(_ event: TimeMdEvent) async throws {
        try await append([event])
    }
}

nonisolated protocol TimeMdEventRollupProviding: TimeMdEventStore {
    func summaryFromRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        limit: Int,
        generatedAt: Date
    ) async throws -> TimeMdVNextUsageSummary

    func appFocusIntervalsFromRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        limit: Int
    ) async throws -> [TimeMdVNextAppFocusInterval]

    func browserVisitsFromRollups(
        startDate: Date?,
        endDate: Date?,
        sourceChannels: Set<TimeMdSourceChannel>,
        browser: TimeMdBrowser?,
        domain: String?,
        limit: Int,
        ascending: Bool
    ) async throws -> [TimeMdVNextBrowserVisit]

    func rebuildSummaryRollups() async throws
}

nonisolated struct TimeMdEventQuery: Hashable, Sendable {
    var startDate: Date?
    var endDate: Date?
    var kinds: Set<TimeMdEventKind>
    var sourceChannels: Set<TimeMdSourceChannel>
    var limit: Int
    var ascending: Bool

    init(
        startDate: Date? = nil,
        endDate: Date? = nil,
        kinds: Set<TimeMdEventKind> = [],
        sourceChannels: Set<TimeMdSourceChannel> = [],
        limit: Int = 1_000,
        ascending: Bool = true
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.kinds = kinds
        self.sourceChannels = sourceChannels
        self.limit = limit
        self.ascending = ascending
    }
}

nonisolated enum TimeMdStorageError: LocalizedError, Sendable {
    case unavailableApplicationSupportDirectory
    case databaseOpenFailed(path: String, message: String)
    case sqlite(path: String, message: String)
    case encodingFailed(String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailableApplicationSupportDirectory:
            return "Could not resolve the user's Application Support directory."
        case let .databaseOpenFailed(path, message):
            return "Could not open time.md database at \(path): \(message)"
        case let .sqlite(path, message):
            return "SQLite error at \(path): \(message)"
        case let .encodingFailed(message):
            return "Failed to encode event data: \(message)"
        case let .decodingFailed(message):
            return "Failed to decode event data: \(message)"
        }
    }
}
