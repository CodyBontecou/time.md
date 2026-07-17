import Foundation

@MainActor
final class TimeMdCrossPlatformSyncService {
    static let shared = TimeMdCrossPlatformSyncService()

    private let client: TimeMdCrossPlatformSyncClient
    private let credentialStore: any TimeMdCrossPlatformCredentialStoring
    private var syncInFlight = false

    init(
        client: TimeMdCrossPlatformSyncClient = TimeMdCrossPlatformSyncClient(),
        credentialStore: any TimeMdCrossPlatformCredentialStoring = KeychainTimeMdCrossPlatformCredentialStore()
    ) {
        self.client = client
        self.credentialStore = credentialStore
    }

    func configuration() throws -> TimeMdCrossPlatformConfiguration? {
        try credentialStore.load()
    }

    @discardableResult
    func createSpace(endpoint: String) async throws -> TimeMdCrossPlatformConfiguration {
        guard let apiURL = normalizedURL(endpoint) else {
            throw TimeMdCrossPlatformSyncError.invalidEndpoint
        }
        try TimeMdCrossPlatformEndpoint.validate(apiURL)

        let deviceId = TimeMdCloudSyncStore.sourceDeviceId
        let response = try await client.createSpace(
            apiURL: apiURL,
            deviceId: deviceId,
            platform: "macos"
        )
        guard response.deviceId == deviceId,
              !response.spaceId.isEmpty,
              !response.credential.isEmpty else {
            throw TimeMdCrossPlatformSyncError.invalidResponse
        }

        let configuration = TimeMdCrossPlatformConfiguration(
            apiURL: apiURL,
            spaceId: response.spaceId,
            deviceId: deviceId,
            platform: "macos",
            credential: response.credential,
            keyVersion: 1,
            encryptionKey: TimeMdCrossPlatformCrypto.generateKey()
        )
        try credentialStore.save(configuration)
        TimeMdCrossPlatformSyncStore.endpoint = apiURL.absoluteString
        TimeMdCrossPlatformSyncStore.isEnabled = true
        TimeMdCrossPlatformSyncStore.lastError = nil
        return configuration
    }

    func createPairingBundle() async throws -> (bundle: TimeMdPairingBundle, expiresAt: String) {
        guard let configuration = try credentialStore.load() else {
            throw TimeMdCrossPlatformSyncError.notConfigured
        }
        let response = try await client.createPairingToken(configuration: configuration)
        let bundle = TimeMdPairingBundle(
            apiURL: configuration.apiURL,
            spaceId: configuration.spaceId,
            pairingToken: response.pairingToken,
            keyVersion: configuration.keyVersion,
            encryptionKey: configuration.encryptionKey
        )
        return (bundle, response.expiresAt)
    }

    func devices() async throws -> [TimeMdCrossPlatformDevice] {
        guard let configuration = try credentialStore.load() else {
            throw TimeMdCrossPlatformSyncError.notConfigured
        }
        return try await client.listDevices(configuration: configuration)
    }

    func revokeDevice(deviceId: String) async throws {
        guard let configuration = try credentialStore.load() else {
            throw TimeMdCrossPlatformSyncError.notConfigured
        }
        guard deviceId != configuration.deviceId else {
            throw TimeMdCrossPlatformSyncError.requestFailed(409, "Delete the sync space to disconnect this Mac.")
        }
        try await client.revokeDevice(deviceId: deviceId, configuration: configuration)
    }

    func syncToday(date: Date = Date()) async throws -> TimeMdCrossPlatformSyncResult {
        guard !syncInFlight else {
            throw TimeMdCrossPlatformSyncError.requestFailed(409, "A device sync is already running.")
        }
        guard let configuration = try credentialStore.load() else {
            throw TimeMdCrossPlatformSyncError.notConfigured
        }

        syncInFlight = true
        defer { syncInFlight = false }

        do {
            let snapshot = try TimeMdCloudSyncSnapshotBuilder.snapshot(for: date)
            guard snapshot.sourceDeviceId == configuration.deviceId else {
                throw TimeMdCrossPlatformSyncError.identityMismatch
            }
            let envelope = try TimeMdCrossPlatformCrypto.encrypt(
                snapshot: snapshot,
                configuration: configuration
            )
            try await client.upload(envelope, configuration: configuration)

            async let envelopeRequest = client.fetch(
                localDay: snapshot.localDay,
                configuration: configuration
            )
            async let deviceRequest = client.listDevices(configuration: configuration)
            let (envelopes, devices) = try await (envelopeRequest, deviceRequest)
            var decodedSnapshots: [TimeMdCloudSyncDailySnapshot] = []
            var rejected = 0
            for remoteEnvelope in envelopes {
                do {
                    let decoded = try TimeMdCrossPlatformCrypto.decrypt(
                        envelope: remoteEnvelope,
                        configuration: configuration
                    )
                    decodedSnapshots.append(decoded)
                } catch {
                    rejected += 1
                }
            }

            let imported = try TimeMdCloudSyncSnapshotImporter.importDailySnapshots(
                decodedSnapshots,
                transport: .crossPlatform,
                localDeviceId: configuration.deviceId
            )
            let revokedDeviceIds = Set(
                devices.filter { $0.revoked == true }.map(\.deviceId)
            )
            let removed = try TimeMdCloudSyncSnapshotImporter.removeImportedDeviceDays(
                deviceIds: revokedDeviceIds,
                localDay: snapshot.localDay,
                transport: .crossPlatform
            )
            TimeMdCrossPlatformSyncStore.lastSyncAt = Date()
            TimeMdCrossPlatformSyncStore.lastError = rejected > 0
                ? "Ignored \(rejected) snapshot\(rejected == 1 ? "" : "s") that could not be authenticated."
                : nil

            if imported > 0 || removed > 0 {
                NotificationCenter.default.post(name: .timeMdCrossPlatformSyncDidImport, object: nil)
            }

            return TimeMdCrossPlatformSyncResult(
                uploadedEntries: snapshot.entries.count,
                downloadedSnapshots: decodedSnapshots.count,
                importedEntries: imported,
                rejectedSnapshots: rejected
            )
        } catch {
            TimeMdCrossPlatformSyncStore.lastError = error.localizedDescription
            throw error
        }
    }

    func disconnect() async throws {
        if let configuration = try credentialStore.load() {
            do {
                try await client.deleteSpace(configuration: configuration)
            } catch TimeMdCrossPlatformSyncError.requestFailed(let status, _)
                where status == 401 || status == 404 {
                // The relay space is already gone, so clearing the stale local
                // credential cannot orphan remote ciphertext.
            }
        }
        try credentialStore.delete()
        TimeMdCrossPlatformSyncStore.resetMetadata()
    }

    private func normalizedURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed)
    }
}
