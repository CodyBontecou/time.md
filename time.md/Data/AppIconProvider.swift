import AppKit
import Foundation

/// Resolves bundle identifiers to real app display names and icons via NSWorkspace.
/// Results are cached in memory for the lifetime of the app.
@MainActor
final class AppIconProvider {

    static let shared = AppIconProvider()

    private var nameCache: [String: String] = [:]
    private var iconCache: [String: NSImage] = [:]
    private var missingIconCache: Set<String> = []

    /// Demo data stores friendly app names instead of bundle IDs so the UI stays
    /// readable in exports and filters. These aliases let the same icon resolver
    /// show real installed app icons for that demo data everywhere `AppIconView`
    /// is used.
    private static let bundleIdentifierAliases: [String: [String]] = [
        "Arc": ["company.thebrowser.Browser"],
        "Figma": ["com.figma.Desktop"],
        "Linear": ["com.linear"],
        "Calendar": ["com.apple.iCal"],
        "Finder": ["com.apple.finder"],
        "Mail": ["com.apple.mail"],
        "Messages": ["com.apple.MobileSMS"],
        "Music": ["com.apple.Music"],
        "Notes": ["com.apple.Notes"],
        "Notion": ["notion.id"],
        "Photos": ["com.apple.Photos"],
        "Preview": ["com.apple.Preview"],
        "Reminders": ["com.apple.reminders"],
        "Safari": ["com.apple.Safari"],
        "Slack": ["com.tinyspeck.slackmacgap"],
        "Spotify": ["com.spotify.client"],
        "Terminal": ["com.apple.Terminal"],
        "Xcode": ["com.apple.dt.Xcode"]
    ]

    private static let applicationNameAliases: [String: [String]] = [
        "Arc": ["Arc"],
        "Figma": ["Figma"],
        "Linear": ["Linear"],
        "Calendar": ["Calendar"],
        "Finder": ["Finder"],
        "Mail": ["Mail"],
        "Messages": ["Messages"],
        "Music": ["Music"],
        "Notes": ["Notes"],
        "Notion": ["Notion"],
        "Photos": ["Photos"],
        "Preview": ["Preview"],
        "Reminders": ["Reminders"],
        "Safari": ["Safari"],
        "Slack": ["Slack"],
        "Spotify": ["Spotify"],
        "Terminal": ["Terminal"],
        "Xcode": ["Xcode"],
        "YouTube": ["YouTube"]
    ]

    private init() {}

    // MARK: - Display Name

    /// Returns a previously-resolved display name without touching LaunchServices.
    /// Use from SwiftUI body/chart code to avoid synchronous NSWorkspace stalls.
    func cachedDisplayName(for bundleID: String) -> String? {
        nameCache[bundleID]
    }

    /// Returns the real display name for a bundle identifier (e.g. "com.apple.Safari" → "Safari").
    /// Falls back to the last component of the bundle ID if the app can't be found.
    func displayName(for bundleID: String) -> String {
        if let cached = nameCache[bundleID] { return cached }

        let resolved = resolveName(bundleID)
        nameCache[bundleID] = resolved
        return resolved
    }

    /// Returns a previously-resolved icon without touching LaunchServices.
    /// Use from SwiftUI body code to avoid doing app discovery during layout.
    func cachedIcon(for bundleID: String) -> NSImage? {
        iconCache[bundleID]
    }

    /// Returns the app icon for a bundle identifier, or nil if unavailable.
    func icon(for bundleID: String, size: CGFloat = 32) -> NSImage? {
        if let cached = iconCache[bundleID] { return cached }
        if missingIconCache.contains(bundleID) { return nil }

        guard let appURL = applicationURL(for: bundleID) else {
            missingIconCache.insert(bundleID)
            return nil
        }

        let image = NSWorkspace.shared.icon(forFile: appURL.path)
        image.size = NSSize(width: size, height: size)
        iconCache[bundleID] = image
        return image
    }

    /// Warms display-name and icon caches for the small set of app IDs a screen
    /// is about to render. This keeps row/body recomputation from repeatedly
    /// touching LaunchServices when lists update or scroll.
    func preload(bundleIDs: [String], size: CGFloat = 32, limit: Int = 50) {
        var seen: Set<String> = []
        var warmed = 0
        for bundleID in bundleIDs where seen.insert(bundleID).inserted {
            guard isResolvableAppIdentifier(bundleID), bundleID != "Other", bundleID != "Unknown" else { continue }
            guard warmed < limit else { break }
            guard nameCache[bundleID] == nil || (iconCache[bundleID] == nil && !missingIconCache.contains(bundleID)) else { continue }

            warmed += 1
            guard let appURL = applicationURL(for: bundleID) else {
                if bundleID == Bundle.main.bundleIdentifier {
                    nameCache[bundleID] = nameCache[bundleID] ?? resolveName(bundleID, bundle: Bundle.main)
                } else {
                    nameCache[bundleID] = nameCache[bundleID] ?? fallbackName(for: bundleID)
                }
                missingIconCache.insert(bundleID)
                continue
            }

            if nameCache[bundleID] == nil {
                nameCache[bundleID] = resolveName(bundleID, appURL: appURL)
            }

            if iconCache[bundleID] == nil, !missingIconCache.contains(bundleID) {
                let image = NSWorkspace.shared.icon(forFile: appURL.path)
                image.size = NSSize(width: size, height: size)
                iconCache[bundleID] = image
            }
        }
    }

    /// Clears all cached data.
    func clearCache() {
        nameCache.removeAll()
        iconCache.removeAll()
        missingIconCache.removeAll()
    }

    // MARK: - Private

    private func resolveName(_ bundleID: String) -> String {
        // Not a bundle ID — return as-is
        guard bundleID.contains(".") else { return bundleID }

        // The running app may not be indexed by LaunchServices during development builds.
        if bundleID == Bundle.main.bundleIdentifier {
            return resolveName(bundleID, bundle: Bundle.main)
        }

        // Try to find the app on disk and read its display name
        if let appURL = applicationURL(for: bundleID) {
            return resolveName(bundleID, appURL: appURL)
        }

        // Fallback: last component of the bundle ID
        return fallbackName(for: bundleID)
    }

    private func resolveName(_ bundleID: String, appURL: URL) -> String {
        guard let bundle = Bundle(url: appURL) else { return fallbackName(for: bundleID) }
        return resolveName(bundleID, bundle: bundle)
    }

    private func applicationURL(for bundleID: String) -> URL? {
        for candidate in bundleIdentifierCandidates(for: bundleID) {
            if candidate == Bundle.main.bundleIdentifier {
                return Bundle.main.bundleURL
            }
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) {
                return appURL
            }
        }

        for applicationName in applicationNameCandidates(for: bundleID) {
            if let appURL = directApplicationURL(named: applicationName) {
                return appURL
            }
        }

        return nil
    }

    private func isResolvableAppIdentifier(_ identifier: String) -> Bool {
        identifier.contains(".")
            || Self.bundleIdentifierAliases[identifier] != nil
            || Self.applicationNameAliases[identifier] != nil
    }

    private func bundleIdentifierCandidates(for identifier: String) -> [String] {
        var candidates: [String] = []
        if identifier.contains(".") {
            candidates.append(identifier)
        }
        candidates.append(contentsOf: Self.bundleIdentifierAliases[identifier] ?? [])
        return uniquePreservingOrder(candidates)
    }

    private func applicationNameCandidates(for identifier: String) -> [String] {
        var candidates = Self.applicationNameAliases[identifier] ?? []
        if !identifier.contains(".") {
            candidates.insert(identifier, at: 0)
        }
        return uniquePreservingOrder(candidates)
    }

    private func directApplicationURL(named applicationName: String) -> URL? {
        let appDirectoryName = applicationName.hasSuffix(".app") ? applicationName : "\(applicationName).app"
        let homeApplications = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let searchRoots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            homeApplications
        ]

        for root in searchRoots {
            let candidate = root.appendingPathComponent(appDirectoryName, isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private func uniquePreservingOrder(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }

    private func resolveName(_ bundleID: String, bundle: Bundle) -> String {
        // Prefer CFBundleDisplayName (user-facing), fall back to CFBundleName
        if let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           !displayName.isEmpty {
            return displayName
        }
        if let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
           !bundleName.isEmpty {
            return bundleName
        }
        return fallbackName(for: bundleID)
    }

    private func fallbackName(for bundleID: String) -> String {
        bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }
}
