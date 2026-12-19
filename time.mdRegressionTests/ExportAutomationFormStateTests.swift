import SQLite3
import XCTest
@testable import time_md

@MainActor
final class ExportAutomationFormStateTests: XCTestCase {
    func testHydratingFromSchedulePreservesCustomSectionSelectionAndFormat() {
        let scheduledSections = ExportSectionSelection(sections: [.summary, .webHistory, .topDomains])
        let schedule = ExportSchedule(
            frequency: .daily,
            hour: 22,
            minute: 15,
            format: .json,
            sections: scheduledSections,
            relativeDateRange: .last30Days
        )

        let state = ExportAutomationFormState(schedule: schedule)

        XCTAssertEqual(state.sectionSelection.sections, scheduledSections.sections)
        XCTAssertEqual(state.selectedFormat, .json)
        XCTAssertEqual(state.exportMode, .custom)
        XCTAssertEqual(state.scheduleHour, 22)
        XCTAssertEqual(state.scheduleMinute, 15)
        XCTAssertEqual(state.scheduleRange, .last30Days)
        XCTAssertEqual(state.usageSources, UsageSource.all)
    }

    func testDefaultExportSelectionMatchesGeneralMode() {
        let state = ExportAutomationFormState()

        XCTAssertEqual(state.sectionSelection.sections, [.summary, .apps, .categories, .trends])
        XCTAssertEqual(state.exportMode, .general)
        XCTAssertEqual(ExportAutomationFormState.exportMode(for: state.sectionSelection), .general)
    }

    func testScheduleHydrationPreservesUsageSourceCombination() {
        let schedule = ExportSchedule(usageSources: [.mac, .mobile])

        let state = ExportAutomationFormState(schedule: schedule)

        XCTAssertEqual(state.usageSources, [.mac, .mobile])
        XCTAssertFalse(state.usageSources.contains(.web))
    }

    func testLegacyFilterPresetWithoutUsageSourcesDefaultsToAll() throws {
        let preset = ExportFilterPreset(name: "Legacy")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(preset)) as? [String: Any])
        object.removeValue(forKey: "usageSources")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(ExportFilterPreset.self, from: legacyData)

        XCTAssertEqual(decoded.resolvedUsageSources, UsageSource.all)
    }

    func testLegacyScheduleWithoutUsageSourcesDefaultsToAll() throws {
        let schedule = ExportSchedule()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(schedule)) as? [String: Any])
        object.removeValue(forKey: "usageSources")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(ExportSchedule.self, from: legacyData)

        XCTAssertEqual(decoded.resolvedUsageSources, UsageSource.all)
    }

    func testUsageSourceFiltersSeparateMacWebAndMobileRows() async throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("timemd-source-filter-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        try createUsageDatabase(at: databaseURL)
        let service = SQLiteScreenTimeDataService(pathOverride: databaseURL.path)

        let mac = try await service.fetchDashboardSummary(filters: makeFilters(sources: [.mac]))
        let web = try await service.fetchDashboardSummary(filters: makeFilters(sources: [.web]))
        let mobile = try await service.fetchDashboardSummary(filters: makeFilters(sources: [.mobile]))
        let macAndMobile = try await service.fetchDashboardSummary(filters: makeFilters(sources: [.mac, .mobile]))
        let all = try await service.fetchDashboardSummary(filters: makeFilters(sources: UsageSource.all))

        XCTAssertEqual(mac.totalSeconds, 60, accuracy: 0.001)
        XCTAssertEqual(web.totalSeconds, 120, accuracy: 0.001)
        XCTAssertEqual(mobile.totalSeconds, 270, accuracy: 0.001)
        XCTAssertEqual(macAndMobile.totalSeconds, 330, accuracy: 0.001)
        XCTAssertEqual(all.totalSeconds, 450, accuracy: 0.001)

        let mobileOverview = try await service.fetchOverviewData(
            filters: makeFilters(sources: [.mobile]),
            topAppsLimit: 10
        )
        XCTAssertEqual(mobileOverview.periodSummary.totalSeconds, 270, accuracy: 0.001)
        XCTAssertEqual(
            mobileOverview.hourlyUsage.reduce(0) { $0 + $1.totalSeconds },
            270,
            accuracy: 0.001
        )

        try execute(
            databaseURL,
            "DELETE FROM usage WHERE app_name IN ('com.apple.Safari', 'com.google.ios.chrome', 'com.android.chrome')"
        )
        let webDomainFallback = try await service.fetchDashboardSummary(filters: makeFilters(sources: [.web]))
        XCTAssertEqual(webDomainFallback.totalSeconds, 470, accuracy: 0.001)
    }

    func testRollupTopAppsKeepBrowserSessionsWhenDomainRowsAreExcluded() async throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("timemd-browser-rollup-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: databaseURL) }
        try createBrowserRollupDatabase(at: databaseURL)
        let service = SQLiteScreenTimeDataService(pathOverride: databaseURL.path)
        let filters = makeFilters(sources: [])

        let topApps = try await service.fetchTopApps(filters: filters, limit: 10)
        let secondsByApp = Dictionary(uniqueKeysWithValues: topApps.map { ($0.appName, $0.totalSeconds) })
        let summary = try await service.fetchPeriodSummary(filters: filters)

        XCTAssertEqual(secondsByApp["company.thebrowser.Browser"] ?? 0, 300, accuracy: 0.001)
        XCTAssertEqual(secondsByApp["com.mitchellh.ghostty"] ?? 0, 60, accuracy: 0.001)
        XCTAssertNil(secondsByApp["https://reddit.com"])
        XCTAssertEqual(summary.totalSeconds, 360, accuracy: 0.001)
        XCTAssertEqual(summary.topAppName, "company.thebrowser.Browser")
    }

    func testFullSelectionHydratesAsExtensiveModeWithoutDroppingSections() {
        let schedule = ExportSchedule(
            format: .obsidian,
            sections: .full,
            relativeDateRange: .last7Days
        )

        let state = ExportAutomationFormState(schedule: schedule)

        XCTAssertEqual(state.sectionSelection.sections, ExportSectionSelection.full.sections)
        XCTAssertEqual(state.selectedFormat, .obsidian)
        XCTAssertEqual(state.exportMode, .extensive)
    }

    private func makeFilters(sources: Set<UsageSource>) -> FilterSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 5))!
        return FilterSnapshot(
            startDate: start,
            endDate: start,
            granularity: .day,
            selectedUsageSources: sources
        )
    }

    private func execute(_ url: URL, _ sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            XCTFail("Could not open source-filter test database")
            return
        }
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func createBrowserRollupDatabase(at url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
            XCTFail("Could not create browser-rollup test database")
            return
        }
        defer { sqlite3_close(db) }

        let sql = """
        CREATE TABLE usage (
            app_name TEXT NOT NULL,
            duration_seconds REAL NOT NULL,
            start_time TEXT NOT NULL,
            stream_type TEXT NOT NULL,
            metadata_hash TEXT,
            device_id TEXT
        );
        CREATE TABLE usage_hourly_app_rollups (
            day TEXT NOT NULL,
            hour INTEGER NOT NULL,
            app_name TEXT NOT NULL,
            stream_type TEXT NOT NULL,
            rollup_scope TEXT NOT NULL,
            total_seconds REAL NOT NULL,
            session_count INTEGER NOT NULL
        );
        CREATE TABLE usage_rollup_meta (key TEXT PRIMARY KEY, value TEXT);
        INSERT INTO usage VALUES ('company.thebrowser.Browser', 300, '2026-01-05T09:00:00', 'app_usage', 'direct_observation', 'local-mac');
        INSERT INTO usage VALUES ('com.mitchellh.ghostty', 60, '2026-01-05T10:00:00', 'app_usage', 'direct_observation', 'local-mac');
        INSERT INTO usage VALUES ('https://reddit.com', 45, '2026-01-05T11:00:00', 'web_usage', NULL, 'local-mac');
        INSERT INTO usage_hourly_app_rollups VALUES ('2026-01-05', 9, 'company.thebrowser.Browser', 'app_usage', 'direct', 300, 1);
        INSERT INTO usage_hourly_app_rollups VALUES ('2026-01-05', 10, 'com.mitchellh.ghostty', 'app_usage', 'direct', 60, 1);
        INSERT INTO usage_hourly_app_rollups VALUES ('2026-01-05', 11, 'https://reddit.com', 'web_usage', 'direct', 45, 1);
        INSERT INTO usage_rollup_meta VALUES ('hourly_app_backfilled_v2', '1');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }

    private func createUsageDatabase(at url: URL) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
            XCTFail("Could not create source-filter test database")
            return
        }
        defer { sqlite3_close(db) }

        let sql = """
        CREATE TABLE usage (
            app_name TEXT NOT NULL,
            duration_seconds REAL NOT NULL,
            start_time TEXT NOT NULL,
            stream_type TEXT NOT NULL,
            metadata_hash TEXT,
            device_id TEXT
        );
        INSERT INTO usage VALUES ('Mac App', 60, '2026-01-05T09:00:00', 'app_usage', 'direct_observation', 'local-mac');
        INSERT INTO usage VALUES ('Web', 120, '2026-01-05T10:00:00', 'web_usage', NULL, 'local-mac');
        INSERT INTO usage VALUES ('Mobile App', 180, '2026-01-05T11:00:00', 'ios_app_usage', 'cloudkit:iphone:app', 'iphone');
        INSERT INTO usage VALUES ('Mobile Web', 240, '2026-01-05T12:00:00', 'ios_web_usage', 'cloudkit:iphone:web', 'iphone');
        INSERT INTO usage VALUES ('com.apple.Safari', 30, '2026-01-05T13:00:00', 'app_usage', 'direct_observation', 'local-mac');
        INSERT INTO usage VALUES ('com.google.ios.chrome', 40, '2026-01-05T14:00:00', 'ios_app_usage', 'cloudkit:iphone:chrome', 'iphone');
        INSERT INTO usage VALUES ('Android App', 90, '2026-01-05T15:00:00', 'android_app_usage', 'crossplatform:android:app', 'android');
        INSERT INTO usage VALUES ('com.android.chrome', 50, '2026-01-05T16:00:00', 'android_app_usage', 'crossplatform:android:chrome', 'android');
        INSERT INTO usage VALUES ('Android Web', 110, '2026-01-05T17:00:00', 'android_web_usage', 'crossplatform:android:web', 'android');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    }
}

final class ScaledFontTests: XCTestCase {
    func testScaleKeepsBaseSizeAtDefaultAndGrowsWithAccessibilitySizes() {
        XCTAssertEqual(ScaledFont.scale(for: .large), 1.0)
        XCTAssertLessThan(ScaledFont.scale(for: .small), 1.0)
        XCTAssertGreaterThan(ScaledFont.scale(for: .xxxLarge), ScaledFont.scale(for: .large))
        XCTAssertGreaterThan(ScaledFont.scale(for: .accessibility3), ScaledFont.scale(for: .xxxLarge))
    }

    func testTokensKeepOriginalPointSizes() {
        XCTAssertEqual(BrutalTheme.captionMono.size, 12)
        XCTAssertEqual(BrutalTheme.tableBody.size, 13)
        XCTAssertEqual(BrutalTheme.bodyMono.size, 14)
        XCTAssertEqual(BrutalTheme.displayFont.size, 32)
    }

    func testScaleIsMonotonicAcrossAllSizesAndAlwaysPositive() {
        let ordered: [DynamicTypeSize] = [
            .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
            .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5
        ]
        let scales = ordered.map { ScaledFont.scale(for: $0) }
        XCTAssertTrue(scales.allSatisfy { $0 > 0 })
        XCTAssertEqual(scales, scales.sorted())
    }

    func testFontAtSizeUsesScaledPointSizeWithWeightAndDesign() {
        let token = BrutalTheme.metricFont // 24pt semibold monospaced
        XCTAssertEqual(token.font(at: .large), .system(size: 24, weight: .semibold, design: .monospaced))
        XCTAssertEqual(
            token.font(at: .accessibility3),
            .system(size: 24 * ScaledFont.scale(for: .accessibility3), weight: .semibold, design: .monospaced)
        )
        XCTAssertNotEqual(token.font(at: .large), token.font(at: .accessibility3))
    }
}
