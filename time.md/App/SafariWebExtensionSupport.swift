import Foundation
import Observation
import SafariServices

@MainActor
@Observable
final class SafariWebExtensionSupport {
    static let shared = SafariWebExtensionSupport()
    static let extensionIdentifier = "com.bontecou.time.md.SafariExtension"

    enum Status: Equatable {
        case unknown
        case checking
        case enabled
        case disabled
        case unavailable(String)
    }

    private(set) var status: Status = .unknown

    private init() {}

    var statusText: String {
        switch status {
        case .unknown: return "Safari extension status unknown"
        case .checking: return "Checking Safari extension…"
        case .enabled: return "Enabled in Safari"
        case .disabled: return "Not enabled in Safari"
        case .unavailable(let reason): return reason
        }
    }

    var isEnabled: Bool {
        status == .enabled
    }

    func refresh() {
        status = .checking
        SFSafariExtensionManager.getStateOfSafariExtension(
            withIdentifier: Self.extensionIdentifier
        ) { [weak self] state, error in
            guard let self else { return }
            if let error {
                self.status = .unavailable(error.localizedDescription)
            } else {
                self.status = state?.isEnabled == true ? .enabled : .disabled
            }
        }
    }

    func openPreferences() {
        SFSafariApplication.showPreferencesForExtension(
            withIdentifier: Self.extensionIdentifier
        ) { _ in
            DispatchQueue.main.async {
                SafariWebExtensionSupport.shared.refresh()
            }
        }
    }
}
