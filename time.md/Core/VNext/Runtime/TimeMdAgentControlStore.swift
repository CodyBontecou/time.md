import Foundation

/// File-based local control plane for the headless vNext agent.
///
/// The app and CLI write command requests into the managed vNext directory;
/// the running LaunchAgent polls this file and writes a heartbeat next to it.
/// This keeps background operation local-only, transparent, and inspectable.
nonisolated enum TimeMdAgentControlCommandKind: String, Codable, CaseIterable, Hashable, Sendable {
    case reloadConfiguration
}

nonisolated struct TimeMdAgentControlCommand: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var kind: TimeMdAgentControlCommandKind
    var createdAt: Date
    var source: TimeMdEventSource
    var note: String?

    init(
        id: UUID = UUID(),
        kind: TimeMdAgentControlCommandKind,
        createdAt: Date = Date(),
        source: TimeMdEventSource,
        note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.source = source
        self.note = note
    }
}

nonisolated struct TimeMdAgentHeartbeatSnapshot: Codable, Hashable, Sendable {
    var pid: Int32
    var startedAt: Date
    var updatedAt: Date
    var state: String
    var databasePath: String?
    var collectors: [String]
    var sourceChannel: TimeMdSourceChannel
    var launchedByLaunchd: Bool
    var lastHandledControlID: UUID?
    var lastConfigurationReloadAt: Date?
    var lastError: String?
    var note: String?

    init(
        pid: Int32,
        startedAt: Date,
        updatedAt: Date = Date(),
        state: String,
        databasePath: String? = nil,
        collectors: [String] = [],
        sourceChannel: TimeMdSourceChannel = .agent,
        launchedByLaunchd: Bool = false,
        lastHandledControlID: UUID? = nil,
        lastConfigurationReloadAt: Date? = nil,
        lastError: String? = nil,
        note: String? = nil
    ) {
        self.pid = pid
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.state = state
        self.databasePath = databasePath
        self.collectors = collectors
        self.sourceChannel = sourceChannel
        self.launchedByLaunchd = launchedByLaunchd
        self.lastHandledControlID = lastHandledControlID
        self.lastConfigurationReloadAt = lastConfigurationReloadAt
        self.lastError = lastError
        self.note = note
    }

    func isFresh(at date: Date = Date(), maxAge: TimeInterval = 15) -> Bool {
        date.timeIntervalSince(updatedAt) <= maxAge
    }
}

nonisolated enum TimeMdAgentControlStore {
    static let commandFilename = "agent-control.json"
    static let heartbeatFilename = "agent-heartbeat.json"

    static func commandURL(fileManager: FileManager = .default) throws -> URL {
        try TimeMdStoragePaths.managedDataDirectory(fileManager: fileManager)
            .appendingPathComponent(commandFilename)
    }

    static func heartbeatURL(fileManager: FileManager = .default) throws -> URL {
        try TimeMdStoragePaths.managedDataDirectory(fileManager: fileManager)
            .appendingPathComponent(heartbeatFilename)
    }

    @discardableResult
    static func request(
        _ kind: TimeMdAgentControlCommandKind,
        source: TimeMdEventSource = .cli,
        note: String? = nil,
        at date: Date = Date(),
        fileManager: FileManager = .default
    ) throws -> TimeMdAgentControlCommand {
        let command = TimeMdAgentControlCommand(
            kind: kind,
            createdAt: date,
            source: source,
            note: note
        )
        try saveCommand(command, fileManager: fileManager)
        return command
    }

    static func saveCommand(
        _ command: TimeMdAgentControlCommand,
        fileManager: FileManager = .default
    ) throws {
        let url = try commandURL(fileManager: fileManager)
        try write(command, to: url, fileManager: fileManager)
    }

    static func loadCommand(fileManager: FileManager = .default) -> TimeMdAgentControlCommand? {
        do {
            let url = try commandURL(fileManager: fileManager)
            return try load(TimeMdAgentControlCommand.self, from: url, fileManager: fileManager)
        } catch {
            NSLog("[TimeMdAgentControlStore] Failed to load agent command: \(error.localizedDescription)")
            return nil
        }
    }

    static func writeHeartbeat(
        _ snapshot: TimeMdAgentHeartbeatSnapshot,
        fileManager: FileManager = .default
    ) throws {
        let url = try heartbeatURL(fileManager: fileManager)
        try write(snapshot, to: url, fileManager: fileManager)
    }

    static func loadHeartbeat(fileManager: FileManager = .default) -> TimeMdAgentHeartbeatSnapshot? {
        do {
            let url = try heartbeatURL(fileManager: fileManager)
            return try load(TimeMdAgentHeartbeatSnapshot.self, from: url, fileManager: fileManager)
        } catch {
            NSLog("[TimeMdAgentControlStore] Failed to load agent heartbeat: \(error.localizedDescription)")
            return nil
        }
    }

    static func removeHeartbeat(fileManager: FileManager = .default) throws {
        let url = try heartbeatURL(fileManager: fileManager)
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private static func write<T: Encodable>(
        _ value: T,
        to url: URL,
        fileManager: FileManager
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private static func load<T: Decodable>(
        _ type: T.Type,
        from url: URL,
        fileManager: FileManager
    ) throws -> T? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}
