import Foundation

/// Shared local privacy evaluator for vNext collectors.
///
/// The engine centralizes denylist matching and content-redaction decisions so
/// app, browser, input, CLI, and agent paths make the same conservative choice.
nonisolated enum TimeMdPrivacyPolicyEngine {
    static func appDecision(
        bundleIdentifier: String?,
        appName: String?,
        executablePath: String?,
        windowTitle: String? = nil,
        configuration: TimeMdTrackingConfiguration
    ) -> TimeMdPrivacyDecision {
        let policy = configuration.privacy
        var applied: [String] = []
        var notes: [String] = []
        var isExcluded = false
        var redactsContent = false

        if let bundleIdentifier,
           containsExact(policy.excludedBundleIdentifiers, value: bundleIdentifier) {
            isExcluded = true
            applied.append("excludedBundleIdentifier:\(bundleIdentifier)")
        }

        if let appName, let match = firstSubstringMatch(policy.excludedAppNameSubstrings, in: appName) {
            isExcluded = true
            applied.append("excludedAppNameSubstring:\(match)")
        }

        if let executablePath, let match = firstSubstringMatch(policy.excludedExecutablePathSubstrings, in: executablePath) {
            isExcluded = true
            applied.append("excludedExecutablePathSubstring:\(match)")
        }

        if policy.redactSensitiveWindowTitles,
           let windowTitle,
           let match = firstSubstringMatch(policy.sensitiveWindowTitleSubstrings, in: windowTitle) {
            redactsContent = true
            applied.append("sensitiveWindowTitleSubstring:\(match)")
            notes.append("Window title matched a sensitive substring and was redacted.")
        }

        if isExcluded {
            notes.append("Event suppressed because the frontmost app matched the local privacy policy.")
        }

        return TimeMdPrivacyDecision(
            isExcluded: isExcluded,
            redactsContent: redactsContent,
            appliedExclusions: applied,
            notes: notes
        )
    }

    static func webDecision(
        domain: String?,
        url: String?,
        title: String? = nil,
        isPrivate: Bool? = nil,
        configuration: TimeMdTrackingConfiguration
    ) -> TimeMdPrivacyDecision {
        let policy = configuration.privacy
        var applied: [String] = []
        var notes: [String] = []
        var isExcluded = false
        var redactsContent = false

        if policy.suppressPrivateBrowsingWhenDetectable, isPrivate == true {
            isExcluded = true
            applied.append("privateBrowsingDetected")
            notes.append("Private browsing was detected; browser event suppressed.")
        }

        if let domain, let match = firstDomainMatch(policy.excludedDomains, domain: domain) {
            isExcluded = true
            applied.append("excludedDomain:\(match)")
        }

        if let url, let match = firstSubstringMatch(policy.excludedURLSubstrings, in: url) {
            isExcluded = true
            applied.append("excludedURLSubstring:\(match)")
        }

        if policy.redactSensitiveWindowTitles,
           let title,
           let match = firstSubstringMatch(policy.sensitiveWindowTitleSubstrings, in: title) {
            redactsContent = true
            applied.append("sensitiveTitleSubstring:\(match)")
            notes.append("Title matched a sensitive substring and should be redacted if the event is retained.")
        }

        if isExcluded {
            notes.append("Event suppressed because the browser visit matched the local privacy policy.")
        }

        return TimeMdPrivacyDecision(
            isExcluded: isExcluded,
            redactsContent: redactsContent,
            appliedExclusions: applied,
            notes: notes
        )
    }

    static func redactedWindowTitle(_ title: String?, decision: TimeMdPrivacyDecision) -> String? {
        decision.redactsContent ? nil : title
    }

    static func redactedTitle(_ title: String?, decision: TimeMdPrivacyDecision) -> String? {
        decision.redactsContent ? nil : title
    }

    static func firstDomainMatch(_ candidates: Set<String>, domain: String) -> String? {
        let normalizedDomain = normalizeDomain(domain)
        guard !normalizedDomain.isEmpty else { return nil }
        return candidates
            .map(normalizeDomain)
            .filter { !$0.isEmpty }
            .sorted()
            .first { candidate in
                normalizedDomain == candidate || normalizedDomain.hasSuffix(".\(candidate)")
            }
    }

    static func containsExact(_ candidates: Set<String>, value: String) -> Bool {
        let normalizedValue = normalizeToken(value)
        guard !normalizedValue.isEmpty else { return false }
        return candidates.contains { normalizeToken($0) == normalizedValue }
    }

    static func firstSubstringMatch(_ candidates: Set<String>, in value: String) -> String? {
        let normalizedValue = normalizeToken(value)
        guard !normalizedValue.isEmpty else { return nil }
        return candidates
            .map { (raw: $0, normalized: normalizeToken($0)) }
            .filter { !$0.normalized.isEmpty }
            .sorted { $0.normalized < $1.normalized }
            .first { normalizedValue.contains($0.normalized) }?
            .raw
    }

    private static func normalizeDomain(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
    }

    private static func normalizeToken(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

nonisolated struct TimeMdPrivacyDecision: Codable, Hashable, Sendable {
    var isExcluded: Bool
    var redactsContent: Bool
    var appliedExclusions: [String]
    var notes: [String]

    init(
        isExcluded: Bool = false,
        redactsContent: Bool = false,
        appliedExclusions: [String] = [],
        notes: [String] = []
    ) {
        self.isExcluded = isExcluded
        self.redactsContent = redactsContent
        self.appliedExclusions = appliedExclusions
        self.notes = notes
    }
}
