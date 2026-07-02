import Foundation

/// Validation failures for user-managed blocking rules and targets.
enum BlockRuleValidationError: LocalizedError, Equatable, Sendable {
    case emptyTarget(BlockTargetType)
    case invalidDomain(String)
    case invalidPolicy(String)

    var errorDescription: String? {
        switch self {
        case let .emptyTarget(type):
            return "A blocking target for \(type.displayName) cannot be empty."
        case let .invalidDomain(value):
            return "\(value) is not a valid domain or website URL."
        case let .invalidPolicy(message):
            return message
        }
    }
}

enum BlockTargetType: String, Codable, CaseIterable, Sendable {
    case domain
    case app
    case category

    var displayName: String {
        switch self {
        case .domain: return "Website"
        case .app: return "App"
        case .category: return "Category"
        }
    }
}

/// A normalized blocking target. `value` is used for matching and persistence;
/// `displayName` preserves a human-friendly label when normalization changes
/// casing/spacing (especially for categories and app names).
struct BlockTarget: Codable, Hashable, Sendable {
    let type: BlockTargetType
    let value: String
    let displayName: String?

    nonisolated static func == (lhs: BlockTarget, rhs: BlockTarget) -> Bool {
        lhs.type == rhs.type && lhs.value == rhs.value
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(type)
        hasher.combine(value)
    }

    nonisolated var isWebsitePathTarget: Bool {
        type == .domain && websitePath != nil
    }

    nonisolated var websiteHost: String? {
        guard type == .domain else { return nil }
        return Self.websiteHost(fromNormalizedValue: value)
    }

    nonisolated var websitePath: String? {
        guard type == .domain else { return nil }
        return Self.websitePath(fromNormalizedValue: value)
    }

    nonisolated init(type: BlockTargetType, value rawValue: String, displayName rawDisplayName: String? = nil) throws {
        let normalized = try Self.normalizedValue(rawValue, for: type)
        self.type = type
        self.value = normalized.value
        self.displayName = rawDisplayName?.trimmedNonEmpty ?? normalized.displayName
    }

    nonisolated static func domain(_ value: String, displayName: String? = nil) throws -> BlockTarget {
        try BlockTarget(type: .domain, value: value, displayName: displayName)
    }

    nonisolated static func domainCandidateTargets(for rawValue: String) throws -> [BlockTarget] {
        let primary = try BlockTarget.domain(rawValue)
        guard let host = primary.websiteHost else { return [primary] }

        let hosts = suffixDomainHosts(for: host)
        let paths = websitePathPrefixes(for: primary.websitePath)
        var seen = Set<BlockTarget>()
        var targets: [BlockTarget] = []

        for host in hosts {
            for path in paths {
                let value = path.map { "\(host)\($0)" } ?? host
                let target = try BlockTarget.domain(value)
                guard seen.insert(target).inserted else { continue }
                targets.append(target)
            }
        }

        return targets
    }

    nonisolated static func app(_ value: String, displayName: String? = nil) throws -> BlockTarget {
        try BlockTarget(type: .app, value: value, displayName: displayName)
    }

    nonisolated static func category(_ value: String, displayName: String? = nil) throws -> BlockTarget {
        try BlockTarget(type: .category, value: value, displayName: displayName)
    }

    nonisolated private static func normalizedValue(_ rawValue: String, for type: BlockTargetType) throws -> (value: String, displayName: String?) {
        switch type {
        case .domain:
            return (try normalizeDomain(rawValue), nil)
        case .app:
            let trimmed = rawValue.trimmedNonEmpty
            guard let trimmed else { throw BlockRuleValidationError.emptyTarget(type) }
            if trimmed.contains(".") {
                return (trimmed.lowercased(), rawValue.trimmedNonEmpty)
            }
            return (trimmed, trimmed)
        case .category:
            guard let collapsed = rawValue.collapsingWhitespace.trimmedNonEmpty else {
                throw BlockRuleValidationError.emptyTarget(type)
            }
            return (collapsed.lowercased(), collapsed)
        }
    }

    private struct WebsiteParts {
        var host: String
        var path: String?
    }

    nonisolated private static func normalizeDomain(_ rawValue: String) throws -> String {
        let parts = try normalizedWebsiteParts(rawValue)
        return parts.path.map { "\(parts.host)\($0)" } ?? parts.host
    }

    nonisolated private static func normalizedWebsiteParts(_ rawValue: String) throws -> WebsiteParts {
        guard let trimmed = rawValue.trimmedNonEmpty else {
            throw BlockRuleValidationError.emptyTarget(.domain)
        }

        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        let components = URLComponents(string: candidate)
        let host = try normalizeDomainHost(components?.host ?? trimmed, originalValue: rawValue)
        let path = normalizeWebsitePath(components?.percentEncodedPath)
        return WebsiteParts(host: host, path: path)
    }

    nonisolated private static func normalizeDomainHost(_ rawHost: String, originalValue: String) throws -> String {
        var normalized = rawHost
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()

        if normalized.hasPrefix("*.") {
            normalized.removeFirst(2)
        }
        if normalized.hasPrefix("www.") {
            normalized.removeFirst(4)
        }

        let invalidCharacters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/:@?#*"))
        guard !normalized.isEmpty,
              normalized.rangeOfCharacter(from: invalidCharacters) == nil,
              normalized.contains("."),
              !normalized.hasPrefix("."),
              !normalized.hasSuffix(".") else {
            throw BlockRuleValidationError.invalidDomain(originalValue)
        }

        return normalized
    }

    nonisolated private static func normalizeWebsitePath(_ rawPath: String?) -> String? {
        guard var path = rawPath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty, path != "/" else {
            return nil
        }
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        guard path.hasPrefix("/"), path.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return nil
        }
        return path.lowercased()
    }

    nonisolated private static func websiteHost(fromNormalizedValue value: String) -> String {
        String(value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
    }

    nonisolated private static func websitePath(fromNormalizedValue value: String) -> String? {
        guard let slashIndex = value.firstIndex(of: "/") else { return nil }
        let path = String(value[slashIndex...])
        return path.isEmpty || path == "/" ? nil : path
    }

    nonisolated private static func suffixDomainHosts(for host: String) -> [String] {
        let labels = host.split(separator: ".").map(String.init)
        var hosts = [host]
        guard labels.count > 2 else { return hosts }

        for index in 1..<(labels.count - 1) {
            let candidate = labels[index...].joined(separator: ".")
            guard !hosts.contains(candidate) else { continue }
            hosts.append(candidate)
        }
        return hosts
    }

    nonisolated private static func websitePathPrefixes(for path: String?) -> [String?] {
        guard let path else { return [nil] }
        let segments = path.split(separator: "/").map(String.init)
        guard !segments.isEmpty else { return [nil] }

        var prefixes: [String?] = []
        for count in stride(from: segments.count, through: 1, by: -1) {
            prefixes.append("/" + segments.prefix(count).joined(separator: "/"))
        }
        prefixes.append(nil)
        return prefixes
    }
}

enum BlockDecayBehavior: String, Codable, CaseIterable, Sendable {
    case none
    case resetAfterIdle
    case stepDownAfterIdle
}

enum BlockEnforcementMode: String, Codable, CaseIterable, Sendable {
    /// Track rule matches and state but do not enforce an OS/app block.
    case monitorOnly
    /// Enforce through the domain blocker helper (`/etc/hosts`/`pf`) once implemented.
    case domainNetwork
    /// Enforce by hiding, redirecting, or terminating matching apps once implemented.
    case appFocus
}

/// Configuration for exponential cooldown progression.
struct BlockPolicy: Codable, Hashable, Sendable {
    let baseDurationSeconds: TimeInterval
    let multiplier: Double
    let maxDurationSeconds: TimeInterval
    let decayBehavior: BlockDecayBehavior
    let decayIntervalSeconds: TimeInterval?
    let gracePeriodSeconds: TimeInterval
    let minimumSessionSeconds: TimeInterval

    init(
        baseDurationSeconds: TimeInterval,
        multiplier: Double = 2,
        maxDurationSeconds: TimeInterval,
        decayBehavior: BlockDecayBehavior = .none,
        decayIntervalSeconds: TimeInterval? = nil,
        gracePeriodSeconds: TimeInterval = 0,
        minimumSessionSeconds: TimeInterval = 0
    ) throws {
        self.baseDurationSeconds = baseDurationSeconds
        self.multiplier = multiplier
        self.maxDurationSeconds = maxDurationSeconds
        self.decayBehavior = decayBehavior
        self.decayIntervalSeconds = decayIntervalSeconds
        self.gracePeriodSeconds = gracePeriodSeconds
        self.minimumSessionSeconds = minimumSessionSeconds
        try validate()
    }

    func validate() throws {
        guard baseDurationSeconds > 0 else {
            throw BlockRuleValidationError.invalidPolicy("Base block duration must be greater than zero.")
        }
        guard multiplier >= 1 else {
            throw BlockRuleValidationError.invalidPolicy("Block multiplier must be at least 1.0.")
        }
        guard maxDurationSeconds >= baseDurationSeconds else {
            throw BlockRuleValidationError.invalidPolicy("Maximum block duration must be at least the base duration.")
        }
        guard gracePeriodSeconds >= 0, minimumSessionSeconds >= 0 else {
            throw BlockRuleValidationError.invalidPolicy("Grace period and minimum session duration cannot be negative.")
        }
        if decayBehavior != .none {
            guard let decayIntervalSeconds, decayIntervalSeconds > 0 else {
                throw BlockRuleValidationError.invalidPolicy("Decay interval must be greater than zero when decay is enabled.")
            }
        }
    }

    static let defaultExponential = try! BlockPolicy(
        baseDurationSeconds: 60,
        multiplier: 2,
        maxDurationSeconds: 4 * 60 * 60
    )
}

struct BlockRule: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var target: BlockTarget
    var policy: BlockPolicy
    var enabled: Bool
    var enforcementMode: BlockEnforcementMode
    var priority: Int
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        target: BlockTarget,
        policy: BlockPolicy = .defaultExponential,
        enabled: Bool = true,
        enforcementMode: BlockEnforcementMode? = nil,
        priority: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.target = target
        self.policy = policy
        self.enabled = enabled
        self.enforcementMode = enforcementMode ?? Self.defaultEnforcementMode(for: target.type)
        self.priority = priority
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private static func defaultEnforcementMode(for type: BlockTargetType) -> BlockEnforcementMode {
        switch type {
        case .domain: return .domainNetwork
        case .app, .category: return .appFocus
        }
    }
}

/// Persisted cooldown/strike state. State is keyed by normalized target so it
/// can survive rule edits and remain independent from rule definitions.
struct BlockState: Codable, Hashable, Sendable {
    /// Sentinel used by the simplified blocking UI: an enabled rule stays
    /// blocked until the user turns its toggle off instead of expiring on a
    /// cooldown timer.
    static let manualBlockUntil = Date(timeIntervalSince1970: 253_402_300_799)

    var target: BlockTarget
    var ruleID: UUID?
    var strikeCount: Int
    var blockedUntil: Date?
    var lastAllowedAt: Date?
    var lastBlockedAt: Date?
    var updatedAt: Date

    init(
        target: BlockTarget,
        ruleID: UUID? = nil,
        strikeCount: Int = 0,
        blockedUntil: Date? = nil,
        lastAllowedAt: Date? = nil,
        lastBlockedAt: Date? = nil,
        updatedAt: Date = Date()
    ) throws {
        guard strikeCount >= 0 else {
            throw BlockRuleValidationError.invalidPolicy("Strike count cannot be negative.")
        }
        self.target = target
        self.ruleID = ruleID
        self.strikeCount = strikeCount
        self.blockedUntil = blockedUntil
        self.lastAllowedAt = lastAllowedAt
        self.lastBlockedAt = lastBlockedAt
        self.updatedAt = updatedAt
    }

    static func isManualBlock(until date: Date?) -> Bool {
        guard let date else { return false }
        return date.timeIntervalSince1970 >= manualBlockUntil.timeIntervalSince1970 - 1
    }

    var isManualBlock: Bool {
        Self.isManualBlock(until: blockedUntil)
    }
}

enum BlockAuditEventKind: String, Codable, CaseIterable, Sendable {
    case ruleCreated
    case ruleUpdated
    case ruleDeleted
    case stateUpdated
    case corruptRowSkipped
    case accessObserved
    case ruleMatched
    case blockStarted
    case blockDenied
    case blockExpired
}

struct BlockAuditEvent: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var timestamp: Date
    var kind: BlockAuditEventKind
    var target: BlockTarget?
    var ruleID: UUID?
    var message: String
    var metadata: [String: String]

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: BlockAuditEventKind,
        target: BlockTarget? = nil,
        ruleID: UUID? = nil,
        message: String = "",
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.target = target
        self.ruleID = ruleID
        self.message = message
        self.metadata = metadata
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var collapsingWhitespace: String {
        split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
