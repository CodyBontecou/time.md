import Foundation

struct TimeMdCrossPlatformConfiguration: Codable, Sendable, Equatable {
    var apiURL: URL
    var spaceId: String
    var deviceId: String
    var platform: String
    var credential: String
    var keyVersion: Int
    var encryptionKey: Data
}

struct TimeMdPairingBundle: Codable, Sendable, Equatable {
    static let schemaIdentifier = "tech.isolated.timemd.pairing.v1"
    static let version = 1

    var schema: String = Self.schemaIdentifier
    var version: Int = Self.version
    var apiURL: URL
    var spaceId: String
    var pairingToken: String
    var keyVersion: Int
    var encryptionKey: String

    init(
        apiURL: URL,
        spaceId: String,
        pairingToken: String,
        keyVersion: Int,
        encryptionKey: Data
    ) {
        self.apiURL = apiURL
        self.spaceId = spaceId
        self.pairingToken = pairingToken
        self.keyVersion = keyVersion
        self.encryptionKey = encryptionKey.base64URLEncodedString()
    }

    func encodedCode() throws -> String {
        let data = try JSONEncoder().encode(self)
        return "timemd://sync-pair?data=\(data.base64URLEncodedString())"
    }

    static func decode(code: String) throws -> Self {
        guard let components = URLComponents(string: code),
              components.scheme == "timemd",
              components.host == "sync-pair",
              let encoded = components.queryItems?.first(where: { $0.name == "data" })?.value,
              let data = Data(base64URLEncoded: encoded) else {
            throw TimeMdCrossPlatformSyncError.invalidPairingBundle
        }
        let bundle = try JSONDecoder().decode(Self.self, from: data)
        guard bundle.schema == schemaIdentifier,
              bundle.version == version,
              bundle.keyVersion > 0,
              Data(base64URLEncoded: bundle.encryptionKey)?.count == 32 else {
            throw TimeMdCrossPlatformSyncError.invalidPairingBundle
        }
        try TimeMdCrossPlatformEndpoint.validate(bundle.apiURL)
        return bundle
    }
}

struct TimeMdEncryptedDailySnapshotEnvelope: Codable, Sendable, Equatable {
    static let schemaIdentifier = "tech.isolated.timemd.encrypted-daily-snapshot.v1"

    var schema: String = Self.schemaIdentifier
    var version: Int = 1
    var algorithm: String = "A256GCM"
    var keyVersion: Int
    var localDay: String
    var sourceDeviceId: String
    var sourcePlatform: String
    var nonce: String
    var ciphertext: String
}

struct TimeMdCrossPlatformDevice: Codable, Sendable, Identifiable, Equatable {
    var deviceId: String
    var platform: String
    var lastSeen: String?
    var revoked: Bool?

    var id: String { deviceId }
}

struct TimeMdCrossPlatformSyncResult: Sendable, Equatable {
    var uploadedEntries: Int
    var downloadedSnapshots: Int
    var importedEntries: Int
    var rejectedSnapshots: Int
}

enum TimeMdCrossPlatformEndpoint {
    static func validate(_ url: URL) throws {
        guard url.user == nil,
              url.password == nil,
              url.query == nil,
              url.fragment == nil,
              url.path.isEmpty || url.path == "/" else {
            throw TimeMdCrossPlatformSyncError.invalidEndpoint
        }

        if url.scheme?.lowercased() == "https", url.host?.isEmpty == false {
            return
        }

        #if DEBUG
        if url.scheme?.lowercased() == "http",
           let host = url.host?.lowercased(),
           isPrivateDevelopmentHost(host) {
            return
        }
        #endif

        throw TimeMdCrossPlatformSyncError.invalidEndpoint
    }

    private static func isPrivateDevelopmentHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "::1" { return true }
        if host.hasPrefix("10.") || host.hasPrefix("192.168.") { return true }
        let components = host.split(separator: ".")
        guard components.count == 4,
              components[0] == "172",
              let second = Int(components[1]) else {
            return false
        }
        return (16...31).contains(second)
    }
}

enum TimeMdCrossPlatformSyncError: LocalizedError {
    case invalidEndpoint
    case notConfigured
    case invalidPairingBundle
    case invalidEncryptionKey
    case invalidEnvelope
    case identityMismatch
    case requestFailed(Int, String)
    case invalidResponse
    case keychain(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "Enter a valid HTTPS sync server URL."
        case .notConfigured:
            return "Cross-platform sync has not been configured on this Mac."
        case .invalidPairingBundle:
            return "The Android pairing code is invalid or incomplete."
        case .invalidEncryptionKey:
            return "The saved sync encryption key is invalid."
        case .invalidEnvelope:
            return "A synced snapshot could not be authenticated."
        case .identityMismatch:
            return "A synced snapshot did not match its authenticated device metadata."
        case .requestFailed(let status, let message):
            return message.isEmpty ? "Sync server request failed (HTTP \(status))." : message
        case .invalidResponse:
            return "The sync server returned an invalid response."
        case .keychain(let message):
            return message
        }
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded value: String) {
        guard value.range(of: "^[A-Za-z0-9_-]*$", options: .regularExpression) != nil else {
            return nil
        }
        let padded = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .paddingToBase64Multiple()
        self.init(base64Encoded: padded)
    }
}

private extension String {
    func paddingToBase64Multiple() -> String {
        let remainder = count % 4
        return remainder == 0 ? self : self + String(repeating: "=", count: 4 - remainder)
    }
}
