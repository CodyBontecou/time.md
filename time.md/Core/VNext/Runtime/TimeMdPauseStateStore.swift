import Foundation

/// Shared pause state for all vNext collectors.
///
/// The state lives in the managed vNext directory so the app, headless agent,
/// and CLI can coordinate pause/resume without a network service or account.
/// A paused state may be temporary (`resumeAt`) or indefinite. Runtimes poll the
/// file and apply the effective state locally.
nonisolated struct TimeMdSharedPauseState: Codable, Hashable, Sendable {
    var isPaused: Bool
    var reason: TimeMdPauseReason?
    var pausedAt: Date?
    var resumeAt: Date?
    var updatedAt: Date
    var updatedBy: TimeMdEventSource
    var note: String?

    init(
        isPaused: Bool,
        reason: TimeMdPauseReason? = nil,
        pausedAt: Date? = nil,
        resumeAt: Date? = nil,
        updatedAt: Date = Date(),
        updatedBy: TimeMdEventSource,
        note: String? = nil
    ) {
        self.isPaused = isPaused
        self.reason = reason
        self.pausedAt = pausedAt
        self.resumeAt = resumeAt
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
        self.note = note
    }

    func isCurrentlyPaused(at date: Date = Date()) -> Bool {
        guard isPaused else { return false }
        guard let resumeAt else { return true }
        return resumeAt > date
    }

    func remainingSeconds(at date: Date = Date()) -> Double? {
        guard isCurrentlyPaused(at: date), let resumeAt else { return nil }
        return max(0, resumeAt.timeIntervalSince(date))
    }
}

nonisolated enum TimeMdPauseStateStore {
    static let filename = "pause-state.json"

    static func stateURL(fileManager: FileManager = .default) throws -> URL {
        try TimeMdStoragePaths.managedDataDirectory(fileManager: fileManager)
            .appendingPathComponent(filename)
    }

    static func load(fileManager: FileManager = .default) -> TimeMdSharedPauseState? {
        do {
            let url = try stateURL(fileManager: fileManager)
            guard fileManager.fileExists(atPath: url.path) else { return nil }
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(TimeMdSharedPauseState.self, from: data)
        } catch {
            NSLog("[TimeMdPauseStateStore] Failed to load pause state: \(error.localizedDescription)")
            return nil
        }
    }

    static func loadEffective(at date: Date = Date(), fileManager: FileManager = .default) -> TimeMdSharedPauseState? {
        guard let state = load(fileManager: fileManager), state.isCurrentlyPaused(at: date) else { return nil }
        return state
    }

    @discardableResult
    static func pause(
        reason: TimeMdPauseReason = .manual,
        duration: TimeInterval? = 30 * 60,
        source: TimeMdEventSource = .cli,
        note: String? = nil,
        at date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> TimeMdSharedPauseState {
        let resumeAt = duration.map { date.addingTimeInterval(max(1, $0)) }
        let state = TimeMdSharedPauseState(
            isPaused: true,
            reason: reason,
            pausedAt: date,
            resumeAt: resumeAt,
            updatedAt: date,
            updatedBy: source,
            note: note
        )
        try save(state, fileManager: fileManager)
        return state
    }

    @discardableResult
    static func resume(
        source: TimeMdEventSource = .cli,
        note: String? = nil,
        at date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> TimeMdSharedPauseState {
        let state = TimeMdSharedPauseState(
            isPaused: false,
            reason: nil,
            pausedAt: nil,
            resumeAt: nil,
            updatedAt: date,
            updatedBy: source,
            note: note
        )
        try save(state, fileManager: fileManager)
        return state
    }

    static func save(_ state: TimeMdSharedPauseState, fileManager: FileManager = .default) throws {
        let url = try stateURL(fileManager: fileManager)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
