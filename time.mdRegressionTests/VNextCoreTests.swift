import XCTest
@testable import time_md

final class VNextCoreTests: XCTestCase {
    func testSQLiteEventStorePersistsFiltersAndReplacesEvents() async throws {
        let directory = try makeTemporaryDirectory(named: "sqlite-store")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)

        let base = Date(timeIntervalSince1970: 1_780_000_000)
        let firstID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000101"))
        let first = makeAppFocusEvent(id: firstID, occurredAt: base, appName: "Notes", sourceChannel: .app)
        let browser = makeBrowserVisitEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000102")),
            occurredAt: base.addingTimeInterval(60),
            domain: "example.com",
            sourceChannel: .agent
        )
        let replacement = makeAppFocusEvent(
            id: firstID,
            occurredAt: base.addingTimeInterval(120),
            appName: "Notes Replacement",
            sourceChannel: .app
        )

        try await store.append([first, browser, replacement])

        let appEvents = try await store.fetch(TimeMdEventQuery(
            startDate: base.addingTimeInterval(30),
            kinds: [.appFocusStarted],
            sourceChannels: [.app],
            limit: 10,
            ascending: true
        ))
        XCTAssertEqual(appEvents.count, 1)
        XCTAssertEqual(appEvents[0].id, firstID)
        XCTAssertEqual(appEvents[0].context.appName, "Notes Replacement")
        XCTAssertEqual(appEvents[0].occurredAt.timeIntervalSince1970, base.addingTimeInterval(120).timeIntervalSince1970, accuracy: 0.001)

        let descending = try await store.fetch(TimeMdEventQuery(limit: 10, ascending: false))
        XCTAssertEqual(descending.map(\.kind), [.appFocusStarted, .browserVisit])

        let reopened = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        let persisted = try await reopened.fetch(TimeMdEventQuery(kinds: [.browserVisit], limit: 10))
        XCTAssertEqual(persisted.count, 1)
        XCTAssertEqual(persisted[0].context.domain, "example.com")
        if case .webVisit(let payload) = persisted[0].payload {
            XCTAssertEqual(payload.domain, "example.com")
            XCTAssertEqual(payload.browser, .safari)
        } else {
            XCTFail("Expected webVisit payload")
        }

        await reopened.close()
        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testRawEventExporterWritesFormatsAndRecordsAuditEvent() async throws {
        let directory = try makeTemporaryDirectory(named: "event-exporter")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let exportDirectory = directory.appendingPathComponent("exports", isDirectory: true)
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)

        let event = makeBrowserVisitEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000201")),
            occurredAt: Date(timeIntervalSince1970: 1_780_001_000),
            domain: "docs.example.com",
            sourceChannel: .agent
        )
        try await store.append(event)

        let exportedAt = Date(timeIntervalSince1970: 1_780_002_000)
        let exporter = TimeMdEventExporter(store: store, databaseURL: databaseURL, now: { exportedAt })
        let formats: [TimeMdExportFormat] = [.json, .jsonl, .csv, .yaml, .markdown, .obsidianMarkdown, .sqliteDump]
        let result = try await exporter.export(TimeMdEventExportRequest(
            formats: formats,
            destinationDirectory: exportDirectory,
            query: TimeMdEventQuery(limit: 100, ascending: true),
            filenamePrefix: "vnext-test",
            source: TimeMdEventSource(name: "vnext-tests", channel: .test),
            deviceID: "test-device",
            recordsExportRunEvent: true
        ))

        XCTAssertEqual(result.rowCount, 1)
        XCTAssertEqual(result.files.count, formats.count)
        for path in result.files {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), "Missing export file: \(path)")
        }

        let json = try readFirstExport(result, extension: "json")
        XCTAssertTrue(json.contains("browserVisit"))
        XCTAssertTrue(json.contains("docs.example.com"))

        let jsonl = try readFirstExport(result, extension: "jsonl")
        XCTAssertEqual(jsonl.split(separator: "\n").count, 1)
        XCTAssertTrue(jsonl.contains("browserVisit"))

        let csv = try readFirstExport(result, extension: "csv")
        XCTAssertTrue(csv.contains("id,kind,occurred_at"))
        XCTAssertTrue(csv.contains("docs.example.com"))

        let yaml = try readFirstExport(result, extension: "yaml")
        XCTAssertTrue(yaml.contains("row_count: 1"))
        XCTAssertTrue(yaml.contains("docs.example.com"))

        let markdownFiles = result.files
            .map { URL(fileURLWithPath: $0) }
            .filter { $0.pathExtension == "md" }
        XCTAssertEqual(markdownFiles.count, 2)
        let markdownContents = try markdownFiles.map { try String(contentsOf: $0, encoding: .utf8) }
        XCTAssertTrue(markdownContents.contains { $0.contains("# time.md vNext raw event export") })
        XCTAssertTrue(markdownContents.contains { $0.contains("type: timemd-vnext-export") })

        let sqliteExport = try XCTUnwrap(result.files.map { URL(fileURLWithPath: $0) }.first { $0.pathExtension == "sqlite" })
        XCTAssertGreaterThan(try FileManager.default.attributesOfItem(atPath: sqliteExport.path)[.size] as? Int ?? 0, 0)

        let auditEvents = try await store.fetch(TimeMdEventQuery(kinds: [.exportRun], sourceChannels: [.test], limit: 10))
        XCTAssertEqual(auditEvents.count, 1)
        if case .exportRun(let payload) = auditEvents[0].payload {
            XCTAssertEqual(payload.destinationPath, exportDirectory.path)
            XCTAssertEqual(payload.rowCount, 1)
            XCTAssertEqual(Set(payload.formats), Set(formats))
            XCTAssertEqual(payload.status, "completed")
        } else {
            XCTFail("Expected exportRun payload")
        }

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testVNextSummaryServiceAggregatesDashboardReadyUsage() async throws {
        let directory = try makeTemporaryDirectory(named: "summary-service")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        let base = Date(timeIntervalSince1970: 1_780_003_000)

        var events: [TimeMdEvent] = []
        events.append(makeAppFocusPayloadEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000301")),
            kind: .appFocusStarted,
            phase: .started,
            occurredAt: base,
            appName: "Xcode",
            bundleIdentifier: "com.apple.dt.Xcode",
            duration: nil
        ))
        events.append(makeAppFocusPayloadEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000302")),
            kind: .appFocusEnded,
            phase: .ended,
            occurredAt: base.addingTimeInterval(120),
            appName: "Xcode",
            bundleIdentifier: "com.apple.dt.Xcode",
            duration: 120
        ))
        events.append(makeAppFocusPayloadEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000303")),
            kind: .appFocusStarted,
            phase: .started,
            occurredAt: base.addingTimeInterval(200),
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            duration: nil
        ))
        events.append(makeAppFocusPayloadEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000304")),
            kind: .appFocusEnded,
            phase: .ended,
            occurredAt: base.addingTimeInterval(260),
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            duration: nil
        ))
        events.append(makeBrowserVisitEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000305")),
            occurredAt: base.addingTimeInterval(300),
            domain: "www.Example.com",
            sourceChannel: .agent
        ))
        events.append(makeBrowserVisitEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000306")),
            occurredAt: base.addingTimeInterval(360),
            domain: "example.com",
            sourceChannel: .agent
        ))
        events.append(makeKeystrokeEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000307")),
            occurredAt: base.addingTimeInterval(400),
            character: "a",
            secureInput: false
        ))
        events.append(makeKeystrokeEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000308")),
            occurredAt: base.addingTimeInterval(401),
            character: nil,
            secureInput: true
        ))
        events.append(makeCursorEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000309")),
            occurredAt: base.addingTimeInterval(402),
            kind: .moved
        ))
        events.append(makeCursorEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000310")),
            occurredAt: base.addingTimeInterval(403),
            kind: .buttonDown
        ))
        events.append(makeCursorEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000311")),
            occurredAt: base.addingTimeInterval(404),
            kind: .buttonUp
        ))
        events.append(makeScrollEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000312")),
            occurredAt: base.addingTimeInterval(405)
        ))

        try await store.append(events)
        let service = TimeMdEventSummaryService(store: store, now: { base.addingTimeInterval(500) })
        let summary = try await service.summary(limit: 100)

        XCTAssertEqual(summary.totalEventCount, events.count)
        XCTAssertEqual(summary.generatedAt, base.addingTimeInterval(500))
        XCTAssertEqual(summary.totalAppFocusSeconds, 180, accuracy: 0.001)
        XCTAssertEqual(summary.appUsage.map(\.displayName), ["Xcode", "Safari"])
        let topApp = try XCTUnwrap(summary.appUsage.first)
        XCTAssertEqual(topApp.durationSeconds, 120, accuracy: 0.001)
        XCTAssertEqual(topApp.focusIntervalCount, 1)

        XCTAssertEqual(summary.browserUsage.count, 1)
        XCTAssertEqual(summary.browserUsage[0].domain, "example.com")
        XCTAssertEqual(summary.browserUsage[0].browser, .safari)
        XCTAssertEqual(summary.browserUsage[0].visitCount, 2)

        XCTAssertEqual(summary.inputSummary.keyEventCount, 2)
        XCTAssertEqual(summary.inputSummary.rawCharacterEventCount, 1)
        XCTAssertEqual(summary.inputSummary.secureInputRedactedKeyEventCount, 1)
        XCTAssertEqual(summary.inputSummary.cursorMoveCount, 1)
        XCTAssertEqual(summary.inputSummary.cursorClickCount, 1)
        XCTAssertEqual(summary.inputSummary.scrollEventCount, 1)
        XCTAssertEqual(summary.redactedEventCount, 1)

        let replacementVisit = makeBrowserVisitEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000306")),
            occurredAt: base.addingTimeInterval(420),
            domain: "swift.org",
            sourceChannel: .agent
        )
        try await store.append(replacementVisit)
        let refreshedSummary = try await service.summary(limit: 100)
        XCTAssertEqual(refreshedSummary.totalEventCount, events.count)
        let visitsByDomain = Dictionary(uniqueKeysWithValues: refreshedSummary.browserUsage.map { ($0.domain, $0.visitCount) })
        XCTAssertEqual(visitsByDomain["example.com"], 1)
        XCTAssertEqual(visitsByDomain["swift.org"], 1)

        let emptyAppChannelSummary = try await service.summary(sourceChannels: [.app], limit: 100)
        XCTAssertEqual(emptyAppChannelSummary.totalEventCount, 0)

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testVNextOverviewAdapterMapsRollupIntervalsIntoLegacyOverviewData() async throws {
        let directory = try makeTemporaryDirectory(named: "overview-adapter")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let rangeStart = date(year: 2026, month: 6, day: 21, hour: 10, minute: 0, calendar: calendar)
        let rangeEnd = date(year: 2026, month: 6, day: 21, hour: 12, minute: 0, calendar: calendar)
        let previousStart = date(year: 2026, month: 6, day: 20, hour: 10, minute: 0, calendar: calendar)
        let previousEnd = date(year: 2026, month: 6, day: 20, hour: 10, minute: 5, calendar: calendar)

        let events: [TimeMdEvent] = [
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000501")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 50, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000502")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 10, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000503")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 20, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000504")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 30, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000505")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: previousStart,
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000506")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: previousEnd,
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            )
        ]
        try await store.append(events)

        let filters = FilterSnapshot(startDate: rangeStart, endDate: rangeEnd, granularity: .day)
        let snapshot = try await TimeMdVNextOverviewAdapter.snapshot(
            store: store,
            filters: filters,
            topAppsLimit: 10,
            calendar: calendar
        )
        let overview = try XCTUnwrap(snapshot?.overviewData)

        XCTAssertEqual(overview.periodSummary.totalSeconds, 1_800, accuracy: 0.001)
        XCTAssertEqual(overview.periodSummary.previousTotalSeconds, 300, accuracy: 0.001)
        XCTAssertEqual(overview.periodSummary.peakHour, 11)
        XCTAssertEqual(overview.periodSummary.peakHourSeconds, 1_200, accuracy: 0.001)
        XCTAssertEqual(overview.topApps.map(\.appName), ["com.apple.dt.Xcode", "com.apple.Safari"])
        XCTAssertEqual(overview.topApps.map(\.sessionCount), [1, 1])

        let hourly = Dictionary(uniqueKeysWithValues: overview.hourlyUsage.map { ("\($0.hour):\($0.appName)", $0.totalSeconds) })
        XCTAssertEqual(try XCTUnwrap(hourly["10:com.apple.dt.Xcode"]), 600, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(hourly["11:com.apple.dt.Xcode"]), 600, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(hourly["11:com.apple.Safari"]), 600, accuracy: 0.001)
        let delta = try XCTUnwrap(overview.periodDelta)
        XCTAssertEqual(delta.currentTotalSeconds, 1_800, accuracy: 0.001)
        XCTAssertEqual(delta.previousTotalSeconds, 300, accuracy: 0.001)

        let service = TimeMdEventSummaryService(store: store)
        let intervals = try await service.appFocusIntervals(startDate: rangeStart, endDate: rangeEnd, limit: 10)
        XCTAssertEqual(intervals.map(\.appIdentifierForDisplay), ["com.apple.dt.Xcode", "com.apple.Safari"])

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testVNextDetailsAdapterMapsIntervalsIntoTimelineAndSwitches() async throws {
        let directory = try makeTemporaryDirectory(named: "details-adapter")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let rangeStart = date(year: 2026, month: 6, day: 21, hour: 10, minute: 0, calendar: calendar)
        let rangeEnd = date(year: 2026, month: 6, day: 21, hour: 13, minute: 0, calendar: calendar)
        let events: [TimeMdEvent] = [
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000601")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000602")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 20, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000603")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 30, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000604")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 40, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000605")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000606")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 10, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            )
        ]
        try await store.append(events)

        let filters = FilterSnapshot(startDate: rangeStart, endDate: rangeEnd, granularity: .day)
        let snapshot = try await TimeMdVNextDetailsAdapter.snapshot(
            store: store,
            filters: filters,
            selectedApp: nil,
            sessionLimit: 10,
            calendar: calendar
        )
        let details = try XCTUnwrap(snapshot?.detailsData)

        XCTAssertEqual(details.sessions.map(\.appName), ["com.apple.dt.Xcode", "com.apple.Safari", "com.apple.dt.Xcode"])
        XCTAssertEqual(details.totalSessionCount, 3)
        XCTAssertEqual(details.totalSeconds, 2_400, accuracy: 0.001)
        XCTAssertEqual(details.uniqueAppCount, 2)
        XCTAssertEqual(details.appFilterOptions.map(\.appName), ["com.apple.dt.Xcode", "com.apple.Safari"])
        XCTAssertEqual(details.appFilterOptions.map(\.sessionCount), [2, 1])

        let switchCounts = Dictionary(uniqueKeysWithValues: details.contextSwitches.map { ($0.hour, $0.switchCount) })
        XCTAssertEqual(switchCounts[10], 1)
        XCTAssertEqual(switchCounts[11], 1)
        XCTAssertEqual(details.transitions.map { "\($0.fromApp)>\($0.toApp):\($0.count)" }, [
            "com.apple.Safari>com.apple.dt.Xcode:1",
            "com.apple.dt.Xcode>com.apple.Safari:1"
        ])

        let safariSnapshot = try await TimeMdVNextDetailsAdapter.snapshot(
            store: store,
            filters: filters,
            selectedApp: "com.apple.Safari",
            sessionLimit: 1,
            calendar: calendar
        )
        let safariDetails = try XCTUnwrap(safariSnapshot?.detailsData)
        XCTAssertEqual(safariDetails.sessions.map(\.appName), ["com.apple.Safari"])
        XCTAssertEqual(safariDetails.totalSessionCount, 1)
        XCTAssertEqual(safariDetails.totalSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(safariDetails.appFilterOptions.map(\.appName), ["com.apple.dt.Xcode", "com.apple.Safari"])

        let categoryFiltered = FilterSnapshot(
            startDate: rangeStart,
            endDate: rangeEnd,
            granularity: .day,
            selectedCategories: ["Development"]
        )
        let unsupported = try await TimeMdVNextDetailsAdapter.snapshot(
            store: store,
            filters: categoryFiltered,
            selectedApp: nil,
            sessionLimit: 10,
            calendar: calendar
        )
        XCTAssertNil(unsupported)

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testVNextReportAdapterMapsIntervalsIntoReportsData() async throws {
        let directory = try makeTemporaryDirectory(named: "report-adapter")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let rangeStart = date(year: 2026, month: 6, day: 21, hour: 0, minute: 0, calendar: calendar)
        let rangeEnd = date(year: 2026, month: 6, day: 22, hour: 23, minute: 59, calendar: calendar)
        let events: [TimeMdEvent] = [
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000701")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 20, hour: 10, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000702")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 20, hour: 10, minute: 10, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000703")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000704")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 30, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000705")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 0, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000706")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 20, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000707")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 9, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000708")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 9, minute: 40, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            )
        ]
        try await store.append(events)

        let filters = FilterSnapshot(startDate: rangeStart, endDate: rangeEnd, granularity: .day)
        let snapshot = try await TimeMdVNextReportAdapter.snapshot(
            store: store,
            filters: filters,
            topAppsLimit: 10,
            topCategoriesLimit: 10,
            calendar: calendar,
            categoryResolver: { candidate in
                switch candidate.lowercased() {
                case "com.apple.dt.xcode", "xcode":
                    return "Developer Tools"
                case "com.apple.safari", "safari":
                    return "Web"
                default:
                    return nil
                }
            }
        )
        let report = try XCTUnwrap(snapshot?.reportData)

        XCTAssertEqual(report.topApps.map(\.appName), ["com.apple.dt.Xcode", "com.apple.Safari"])
        XCTAssertEqual(report.topApps.map(\.sessionCount), [2, 1])
        XCTAssertEqual(report.topApps.map(\.totalSeconds), [4_200, 1_200])
        XCTAssertEqual(report.topCategories.map(\.category), ["Developer Tools", "Web"])
        XCTAssertEqual(report.topCategories.map(\.totalSeconds), [4_200, 1_200])
        XCTAssertEqual(report.trendPoints.map(\.totalSeconds), [3_000, 2_400])
        XCTAssertEqual(report.periodSummary.totalSeconds, 5_400, accuracy: 0.001)
        XCTAssertEqual(report.periodSummary.previousTotalSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(report.periodSummary.topAppName, "com.apple.dt.Xcode")
        XCTAssertEqual(report.periodSummary.peakHour, 9)
        XCTAssertEqual(report.periodSummary.peakHourSeconds, 2_400, accuracy: 0.001)
        XCTAssertEqual(report.weekdayAverages.map(\.weekday), [0, 1])
        XCTAssertEqual(report.weekdayAverages.map(\.topApp), ["com.apple.dt.Xcode", "com.apple.dt.Xcode"])
        XCTAssertEqual(report.weekdayAverages.map(\.averageSeconds), [1_800, 2_400])

        let selectedAppFilters = FilterSnapshot(
            startDate: rangeStart,
            endDate: rangeEnd,
            granularity: .day,
            selectedApps: ["com.apple.Safari"]
        )
        let selectedSnapshot = try await TimeMdVNextReportAdapter.snapshot(
            store: store,
            filters: selectedAppFilters,
            topAppsLimit: 10,
            topCategoriesLimit: 10,
            calendar: calendar,
            categoryResolver: { _ in "Selected" }
        )
        let selectedReport = try XCTUnwrap(selectedSnapshot?.reportData)
        XCTAssertEqual(selectedReport.topApps.map(\.appName), ["com.apple.Safari"])
        XCTAssertEqual(selectedReport.periodSummary.totalSeconds, 1_200, accuracy: 0.001)
        XCTAssertEqual(selectedReport.topCategories.map(\.category), ["Selected"])

        let categoryFiltered = FilterSnapshot(
            startDate: rangeStart,
            endDate: rangeEnd,
            granularity: .day,
            selectedCategories: ["Developer Tools"]
        )
        let unsupported = try await TimeMdVNextReportAdapter.snapshot(
            store: store,
            filters: categoryFiltered,
            topAppsLimit: 10,
            topCategoriesLimit: 10,
            calendar: calendar
        )
        XCTAssertNil(unsupported)

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testVNextTrendAdapterMapsIntervalsIntoHourlyAndDailyTrends() async throws {
        let directory = try makeTemporaryDirectory(named: "trend-adapter")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let dayStart = date(year: 2026, month: 6, day: 21, hour: 0, minute: 0, calendar: calendar)
        let dayEnd = date(year: 2026, month: 6, day: 21, hour: 23, minute: 59, calendar: calendar)
        let rangeEnd = date(year: 2026, month: 6, day: 22, hour: 23, minute: 59, calendar: calendar)
        let events: [TimeMdEvent] = [
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000801")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000802")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 30, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000803")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 45, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000804")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 15, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000805")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 12, minute: 0, calendar: calendar),
                appName: "Notes",
                bundleIdentifier: "com.apple.Notes",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000806")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 12, minute: 10, calendar: calendar),
                appName: "Notes",
                bundleIdentifier: "com.apple.Notes",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000807")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 9, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000808")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 9, minute: 20, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000809")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 11, minute: 0, calendar: calendar),
                appName: "Terminal",
                bundleIdentifier: "com.apple.Terminal",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000810")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 11, minute: 5, calendar: calendar),
                appName: "Terminal",
                bundleIdentifier: "com.apple.Terminal",
                duration: nil
            )
        ]
        try await store.append(events)

        let dayFilters = FilterSnapshot(startDate: dayStart, endDate: dayEnd, granularity: .day)
        let daySnapshot = try await TimeMdVNextTrendAdapter.snapshot(
            store: store,
            filters: dayFilters,
            topN: 5,
            calendar: calendar
        )
        let dayTrend = try XCTUnwrap(daySnapshot?.trendData)
        XCTAssertEqual(dayTrend.trend.count, 24)
        XCTAssertEqual(dayTrend.trend[10].totalSeconds, 2_700, accuracy: 0.001)
        XCTAssertEqual(dayTrend.trend[11].totalSeconds, 900, accuracy: 0.001)
        XCTAssertEqual(dayTrend.trend[12].totalSeconds, 600, accuracy: 0.001)
        XCTAssertEqual(dayTrend.hourlyAppData.map { "\($0.hour):\($0.appName):\(Int($0.totalSeconds))" }, [
            "10:com.apple.dt.Xcode:1800",
            "10:com.apple.Safari:900",
            "11:com.apple.Safari:900",
            "12:com.apple.Notes:600"
        ])
        XCTAssertEqual(dayTrend.dailyBreakdown.map(\.date), dayTrend.hourlyAppData.compactMap {
            calendar.date(bySettingHour: $0.hour, minute: 0, second: 0, of: dayStart)
        })

        let rangeFilters = FilterSnapshot(startDate: dayStart, endDate: rangeEnd, granularity: .week)
        let rangeSnapshot = try await TimeMdVNextTrendAdapter.snapshot(
            store: store,
            filters: rangeFilters,
            topN: 2,
            calendar: calendar
        )
        let rangeTrend = try XCTUnwrap(rangeSnapshot?.trendData)
        XCTAssertEqual(rangeTrend.trend.map(\.totalSeconds), [4_200, 1_500])
        XCTAssertTrue(rangeTrend.hourlyAppData.isEmpty)
        XCTAssertEqual(rangeTrend.dailyBreakdown.map { "\(calendar.component(.day, from: $0.date)):\($0.appName):\(Int($0.totalSeconds))" }, [
            "21:com.apple.Safari:1800",
            "21:com.apple.dt.Xcode:1800",
            "21:Other:600",
            "22:com.apple.Safari:0",
            "22:com.apple.dt.Xcode:1200",
            "22:Other:300"
        ])

        let selectedAppFilters = FilterSnapshot(
            startDate: dayStart,
            endDate: rangeEnd,
            granularity: .week,
            selectedApps: ["com.apple.Terminal"]
        )
        let selectedSnapshot = try await TimeMdVNextTrendAdapter.snapshot(
            store: store,
            filters: selectedAppFilters,
            topN: 5,
            calendar: calendar
        )
        let selectedTrend = try XCTUnwrap(selectedSnapshot?.trendData)
        XCTAssertEqual(selectedTrend.trend.map(\.totalSeconds), [0, 300])
        XCTAssertEqual(selectedTrend.dailyBreakdown.map(\.appName), ["com.apple.Terminal", "com.apple.Terminal"])

        let categoryFiltered = FilterSnapshot(
            startDate: dayStart,
            endDate: rangeEnd,
            granularity: .week,
            selectedCategories: ["Developer Tools"]
        )
        let unsupported = try await TimeMdVNextTrendAdapter.snapshot(
            store: store,
            filters: categoryFiltered,
            topN: 5,
            calendar: calendar
        )
        XCTAssertNil(unsupported)

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testVNextCalendarAdapterMapsIntervalsIntoMonthAndWeekData() async throws {
        let directory = try makeTemporaryDirectory(named: "calendar-adapter")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let monthStart = date(year: 2026, month: 6, day: 1, hour: 0, minute: 0, calendar: calendar)
        let monthEnd = date(year: 2026, month: 6, day: 30, hour: 23, minute: 59, calendar: calendar)
        let weekStart = date(year: 2026, month: 6, day: 21, hour: 0, minute: 0, calendar: calendar)
        let day21 = calendar.startOfDay(for: weekStart)
        let day22 = calendar.startOfDay(for: date(year: 2026, month: 6, day: 22, hour: 0, minute: 0, calendar: calendar))
        let events: [TimeMdEvent] = [
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000901")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000902")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 30, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000903")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 45, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000904")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 15, calendar: calendar),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000905")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 23, minute: 50, calendar: calendar),
                appName: "Notes",
                bundleIdentifier: "com.apple.Notes",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000906")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 0, minute: 10, calendar: calendar),
                appName: "Notes",
                bundleIdentifier: "com.apple.Notes",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000907")),
                kind: .appFocusStarted,
                phase: .started,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 9, minute: 0, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            ),
            makeAppFocusPayloadEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000908")),
                kind: .appFocusEnded,
                phase: .ended,
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 9, minute: 20, calendar: calendar),
                appName: "Xcode",
                bundleIdentifier: "com.apple.dt.Xcode",
                duration: nil
            )
        ]
        try await store.append(events)

        let monthFilters = FilterSnapshot(startDate: monthStart, endDate: monthEnd, granularity: .month)
        let monthSnapshot = try await TimeMdVNextCalendarAdapter.monthSnapshot(
            store: store,
            filters: monthFilters,
            topN: 2,
            calendar: calendar
        )
        let monthData = try XCTUnwrap(monthSnapshot?.monthData)
        XCTAssertEqual(try XCTUnwrap(monthData.dailyTotals[day21]), 4_200, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(monthData.dailyTotals[day22]), 1_800, accuracy: 0.001)
        XCTAssertEqual(monthData.dailyApps[day21]?.map { "\($0.appName):\(Int($0.totalSeconds))" }, [
            "com.apple.Safari:1800",
            "com.apple.dt.Xcode:1800",
            "Other:600"
        ])
        XCTAssertEqual(monthData.dailyApps[day22]?.map { "\($0.appName):\(Int($0.totalSeconds))" }, [
            "com.apple.dt.Xcode:1200",
            "Other:600",
            "com.apple.Safari:0"
        ])

        let weekFilters = FilterSnapshot(startDate: weekStart, endDate: day22, granularity: .week)
        let weekSnapshot = try await TimeMdVNextCalendarAdapter.weekSnapshot(
            store: store,
            weekStart: weekStart,
            filters: weekFilters,
            calendar: calendar
        )
        let weekData = try XCTUnwrap(weekSnapshot?.weekData)
        XCTAssertEqual(weekData.hourlyByDay[day21]?.map { "\($0.hour):\($0.appName):\(Int($0.totalSeconds))" }, [
            "10:com.apple.dt.Xcode:1800",
            "10:com.apple.Safari:900",
            "11:com.apple.Safari:900",
            "23:com.apple.Notes:600"
        ])
        XCTAssertEqual(weekData.hourlyByDay[day22]?.map { "\($0.hour):\($0.appName):\(Int($0.totalSeconds))" }, [
            "0:com.apple.Notes:600",
            "9:com.apple.dt.Xcode:1200"
        ])
        XCTAssertEqual(weekData.rawSessionsByDay[day21]?.map { "\($0.appName):\(Int($0.durationSeconds))" }, [
            "com.apple.dt.Xcode:1800",
            "com.apple.Safari:1800",
            "com.apple.Notes:600"
        ])
        XCTAssertEqual(weekData.rawSessionsByDay[day22]?.map { "\($0.appName):\(Int($0.durationSeconds))" }, [
            "com.apple.Notes:600",
            "com.apple.dt.Xcode:1200"
        ])

        let selectedWeekFilters = FilterSnapshot(
            startDate: weekStart,
            endDate: day22,
            granularity: .week,
            selectedApps: ["com.apple.dt.Xcode"]
        )
        let selectedWeek = try await TimeMdVNextCalendarAdapter.weekSnapshot(
            store: store,
            weekStart: weekStart,
            filters: selectedWeekFilters,
            calendar: calendar
        )
        let selectedWeekData = try XCTUnwrap(selectedWeek?.weekData)
        XCTAssertEqual(selectedWeekData.hourlyByDay[day21]?.map(\.appName), ["com.apple.dt.Xcode"])
        XCTAssertEqual(selectedWeekData.hourlyByDay[day22]?.map(\.appName), ["com.apple.dt.Xcode"])

        let categoryFiltered = FilterSnapshot(
            startDate: monthStart,
            endDate: monthEnd,
            granularity: .month,
            selectedCategories: ["Developer Tools"]
        )
        let unsupported = try await TimeMdVNextCalendarAdapter.monthSnapshot(
            store: store,
            filters: categoryFiltered,
            topN: 2,
            calendar: calendar
        )
        XCTAssertNil(unsupported)

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testVNextWebHistoryAdapterMapsBrowserVisitsIntoWebHistoryData() async throws {
        let directory = try makeTemporaryDirectory(named: "web-history-adapter")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let rangeStart = date(year: 2026, month: 6, day: 21, hour: 0, minute: 0, calendar: calendar)
        let rangeEnd = date(year: 2026, month: 6, day: 22, hour: 23, minute: 59, calendar: calendar)
        let day21 = calendar.startOfDay(for: rangeStart)
        let day22 = calendar.startOfDay(for: date(year: 2026, month: 6, day: 22, hour: 0, minute: 0, calendar: calendar))

        let events: [TimeMdEvent] = [
            makeBrowserVisitEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000a01")),
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 10, minute: 0, calendar: calendar),
                domain: "docs.example.com",
                sourceChannel: .agent,
                browser: .safari,
                title: "Docs Home",
                path: "/docs",
                duration: 30
            ),
            makeBrowserVisitEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000a02")),
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 11, minute: 15, calendar: calendar),
                domain: "www.example.com",
                sourceChannel: .agent,
                browser: .safari,
                title: "Example Guide",
                path: "/guide?utm_source=test",
                duration: nil
            ),
            makeBrowserVisitEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000a03")),
                occurredAt: date(year: 2026, month: 6, day: 21, hour: 12, minute: 45, calendar: calendar),
                domain: "swift.org",
                sourceChannel: .agent,
                browser: .chrome,
                title: "Swift Blog",
                path: "/blog",
                duration: 45
            ),
            makeBrowserVisitEvent(
                id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000a04")),
                occurredAt: date(year: 2026, month: 6, day: 22, hour: 1, minute: 15, calendar: calendar),
                domain: "docs.example.com",
                sourceChannel: .agent,
                browser: .safari,
                title: "Docs Home Later",
                path: "/docs",
                duration: 15
            )
        ]
        try await store.append(events)

        let snapshot = try await TimeMdVNextWebHistoryAdapter.snapshot(
            store: store,
            browser: .all,
            startDate: rangeStart,
            endDate: rangeEnd,
            searchText: "docs",
            visitLimit: 500,
            domainLimit: 10,
            calendar: calendar
        )
        let webHistory = try XCTUnwrap(snapshot)
        XCTAssertEqual(webHistory.availableBrowsers, [.all, .safari, .chrome])
        XCTAssertEqual(webHistory.visits.map(\.title), ["Docs Home Later", "Docs Home"])
        XCTAssertEqual(webHistory.visits.map(\.domain), ["docs.example.com", "docs.example.com"])
        XCTAssertEqual(webHistory.topDomains.map { "\($0.domain):\($0.visitCount)" }, [
            "docs.example.com:2",
            "swift.org:1",
            "example.com:1"
        ])
        XCTAssertEqual(try XCTUnwrap(webHistory.topDomains.first?.totalDurationSeconds), 45, accuracy: 0.001)
        let dailyCounts = Dictionary(uniqueKeysWithValues: webHistory.dailyCounts.map { ($0.date, $0.visitCount) })
        XCTAssertEqual(dailyCounts[day21], 3)
        XCTAssertEqual(dailyCounts[day22], 1)
        let hourly = Dictionary(uniqueKeysWithValues: webHistory.hourlyCounts.map { ($0.hour, $0.visitCount) })
        XCTAssertEqual(hourly[1], 1)
        XCTAssertEqual(hourly[10], 1)
        XCTAssertEqual(hourly[11], 1)
        XCTAssertEqual(hourly[12], 1)

        let chromeSnapshot = try await TimeMdVNextWebHistoryAdapter.snapshot(
            store: store,
            browser: .chrome,
            startDate: rangeStart,
            endDate: rangeEnd,
            searchText: "",
            visitLimit: 500,
            domainLimit: 10,
            calendar: calendar
        )
        let chromeHistory = try XCTUnwrap(chromeSnapshot)
        XCTAssertEqual(chromeHistory.visits.map(\.domain), ["swift.org"])
        XCTAssertEqual(chromeHistory.topDomains.map(\.domain), ["swift.org"])
        XCTAssertEqual(chromeHistory.availableBrowsers, [.all, .safari, .chrome])

        let noSearchMatches = try await TimeMdVNextWebHistoryAdapter.snapshot(
            store: store,
            browser: .all,
            startDate: rangeStart,
            endDate: rangeEnd,
            searchText: "nomatch",
            visitLimit: 500,
            domainLimit: 10,
            calendar: calendar
        )
        let noMatchHistory = try XCTUnwrap(noSearchMatches)
        XCTAssertTrue(noMatchHistory.visits.isEmpty)
        XCTAssertEqual(noMatchHistory.topDomains.count, 3)

        let pageSnapshot = try await TimeMdVNextWebHistoryAdapter.pagesForDomain(
            store: store,
            domain: "docs.example.com",
            browser: .all,
            startDate: rangeStart,
            endDate: rangeEnd,
            limit: 10
        )
        let pages = try XCTUnwrap(pageSnapshot)
        XCTAssertEqual(pages.map { "\($0.path):\($0.visitCount):\($0.title)" }, ["/docs:2:Docs Home Later"])
        XCTAssertEqual(try XCTUnwrap(pages.first?.totalDurationSeconds), 45, accuracy: 0.001)
        XCTAssertEqual(pages.first?.visits.map(\.title), ["Docs Home Later", "Docs Home"])

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testScheduledExportCadenceHelpersClampAndAdvanceDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let base = date(year: 2026, month: 6, day: 21, hour: 10, minute: 30, calendar: calendar)

        XCTAssertEqual(
            TimeMdScheduledExportRunner.nextRunDate(for: .everyMinutes(15), after: base, calendar: calendar),
            base.addingTimeInterval(15 * 60)
        )
        XCTAssertEqual(
            TimeMdScheduledExportRunner.nextRunDate(for: .everyMinutes(0), after: base, calendar: calendar),
            base.addingTimeInterval(60)
        )
        XCTAssertEqual(
            TimeMdScheduledExportRunner.nextRunDate(for: .hourly(minute: 45), after: base, calendar: calendar),
            date(year: 2026, month: 6, day: 21, hour: 10, minute: 45, calendar: calendar)
        )
        XCTAssertEqual(
            TimeMdScheduledExportRunner.nextRunDate(for: .hourly(minute: 15), after: base, calendar: calendar),
            date(year: 2026, month: 6, day: 21, hour: 11, minute: 15, calendar: calendar)
        )
        XCTAssertEqual(
            TimeMdScheduledExportRunner.nextRunDate(for: .daily(hour: 9, minute: 0), after: base, calendar: calendar),
            date(year: 2026, month: 6, day: 22, hour: 9, minute: 0, calendar: calendar)
        )
        XCTAssertEqual(
            TimeMdScheduledExportRunner.nextRunDate(for: .weekly(weekday: 2, hour: 9, minute: 0), after: base, calendar: calendar),
            date(year: 2026, month: 6, day: 22, hour: 9, minute: 0, calendar: calendar)
        )

        let defaultDestination = try TimeMdScheduledExportRunner.destinationDirectory(for: TimeMdScheduledExportConfiguration())
        XCTAssertEqual(defaultDestination.lastPathComponent, "time.md vNext Exports")
        XCTAssertEqual(defaultDestination.deletingLastPathComponent().lastPathComponent, "Downloads")

        let customDestination = try TimeMdScheduledExportRunner.destinationDirectory(for: TimeMdScheduledExportConfiguration(destinationPath: "~/Desktop/timemd-test"))
        XCTAssertTrue(customDestination.path.hasSuffix("/Desktop/timemd-test"))
    }

    func testRawKeystrokeCaptureRequiresExplicitConsent() throws {
        let legacyJSON = """
        {
          "mode": "whileAppOrAgentRuns",
          "captureLevel": "rawCharacters",
          "requiresExplicitRawContentConsent": true,
          "flushIntervalSeconds": 2
        }
        """
        let decoded = try JSONDecoder().decode(TimeMdKeystrokeTrackingConfiguration.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.captureLevel, .rawCharacters)
        XCTAssertFalse(decoded.rawContentConsentGranted)

        var configuration = TimeMdTrackingConfiguration(keystrokes: decoded)
        XCTAssertEqual(TimeMdInputEventCollector.effectiveKeystrokeCaptureLevel(for: configuration), .keyCodesAndModifiers)

        configuration.keystrokes.rawContentConsentGranted = true
        XCTAssertEqual(TimeMdInputEventCollector.effectiveKeystrokeCaptureLevel(for: configuration), .rawCharacters)

        configuration.keystrokes.rawContentConsentGranted = false
        configuration.keystrokes.requiresExplicitRawContentConsent = false
        XCTAssertEqual(TimeMdInputEventCollector.effectiveKeystrokeCaptureLevel(for: configuration), .rawCharacters)
    }

    func testPrivacyPolicyEngineProtectsSensitiveAppsDomainsAndTitles() throws {
        let legacyJSON = """
        {
          "respectSecureInput": true,
          "suppressPrivateBrowsingWhenDetectable": true,
          "excludedBundleIdentifiers": ["com.example.SecretApp"],
          "excludedDomains": ["bank.example.com"],
          "excludedURLSubstrings": ["token="]
        }
        """
        let privacy = try JSONDecoder().decode(TimeMdPrivacyPolicyConfiguration.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(privacy.redactSensitiveWindowTitles)
        XCTAssertTrue(privacy.excludedAppNameSubstrings.contains("passwords"))
        XCTAssertTrue(privacy.sensitiveWindowTitleSubstrings.contains("api key"))

        let configuration = TimeMdTrackingConfiguration(privacy: privacy)

        let bundleDecision = TimeMdPrivacyPolicyEngine.appDecision(
            bundleIdentifier: "COM.EXAMPLE.SECRETAPP",
            appName: "Example",
            executablePath: "/Applications/Example.app/Contents/MacOS/Example",
            configuration: configuration
        )
        XCTAssertTrue(bundleDecision.isExcluded)
        XCTAssertTrue(bundleDecision.appliedExclusions.contains { $0.hasPrefix("excludedBundleIdentifier:") })

        let defaultNameDecision = TimeMdPrivacyPolicyEngine.appDecision(
            bundleIdentifier: nil,
            appName: "My Passwords Vault",
            executablePath: nil,
            configuration: configuration
        )
        XCTAssertTrue(defaultNameDecision.isExcluded)
        XCTAssertTrue(defaultNameDecision.appliedExclusions.contains { $0.hasPrefix("excludedAppNameSubstring:") })

        let titleDecision = TimeMdPrivacyPolicyEngine.appDecision(
            bundleIdentifier: "com.apple.TextEdit",
            appName: "TextEdit",
            executablePath: "/System/Applications/TextEdit.app/Contents/MacOS/TextEdit",
            windowTitle: "Paste API Key",
            configuration: configuration
        )
        XCTAssertFalse(titleDecision.isExcluded)
        XCTAssertTrue(titleDecision.redactsContent)
        XCTAssertNil(TimeMdPrivacyPolicyEngine.redactedWindowTitle("Paste API Key", decision: titleDecision))

        let domainDecision = TimeMdPrivacyPolicyEngine.webDecision(
            domain: "login.bank.example.com",
            url: "https://login.bank.example.com/",
            configuration: configuration
        )
        XCTAssertTrue(domainDecision.isExcluded)
        XCTAssertTrue(domainDecision.appliedExclusions.contains("excludedDomain:bank.example.com"))

        let urlDecision = TimeMdPrivacyPolicyEngine.webDecision(
            domain: "example.org",
            url: "https://example.org/callback?TOKEN=abc",
            configuration: configuration
        )
        XCTAssertTrue(urlDecision.isExcluded)
        XCTAssertTrue(urlDecision.appliedExclusions.contains("excludedURLSubstring:token="))

        let privateDecision = TimeMdPrivacyPolicyEngine.webDecision(
            domain: "example.org",
            url: "https://example.org/",
            isPrivate: true,
            configuration: configuration
        )
        XCTAssertTrue(privateDecision.isExcluded)
        XCTAssertTrue(privateDecision.appliedExclusions.contains("privateBrowsingDetected"))
    }

    func testPowerPolicyReducesAndPausesHighVolumeTracking() throws {
        let legacyJSON = """
        {
          "reduceHighVolumeTrackingOnBattery": true,
          "pauseHighVolumeTrackingOnLowPowerMode": true,
          "maximumBufferedEventsPerCollector": 250,
          "writeBatchSize": 50
        }
        """
        let decoded = try JSONDecoder().decode(TimeMdPerformancePolicyConfiguration.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.batterySamplingIntervalMultiplier, 4)
        XCTAssertEqual(decoded.lowPowerSamplingIntervalMultiplier, 8)

        let batteryPolicy = decoded.effectiveHighVolumeTrackingPolicy(for: TimeMdPowerStateSnapshot(
            isLowPowerModeEnabled: false,
            thermalState: "nominal",
            isOnBattery: true,
            powerSource: "battery"
        ))
        XCTAssertFalse(batteryPolicy.isPaused)
        XCTAssertEqual(batteryPolicy.samplingIntervalMultiplier, 4)
        XCTAssertTrue(batteryPolicy.reasons.contains("batteryReducedSampling"))

        let lowPowerPolicy = decoded.effectiveHighVolumeTrackingPolicy(for: TimeMdPowerStateSnapshot(
            isLowPowerModeEnabled: true,
            thermalState: "nominal",
            isOnBattery: false,
            powerSource: "ac"
        ))
        XCTAssertTrue(lowPowerPolicy.isPaused)
        XCTAssertTrue(lowPowerPolicy.reasons.contains("lowPowerModePaused"))

        var reducedLowPower = decoded
        reducedLowPower.pauseHighVolumeTrackingOnLowPowerMode = false
        let reducedPolicy = reducedLowPower.effectiveHighVolumeTrackingPolicy(for: TimeMdPowerStateSnapshot(
            isLowPowerModeEnabled: true,
            thermalState: "critical",
            isOnBattery: false,
            powerSource: "ac"
        ))
        XCTAssertFalse(reducedPolicy.isPaused)
        XCTAssertEqual(reducedPolicy.samplingIntervalMultiplier, 8)
        XCTAssertTrue(reducedPolicy.reasons.contains("lowPowerModeReducedSampling"))
        XCTAssertTrue(reducedPolicy.reasons.contains("thermalReducedSampling"))

        let event = TimeMdEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000402")),
            kind: .powerState,
            occurredAt: Date(timeIntervalSince1970: 1_780_004_100),
            observedAt: Date(timeIntervalSince1970: 1_780_004_101),
            source: TimeMdEventSource(name: "vnext-tests", channel: .test),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(captureMode: .aggregateOnly),
            context: TimeMdEventContext(metadata: ["collector": "vnext.power-monitor"]),
            payload: .powerState(TimeMdPowerStatePayload(
                isCharging: false,
                batteryLevel: 0.42,
                isLowPowerModeEnabled: true,
                thermalState: "fair",
                isOnBattery: true,
                powerSource: "battery"
            ))
        )
        let data = try JSONEncoder().encode(event)
        let decodedEvent = try JSONDecoder().decode(TimeMdEvent.self, from: data)
        if case .powerState(let payload) = decodedEvent.payload {
            XCTAssertEqual(payload.batteryLevel, 0.42)
            XCTAssertEqual(payload.isOnBattery, true)
            XCTAssertEqual(payload.powerSource, "battery")
        } else {
            XCTFail("Expected powerState payload")
        }
    }

    func testPowerMonitorCollectorRecordsPowerStateEvent() async throws {
        let directory = try makeTemporaryDirectory(named: "power-monitor")
        let databaseURL = directory.appendingPathComponent("timemd.db")
        let store = try SQLiteTimeMdEventStore(databaseURL: databaseURL, enableWAL: true)
        let base = Date(timeIntervalSince1970: 1_780_004_200)
        let collector = TimeMdPowerMonitorCollector(
            pollIntervalSeconds: 10,
            now: { base },
            snapshotProvider: {
                TimeMdPowerStateSnapshot(
                    isCharging: false,
                    batteryLevel: 0.50,
                    isLowPowerModeEnabled: false,
                    thermalState: "nominal",
                    isOnBattery: true,
                    powerSource: "battery"
                )
            }
        )
        let configuration = TimeMdTrackingConfiguration()
        let context = TimeMdCollectorContext(
            configuration: configuration,
            source: TimeMdEventSource(name: "vnext-tests", channel: .test),
            deviceIDProvider: { "test-device" },
            appendEvents: { events in
                try await store.append(events)
            }
        )

        try await collector.start(context: context)
        await collector.stop()

        let events = try await store.fetch(TimeMdEventQuery(kinds: [.powerState], sourceChannels: [.test], limit: 10))
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].context.metadata["collector"], "vnext.power-monitor")
        XCTAssertEqual(events[0].context.metadata["power_source"], "battery")
        XCTAssertEqual(events[0].context.metadata["sampling_interval_multiplier"], "4.000")
        if case .powerState(let payload) = events[0].payload {
            XCTAssertEqual(payload.batteryLevel, 0.50)
            XCTAssertEqual(payload.isOnBattery, true)
            XCTAssertEqual(payload.powerSource, "battery")
        } else {
            XCTFail("Expected powerState payload")
        }

        await store.close()
        try? FileManager.default.removeItem(at: directory)
    }

    func testPermissionStateEventsRoundTripThroughCodablePayload() throws {
        let event = TimeMdEvent(
            id: try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000401")),
            kind: .permissionState,
            occurredAt: Date(timeIntervalSince1970: 1_780_004_000),
            observedAt: Date(timeIntervalSince1970: 1_780_004_001),
            source: TimeMdEventSource(name: "vnext-tests", channel: .test),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(captureMode: .aggregateOnly),
            context: TimeMdEventContext(metadata: ["collector": "vnext.permission-monitor"]),
            payload: .permissionState(TimeMdPermissionStatePayload(
                permission: .inputMonitoring,
                status: .denied,
                requiredByCollectors: ["vnext.input-events"],
                message: "Input Monitoring is needed for opt-in input capture."
            ))
        )

        let data = try JSONEncoder().encode(event)
        let decoded = try JSONDecoder().decode(TimeMdEvent.self, from: data)
        XCTAssertEqual(decoded.kind, .permissionState)
        if case .permissionState(let payload) = decoded.payload {
            XCTAssertEqual(payload.permission, .inputMonitoring)
            XCTAssertEqual(payload.status, .denied)
            XCTAssertEqual(payload.requiredByCollectors, ["vnext.input-events"])
        } else {
            XCTFail("Expected permissionState payload")
        }
    }

    func testSharedPauseAndAgentControlStoresPersistLocalState() throws {
        let directory = try makeTemporaryDirectory(named: "pause-control")
        let fileManager = TemporaryApplicationSupportFileManager(applicationSupportDirectory: directory)
        let base = Date(timeIntervalSince1970: 1_780_005_000)

        let pause = try TimeMdPauseStateStore.pause(
            reason: .hotkey,
            duration: 60,
            source: .app,
            note: "test pause",
            at: base,
            fileManager: fileManager
        )
        XCTAssertEqual(pause.resumeAt, base.addingTimeInterval(60))
        XCTAssertEqual(TimeMdPauseStateStore.load(fileManager: fileManager), pause)
        XCTAssertNotNil(TimeMdPauseStateStore.loadEffective(at: base.addingTimeInterval(30), fileManager: fileManager))
        XCTAssertNil(TimeMdPauseStateStore.loadEffective(at: base.addingTimeInterval(61), fileManager: fileManager))

        let resume = try TimeMdPauseStateStore.resume(
            source: .cli,
            note: "test resume",
            at: base.addingTimeInterval(62),
            fileManager: fileManager
        )
        XCTAssertFalse(resume.isPaused)
        XCTAssertEqual(TimeMdPauseStateStore.load(fileManager: fileManager), resume)

        let command = try TimeMdAgentControlStore.request(
            .reloadConfiguration,
            source: .cli,
            note: "test reload",
            at: base,
            fileManager: fileManager
        )
        XCTAssertEqual(TimeMdAgentControlStore.loadCommand(fileManager: fileManager), command)

        let heartbeat = TimeMdAgentHeartbeatSnapshot(
            pid: 123,
            startedAt: base,
            updatedAt: base.addingTimeInterval(5),
            state: "running",
            databasePath: "/tmp/timemd.db",
            collectors: ["vnext.app-focus"],
            sourceChannel: .agent,
            launchedByLaunchd: true,
            lastHandledControlID: command.id,
            lastConfigurationReloadAt: base.addingTimeInterval(6),
            lastError: nil,
            note: "healthy"
        )
        try TimeMdAgentControlStore.writeHeartbeat(heartbeat, fileManager: fileManager)
        XCTAssertEqual(TimeMdAgentControlStore.loadHeartbeat(fileManager: fileManager), heartbeat)
        XCTAssertTrue(heartbeat.isFresh(at: base.addingTimeInterval(10)))
        XCTAssertFalse(heartbeat.isFresh(at: base.addingTimeInterval(30)))

        try TimeMdAgentControlStore.removeHeartbeat(fileManager: fileManager)
        XCTAssertNil(TimeMdAgentControlStore.loadHeartbeat(fileManager: fileManager))
        try? FileManager.default.removeItem(at: directory)
    }
}

private final class TemporaryApplicationSupportFileManager: FileManager {
    private let applicationSupportDirectory: URL

    init(applicationSupportDirectory: URL) {
        self.applicationSupportDirectory = applicationSupportDirectory
        super.init()
    }

    override func urls(
        for directory: FileManager.SearchPathDirectory,
        in domainMask: FileManager.SearchPathDomainMask
    ) -> [URL] {
        if directory == .applicationSupportDirectory, domainMask.contains(.userDomainMask) {
            return [applicationSupportDirectory]
        }
        return super.urls(for: directory, in: domainMask)
    }
}

private extension VNextCoreTests {
    func makeTemporaryDirectory(named name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("timemd-vnext-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func makeAppFocusEvent(
        id: UUID,
        occurredAt: Date,
        appName: String,
        sourceChannel: TimeMdSourceChannel
    ) -> TimeMdEvent {
        TimeMdEvent(
            id: id,
            kind: .appFocusStarted,
            occurredAt: occurredAt,
            observedAt: occurredAt.addingTimeInterval(1),
            source: TimeMdEventSource(name: "vnext-tests", channel: sourceChannel),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(captureMode: .metadataOnly),
            context: TimeMdEventContext(
                bundleIdentifier: "com.example.notes",
                appName: appName,
                processIdentifier: 42,
                executablePath: "/Applications/Notes.app"
            ),
            payload: .appFocus(TimeMdAppFocusPayload(phase: .started, durationSeconds: nil))
        )
    }

    func makeAppFocusPayloadEvent(
        id: UUID,
        kind: TimeMdEventKind,
        phase: TimeMdIntervalPhase,
        occurredAt: Date,
        appName: String,
        bundleIdentifier: String,
        duration: Double?
    ) -> TimeMdEvent {
        TimeMdEvent(
            id: id,
            kind: kind,
            occurredAt: occurredAt,
            observedAt: occurredAt.addingTimeInterval(1),
            source: TimeMdEventSource(name: "vnext-tests", channel: .agent),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(captureMode: .metadataOnly),
            context: TimeMdEventContext(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                processIdentifier: 42,
                executablePath: "/Applications/\(appName).app"
            ),
            payload: .appFocus(TimeMdAppFocusPayload(phase: phase, durationSeconds: duration))
        )
    }

    func makeBrowserVisitEvent(
        id: UUID,
        occurredAt: Date,
        domain: String,
        sourceChannel: TimeMdSourceChannel,
        browser: TimeMdBrowser = .safari,
        title: String = "Example Docs",
        path: String = "/guide?utm_source=test",
        duration: Double? = nil
    ) -> TimeMdEvent {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        let url = "https://\(domain)\(normalizedPath)"
        return TimeMdEvent(
            id: id,
            kind: .browserVisit,
            occurredAt: occurredAt,
            observedAt: occurredAt.addingTimeInterval(2),
            source: TimeMdEventSource(name: "vnext-tests", channel: sourceChannel),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(captureMode: .metadataOnly, consentScope: .browserHistory),
            context: TimeMdEventContext(browser: browser, url: url, domain: domain),
            payload: .webVisit(TimeMdWebVisitPayload(
                url: url,
                domain: domain,
                title: title,
                browser: browser,
                visitTime: occurredAt,
                durationSeconds: duration,
                transition: nil,
                isPrivate: false
            ))
        )
    }

    func makeKeystrokeEvent(id: UUID, occurredAt: Date, character: String?, secureInput: Bool) -> TimeMdEvent {
        TimeMdEvent(
            id: id,
            kind: .keystroke,
            occurredAt: occurredAt,
            observedAt: occurredAt,
            source: TimeMdEventSource(name: "vnext-tests", channel: .agent),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(
                captureMode: character == nil ? .keyCodes : .rawContent,
                consentScope: character == nil ? .inputMetadata : .rawKeystrokeContent,
                containsSensitiveContent: character != nil,
                contentRedacted: secureInput,
                secureInputEnabled: secureInput
            ),
            context: TimeMdEventContext(bundleIdentifier: "com.example.editor", appName: "Editor"),
            payload: .keystroke(TimeMdKeystrokePayload(
                phase: .down,
                keyCode: 0,
                modifiers: 0,
                character: character,
                secureInput: secureInput,
                isAutoRepeat: false
            ))
        )
    }

    func makeCursorEvent(id: UUID, occurredAt: Date, kind: TimeMdCursorEventKind) -> TimeMdEvent {
        TimeMdEvent(
            id: id,
            kind: .cursor,
            occurredAt: occurredAt,
            observedAt: occurredAt,
            source: TimeMdEventSource(name: "vnext-tests", channel: .agent),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(captureMode: .metadataOnly, consentScope: .cursorHeatmap),
            context: TimeMdEventContext(bundleIdentifier: "com.example.editor", appName: "Editor", screenID: 1),
            payload: .cursor(TimeMdCursorPayload(
                kind: kind,
                location: TimeMdPoint(x: 10, y: 20),
                screenID: 1,
                button: kind == .buttonDown || kind == .buttonUp ? 0 : nil,
                clickCount: kind == .buttonDown ? 1 : nil
            ))
        )
    }

    func makeScrollEvent(id: UUID, occurredAt: Date) -> TimeMdEvent {
        TimeMdEvent(
            id: id,
            kind: .scroll,
            occurredAt: occurredAt,
            observedAt: occurredAt,
            source: TimeMdEventSource(name: "vnext-tests", channel: .agent),
            deviceID: "test-device",
            privacy: TimeMdPrivacyAnnotation(captureMode: .metadataOnly, consentScope: .cursorHeatmap),
            context: TimeMdEventContext(bundleIdentifier: "com.example.editor", appName: "Editor", screenID: 1),
            payload: .scroll(TimeMdScrollPayload(
                location: TimeMdPoint(x: 10, y: 20),
                screenID: 1,
                deltaX: 0,
                deltaY: -4,
                precise: true
            ))
        )
    }

    func readFirstExport(_ result: TimeMdEventExportResult, extension pathExtension: String) throws -> String {
        let url = try XCTUnwrap(result.files.map { URL(fileURLWithPath: $0) }.first { $0.pathExtension == pathExtension })
        return try String(contentsOf: url, encoding: .utf8)
    }

    func date(year: Int, month: Int, day: Int, hour: Int, minute: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: 0
        ))!
    }
}
