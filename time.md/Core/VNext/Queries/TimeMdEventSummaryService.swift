import Foundation

/// Dashboard/query adapter over the vNext append-only event stream.
///
/// SQLite-backed stores answer through materialized vNext rollup tables when
/// available, while tests and alternate stores can still derive summaries from
/// raw events using the same dashboard-facing contract.
actor TimeMdEventSummaryService {
    private let store: any TimeMdEventStore
    private let now: @Sendable () -> Date

    init(store: any TimeMdEventStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    func summary(
        startDate: Date? = nil,
        endDate: Date? = nil,
        sourceChannels: Set<TimeMdSourceChannel> = [],
        limit: Int = 100_000
    ) async throws -> TimeMdVNextUsageSummary {
        let generatedAt = now()
        if let rollupStore = store as? any TimeMdEventRollupProviding {
            return try await rollupStore.summaryFromRollups(
                startDate: startDate,
                endDate: endDate,
                sourceChannels: sourceChannels,
                limit: limit,
                generatedAt: generatedAt
            )
        }

        let events = try await store.fetch(TimeMdEventQuery(
            startDate: startDate,
            endDate: endDate,
            kinds: Self.summaryEventKinds,
            sourceChannels: sourceChannels,
            limit: limit,
            ascending: true
        ))
        return Self.makeSummary(events: events, startDate: startDate, endDate: endDate, generatedAt: generatedAt)
    }

    func appFocusIntervals(
        startDate: Date? = nil,
        endDate: Date? = nil,
        sourceChannels: Set<TimeMdSourceChannel> = [],
        limit: Int = 100_000
    ) async throws -> [TimeMdVNextAppFocusInterval] {
        if let rollupStore = store as? any TimeMdEventRollupProviding {
            return try await rollupStore.appFocusIntervalsFromRollups(
                startDate: startDate,
                endDate: endDate,
                sourceChannels: sourceChannels,
                limit: limit
            )
        }

        let events = try await store.fetch(TimeMdEventQuery(
            startDate: startDate,
            endDate: nil,
            kinds: [.appFocusStarted, .appFocusEnded],
            sourceChannels: sourceChannels,
            limit: limit,
            ascending: true
        ))
        return Self.makeAppFocusIntervals(events: events, startDate: startDate, endDate: endDate)
    }

    func browserVisits(
        startDate: Date? = nil,
        endDate: Date? = nil,
        sourceChannels: Set<TimeMdSourceChannel> = [],
        browser: TimeMdBrowser? = nil,
        domain: String? = nil,
        limit: Int = 100_000,
        ascending: Bool = true
    ) async throws -> [TimeMdVNextBrowserVisit] {
        if let rollupStore = store as? any TimeMdEventRollupProviding {
            return try await rollupStore.browserVisitsFromRollups(
                startDate: startDate,
                endDate: endDate,
                sourceChannels: sourceChannels,
                browser: browser,
                domain: domain,
                limit: limit,
                ascending: ascending
            )
        }

        let events = try await store.fetch(TimeMdEventQuery(
            startDate: startDate,
            endDate: endDate,
            kinds: [.browserVisit],
            sourceChannels: sourceChannels,
            limit: limit,
            ascending: ascending
        ))
        return Self.makeBrowserVisits(
            events: events,
            browser: browser,
            domain: domain,
            ascending: ascending
        )
    }

    nonisolated static let summaryEventKinds: Set<TimeMdEventKind> = [
        .appFocusStarted,
        .appFocusEnded,
        .browserVisit,
        .keystroke,
        .cursor,
        .scroll
    ]

    nonisolated static func makeSummary(
        events: [TimeMdEvent],
        startDate: Date? = nil,
        endDate: Date? = nil,
        generatedAt: Date = Date()
    ) -> TimeMdVNextUsageSummary {
        var appAccumulators: [String: AppAccumulator] = [:]
        var domainAccumulators: [DomainKey: DomainAccumulator] = [:]
        var openFocusEvents: [String: TimeMdEvent] = [:]

        var keyEventCount = 0
        var rawCharacterEventCount = 0
        var secureInputRedactedKeyEventCount = 0
        var cursorMoveCount = 0
        var cursorClickCount = 0
        var scrollEventCount = 0
        var redactedEventCount = 0
        let sortedEvents = events.sorted { lhs, rhs in
            if lhs.occurredAt == rhs.occurredAt { return lhs.observedAt < rhs.observedAt }
            return lhs.occurredAt < rhs.occurredAt
        }

        for event in sortedEvents {
            if event.privacy.contentRedacted || event.privacy.secureInputEnabled || event.privacy.privateBrowsingDetected {
                redactedEventCount += 1
            }

            switch event.payload {
            case .appFocus(let payload):
                let key = appKey(for: event)
                switch payload.phase {
                case .started:
                    openFocusEvents[key] = event
                case .ended:
                    let duration = payload.durationSeconds
                        ?? openFocusEvents[key].map { max(0, event.occurredAt.timeIntervalSince($0.occurredAt)) }
                        ?? 0
                    openFocusEvents[key] = nil
                    guard duration > 0 else { continue }
                    var accumulator = appAccumulators[key] ?? AppAccumulator(
                        key: key,
                        bundleIdentifier: event.context.bundleIdentifier,
                        appName: event.context.appName,
                        executablePath: event.context.executablePath
                    )
                    accumulator.add(duration: duration, event: event)
                    appAccumulators[key] = accumulator
                case .snapshot:
                    continue
                }

            case .webVisit(let payload):
                let domain = normalizedDomain(payload.domain.isEmpty ? event.context.domain : payload.domain)
                guard !domain.isEmpty else { continue }
                let browser = payload.browser
                let key = DomainKey(domain: domain, browser: browser)
                var accumulator = domainAccumulators[key] ?? DomainAccumulator(domain: domain, browser: browser)
                accumulator.add(event: event, payload: payload)
                domainAccumulators[key] = accumulator

            case .keystroke(let payload):
                keyEventCount += 1
                if payload.character != nil { rawCharacterEventCount += 1 }
                if payload.secureInput || event.privacy.secureInputEnabled || event.privacy.contentRedacted {
                    secureInputRedactedKeyEventCount += 1
                }

            case .cursor(let payload):
                switch payload.kind {
                case .moved, .dragged:
                    cursorMoveCount += 1
                case .buttonDown:
                    cursorClickCount += 1
                case .buttonUp:
                    continue
                }

            case .scroll:
                scrollEventCount += 1

            default:
                continue
            }
        }

        let appUsage = appAccumulators.values
            .map(\.summary)
            .sorted {
                if $0.durationSeconds == $1.durationSeconds {
                    return ($0.displayName, $0.bundleIdentifier ?? "") < ($1.displayName, $1.bundleIdentifier ?? "")
                }
                return $0.durationSeconds > $1.durationSeconds
            }

        let browserUsage = domainAccumulators.values
            .map(\.summary)
            .sorted {
                if $0.visitCount == $1.visitCount {
                    return ($0.domain, $0.browser.rawValue) < ($1.domain, $1.browser.rawValue)
                }
                return $0.visitCount > $1.visitCount
            }

        return TimeMdVNextUsageSummary(
            generatedAt: generatedAt,
            startDate: startDate ?? sortedEvents.first?.occurredAt,
            endDate: endDate ?? sortedEvents.last?.occurredAt,
            totalEventCount: events.count,
            redactedEventCount: redactedEventCount,
            totalAppFocusSeconds: appUsage.reduce(0) { $0 + $1.durationSeconds },
            appUsage: appUsage,
            browserUsage: browserUsage,
            inputSummary: TimeMdVNextInputSummary(
                keyEventCount: keyEventCount,
                rawCharacterEventCount: rawCharacterEventCount,
                secureInputRedactedKeyEventCount: secureInputRedactedKeyEventCount,
                cursorMoveCount: cursorMoveCount,
                cursorClickCount: cursorClickCount,
                scrollEventCount: scrollEventCount
            )
        )
    }

    nonisolated static func makeBrowserVisits(
        events: [TimeMdEvent],
        browser: TimeMdBrowser? = nil,
        domain: String? = nil,
        ascending: Bool = true
    ) -> [TimeMdVNextBrowserVisit] {
        let requestedDomain = normalizedDomain(domain)
        let rows = events.compactMap { event -> TimeMdVNextBrowserVisit? in
            guard case .webVisit(let payload) = event.payload else { return nil }
            guard browser == nil || payload.browser == browser else { return nil }
            let normalized = normalizedDomain(payload.domain.isEmpty ? event.context.domain : payload.domain)
            guard !normalized.isEmpty else { return nil }
            guard requestedDomain.isEmpty || normalized == requestedDomain else { return nil }
            return TimeMdVNextBrowserVisit(
                eventID: event.id.uuidString,
                sourceChannel: event.source.channel,
                deviceID: event.deviceID,
                domain: normalized,
                browser: payload.browser,
                visitAt: payload.visitTime,
                durationSeconds: payload.durationSeconds,
                title: payload.title,
                url: payload.url ?? event.context.url,
                redacted: isSummaryRedacted(event)
            )
        }

        return rows.sorted { lhs, rhs in
            if lhs.visitAt == rhs.visitAt { return lhs.eventID < rhs.eventID }
            return ascending ? lhs.visitAt < rhs.visitAt : lhs.visitAt > rhs.visitAt
        }
    }

    nonisolated static func makeAppFocusIntervals(
        events: [TimeMdEvent],
        startDate: Date? = nil,
        endDate: Date? = nil
    ) -> [TimeMdVNextAppFocusInterval] {
        var openFocusEvents: [String: TimeMdEvent] = [:]
        var intervals: [TimeMdVNextAppFocusInterval] = []
        let sortedEvents = events.sorted { lhs, rhs in
            if lhs.occurredAt == rhs.occurredAt { return lhs.observedAt < rhs.observedAt }
            return lhs.occurredAt < rhs.occurredAt
        }

        for event in sortedEvents {
            guard case .appFocus(let payload) = event.payload else { continue }
            let key = appKey(for: event)
            switch payload.phase {
            case .started:
                openFocusEvents[key] = event
            case .ended:
                let startEvent = openFocusEvents[key]
                let duration = payload.durationSeconds
                    ?? startEvent.map { max(0, event.occurredAt.timeIntervalSince($0.occurredAt)) }
                    ?? 0
                openFocusEvents[key] = nil
                guard duration > 0 else { continue }
                let startedAt = startEvent?.occurredAt ?? event.occurredAt.addingTimeInterval(-duration)
                guard overlaps(startedAt: startedAt, endedAt: event.occurredAt, startDate: startDate, endDate: endDate) else {
                    continue
                }
                let endRedacted = isSummaryRedacted(event)
                let startRedacted = startEvent.map(isSummaryRedacted) ?? false
                intervals.append(TimeMdVNextAppFocusInterval(
                    endEventID: event.id.uuidString,
                    startEventID: startEvent?.id.uuidString,
                    sourceChannel: event.source.channel,
                    deviceID: event.deviceID,
                    key: key,
                    bundleIdentifier: event.context.bundleIdentifier ?? startEvent?.context.bundleIdentifier,
                    appName: event.context.appName ?? startEvent?.context.appName,
                    executablePath: event.context.executablePath ?? startEvent?.context.executablePath,
                    startedAt: startedAt,
                    endedAt: event.occurredAt,
                    durationSeconds: duration,
                    redactedEventCount: (endRedacted ? 1 : 0) + (startRedacted ? 1 : 0)
                ))
            case .snapshot:
                continue
            }
        }

        return intervals.sorted {
            if $0.startedAt == $1.startedAt { return $0.endedAt < $1.endedAt }
            return $0.startedAt < $1.startedAt
        }
    }

    nonisolated private static func overlaps(startedAt: Date, endedAt: Date, startDate: Date?, endDate: Date?) -> Bool {
        if let startDate, endedAt < startDate { return false }
        if let endDate, startedAt > endDate { return false }
        return true
    }

    nonisolated private static func isSummaryRedacted(_ event: TimeMdEvent) -> Bool {
        event.privacy.contentRedacted || event.privacy.secureInputEnabled || event.privacy.privateBrowsingDetected
    }

    nonisolated private static func appKey(for event: TimeMdEvent) -> String {
        if let bundleIdentifier = event.context.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleIdentifier.isEmpty {
            return "bundle:\(bundleIdentifier)"
        }
        if let executablePath = event.context.executablePath?.trimmingCharacters(in: .whitespacesAndNewlines), !executablePath.isEmpty {
            return "path:\(executablePath)"
        }
        if let appName = event.context.appName?.trimmingCharacters(in: .whitespacesAndNewlines), !appName.isEmpty {
            return "name:\(appName)"
        }
        if let pid = event.context.processIdentifier {
            return "pid:\(pid)"
        }
        return "unknown"
    }

    nonisolated private static func normalizedDomain(_ domain: String?) -> String {
        let trimmed = (domain ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if trimmed.hasPrefix("www.") {
            return String(trimmed.dropFirst(4))
        }
        return trimmed
    }
}

nonisolated struct TimeMdVNextUsageSummary: Codable, Hashable, Sendable {
    var generatedAt: Date
    var startDate: Date?
    var endDate: Date?
    var totalEventCount: Int
    var redactedEventCount: Int
    var totalAppFocusSeconds: Double
    var appUsage: [TimeMdVNextAppUsageSummary]
    var browserUsage: [TimeMdVNextBrowserUsageSummary]
    var inputSummary: TimeMdVNextInputSummary
}

nonisolated struct TimeMdVNextAppFocusInterval: Codable, Hashable, Sendable, Identifiable {
    var id: String { endEventID }
    var endEventID: String
    var startEventID: String?
    var sourceChannel: TimeMdSourceChannel
    var deviceID: String
    var key: String
    var bundleIdentifier: String?
    var appName: String?
    var executablePath: String?
    var startedAt: Date
    var endedAt: Date
    var durationSeconds: Double
    var redactedEventCount: Int

    var displayName: String {
        appName ?? bundleIdentifier ?? executablePath ?? key
    }

    var appIdentifierForDisplay: String {
        bundleIdentifier ?? appName ?? executablePath ?? key
    }
}

nonisolated struct TimeMdVNextAppUsageSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String { key }
    var key: String
    var bundleIdentifier: String?
    var appName: String?
    var executablePath: String?
    var durationSeconds: Double
    var focusIntervalCount: Int
    var firstSeenAt: Date
    var lastSeenAt: Date

    var displayName: String {
        appName ?? bundleIdentifier ?? executablePath ?? key
    }
}

nonisolated struct TimeMdVNextBrowserUsageSummary: Codable, Hashable, Sendable, Identifiable {
    var id: String { "\(browser.rawValue):\(domain)" }
    var domain: String
    var browser: TimeMdBrowser
    var visitCount: Int
    var totalDurationSeconds: Double?
    var firstVisitAt: Date
    var lastVisitAt: Date
    var latestTitle: String?
    var latestURL: String?
}

nonisolated struct TimeMdVNextBrowserVisit: Codable, Hashable, Sendable, Identifiable {
    var id: String { eventID }
    var eventID: String
    var sourceChannel: TimeMdSourceChannel
    var deviceID: String
    var domain: String
    var browser: TimeMdBrowser
    var visitAt: Date
    var durationSeconds: Double?
    var title: String?
    var url: String?
    var redacted: Bool
}

nonisolated struct TimeMdVNextInputSummary: Codable, Hashable, Sendable {
    var keyEventCount: Int
    var rawCharacterEventCount: Int
    var secureInputRedactedKeyEventCount: Int
    var cursorMoveCount: Int
    var cursorClickCount: Int
    var scrollEventCount: Int
}

nonisolated private struct DomainKey: Hashable, Sendable {
    var domain: String
    var browser: TimeMdBrowser
}

nonisolated private struct AppAccumulator: Sendable {
    var key: String
    var bundleIdentifier: String?
    var appName: String?
    var executablePath: String?
    var durationSeconds: Double = 0
    var focusIntervalCount: Int = 0
    var firstSeenAt: Date?
    var lastSeenAt: Date?

    mutating func add(duration: Double, event: TimeMdEvent) {
        if bundleIdentifier == nil { bundleIdentifier = event.context.bundleIdentifier }
        if appName == nil { appName = event.context.appName }
        if executablePath == nil { executablePath = event.context.executablePath }
        durationSeconds += duration
        focusIntervalCount += 1
        firstSeenAt = min(firstSeenAt ?? event.occurredAt, event.occurredAt)
        lastSeenAt = max(lastSeenAt ?? event.occurredAt, event.occurredAt)
    }

    var summary: TimeMdVNextAppUsageSummary {
        TimeMdVNextAppUsageSummary(
            key: key,
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            executablePath: executablePath,
            durationSeconds: durationSeconds,
            focusIntervalCount: focusIntervalCount,
            firstSeenAt: firstSeenAt ?? .distantPast,
            lastSeenAt: lastSeenAt ?? .distantPast
        )
    }
}

nonisolated private struct DomainAccumulator: Sendable {
    var domain: String
    var browser: TimeMdBrowser
    var visitCount: Int = 0
    var totalDurationSeconds: Double = 0
    var sawDuration = false
    var firstVisitAt: Date?
    var lastVisitAt: Date?
    var latestTitle: String?
    var latestURL: String?

    mutating func add(event: TimeMdEvent, payload: TimeMdWebVisitPayload) {
        visitCount += 1
        if let duration = payload.durationSeconds {
            totalDurationSeconds += max(0, duration)
            sawDuration = true
        }
        firstVisitAt = min(firstVisitAt ?? payload.visitTime, payload.visitTime)
        if lastVisitAt == nil || payload.visitTime >= lastVisitAt! {
            lastVisitAt = payload.visitTime
            latestTitle = payload.title
            latestURL = payload.url ?? event.context.url
        }
    }

    var summary: TimeMdVNextBrowserUsageSummary {
        TimeMdVNextBrowserUsageSummary(
            domain: domain,
            browser: browser,
            visitCount: visitCount,
            totalDurationSeconds: sawDuration ? totalDurationSeconds : nil,
            firstVisitAt: firstVisitAt ?? .distantPast,
            lastVisitAt: lastVisitAt ?? .distantPast,
            latestTitle: latestTitle,
            latestURL: latestURL
        )
    }
}
