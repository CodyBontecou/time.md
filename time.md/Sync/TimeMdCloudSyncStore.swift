import Foundation

enum TimeMdCloudSyncStore {
    static let enabledKey = "timeMdCloudSyncEnabled"
    static let deviceIdKey = "timeMdCloudSyncDeviceId"
    static let lastPushKey = "timeMdCloudSyncLastPushAt"
    static let lastImportKey = "timeMdCloudSyncLastImportAt"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var sourceDeviceId: String {
        if let existing = UserDefaults.standard.string(forKey: deviceIdKey), !existing.isEmpty {
            return existing
        }

        let generated = "macos-\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(generated, forKey: deviceIdKey)
        return generated
    }

    static var lastPushAt: Date? {
        get { UserDefaults.standard.object(forKey: lastPushKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: lastPushKey) }
    }

    static var lastImportAt: Date? {
        get { UserDefaults.standard.object(forKey: lastImportKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: lastImportKey) }
    }
}
