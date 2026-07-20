import Foundation

struct BrowserExtensionHTTPProcessingResult: Sendable {
    let statusCode: Int
    let response: BrowserExtensionBridgeResponse
}

/// Validates one loopback request, durably archives it when browser-extension
/// collection is enabled, then reuses the existing blocking policy bridge.
actor BrowserExtensionEventProcessor {
    typealias ArchiveOperation = @Sendable (BrowsingVisit, String, String) async throws -> Bool

    private let bridge: BrowserExtensionBridge
    private let now: @Sendable () -> Date
    private let shouldArchive: @Sendable () -> Bool
    private let archive: ArchiveOperation
    private let blockingFreshnessWindow: TimeInterval

    init(
        bridge: BrowserExtensionBridge = BrowserExtensionBridge(),
        now: @escaping @Sendable () -> Date = { Date() },
        shouldArchive: @escaping @Sendable () -> Bool = {
            WebHistoryCollectionSettings.isExtensionOnly
        },
        archive: @escaping ArchiveOperation = { visit, eventID, source in
            try await WebHistoryArchiveStore.ingestExtensionVisit(
                visit,
                sourceEventID: eventID,
                ingestSource: source
            )
        },
        blockingFreshnessWindow: TimeInterval = 30
    ) {
        self.bridge = bridge
        self.now = now
        self.shouldArchive = shouldArchive
        self.archive = archive
        self.blockingFreshnessWindow = blockingFreshnessWindow
    }

    func process(_ data: Data) async -> BrowserExtensionHTTPProcessingResult {
        let message: BrowserExtensionURLAccessMessage
        do {
            message = try bridge.parseURLAccessMessage(data)
        } catch {
            return result(statusCode: statusCode(for: error), error: error)
        }

        do {
            let validated = try validate(message)
            var inserted = true

            if shouldArchive() {
                inserted = try await archive(
                    validated.visit,
                    validated.eventID,
                    validated.ingestSource
                )
            }

            // In extension-only mode, a retry can happen after SQLite commits
            // but before the browser receives its HTTP response. Never apply
            // blocking strikes twice for that durable event.
            guard inserted else {
                return BrowserExtensionHTTPProcessingResult(
                    statusCode: 200,
                    response: .ignored("Duplicate extension event acknowledged.", targetDomain: validated.visit.domain)
                )
            }

            let age = now().timeIntervalSince(validated.visit.visitTime)
            guard abs(age) <= blockingFreshnessWindow else {
                return BrowserExtensionHTTPProcessingResult(
                    statusCode: 200,
                    response: .ignored("Non-current extension event archived without changing blocking state.", targetDomain: validated.visit.domain)
                )
            }

            return BrowserExtensionHTTPProcessingResult(
                statusCode: 200,
                response: try bridge.handle(validated.message, source: validated.ingestSource)
            )
        } catch {
            if error is BrowserExtensionEventValidationError {
                return result(statusCode: 400, error: error)
            }
            return result(statusCode: 503, error: error)
        }
    }

    private func validate(
        _ message: BrowserExtensionURLAccessMessage
    ) throws -> ValidatedExtensionEvent {
        let eventID = message.eventID?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !eventID.isEmpty, eventID.count <= 128 else {
            throw BrowserExtensionEventValidationError.invalidEventID
        }
        guard message.url.count <= 2_048 else {
            throw BrowserExtensionEventValidationError.urlTooLong
        }

        let occurredAt = message.occurredAt ?? now()
        guard occurredAt <= now().addingTimeInterval(5 * 60) else {
            throw BrowserExtensionEventValidationError.futureTimestamp
        }

        guard let components = URLComponents(string: message.url),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let rawHost = components.host,
              !rawHost.isEmpty else {
            throw BrowserExtensionEventValidationError.invalidURL
        }

        let browser = try browserSource(from: message.browser)
        let domain = normalizedDomain(rawHost)
        let title = String((message.title ?? domain).prefix(512))
        let visit = BrowsingVisit(
            id: "extension-\(eventID)",
            url: message.url,
            title: title.isEmpty ? domain : title,
            domain: domain,
            visitTime: occurredAt,
            durationSeconds: nil,
            browser: browser
        )

        var normalizedMessage = message
        normalizedMessage.eventID = eventID
        normalizedMessage.title = title
        normalizedMessage.browser = browser.rawValue
        normalizedMessage.occurredAt = occurredAt

        return ValidatedExtensionEvent(
            eventID: eventID,
            ingestSource: "extension.\(browser.rawValue.lowercased())",
            visit: visit,
            message: normalizedMessage
        )
    }

    private func browserSource(from rawValue: String?) throws -> BrowserSource {
        switch rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case nil, "", "chromium", "chrome": return .chrome
        case "arc": return .arc
        case "brave": return .brave
        case "edge", "microsoft edge": return .edge
        case "firefox", "mozilla firefox": return .firefox
        case "safari", "apple safari": return .safari
        default: throw BrowserExtensionEventValidationError.unsupportedBrowser
        }
    }

    private func normalizedDomain(_ host: String) -> String {
        let lowercased = host.lowercased()
        return lowercased.hasPrefix("www.") ? String(lowercased.dropFirst(4)) : lowercased
    }

    private func statusCode(for error: Error) -> Int {
        if case BrowserExtensionBridgeError.messageTooLarge = error { return 413 }
        return 400
    }

    private func result(statusCode: Int, error: Error) -> BrowserExtensionHTTPProcessingResult {
        BrowserExtensionHTTPProcessingResult(
            statusCode: statusCode,
            response: .invalid(error.localizedDescription)
        )
    }
}

private struct ValidatedExtensionEvent: Sendable {
    let eventID: String
    let ingestSource: String
    let visit: BrowsingVisit
    let message: BrowserExtensionURLAccessMessage
}

private enum BrowserExtensionEventValidationError: LocalizedError, Sendable {
    case invalidEventID
    case urlTooLong
    case futureTimestamp
    case invalidURL
    case unsupportedBrowser

    var errorDescription: String? {
        switch self {
        case .invalidEventID: return "Extension eventId must contain 1–128 characters."
        case .urlTooLong: return "Extension URL exceeds 2,048 characters."
        case .futureTimestamp: return "Extension event timestamp is too far in the future."
        case .invalidURL: return "Extension event must contain an HTTP or HTTPS URL."
        case .unsupportedBrowser: return "This endpoint accepts Chromium, Firefox, and Safari extension events only."
        }
    }
}
