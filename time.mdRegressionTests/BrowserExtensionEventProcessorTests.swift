import XCTest
@testable import time_md

final class BrowserExtensionEventProcessorTests: XCTestCase {
    private var tempDirectory: URL!
    private var originalArchiveEnabled = false
    private var originalExtensionOnlyEnabled = false

    override func setUpWithError() throws {
        originalArchiveEnabled = WebHistoryArchiveStore.isEnabled
        originalExtensionOnlyEnabled = WebHistoryCollectionSettings.isExtensionOnly
        WebHistoryArchiveStore.setEnabled(false)
        UserDefaults.standard.set(false, forKey: WebHistoryCollectionSettings.extensionOnlyKey)
        WebHistoryArchiveScheduler.shared.stop()

        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TimeMdBrowserExtensionProcessorTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        XCTAssertEqual(setenv("TIMEMD_WEB_HISTORY_DB_PATH", tempDirectory.appendingPathComponent("web-history.db").path, 1), 0)
        XCTAssertEqual(setenv(BlockRuleStore.environmentOverrideKey, tempDirectory.appendingPathComponent("blocking-rules.db").path, 1), 0)
    }

    override func tearDownWithError() throws {
        _ = unsetenv("TIMEMD_WEB_HISTORY_DB_PATH")
        _ = unsetenv(BlockRuleStore.environmentOverrideKey)
        WebHistoryArchiveStore.setEnabled(originalArchiveEnabled)
        UserDefaults.standard.set(originalExtensionOnlyEnabled, forKey: WebHistoryCollectionSettings.extensionOnlyKey)
        WebHistoryArchiveScheduler.shared.updateForCurrentSettings()
        // SQLite connections used by unrelated app-service tasks can briefly
        // outlive a test method, so let the OS clean this temporary directory.
    }

    func testAcceptedEventIsArchivedExactlyOnceAcrossRetry() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let processor = makeProcessor(now: now)
        let payload = jsonData([
            "type": "urlAccess",
            "eventId": "event-1",
            "url": "https://www.example.com/docs",
            "title": "Example docs",
            "browser": "Chromium",
            "tabId": 42,
            "occurredAt": 1_000
        ])

        let first = await processor.process(payload)
        let retry = await processor.process(payload)

        XCTAssertEqual(first.statusCode, 200)
        XCTAssertEqual(retry.statusCode, 200)
        XCTAssertEqual(retry.response.action, .ignored)
        XCTAssertTrue(retry.response.reason?.contains("Duplicate") == true)

        let visits = try await WebHistoryArchiveStore.fetchVisits(
            browser: .chrome,
            startDate: Date(timeIntervalSince1970: 900),
            endDate: Date(timeIntervalSince1970: 1_100),
            searchText: "",
            limit: 10
        )
        XCTAssertEqual(visits.count, 1)
        XCTAssertEqual(visits.first?.url, "https://www.example.com/docs")
        XCTAssertEqual(visits.first?.title, "Example docs")
        XCTAssertEqual(visits.first?.domain, "example.com")
        XCTAssertEqual(visits.first?.browser, .chrome)

        let domains = try await WebHistoryArchiveStore.fetchTopDomains(
            browser: .chrome,
            startDate: Date(timeIntervalSince1970: 900),
            endDate: Date(timeIntervalSince1970: 1_100),
            limit: 10
        )
        XCTAssertEqual(domains.first?.domain, "example.com")
        XCTAssertEqual(domains.first?.visitCount, 1)
    }

    func testExtensionOnlyServiceReadsTheArchiveWithoutBrowserDiscovery() async throws {
        let browserSettings = BrowserSettingsStore.shared
        let browsers: [BrowserSource] = [.safari, .chrome, .firefox, .arc, .brave, .edge]
        let originalStates = Dictionary(uniqueKeysWithValues: browsers.map { ($0, browserSettings.isEnabled($0)) })
        defer {
            for browser in browsers {
                browserSettings.setEnabled(browser, enabled: originalStates[browser] ?? true)
            }
        }
        for browser in browsers {
            browserSettings.setEnabled(browser, enabled: false)
        }

        let now = Date(timeIntervalSince1970: 1_500)
        let processor = makeProcessor(now: now)
        _ = await processor.process(jsonData([
            "type": "urlAccess",
            "eventId": "event-routing",
            "url": "https://example.com/archive-only",
            "browser": "Chromium",
            "occurredAt": 1_500
        ]))
        UserDefaults.standard.set(true, forKey: WebHistoryCollectionSettings.extensionOnlyKey)

        let service = SQLiteBrowsingHistoryService()
        XCTAssertEqual(service.availableBrowsers(), [.chrome])
        let composite = try await service.fetchCompositeHistory(
            browser: .all,
            startDate: Date(timeIntervalSince1970: 1_400),
            endDate: Date(timeIntervalSince1970: 1_600),
            searchText: "",
            visitsLimit: 10,
            topDomainsLimit: 10
        )

        XCTAssertEqual(composite.visits.count, 1)
        XCTAssertEqual(composite.topDomains.first?.domain, "example.com")
    }

    func testFirefoxAndSafariEventsUseTheirOwnArchiveSources() async throws {
        let now = Date(timeIntervalSince1970: 1_700)
        let processor = makeProcessor(now: now)

        for (index, browser) in ["Firefox", "Safari"].enumerated() {
            let result = await processor.process(jsonData([
                "type": "urlAccess",
                "eventId": "event-\(browser.lowercased())",
                "url": "https://example.com/\(browser.lowercased())",
                "browser": browser,
                "occurredAt": 1_700 + Double(index)
            ]))
            XCTAssertEqual(result.statusCode, 200)
        }

        let firefoxVisits = try await WebHistoryArchiveStore.fetchVisits(
            browser: .firefox,
            startDate: Date(timeIntervalSince1970: 1_600),
            endDate: Date(timeIntervalSince1970: 1_800),
            searchText: "",
            limit: 10
        )
        let safariVisits = try await WebHistoryArchiveStore.fetchVisits(
            browser: .safari,
            startDate: Date(timeIntervalSince1970: 1_600),
            endDate: Date(timeIntervalSince1970: 1_800),
            searchText: "",
            limit: 10
        )

        XCTAssertEqual(firefoxVisits.map(\.browser), [.firefox])
        XCTAssertEqual(safariVisits.map(\.browser), [.safari])
    }

    func testArchiveFailureIsRetryableAndDoesNotMutateBlockingState() async throws {
        let now = Date(timeIntervalSince1970: 2_000)
        let target = try BlockTarget.domain("example.com")
        try BlockRuleStore.upsert(rule: BlockRule(target: target, enforcementMode: .domainNetwork))

        let processor = BrowserExtensionEventProcessor(
            bridge: BrowserExtensionBridge(
                domainReconcilerFactory: nil,
                deduplicator: WebsiteAccessDeduplicator(),
                now: { now }
            ),
            now: { now },
            shouldArchive: { true },
            archive: { _, _, _ in throw TestArchiveError.failed }
        )

        let result = await processor.process(jsonData([
            "type": "urlAccess",
            "eventId": "event-failure",
            "url": "https://example.com",
            "browser": "Chrome",
            "occurredAt": 2_000
        ]))

        XCTAssertEqual(result.statusCode, 503)
        XCTAssertEqual(result.response.action, .invalid)
        XCTAssertNil(try BlockRuleStore.fetchState(for: target))
    }

    func testDelayedQueuedEventArchivesWithoutStartingCooldown() async throws {
        let now = Date(timeIntervalSince1970: 3_000)
        let target = try BlockTarget.domain("example.com")
        try BlockRuleStore.upsert(rule: BlockRule(target: target, enforcementMode: .domainNetwork))
        let processor = makeProcessor(now: now)

        let result = await processor.process(jsonData([
            "type": "urlAccess",
            "eventId": "event-delayed",
            "url": "https://example.com/queued",
            "browser": "Chrome",
            "occurredAt": 2_900
        ]))

        XCTAssertEqual(result.statusCode, 200)
        XCTAssertEqual(result.response.action, .ignored)
        XCTAssertTrue(result.response.reason?.contains("Non-current") == true)
        XCTAssertNil(try BlockRuleStore.fetchState(for: target))

        let visits = try await WebHistoryArchiveStore.fetchVisits(
            browser: .chrome,
            startDate: Date(timeIntervalSince1970: 2_800),
            endDate: now,
            searchText: "",
            limit: 10
        )
        XCTAssertEqual(visits.count, 1)
    }

    func testLoopbackServerAcceptsSupportedExtensionOriginsAndReturnsBridgeJSON() async throws {
        let now = Date(timeIntervalSince1970: 5_000)
        let processor = BrowserExtensionEventProcessor(
            bridge: BrowserExtensionBridge(
                domainReconcilerFactory: nil,
                deduplicator: WebsiteAccessDeduplicator(),
                now: { now }
            ),
            now: { now },
            shouldArchive: { false }
        )
        let port = UInt16.random(in: 53_000...59_000)
        let server = BrowserExtensionLoopbackServer(port: port, processor: processor)
        try await server.start()
        try await Task.sleep(nanoseconds: 150_000_000)

        let supportedOrigins = [
            ("chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "Chromium"),
            ("moz-extension://11111111-2222-4333-8444-555555555555", "Firefox"),
            ("safari-web-extension://aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", "Safari")
        ]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        for (index, entry) in supportedOrigins.enumerated() {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/url-access")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "X-TimeMd-Protocol")
            request.setValue(entry.0, forHTTPHeaderField: "Origin")
            request.httpBody = jsonData([
                "type": "urlAccess",
                "eventId": "event-http-\(index)",
                "url": "https://example.com/live/\(index)",
                "browser": entry.1,
                "occurredAt": 5_000
            ])

            let (data, response) = try await URLSession.shared.data(for: request)
            let httpResponse = try XCTUnwrap(response as? HTTPURLResponse)
            XCTAssertEqual(httpResponse.statusCode, 200)
            XCTAssertEqual(httpResponse.value(forHTTPHeaderField: "Access-Control-Allow-Origin"), entry.0)
            let bridgeResponse = try decoder.decode(BrowserExtensionBridgeResponse.self, from: data)
            XCTAssertEqual(bridgeResponse.action, .ignored)
        }

        var preflight = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/url-access")!)
        preflight.httpMethod = "OPTIONS"
        preflight.setValue(supportedOrigins[1].0, forHTTPHeaderField: "Origin")
        let (_, preflightResponse) = try await URLSession.shared.data(for: preflight)
        let preflightHTTPResponse = try XCTUnwrap(preflightResponse as? HTTPURLResponse)
        XCTAssertEqual(preflightHTTPResponse.statusCode, 204)
        XCTAssertEqual(preflightHTTPResponse.value(forHTTPHeaderField: "Access-Control-Allow-Private-Network"), "true")

        for rejectedOrigin in [
            "https://example.com",
            "moz-extension://11111111-2222-4333-8444-555555555555/path",
            "safari-web-extension://not-a-uuid"
        ] {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/url-access")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "X-TimeMd-Protocol")
            request.setValue(rejectedOrigin, forHTTPHeaderField: "Origin")
            request.httpBody = jsonData([
                "type": "urlAccess",
                "eventId": "event-rejected",
                "url": "https://example.com/rejected",
                "browser": "Firefox",
                "occurredAt": 5_000
            ])
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 403)
        }

        await server.stop()
    }

    func testMissingEventIDIsRejectedWithoutPersistence() async throws {
        let now = Date(timeIntervalSince1970: 4_000)
        let processor = makeProcessor(now: now)
        let result = await processor.process(jsonData([
            "type": "urlAccess",
            "url": "https://example.com",
            "browser": "Chrome",
            "occurredAt": 4_000
        ]))

        XCTAssertEqual(result.statusCode, 400)
        XCTAssertEqual(result.response.action, .invalid)
        let visits = try await WebHistoryArchiveStore.fetchVisits(
            browser: .all,
            startDate: Date(timeIntervalSince1970: 0),
            endDate: now,
            searchText: "",
            limit: 10
        )
        XCTAssertTrue(visits.isEmpty)
    }

    private func makeProcessor(now: Date) -> BrowserExtensionEventProcessor {
        BrowserExtensionEventProcessor(
            bridge: BrowserExtensionBridge(
                domainReconcilerFactory: nil,
                deduplicator: WebsiteAccessDeduplicator(),
                now: { now }
            ),
            now: { now },
            shouldArchive: { true }
        )
    }

    private func jsonData(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

private enum TestArchiveError: Error {
    case failed
}
