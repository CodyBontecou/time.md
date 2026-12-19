import Foundation
import SwiftUI
import Charts
#if os(macOS)
import AppKit
#endif

enum AppNameDisplayMode: String, CaseIterable, Identifiable {
    case short      // "Safari" (last component of bundle ID)
    case full       // "com.apple.Safari" (raw bundle identifier)

    var id: String { rawValue }

    var title: String {
        switch self {
        case .short: String(localized: "SHORT NAME")
        case .full: String(localized: "BUNDLE IDENTIFIER")
        }
    }

    var description: String {
        switch self {
        case .short: "Safari"
        case .full: "com.apple.Safari"
        }
    }
}

/// Resolves a raw app identifier (often a reverse-DNS bundle ID) to a display-friendly name.
///
/// When the mode is `.short`, uses `AppIconProvider` to resolve the real app name
/// (e.g. `com.apple.Safari` → "Safari", `com.google.Chrome` → "Google Chrome").
/// Falls back to the last bundle-ID component when the app isn't installed.
/// Identifiers that don't look like bundle IDs are returned as-is in both modes.
enum AppNameDisplay {
    @MainActor
    static func displayName(for rawName: String, mode: AppNameDisplayMode) -> String {
        guard mode == .short else { return rawName }

        // Keep special names untouched
        if rawName == "Other" || rawName == "Unknown" { return rawName }

        // Only transform dotted reverse-DNS identifiers
        guard rawName.contains(".") else { return rawName }

        #if os(macOS)
        return AppIconProvider.shared.cachedDisplayName(for: rawName) ?? fallbackShortName(for: rawName)
        #else
        return fallbackShortName(for: rawName)
        #endif
    }

    /// Thread-safe, nonisolated resolver for use from background export tasks.
    /// Returns the user-facing app name for a raw identifier, with an internal
    /// lock-protected cache. Safe to call from any actor or thread.
    static func resolvedName(for rawName: String) -> String {
        if rawName == "Other" || rawName == "Unknown" { return rawName }
        guard rawName.contains(".") else { return rawName }

        #if os(macOS)
        return ExportAppNameCache.shared.name(for: rawName)
        #else
        return fallbackShortName(for: rawName)
        #endif
    }

    static func fallbackShortName(for rawName: String) -> String {
        let lastComponent = rawName.split(separator: ".").last.map(String.init) ?? rawName
        guard !lastComponent.isEmpty, lastComponent != rawName else { return rawName }
        return lastComponent
    }
}

#if os(macOS)
private final class ExportAppNameCache: @unchecked Sendable {
    static let shared = ExportAppNameCache()

    private var cache: [String: String] = [:]
    private let lock = NSLock()

    func name(for bundleID: String) -> String {
        lock.lock()
        if let cached = cache[bundleID] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let resolved = resolve(bundleID)

        lock.lock()
        cache[bundleID] = resolved
        lock.unlock()
        return resolved
    }

    private func resolve(_ bundleID: String) -> String {
        if bundleID == Bundle.main.bundleIdentifier,
           let mainBundleName = displayName(from: Bundle.main) {
            return mainBundleName
        }

        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
           let bundle = Bundle(url: appURL),
           let appBundleName = displayName(from: bundle) {
            return appBundleName
        }

        return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    private func displayName(from bundle: Bundle) -> String? {
        if let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           !displayName.isEmpty {
            return displayName
        }
        if let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
           !bundleName.isEmpty {
            return bundleName
        }
        return nil
    }
}
#endif

// MARK: - View Helper

/// A small text view that reads the display mode from the environment automatically.
struct AppNameText: View {
    let rawName: String
    @Environment(\.appNameDisplayMode) private var mode

    init(_ rawName: String) {
        self.rawName = rawName
    }

    var body: some View {
        Text(verbatim: AppNameDisplay.displayName(for: rawName, mode: mode))
            .lineLimit(1)
            .truncationMode(.middle)
            .minimumScaleFactor(0.8)
            .help(rawName)
    }
}

// MARK: - Environment

private struct AppNameDisplayModeKey: EnvironmentKey {
    static var defaultValue: AppNameDisplayMode = .short
}

extension EnvironmentValues {
    var appNameDisplayMode: AppNameDisplayMode {
        get { self[AppNameDisplayModeKey.self] }
        set { self[AppNameDisplayModeKey.self] = newValue }
    }
}

// MARK: - Previews

#if DEBUG
/// Long app names at default and accessibility text sizes, to check truncation/scaling fallbacks.
private struct LongAppNamePreview: View {
    private let names = [
        "Safari",
        "com.example.AnExtremelyLongApplicationNameThatKeepsGoingAndGoing.Helper",
        "Microsoft Visual Studio Code – Insiders Edition (Extension Host)"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(names, id: \.self) { name in
                HStack(spacing: 6) {
                    AppNameText(name)
                        .font(BrutalTheme.tableBody)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("12h 34m").font(BrutalTheme.captionMono)
                }
            }
        }
        .padding()
        .frame(width: 280)
    }
}

private struct LongNameChartPreview: View {
    private let rows: [(String, Double)] = [
        ("Safari", 5),
        ("com.example.AnExtremelyLongApplicationNameThatKeepsGoingAndGoing.Helper", 3),
        ("Microsoft Visual Studio Code – Insiders Edition (Extension Host)", 2)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Chart(rows, id: \.0) { row in
                BarMark(x: .value("Hours", row.1), y: .value("App", row.0))
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisValueLabel {
                        if let name = value.as(String.self) {
                            Text(verbatim: name)
                                .font(BrutalTheme.captionMono)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: 140, alignment: .trailing)
                        }
                    }
                }
            }
            .frame(height: 160)

            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(row.0)
                        .font(ScaledFont(size: 10, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text("\(Int(row.1))h").font(BrutalTheme.captionMono)
                }
            }
        }
        .padding()
        .frame(width: 360)
    }
}

#Preview("Long names – chart and legend") {
    LongNameChartPreview()
}

#Preview("Long names – chart and legend, accessibility size") {
    LongNameChartPreview()
        .environment(\.dynamicTypeSize, .accessibility3)
}

#Preview("Long app names") {
    LongAppNamePreview()
}

#Preview("Long app names – accessibility size") {
    LongAppNamePreview()
        .environment(\.dynamicTypeSize, .accessibility3)
}
#endif
