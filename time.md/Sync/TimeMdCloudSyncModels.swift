import Foundation

enum TimeMdSyncTransport: String, Codable, Sendable {
    case cloudKit = "cloudkit"
    case crossPlatform = "crossplatform"
}

/// Shared payload schema for optional time.md device sync.
///
/// CloudKit writes this payload to an encrypted record field. Cross-platform
/// sync encrypts the exact same payload on-device before sending it to the
/// ciphertext-only relay.
struct TimeMdCloudSyncDailySnapshot: Codable, Sendable, Equatable {
    static let schemaIdentifier = "tech.isolated.timemd.cloudkit.daily-usage.v1"
    static let schemaVersion = 1

    var schema: String
    var schemaVersion: Int
    var app: String
    var generatedAt: Date
    var localDay: String
    var sourceDeviceId: String
    var sourcePlatform: String
    var sourceAppVersion: String?
    var entries: [TimeMdCloudSyncUsageEntry]

    init(
        schema: String = Self.schemaIdentifier,
        schemaVersion: Int = Self.schemaVersion,
        app: String = "time.md",
        generatedAt: Date = Date(),
        localDay: String,
        sourceDeviceId: String,
        sourcePlatform: String,
        sourceAppVersion: String?,
        entries: [TimeMdCloudSyncUsageEntry]
    ) {
        self.schema = schema
        self.schemaVersion = schemaVersion
        self.app = app
        self.generatedAt = generatedAt
        self.localDay = localDay
        self.sourceDeviceId = sourceDeviceId
        self.sourcePlatform = sourcePlatform
        self.sourceAppVersion = sourceAppVersion
        self.entries = entries
    }

    var totalSeconds: Double {
        entries.reduce(0) { $0 + max(0, $1.durationSeconds) }
    }
}

struct TimeMdCloudSyncUsageEntry: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var sourceDeviceId: String
    var sourcePlatform: String
    var streamType: String
    var appName: String
    var startTime: Date
    var durationSeconds: Double
    var url: String?
    var title: String?
    var metadataHash: String?
}

struct TimeMdCloudSyncRemoteSnapshot: Sendable, Identifiable, Equatable {
    var id: String { recordName }
    var recordName: String
    var modifiedAt: Date?
    var snapshot: TimeMdCloudSyncDailySnapshot
}

enum TimeMdCloudSyncCoding {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
