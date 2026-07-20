import Foundation
import SQLite3

/// Best-effort, privacy-preserving favicon lookup for website rows.
///
/// The provider checks local Chromium-family browser favicon caches first so
/// already-known site icons can render even while a domain is actively blocked
/// by the helper. If no local icon is available, it fetches common favicon URLs
/// directly from the site and stores the image data under Application Support.
actor WebsiteFaviconProvider {
    static let shared = WebsiteFaviconProvider()

    private nonisolated static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private var memoryCache: [String: Data] = [:]
    private let session: URLSession

    private init(session: URLSession = WebsiteFaviconProvider.makeSession()) {
        self.session = session
    }

    func faviconData(for host: String) async -> Data? {
        let normalizedHost = Self.normalizedHost(host)
        guard !normalizedHost.isEmpty else { return nil }

        if let cached = memoryCache[normalizedHost] {
            return cached
        }

        if let diskData = Self.readDiskCache(for: normalizedHost) {
            memoryCache[normalizedHost] = diskData
            return diskData
        }

        if !WebHistoryCollectionSettings.isExtensionOnly,
           let localData = Self.localBrowserFaviconData(for: normalizedHost) {
            memoryCache[normalizedHost] = localData
            Self.writeDiskCache(localData, for: normalizedHost)
            return localData
        }

        if let fetchedData = await fetchDirectFavicon(for: normalizedHost) {
            memoryCache[normalizedHost] = fetchedData
            Self.writeDiskCache(fetchedData, for: normalizedHost)
            return fetchedData
        }

        return nil
    }

    @discardableResult
    func prefetch(host: String) async -> Data? {
        await faviconData(for: host)
    }

    // MARK: - Direct site fetch

    private func fetchDirectFavicon(for host: String) async -> Data? {
        for url in Self.directFaviconURLs(for: host) {
            do {
                var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 3)
                request.httpShouldHandleCookies = false
                request.setValue("time.md favicon lookup", forHTTPHeaderField: "User-Agent")
                request.setValue("image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

                let (data, response) = try await session.data(for: request)
                guard Self.isUsableImageResponse(data: data, response: response) else { continue }
                return data
            } catch {
                continue
            }
        }
        return nil
    }

    private nonisolated static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 5
        return URLSession(configuration: configuration)
    }

    private nonisolated static func directFaviconURLs(for host: String) -> [URL] {
        var candidateHosts = [host]
        if !host.hasPrefix("www.") {
            candidateHosts.append("www.\(host)")
        }

        let paths = ["/favicon.ico", "/apple-touch-icon.png", "/apple-touch-icon-precomposed.png"]
        var urls: [URL] = []
        for scheme in ["https", "http"] {
            for candidateHost in candidateHosts {
                for path in paths {
                    if let url = URL(string: "\(scheme)://\(candidateHost)\(path)") {
                        urls.append(url)
                    }
                }
            }
        }
        return urls
    }

    private nonisolated static func isUsableImageResponse(data: Data, response: URLResponse) -> Bool {
        guard !data.isEmpty, data.count <= 512 * 1024 else { return false }
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return false
        }

        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if contentType.contains("image/") || contentType.contains("vnd.microsoft.icon") {
            return true
        }

        return looksLikeImage(data)
    }

    private nonisolated static func looksLikeImage(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(12))
        guard bytes.count >= 4 else { return false }

        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true } // PNG
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return true } // JPEG
        if bytes.starts(with: [0x47, 0x49, 0x46]) { return true } // GIF
        if bytes.starts(with: [0x00, 0x00, 0x01, 0x00]) { return true } // ICO
        if bytes.count >= 12,
           bytes.prefix(4).elementsEqual([0x52, 0x49, 0x46, 0x46]),
           bytes.dropFirst(8).prefix(4).elementsEqual([0x57, 0x45, 0x42, 0x50]) { return true } // WEBP
        return false
    }

    // MARK: - Local browser caches

    private nonisolated static func localBrowserFaviconData(for host: String) -> Data? {
        DataAccessContext.warnIfUnscopedQuery("WebsiteFaviconProvider.localBrowserFavicon")

        for databaseURL in chromiumFaviconDatabaseURLs() {
            if let data = queryChromiumFaviconDatabase(databaseURL, host: host) {
                return data
            }
        }
        return nil
    }

    private nonisolated static func chromiumFaviconDatabaseURLs() -> [URL] {
        let roots = [
            realHomeDirectory().appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true),
            realHomeDirectory().appendingPathComponent("Library/Application Support/Arc/User Data", isDirectory: true),
            realHomeDirectory().appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser", isDirectory: true),
            realHomeDirectory().appendingPathComponent("Library/Application Support/Microsoft Edge", isDirectory: true)
        ]

        let fileManager = FileManager.default
        var urls: [URL] = []
        var seen = Set<String>()

        for root in roots {
            guard let profiles = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for profile in profiles {
                let values = try? profile.resourceValues(forKeys: [.isDirectoryKey])
                guard values?.isDirectory == true else { continue }

                let faviconDatabase = profile.appendingPathComponent("Favicons")
                guard fileManager.fileExists(atPath: faviconDatabase.path),
                      seen.insert(faviconDatabase.path).inserted else { continue }
                urls.append(faviconDatabase)
            }
        }

        return urls.sorted { lhs, rhs in
            faviconDatabaseSortKey(lhs) < faviconDatabaseSortKey(rhs)
        }
    }

    private nonisolated static func faviconDatabaseSortKey(_ url: URL) -> String {
        let profile = url.deletingLastPathComponent().lastPathComponent
        let priority: String
        if profile == "Default" {
            priority = "0"
        } else if profile.hasPrefix("Profile") {
            priority = "1"
        } else {
            priority = "2"
        }
        return "\(priority)-\(url.path)"
    }

    private nonisolated static func queryChromiumFaviconDatabase(_ databaseURL: URL, host: String) -> Data? {
        var db: OpaquePointer?
        let openResult = sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil)
        guard openResult == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)

        let patterns = pageURLPatterns(for: host)
        guard !patterns.isEmpty else { return nil }

        let predicate = patterns
            .map { _ in "m.page_url LIKE ? ESCAPE '\\' COLLATE NOCASE" }
            .joined(separator: " OR ")
        let sql = """
        SELECT b.image_data
        FROM favicon_bitmaps b
        JOIN icon_mapping m ON m.icon_id = b.icon_id
        WHERE \(predicate)
        ORDER BY b.width DESC, b.height DESC, b.last_updated DESC
        LIMIT 1;
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            return nil
        }
        defer { sqlite3_finalize(statement) }

        for (index, pattern) in patterns.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), pattern, -1, sqliteTransient)
        }

        guard sqlite3_step(statement) == SQLITE_ROW,
              let bytes = sqlite3_column_blob(statement, 0) else {
            return nil
        }

        let length = Int(sqlite3_column_bytes(statement, 0))
        guard length > 0, length <= 512 * 1024 else { return nil }
        return Data(bytes: bytes, count: length)
    }

    private nonisolated static func pageURLPatterns(for host: String) -> [String] {
        var hosts = [host]
        if !host.hasPrefix("www.") {
            hosts.append("www.\(host)")
        }

        var patterns: [String] = []
        for scheme in ["https", "http"] {
            for candidateHost in hosts {
                let escapedHost = sqliteLikeEscaped(candidateHost)
                patterns.append("\(scheme)://\(escapedHost)")
                patterns.append("\(scheme)://\(escapedHost)/%")
                patterns.append("\(scheme)://\(escapedHost)?%")
                patterns.append("\(scheme)://\(escapedHost)#%")
            }

            let escapedRootHost = sqliteLikeEscaped(host)
            patterns.append("\(scheme)://%.\(escapedRootHost)")
            patterns.append("\(scheme)://%.\(escapedRootHost)/%")
            patterns.append("\(scheme)://%.\(escapedRootHost)?%")
            patterns.append("\(scheme)://%.\(escapedRootHost)#%")
        }

        var seen = Set<String>()
        return patterns.filter { seen.insert($0).inserted }
    }

    private nonisolated static func sqliteLikeEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    // MARK: - Disk cache

    private nonisolated static func readDiskCache(for host: String) -> Data? {
        let url = diskCacheFileURL(for: host)
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return data
    }

    private nonisolated static func writeDiskCache(_ data: Data, for host: String) {
        guard !data.isEmpty else { return }
        let directory = diskCacheDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: diskCacheFileURL(for: host), options: .atomic)
        } catch {
            // Favicon cache failures are cosmetic; keep the blocking UI usable.
        }
    }

    private nonisolated static var diskCacheDirectory: URL {
        realHomeDirectory()
            .appendingPathComponent("Library/Application Support/time.md/favicons", isDirectory: true)
    }

    private nonisolated static func diskCacheFileURL(for host: String) -> URL {
        diskCacheDirectory.appendingPathComponent("\(safeCacheFilename(for: host)).favicon")
    }

    private nonisolated static func safeCacheFilename(for host: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
        let characters = host.unicodeScalars.map { scalar in
            allowed.contains(scalar) ? String(scalar) : "_"
        }
        return characters.joined()
    }

    // MARK: - Host normalization

    private nonisolated static func normalizedHost(_ rawHost: String) -> String {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        let parsedHost = URLComponents(string: candidate)?.host ?? trimmed
        return parsedHost
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
    }
}
