import Foundation
import Security

protocol TimeMdCrossPlatformCredentialStoring: Sendable {
    func load() throws -> TimeMdCrossPlatformConfiguration?
    func save(_ configuration: TimeMdCrossPlatformConfiguration) throws
    func delete() throws
}

struct KeychainTimeMdCrossPlatformCredentialStore: TimeMdCrossPlatformCredentialStoring {
    nonisolated init() {}

    private let service = "com.bontecou.time.md.cross-platform-sync"
    private let account = "device-configuration-v1"

    func load() throws -> TimeMdCrossPlatformConfiguration? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw keychainError(status, action: "read")
        }

        do {
            let configuration = try JSONDecoder().decode(TimeMdCrossPlatformConfiguration.self, from: data)
            try TimeMdCrossPlatformEndpoint.validate(configuration.apiURL)
            guard configuration.encryptionKey.count == TimeMdCrossPlatformCrypto.keyByteCount,
                  !configuration.spaceId.isEmpty,
                  !configuration.deviceId.isEmpty,
                  !configuration.credential.isEmpty else {
                throw TimeMdCrossPlatformSyncError.invalidResponse
            }
            return configuration
        } catch let error as TimeMdCrossPlatformSyncError {
            throw error
        } catch {
            throw TimeMdCrossPlatformSyncError.keychain("Saved cross-platform sync credentials are unreadable.")
        }
    }

    func save(_ configuration: TimeMdCrossPlatformConfiguration) throws {
        let data = try JSONEncoder().encode(configuration)
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let attributes: [String: Any] = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw keychainError(updateStatus, action: "update")
            }
            return
        }
        guard status == errSecSuccess else {
            throw keychainError(status, action: "save")
        }
    }

    func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw keychainError(status, action: "delete")
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    private func keychainError(_ status: OSStatus, action: String) -> TimeMdCrossPlatformSyncError {
        let detail = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return .keychain("Could not \(action) cross-platform sync credentials in Keychain: \(detail)")
    }
}
