import Foundation

/// Selects the extension-fed proof-of-concept without changing the default
/// direct-distribution browser database behavior.
enum WebHistoryCollectionSettings {
    nonisolated static let extensionOnlyKey = "webHistoryExtensionOnlyEnabled"
    nonisolated static let extensionOnlyEnvironmentKey = "TIMEMD_EXTENSION_ONLY_BROWSER_HISTORY"

    nonisolated static var isExtensionOnly: Bool {
        if ProcessInfo.processInfo.environment[extensionOnlyEnvironmentKey] == "1" {
            return true
        }
        return UserDefaults.standard.bool(forKey: extensionOnlyKey)
    }

    nonisolated static var shouldQueryArchive: Bool {
        isExtensionOnly || WebHistoryArchiveStore.isEnabled
    }

    nonisolated static func setExtensionOnly(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: extensionOnlyKey)
        NotificationCenter.default.post(name: .webHistoryCollectionModeDidChange, object: nil)
    }
}

extension Notification.Name {
    static let webHistoryCollectionModeDidChange = Notification.Name("WebHistoryCollectionModeDidChange")
    static let webHistoryArchiveDidChange = Notification.Name("WebHistoryArchiveDidChange")
}
