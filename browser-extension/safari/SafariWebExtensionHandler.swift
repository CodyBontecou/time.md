import Foundation
import SafariServices

/// Safari requires a native app-extension principal class even though the
/// browser bridge itself communicates only with time.md's loopback endpoint.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        context.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
