import Foundation

enum TimeMdCrossPlatformSyncStore {
    static let enabledKey = "timeMdCrossPlatformSyncEnabled"
    static let endpointKey = "timeMdCrossPlatformSyncEndpoint"
    static let lastSyncKey = "timeMdCrossPlatformSyncLastSyncAt"
    static let lastErrorKey = "timeMdCrossPlatformSyncLastError"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var endpoint: String {
        get {
            if let saved = UserDefaults.standard.string(forKey: endpointKey), !saved.isEmpty {
                return saved
            }
            return Bundle.main.object(forInfoDictionaryKey: "TimeMdCrossPlatformSyncURL") as? String ?? ""
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: endpointKey) }
    }

    static var lastSyncAt: Date? {
        get { UserDefaults.standard.object(forKey: lastSyncKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: lastSyncKey) }
    }

    static var lastError: String? {
        get { UserDefaults.standard.string(forKey: lastErrorKey) }
        set {
            if let newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: lastErrorKey)
            } else {
                UserDefaults.standard.removeObject(forKey: lastErrorKey)
            }
        }
    }

    static func resetMetadata() {
        isEnabled = false
        lastSyncAt = nil
        lastError = nil
    }
}

extension Notification.Name {
    static let timeMdCrossPlatformSyncDidImport = Notification.Name("TimeMdCrossPlatformSyncDidImport")
}
