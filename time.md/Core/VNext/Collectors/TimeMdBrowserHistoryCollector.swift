import CryptoKit
import Foundation

/// vNext browser-history ingestion collector.
///
/// This is the MVP-native browser path: it reads local browser history through
/// the existing history service and converts visits into append-only vNext
/// `browserVisit` events. Browser-extension tab-focus tracking remains a later
/// optional accuracy upgrade.
actor TimeMdBrowserHistoryCollector: TimeMdCollector {
    nonisolated let collectorID = "vnext.browser-history"
    nonisolated let requiredPermissions: Set<TimeMdPermission> = [.fullDiskAccess]

    private let historyService: any BrowsingHistoryServing
    private let highWaterStore: TimeMdBrowserHistoryHighWaterStore
    private let now: @Sendable () -> Date
    private let initialLookbackSeconds: TimeInterval
    private let overlapSeconds: TimeInterval
    private let fetchLimit: Int

    private var context: TimeMdCollectorContext?
    private var timer: DispatchSourceTimer?
    private var highWater: [TimeMdBrowser: Date] = [:]
    private var isPaused = false
    private var isPolling = false

    init(
        historyService: any BrowsingHistoryServing,
        highWaterStore: TimeMdBrowserHistoryHighWaterStore = .live,
        now: @escaping @Sendable () -> Date = { Date() },
        initialLookbackSeconds: TimeInterval = 24 * 60 * 60,
        overlapSeconds: TimeInterval = 2 * 60,
        fetchLimit: Int = 1_000
    ) {
        self.historyService = historyService
        self.highWaterStore = highWaterStore
        self.now = now
        self.initialLookbackSeconds = initialLookbackSeconds
        self.overlapSeconds = overlapSeconds
        self.fetchLimit = fetchLimit
    }

    func start(context: TimeMdCollectorContext) async throws {
        guard context.configuration.browser.mode != .off else { return }
        guard timer == nil else { return }

        self.context = context
        self.highWater = highWaterStore.load()
        self.isPaused = false

        await pollOnce()

        let interval = max(context.configuration.browser.pollIntervalSeconds, 5)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + .seconds(interval), repeating: .seconds(interval))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            Task { await self.pollOnce() }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() async {
        timer?.cancel()
        timer = nil
        highWaterStore.save(highWater)
        context = nil
        isPaused = false
        isPolling = false
    }

    func setPaused(_ paused: Bool, reason: TimeMdPauseReason?) async {
        isPaused = paused
    }

    func pollOnce() async {
        guard !isPaused, !isPolling, let context else { return }
        isPolling = true
        defer { isPolling = false }

        let enabledBrowsers = enabledBrowserSources(configuration: context.configuration)
        guard !enabledBrowsers.isEmpty else { return }

        var nextHighWater = highWater
        var events: [TimeMdEvent] = []
        let endDate = now()

        for browserSource in enabledBrowsers {
            guard let browser = TimeMdBrowser(browserSource: browserSource) else { continue }
            let previousHighWater = highWater[browser]
            let startDate = previousHighWater?.addingTimeInterval(-overlapSeconds)
                ?? endDate.addingTimeInterval(-initialLookbackSeconds)

            do {
                let visits = try await historyService.fetchVisits(
                    browser: browserSource,
                    startDate: startDate,
                    endDate: endDate,
                    searchText: "",
                    limit: fetchLimit
                )

                for visit in visits {
                    guard visit.visitTime <= endDate else { continue }
                    if let existing = nextHighWater[browser] {
                        if visit.visitTime > existing { nextHighWater[browser] = visit.visitTime }
                    } else {
                        nextHighWater[browser] = visit.visitTime
                    }

                    guard !isExcluded(visit, configuration: context.configuration) else { continue }
                    events.append(makeEvent(for: visit, browser: browser, context: context))
                }
            } catch {
                NSLog("[TimeMdBrowserHistoryCollector] Failed to ingest \(browserSource.displayName): \(error.localizedDescription)")
            }
        }

        guard !events.isEmpty || nextHighWater != highWater else { return }

        if !events.isEmpty {
            do {
                try await context.appendEvents(events)
            } catch {
                NSLog("[TimeMdBrowserHistoryCollector] Failed to append browser events: \(error.localizedDescription)")
                return
            }
        }

        highWater = nextHighWater
        highWaterStore.save(nextHighWater)
    }

    private func enabledBrowserSources(configuration: TimeMdTrackingConfiguration) -> [BrowserSource] {
        let selected = configuration.browser.browsers.compactMap(BrowserSource.init(timeMdBrowser:))
        let available = Set(historyService.availableBrowsers().filter { $0 != .all })
        return selected.filter { available.contains($0) }
    }

    private func isExcluded(_ visit: BrowsingVisit, configuration: TimeMdTrackingConfiguration) -> Bool {
        TimeMdPrivacyPolicyEngine.webDecision(
            domain: visit.domain,
            url: visit.url,
            title: visit.title,
            isPrivate: nil,
            configuration: configuration
        ).isExcluded
    }

    private func makeEvent(
        for visit: BrowsingVisit,
        browser: TimeMdBrowser,
        context collectorContext: TimeMdCollectorContext
    ) -> TimeMdEvent {
        let detailLevel = collectorContext.configuration.browser.detailLevel
        let capturesURL = detailLevel != .domainOnly
        let capturesTitle = detailLevel != .domainOnly
        let privacyDecision = TimeMdPrivacyPolicyEngine.webDecision(
            domain: visit.domain,
            url: visit.url,
            title: visit.title,
            isPrivate: nil,
            configuration: collectorContext.configuration
        )
        let capturedURL = capturesURL ? visit.url : nil
        let capturedTitle = capturesTitle ? TimeMdPrivacyPolicyEngine.redactedTitle(visit.title, decision: privacyDecision) : nil
        var notes = privacyDecision.notes
        notes.append(capturesURL ? "Browser history URL/title captured from local browser database." : "Browser history captured in domain-only mode.")
        let privacy = TimeMdPrivacyAnnotation(
            captureMode: capturesURL && !privacyDecision.redactsContent ? .rawContent : .metadataOnly,
            consentScope: .browserHistory,
            containsSensitiveContent: capturesURL,
            contentRedacted: !capturesURL || privacyDecision.redactsContent,
            appliedExclusions: privacyDecision.appliedExclusions,
            notes: notes
        )

        return TimeMdEvent(
            id: stableEventID(for: visit),
            kind: .browserVisit,
            occurredAt: visit.visitTime,
            observedAt: now(),
            source: collectorContext.source,
            deviceID: collectorContext.deviceID(),
            privacy: privacy,
            context: TimeMdEventContext(
                browser: browser,
                url: capturedURL,
                domain: visit.domain,
                metadata: [
                    "collector": collectorID,
                    "source_visit_key": stableVisitKey(for: visit),
                    "browser_display_name": visit.browser.displayName
                ]
            ),
            payload: .webVisit(TimeMdWebVisitPayload(
                url: capturedURL,
                domain: visit.domain,
                title: capturedTitle,
                browser: browser,
                visitTime: visit.visitTime,
                durationSeconds: visit.durationSeconds,
                transition: nil,
                isPrivate: false
            ))
        )
    }

    private func stableEventID(for visit: BrowsingVisit) -> UUID {
        stableUUID(from: "browserVisit|\(stableVisitKey(for: visit))")
    }

    private func stableVisitKey(for visit: BrowsingVisit) -> String {
        "\(visit.browser.rawValue)|\(String(format: "%.6f", visit.visitTime.timeIntervalSince1970))|\(visit.url)"
    }

    private func stableUUID(from string: String) -> UUID {
        let digest = SHA256.hash(data: Data(string.utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5-like stable UUID
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

nonisolated private extension TimeMdBrowser {
    init?(browserSource: BrowserSource) {
        switch browserSource {
        case .safari: self = .safari
        case .chrome: self = .chrome
        case .arc: self = .arc
        case .firefox: self = .firefox
        case .brave: self = .brave
        case .edge: self = .edge
        case .all: return nil
        }
    }
}

nonisolated private extension BrowserSource {
    init?(timeMdBrowser: TimeMdBrowser) {
        switch timeMdBrowser {
        case .safari: self = .safari
        case .chrome: self = .chrome
        case .arc: self = .arc
        case .firefox: self = .firefox
        case .brave: self = .brave
        case .edge: self = .edge
        case .other: return nil
        }
    }
}

nonisolated struct TimeMdBrowserHistoryHighWaterStore: Sendable {
    var load: @Sendable () -> [TimeMdBrowser: Date]
    var save: @Sendable ([TimeMdBrowser: Date]) -> Void

    static let live = TimeMdBrowserHistoryHighWaterStore(
        load: {
            do {
                let url = try highWaterURL()
                guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
                let data = try Data(contentsOf: url)
                let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
                return Dictionary(uniqueKeysWithValues: snapshot.values.compactMap { key, timestamp in
                    guard let browser = TimeMdBrowser(rawValue: key) else { return nil }
                    return (browser, Date(timeIntervalSince1970: timestamp))
                })
            } catch {
                NSLog("[TimeMdBrowserHistoryHighWaterStore] Failed to load: \(error.localizedDescription)")
                return [:]
            }
        },
        save: { highWater in
            do {
                let url = try highWaterURL()
                let snapshot = Snapshot(values: Dictionary(uniqueKeysWithValues: highWater.map { browser, date in
                    (browser.rawValue, date.timeIntervalSince1970)
                }))
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(snapshot)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: url, options: .atomic)
            } catch {
                NSLog("[TimeMdBrowserHistoryHighWaterStore] Failed to save: \(error.localizedDescription)")
            }
        }
    )

    private nonisolated struct Snapshot: Codable, Sendable {
        var values: [String: Double]
    }

    private static func highWaterURL() throws -> URL {
        try TimeMdStoragePaths.managedDataDirectory()
            .appendingPathComponent("browser-history-high-water.json")
    }
}
