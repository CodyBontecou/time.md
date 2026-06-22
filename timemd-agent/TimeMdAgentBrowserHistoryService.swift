import Darwin
import Foundation
import SQLite3

/// Lightweight browser-history reader for the headless agent target.
///
/// The full app service also powers dashboard archive features. The agent only
/// needs fresh visit ingestion for `TimeMdBrowserHistoryCollector`, so this
/// implementation intentionally keeps the dependency surface small: it reads
/// installed browser databases directly, snapshots them with sqlite backup, and
/// returns visit rows. Other BrowsingHistoryServing methods are no-ops because
/// the collector never calls them.
final class TimeMdAgentBrowserHistoryService: BrowsingHistoryServing, @unchecked Sendable {
    private static let appleEpochOffset: Double = 978_307_200
    private static let chromiumEpochOffset: Double = 11_644_473_600
    private static let microsPerSecond: Double = 1_000_000
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    func availableBrowsers() -> [BrowserSource] {
        var sources: [BrowserSource] = []
        for browser in [BrowserSource.safari, .chrome, .firefox, .arc, .brave, .edge] {
            if !historyURLs(for: browser).isEmpty {
                sources.append(browser)
            }
        }
        if sources.count > 1 { sources.insert(.all, at: 0) }
        return sources
    }

    func fetchVisits(
        browser: BrowserSource,
        startDate: Date,
        endDate: Date,
        searchText: String,
        limit: Int
    ) async throws -> [BrowsingVisit] {
        await Task.detached(priority: .utility) {
            var visits: [BrowsingVisit] = []
            let browsers = browser == .all
                ? [BrowserSource.safari, .chrome, .firefox, .arc, .brave, .edge]
                : [browser]

            for source in browsers {
                for url in self.historyURLs(for: source) {
                    do {
                        let next: [BrowsingVisit]
                        switch source {
                        case .safari:
                            next = try self.fetchSafariVisits(
                                historyURL: url,
                                startDate: startDate,
                                endDate: endDate,
                                searchText: searchText,
                                limit: limit
                            )
                        case .chrome, .arc, .brave, .edge:
                            next = try self.fetchChromiumVisits(
                                browser: source,
                                historyURL: url,
                                startDate: startDate,
                                endDate: endDate,
                                searchText: searchText,
                                limit: limit
                            )
                        case .firefox:
                            next = try self.fetchFirefoxVisits(
                                historyURL: url,
                                startDate: startDate,
                                endDate: endDate,
                                searchText: searchText,
                                limit: limit
                            )
                        case .all:
                            next = []
                        }
                        visits.append(contentsOf: next)
                    } catch {
                        NSLog("[timemd-agent] Failed to read \(source.displayName) history at \(url.path): \(error.localizedDescription)")
                    }
                }
            }

            return visits
                .sorted { $0.visitTime > $1.visitTime }
                .prefix(max(limit, 0))
                .map { $0 }
        }.value
    }

    func fetchTopDomains(browser: BrowserSource, startDate: Date, endDate: Date, limit: Int) async throws -> [DomainSummary] { [] }
    func fetchDailyVisitCounts(browser: BrowserSource, startDate: Date, endDate: Date) async throws -> [DailyVisitCount] { [] }
    func fetchHourlyVisitCounts(browser: BrowserSource, startDate: Date, endDate: Date) async throws -> [HourlyVisitCount] { [] }
    func fetchPagesForDomain(domain: String, browser: BrowserSource, startDate: Date, endDate: Date, limit: Int) async throws -> [PageSummary] { [] }

    // MARK: - Browser paths

    private func historyURLs(for browser: BrowserSource) -> [URL] {
        switch browser {
        case .safari:
            return existing([home().appendingPathComponent("Library/Safari/History.db")])
        case .chrome:
            return existing([home().appendingPathComponent("Library/Application Support/Google/Chrome/Default/History")])
        case .arc:
            return existing([
                home().appendingPathComponent("Library/Application Support/Arc/User Data/Default/History"),
                home().appendingPathComponent("Library/Application Support/Arc/User Data/Profile 1/History")
            ])
        case .brave:
            return existing([home().appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser/Default/History")])
        case .edge:
            return existing([home().appendingPathComponent("Library/Application Support/Microsoft Edge/Default/History")])
        case .firefox:
            return firefoxHistoryURLs()
        case .all:
            return []
        }
    }

    private func existing(_ urls: [URL]) -> [URL] {
        urls.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func firefoxHistoryURLs() -> [URL] {
        let profiles = home().appendingPathComponent("Library/Application Support/Firefox/Profiles")
        guard let directories = try? FileManager.default.contentsOfDirectory(
            at: profiles,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return directories.compactMap { directory -> URL? in
            let values = try? directory.resourceValues(forKeys: [.isDirectoryKey])
            guard values?.isDirectory == true else { return nil }
            let history = directory.appendingPathComponent("places.sqlite")
            return FileManager.default.fileExists(atPath: history.path) ? history : nil
        }
        .sorted { lhs, rhs in
            let lhsName = lhs.deletingLastPathComponent().lastPathComponent.lowercased()
            let rhsName = rhs.deletingLastPathComponent().lastPathComponent.lowercased()
            let lhsScore = firefoxProfileSortScore(lhsName)
            let rhsScore = firefoxProfileSortScore(rhsName)
            if lhsScore != rhsScore { return lhsScore < rhsScore }
            return lhsName < rhsName
        }
    }

    private func firefoxProfileSortScore(_ profileName: String) -> Int {
        if profileName.contains("default-release") { return 0 }
        if profileName.contains("default") { return 1 }
        if profileName.contains("release") { return 2 }
        return 3
    }

    private func home() -> URL {
        if let pw = getpwuid(getuid()), let home = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    // MARK: - Queries

    private func fetchSafariVisits(
        historyURL: URL,
        startDate: Date,
        endDate: Date,
        searchText: String,
        limit: Int
    ) throws -> [BrowsingVisit] {
        let snapshot = try openSnapshot(sourceURL: historyURL, browser: .safari)
        defer { snapshot.closeAndDelete() }

        let start = startDate.timeIntervalSince1970 - Self.appleEpochOffset
        let end = endDate.timeIntervalSince1970 - Self.appleEpochOffset
        var sql = """
        SELECT hi.url, hv.title, hv.visit_time, hi.domain_expansion
        FROM history_visits hv
        JOIN history_items hi ON hi.id = hv.history_item
        WHERE hv.visit_time >= ?1 AND hv.visit_time <= ?2
        """
        if !searchText.isEmpty {
            sql += " AND (hi.url LIKE ?3 OR hv.title LIKE ?3 OR hi.domain_expansion LIKE ?3)"
        }
        sql += " ORDER BY hv.visit_time DESC LIMIT ?4"

        return try readRows(db: snapshot.db, sql: sql, searchText: searchText, limit: limit) { statement in
            guard let url = sanitizeURL(columnText(statement, 0) ?? "") else { return nil }
            let title = columnText(statement, 1) ?? ""
            let visitTime = sqlite3_column_double(statement, 2)
            let domainExpansion = columnText(statement, 3) ?? ""
            let date = Date(timeIntervalSince1970: visitTime + Self.appleEpochOffset)
            let domain = domainExpansion.isEmpty ? extractDomain(from: url) : domainExpansion
            return BrowsingVisit(
                id: "safari-\(visitTime)-\(url.hashValue)",
                url: url,
                title: title.isEmpty ? domain : title,
                domain: domain,
                visitTime: date,
                durationSeconds: nil,
                browser: .safari
            )
        } bind: { statement in
            sqlite3_bind_double(statement, 1, start)
            sqlite3_bind_double(statement, 2, end)
        }
    }

    private func fetchChromiumVisits(
        browser: BrowserSource,
        historyURL: URL,
        startDate: Date,
        endDate: Date,
        searchText: String,
        limit: Int
    ) throws -> [BrowsingVisit] {
        let snapshot = try openSnapshot(sourceURL: historyURL, browser: browser)
        defer { snapshot.closeAndDelete() }

        let start = (startDate.timeIntervalSince1970 + Self.chromiumEpochOffset) * Self.microsPerSecond
        let end = (endDate.timeIntervalSince1970 + Self.chromiumEpochOffset) * Self.microsPerSecond
        var sql = """
        SELECT u.url, u.title, v.visit_time, v.visit_duration
        FROM visits v
        JOIN urls u ON u.id = v.url
        WHERE v.visit_time >= ?1 AND v.visit_time <= ?2
        """
        if !searchText.isEmpty {
            sql += " AND (u.url LIKE ?3 OR u.title LIKE ?3)"
        }
        sql += " ORDER BY v.visit_time DESC LIMIT ?4"

        return try readRows(db: snapshot.db, sql: sql, searchText: searchText, limit: limit) { statement in
            guard let url = sanitizeURL(columnText(statement, 0) ?? "") else { return nil }
            let title = columnText(statement, 1) ?? ""
            let visitTime = sqlite3_column_double(statement, 2)
            let durationMicros = sqlite3_column_double(statement, 3)
            let date = Date(timeIntervalSince1970: (visitTime / Self.microsPerSecond) - Self.chromiumEpochOffset)
            let domain = extractDomain(from: url)
            return BrowsingVisit(
                id: "\(browser.rawValue)-\(visitTime)-\(url.hashValue)",
                url: url,
                title: title.isEmpty ? domain : title,
                domain: domain,
                visitTime: date,
                durationSeconds: durationMicros > 0 ? durationMicros / Self.microsPerSecond : nil,
                browser: browser
            )
        } bind: { statement in
            sqlite3_bind_double(statement, 1, start)
            sqlite3_bind_double(statement, 2, end)
        }
    }

    private func fetchFirefoxVisits(
        historyURL: URL,
        startDate: Date,
        endDate: Date,
        searchText: String,
        limit: Int
    ) throws -> [BrowsingVisit] {
        let snapshot = try openSnapshot(sourceURL: historyURL, browser: .firefox)
        defer { snapshot.closeAndDelete() }

        let start = startDate.timeIntervalSince1970 * Self.microsPerSecond
        let end = endDate.timeIntervalSince1970 * Self.microsPerSecond
        var sql = """
        SELECT p.url, p.title, h.visit_date
        FROM moz_historyvisits h
        JOIN moz_places p ON p.id = h.place_id
        WHERE h.visit_date >= ?1 AND h.visit_date <= ?2
        """
        if !searchText.isEmpty {
            sql += " AND (p.url LIKE ?3 OR p.title LIKE ?3)"
        }
        sql += " ORDER BY h.visit_date DESC LIMIT ?4"

        return try readRows(db: snapshot.db, sql: sql, searchText: searchText, limit: limit) { statement in
            guard let url = sanitizeURL(columnText(statement, 0) ?? "") else { return nil }
            let title = columnText(statement, 1) ?? ""
            let visitMicros = sqlite3_column_double(statement, 2)
            let date = Date(timeIntervalSince1970: visitMicros / Self.microsPerSecond)
            let domain = extractDomain(from: url)
            return BrowsingVisit(
                id: "firefox-\(visitMicros)-\(url.hashValue)",
                url: url,
                title: title.isEmpty ? domain : title,
                domain: domain,
                visitTime: date,
                durationSeconds: nil,
                browser: .firefox
            )
        } bind: { statement in
            sqlite3_bind_double(statement, 1, start)
            sqlite3_bind_double(statement, 2, end)
        }
    }

    private func readRows(
        db: OpaquePointer,
        sql: String,
        searchText: String,
        limit: Int,
        row: (OpaquePointer) -> BrowsingVisit?,
        bind: (OpaquePointer) -> Void
    ) throws -> [BrowsingVisit] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw BrowsingHistoryError.sqlite(path: "browser-history", message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }

        bind(statement)
        if !searchText.isEmpty {
            let pattern = "%\(searchText)%"
            sqlite3_bind_text(statement, 3, pattern, -1, Self.sqliteTransient)
            sqlite3_bind_int(statement, 4, Int32(limit))
        } else {
            sqlite3_bind_int(statement, 4, Int32(limit))
        }

        var visits: [BrowsingVisit] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let visit = row(statement) {
                visits.append(visit)
            }
        }
        return visits
    }

    // MARK: - SQLite snapshotting

    private func openSnapshot(sourceURL: URL, browser: BrowserSource) throws -> BrowserHistorySnapshot {
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw BrowsingHistoryError.databaseNotFound(browser: browser.rawValue)
        }

        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("timemd-agent-history-\(browser.rawValue)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        let tempURL = tempDirectory.appendingPathComponent(sourceURL.lastPathComponent)

        var sourceHandle: OpaquePointer?
        let sourceResult = sqlite3_open_v2(sourceURL.path, &sourceHandle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard sourceResult == SQLITE_OK, let sourceDB = sourceHandle else {
            if let sourceHandle { sqlite3_close(sourceHandle) }
            if sourceResult == SQLITE_CANTOPEN || sourceResult == SQLITE_PERM || sourceResult == SQLITE_AUTH {
                throw BrowsingHistoryError.permissionDenied(path: sourceURL.path)
            }
            throw BrowsingHistoryError.sqlite(path: sourceURL.path, message: "Cannot open source database (code \(sourceResult))")
        }
        defer { sqlite3_close(sourceDB) }

        var destinationHandle: OpaquePointer?
        let destinationResult = sqlite3_open_v2(tempURL.path, &destinationHandle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard destinationResult == SQLITE_OK, let destinationDB = destinationHandle else {
            if let destinationHandle { sqlite3_close(destinationHandle) }
            throw BrowsingHistoryError.sqlite(path: tempURL.path, message: "Cannot create temp snapshot (code \(destinationResult))")
        }

        guard let backup = sqlite3_backup_init(destinationDB, "main", sourceDB, "main") else {
            sqlite3_close(destinationDB)
            return try openFileCopySnapshot(sourceURL: sourceURL, tempURL: tempURL)
        }

        var step: Int32 = SQLITE_OK
        var retries = 0
        repeat {
            step = sqlite3_backup_step(backup, -1)
            if step == SQLITE_BUSY || step == SQLITE_LOCKED {
                retries += 1
                if retries > 80 { break }
                sqlite3_sleep(25)
            }
        } while step == SQLITE_BUSY || step == SQLITE_LOCKED

        let finish = sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE, finish == SQLITE_OK else {
            sqlite3_close(destinationDB)
            return try openFileCopySnapshot(sourceURL: sourceURL, tempURL: tempURL)
        }

        return BrowserHistorySnapshot(db: destinationDB, tempDirectory: tempDirectory)
    }

    private func openFileCopySnapshot(sourceURL: URL, tempURL: URL) throws -> BrowserHistorySnapshot {
        try? FileManager.default.removeItem(at: tempURL)
        try FileManager.default.copyItem(at: sourceURL, to: tempURL)

        let walURL = URL(fileURLWithPath: sourceURL.path + "-wal")
        let shmURL = URL(fileURLWithPath: sourceURL.path + "-shm")
        if FileManager.default.fileExists(atPath: walURL.path) {
            try? FileManager.default.copyItem(at: walURL, to: URL(fileURLWithPath: tempURL.path + "-wal"))
        }
        if FileManager.default.fileExists(atPath: shmURL.path) {
            try? FileManager.default.copyItem(at: shmURL, to: URL(fileURLWithPath: tempURL.path + "-shm"))
        }

        var handle: OpaquePointer?
        let result = sqlite3_open_v2(tempURL.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let db = handle else {
            if let handle { sqlite3_close(handle) }
            throw BrowsingHistoryError.sqlite(path: tempURL.path, message: "Failed to open copied snapshot (code \(result))")
        }
        return BrowserHistorySnapshot(db: db, tempDirectory: tempURL.deletingLastPathComponent())
    }

    // MARK: - URL helpers

    private func sanitizeURL(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.count <= 2048, let components = URLComponents(string: raw) else { return nil }
        guard let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        guard components.host != nil else { return nil }
        return raw
    }

    private func extractDomain(from urlString: String) -> String {
        guard let components = URLComponents(string: urlString), let host = components.host else { return urlString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func columnText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard let text = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: text)
    }
}

private struct BrowserHistorySnapshot {
    let db: OpaquePointer
    let tempDirectory: URL

    func closeAndDelete() {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: tempDirectory)
    }
}
