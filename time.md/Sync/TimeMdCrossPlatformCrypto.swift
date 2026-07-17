import CryptoKit
import Foundation

enum TimeMdCrossPlatformCrypto {
    static let keyByteCount = 32
    static let nonceByteCount = 12
    static let tagByteCount = 16
    static let maximumCiphertextByteCount = 512 * 1024

    static func generateKey() -> Data {
        Data(SymmetricKey(size: .bits256).withUnsafeBytes { Array($0) })
    }

    static func encrypt(
        snapshot: TimeMdCloudSyncDailySnapshot,
        configuration: TimeMdCrossPlatformConfiguration
    ) throws -> TimeMdEncryptedDailySnapshotEnvelope {
        guard configuration.encryptionKey.count == keyByteCount else {
            throw TimeMdCrossPlatformSyncError.invalidEncryptionKey
        }

        let nonce = AES.GCM.Nonce()
        let plaintext = try TimeMdCloudSyncCoding.encoder.encode(snapshot)
        guard plaintext.count + tagByteCount <= maximumCiphertextByteCount else {
            throw TimeMdCrossPlatformSyncError.invalidEnvelope
        }
        let aad = authenticatedData(
            spaceId: configuration.spaceId,
            sourceDeviceId: configuration.deviceId,
            sourcePlatform: configuration.platform,
            localDay: snapshot.localDay,
            keyVersion: configuration.keyVersion
        )
        let sealed = try AES.GCM.seal(
            plaintext,
            using: SymmetricKey(data: configuration.encryptionKey),
            nonce: nonce,
            authenticating: aad
        )
        let ciphertextAndTag = sealed.ciphertext + sealed.tag

        return TimeMdEncryptedDailySnapshotEnvelope(
            keyVersion: configuration.keyVersion,
            localDay: snapshot.localDay,
            sourceDeviceId: configuration.deviceId,
            sourcePlatform: configuration.platform,
            nonce: Data(nonce).base64URLEncodedString(),
            ciphertext: ciphertextAndTag.base64URLEncodedString()
        )
    }

    static func decrypt(
        envelope: TimeMdEncryptedDailySnapshotEnvelope,
        configuration: TimeMdCrossPlatformConfiguration
    ) throws -> TimeMdCloudSyncDailySnapshot {
        guard envelope.schema == TimeMdEncryptedDailySnapshotEnvelope.schemaIdentifier,
              envelope.version == 1,
              envelope.algorithm == "A256GCM",
              envelope.keyVersion == configuration.keyVersion,
              configuration.encryptionKey.count == keyByteCount,
              isLocalDay(envelope.localDay),
              !envelope.sourceDeviceId.isEmpty,
              envelope.sourceDeviceId.count <= 128,
              ["macos", "android"].contains(normalizedPlatform(envelope.sourcePlatform)),
              envelope.nonce.utf8.count <= 32,
              envelope.ciphertext.utf8.count <= 700_000,
              let nonceData = Data(base64URLEncoded: envelope.nonce),
              nonceData.count == nonceByteCount,
              let sealedData = Data(base64URLEncoded: envelope.ciphertext),
              sealedData.count > tagByteCount,
              sealedData.count <= maximumCiphertextByteCount else {
            throw TimeMdCrossPlatformSyncError.invalidEnvelope
        }

        let ciphertext = sealedData.dropLast(tagByteCount)
        let tag = sealedData.suffix(tagByteCount)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        let aad = authenticatedData(
            spaceId: configuration.spaceId,
            sourceDeviceId: envelope.sourceDeviceId,
            sourcePlatform: envelope.sourcePlatform,
            localDay: envelope.localDay,
            keyVersion: envelope.keyVersion
        )

        let plaintext: Data
        do {
            plaintext = try AES.GCM.open(
                sealedBox,
                using: SymmetricKey(data: configuration.encryptionKey),
                authenticating: aad
            )
        } catch {
            throw TimeMdCrossPlatformSyncError.invalidEnvelope
        }

        let snapshot = try TimeMdCloudSyncCoding.decoder.decode(TimeMdCloudSyncDailySnapshot.self, from: plaintext)
        guard snapshot.schema == TimeMdCloudSyncDailySnapshot.schemaIdentifier,
              snapshot.schemaVersion == TimeMdCloudSyncDailySnapshot.schemaVersion,
              snapshot.sourceDeviceId == envelope.sourceDeviceId,
              normalizedPlatform(snapshot.sourcePlatform) == normalizedPlatform(envelope.sourcePlatform),
              snapshot.localDay == envelope.localDay else {
            throw TimeMdCrossPlatformSyncError.identityMismatch
        }
        return snapshot
    }

    static func authenticatedData(
        spaceId: String,
        sourceDeviceId: String,
        sourcePlatform: String,
        localDay: String,
        keyVersion: Int
    ) -> Data {
        Data([
            TimeMdEncryptedDailySnapshotEnvelope.schemaIdentifier,
            "1",
            spaceId,
            sourceDeviceId,
            sourcePlatform,
            localDay,
            String(keyVersion),
            "A256GCM"
        ].joined(separator: "\n").utf8)
    }

    private static func isLocalDay(_ value: String) -> Bool {
        value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    private static func normalizedPlatform(_ value: String) -> String {
        let normalized = value.lowercased()
        if normalized.contains("android") { return "android" }
        if normalized.contains("ios") || normalized.contains("iphone") || normalized.contains("ipad") { return "ios" }
        if normalized.contains("mac") { return "macos" }
        return normalized
    }
}
