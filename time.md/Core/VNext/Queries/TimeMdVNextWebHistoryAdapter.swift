import Foundation

/// App-side adapter for the Web History screen while it migrates from direct
/// browser database reads to the vNext local event stream.
///
/// Browser visits are sourced from vNext rollups when available, with raw-event
/// fallback through `TimeMdEventSummaryService` for non-SQLite stores used by
/// tests or import tools.
nonisolated enum TimeMdVNextWebHistoryAdapter {
    struct Snapshot: Sendable {
        var visits: [BrowsingVisit]
        var topDomains: [DomainSummary]
        var dailyCounts: [DailyVisitCount]
        var hourlyCounts: [HourlyVisitCount]
        var availableBrowsers: [BrowserSource]
        var rawVisits: [TimeMdVNextBrowserVisit]
    }

    static func snapshot(
        store: any TimeMdEventStore,
        browser: BrowserSource,
        startDate: Date,
        endDate: Date,
        searchText: String = "",
        visitLimit: Int = 500,
        domainLimit: Int = 50,
        eventLimit: Int = 100_000,
        calendar: Calendar = .current
    ) async throws -> Snapshot? {
        let service = TimeMdEventSummaryService(store: store)
        let allRows = try await service.browserVisits(
            startDate: startDate,
            endDate: endDate,
            limit: max(1, min(eventLimit, 100_000)),
            ascending: false
        )
        guard !allRows.isEmpty else { return nil }

        let availableBrowsers = availableBrowserSources(from: allRows)
        let browserRows = allRows.filter { matchesBrowser($0, browser: browser) }
        let searchedRows = applySearch(searchText, to: browserRows)
        let timelineRows = Array(searchedRows.prefix(max(1, visitLimit)))

        return Snapshot(
            visits: timelineRows.map(makeBrowsingVisit),
            topDomains: topDomains(from: browserRows, limit: domainLimit),
            dailyCounts: dailyCounts(from: browserRows, calendar: calendar),
            hourlyCounts: hourlyCounts(from: browserRows, calendar: calendar),
            availableBrowsers: availableBrowsers,
            rawVisits: browserRows
        )
    }

    static func pagesForDomain(
        store: any TimeMdEventStore,
        domain: String,
        browser: BrowserSource,
        startDate: Date,
        endDate: Date,
        limit: Int = 50,
        eventLimit: Int = 100_000
    ) async throws -> [PageSummary]? {
        let normalized = normalizedDomain(domain)
        guard !normalized.isEmpty else { return [] }

        let service = TimeMdEventSummaryService(store: store)
        let rows = try await service.browserVisits(
            startDate: startDate,
            endDate: endDate,
            browser: browser.timeMdBrowser,
            domain: normalized,
            limit: max(1, min(eventLimit, 100_000)),
            ascending: false
        )
        guard !rows.isEmpty else { return nil }

        return pageSummaries(from: rows, limit: limit)
    }

    private static func makeBrowsingVisit(_ visit: TimeMdVNextBrowserVisit) -> BrowsingVisit {
        BrowsingVisit(
            id: visit.eventID,
            url: displayURL(for: visit),
            title: displayTitle(for: visit),
            domain: visit.domain,
            visitTime: visit.visitAt,
            durationSeconds: visit.durationSeconds,
            browser: BrowserSource(timeMdBrowser: visit.browser) ?? .all
        )
    }

    private static func topDomains(
        from rows: [TimeMdVNextBrowserVisit],
        limit: Int
    ) -> [DomainSummary] {
        struct Accumulator {
            var visitCount = 0
            var totalDuration = 0.0
            var sawDuration = false
            var lastVisitTime = Date.distantPast
        }

        var totals: [String: Accumulator] = [:]
        for row in rows {
            var accumulator = totals[row.domain] ?? Accumulator()
            accumulator.visitCount += 1
            if let duration = row.durationSeconds {
                accumulator.totalDuration += max(0, duration)
                accumulator.sawDuration = true
            }
            accumulator.lastVisitTime = max(accumulator.lastVisitTime, row.visitAt)
            totals[row.domain] = accumulator
        }

        return totals.map { domain, accumulator in
            DomainSummary(
                domain: domain,
                visitCount: accumulator.visitCount,
                totalDurationSeconds: accumulator.sawDuration ? accumulator.totalDuration : nil,
                lastVisitTime: accumulator.lastVisitTime
            )
        }
        .sorted {
            if $0.visitCount == $1.visitCount {
                if $0.lastVisitTime == $1.lastVisitTime { return $0.domain < $1.domain }
                return $0.lastVisitTime > $1.lastVisitTime
            }
            return $0.visitCount > $1.visitCount
        }
        .prefix(max(1, limit))
        .map { $0 }
    }

    private static func dailyCounts(
        from rows: [TimeMdVNextBrowserVisit],
        calendar: Calendar
    ) -> [DailyVisitCount] {
        var totals: [Date: Int] = [:]
        for row in rows {
            totals[calendar.startOfDay(for: row.visitAt), default: 0] += 1
        }
        return totals.keys.sorted().map { day in
            DailyVisitCount(date: day, visitCount: totals[day] ?? 0)
        }
    }

    private static func hourlyCounts(
        from rows: [TimeMdVNextBrowserVisit],
        calendar: Calendar
    ) -> [HourlyVisitCount] {
        var totals = Array(repeating: 0, count: 24)
        for row in rows {
            let hour = calendar.component(.hour, from: row.visitAt)
            guard (0..<24).contains(hour) else { continue }
            totals[hour] += 1
        }
        return (0..<24).map { HourlyVisitCount(hour: $0, visitCount: totals[$0]) }
    }

    private static func pageSummaries(
        from rows: [TimeMdVNextBrowserVisit],
        limit: Int
    ) -> [PageSummary] {
        let pageVisits = rows.map { row in
            PageVisit(
                id: row.eventID,
                url: displayURL(for: row),
                path: pathComponent(for: row),
                title: displayTitle(for: row),
                visitTime: row.visitAt,
                durationSeconds: row.durationSeconds,
                browser: BrowserSource(timeMdBrowser: row.browser) ?? .all
            )
        }

        let grouped = Dictionary(grouping: pageVisits, by: \.path)
        return grouped.map { path, visits in
            let sortedVisits = visits.sorted {
                if $0.visitTime == $1.visitTime { return $0.id < $1.id }
                return $0.visitTime > $1.visitTime
            }
            let totalDuration = sortedVisits.reduce(0.0) { partial, visit in
                partial + max(0, visit.durationSeconds ?? 0)
            }
            let sawDuration = sortedVisits.contains { $0.durationSeconds != nil }
            return PageSummary(
                path: path,
                title: sortedVisits.first?.title ?? path,
                visitCount: sortedVisits.count,
                visits: sortedVisits,
                lastVisitTime: sortedVisits.first?.visitTime ?? .distantPast,
                totalDurationSeconds: sawDuration ? totalDuration : nil
            )
        }
        .sorted {
            if $0.visitCount == $1.visitCount {
                if $0.lastVisitTime == $1.lastVisitTime { return $0.path < $1.path }
                return $0.lastVisitTime > $1.lastVisitTime
            }
            return $0.visitCount > $1.visitCount
        }
        .prefix(max(1, limit))
        .map { $0 }
    }

    private static func applySearch(
        _ searchText: String,
        to rows: [TimeMdVNextBrowserVisit]
    ) -> [TimeMdVNextBrowserVisit] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return rows }
        return rows.filter { row in
            row.domain.lowercased().contains(query)
                || (row.title?.lowercased().contains(query) ?? false)
                || (row.url?.lowercased().contains(query) ?? false)
        }
    }

    private static func availableBrowserSources(from rows: [TimeMdVNextBrowserVisit]) -> [BrowserSource] {
        let concrete = Set(rows.compactMap { BrowserSource(timeMdBrowser: $0.browser) })
        var ordered = BrowserSource.allCases.filter { $0 != .all && concrete.contains($0) }
        if ordered.count > 1 { ordered.insert(.all, at: 0) }
        return ordered
    }

    private static func matchesBrowser(_ row: TimeMdVNextBrowserVisit, browser: BrowserSource) -> Bool {
        guard browser != .all else { return true }
        return BrowserSource(timeMdBrowser: row.browser) == browser
    }

    private static func displayTitle(for row: TimeMdVNextBrowserVisit) -> String {
        let title = row.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !title.isEmpty { return title }
        return displayURL(for: row)
    }

    private static func displayURL(for row: TimeMdVNextBrowserVisit) -> String {
        let url = row.url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !url.isEmpty { return url }
        return row.domain
    }

    private static func pathComponent(for row: TimeMdVNextBrowserVisit) -> String {
        guard let url = row.url,
              let components = URLComponents(string: url) else {
            return "/"
        }
        let path = components.path.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? "/" : path
    }

    private static func normalizedDomain(_ domain: String) -> String {
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("www.") {
            return String(trimmed.dropFirst(4))
        }
        return trimmed
    }
}

private extension BrowserSource {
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

    var timeMdBrowser: TimeMdBrowser? {
        switch self {
        case .safari: return .safari
        case .chrome: return .chrome
        case .arc: return .arc
        case .firefox: return .firefox
        case .brave: return .brave
        case .edge: return .edge
        case .all: return nil
        }
    }
}
