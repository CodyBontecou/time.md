import Foundation
import SwiftUI  // For IndexSet/Array move operations
import ExportAutomationKit

// MARK: - Export Schema

/// Version marker embedded in time.md formatted exports so downstream parsers can
/// branch safely when the export shape evolves.
enum ExportSchema {
    static let currentVersion = 1
    static let key = "schema_version"
}

// MARK: - Export Field Definitions

/// Defines all available fields for export, organized by scope.
enum ExportField: String, CaseIterable, Identifiable, Codable, Hashable {
    // Raw Session fields
    case appName = "app_name"
    case startTime = "start_time"
    case endTime = "end_time"
    case durationSeconds = "duration_seconds"

    // App/Category fields
    case totalSeconds = "total_seconds"
    case sessionCount = "session_count"
    case category = "category"

    // Trend/Date fields
    case date = "date"

    // Heatmap fields
    case weekday = "weekday"
    case hour = "hour"

    // Focus fields
    case focusBlocks = "focus_blocks"

    // Summary fields
    case metric = "metric"
    case value = "value"

    // Input-tracking fields
    case word = "word"
    case wordCount = "word_count"
    case keyCode = "key_code"
    case keyLabel = "key_label"
    case keyCount = "key_count"
    case screenID = "screen_id"
    case binX = "bin_x"
    case binY = "bin_y"
    case samples = "samples"
    case timestamp = "timestamp"
    case bundleID = "bundle_id"
    case modifiers = "modifiers"
    case char = "char"
    case isWordBoundary = "is_word_boundary"
    case secureInput = "secure_input"
    case eventKind = "event_kind"
    case mouseButton = "mouse_button"
    case x = "x"
    case y = "y"
    case scrollDX = "scroll_dx"
    case scrollDY = "scroll_dy"
    case intensityCount = "intensity_count"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .appName: return String(localized: "App Name")
        case .startTime: return String(localized: "Start Time")
        case .endTime: return String(localized: "End Time")
        case .durationSeconds: return String(localized: "Duration (seconds)")
        case .totalSeconds: return String(localized: "Total Seconds")
        case .sessionCount: return String(localized: "Session Count")
        case .category: return String(localized: "Category")
        case .date: return String(localized: "Date")
        case .weekday: return String(localized: "Weekday")
        case .hour: return String(localized: "Hour")
        case .focusBlocks: return String(localized: "Focus Blocks")
        case .metric: return String(localized: "Metric")
        case .value: return String(localized: "Value")
        case .word: return String(localized: "Word")
        case .wordCount: return String(localized: "Count")
        case .keyCode: return String(localized: "Key Code")
        case .keyLabel: return String(localized: "Key Label")
        case .keyCount: return String(localized: "Press Count")
        case .screenID: return String(localized: "Screen")
        case .binX: return String(localized: "Bin X")
        case .binY: return String(localized: "Bin Y")
        case .samples: return String(localized: "Samples")
        case .timestamp: return String(localized: "Timestamp")
        case .bundleID: return String(localized: "Bundle ID")
        case .modifiers: return String(localized: "Modifiers")
        case .char: return String(localized: "Character")
        case .isWordBoundary: return String(localized: "Word Boundary")
        case .secureInput: return String(localized: "Secure Input")
        case .eventKind: return String(localized: "Kind")
        case .mouseButton: return String(localized: "Button")
        case .x: return String(localized: "X")
        case .y: return String(localized: "Y")
        case .scrollDX: return String(localized: "Scroll ΔX")
        case .scrollDY: return String(localized: "Scroll ΔY")
        case .intensityCount: return String(localized: "Keystrokes")
        }
    }

    /// Fields available for Raw Sessions export
    static let rawSessionFields: [ExportField] = [.appName, .startTime, .endTime, .durationSeconds]

    /// Fields available for Apps export
    static let appFields: [ExportField] = [.appName, .totalSeconds, .sessionCount]

    /// Fields available for Categories export
    static let categoryFields: [ExportField] = [.category, .totalSeconds]

    /// Fields available for Trends export
    static let trendFields: [ExportField] = [.date, .totalSeconds]

    /// Fields available for Sessions (buckets) export
    static let sessionBucketFields: [ExportField] = [.metric, .sessionCount]

    /// Fields available for Heatmap export
    static let heatmapFields: [ExportField] = [.weekday, .hour, .totalSeconds]

    /// Fields available for Focus export
    static let focusFields: [ExportField] = [.date, .focusBlocks, .totalSeconds]

    /// Fields available for Overview summary export
    static let overviewFields: [ExportField] = [.metric, .value]

    // Input-tracking field lists
    static let inputWordFields: [ExportField] = [.word, .wordCount]
    static let inputKeyFields: [ExportField] = [.keyCode, .keyLabel, .keyCount]
    static let inputCursorHeatmapFields: [ExportField] = [.screenID, .binX, .binY, .samples]
    static let inputIntensityFields: [ExportField] = [.timestamp, .intensityCount]
    static let inputRawKeystrokeFields: [ExportField] = [
        .timestamp, .bundleID, .appName, .keyCode, .modifiers, .char, .isWordBoundary, .secureInput
    ]
    static let inputRawMouseFields: [ExportField] = [
        .timestamp, .bundleID, .appName, .eventKind, .mouseButton, .x, .y, .screenID, .scrollDX, .scrollDY
    ]
}

/// User's field selection for export
struct ExportFieldSelection: Codable, Equatable {
    var selectedFields: Set<ExportField>
    
    /// Returns fields filtered by selection, maintaining original order
    func filter(_ fields: [ExportField]) -> [ExportField] {
        fields.filter { selectedFields.contains($0) }
    }
    
    /// Initialize with all fields selected by default
    static func defaultSelection(for fields: [ExportField]) -> ExportFieldSelection {
        ExportFieldSelection(selectedFields: Set(fields))
    }
    
    /// Check if all fields are selected
    func allSelected(from fields: [ExportField]) -> Bool {
        Set(fields).isSubset(of: selectedFields)
    }
    
    /// Check if no fields are selected
    var isEmpty: Bool {
        selectedFields.isEmpty
    }
}

// MARK: - CSV Export Options

/// CSV format customization options
struct CSVExportOptions: Codable, Equatable {
    var delimiter: CSVDelimiter = .comma
    var quoteStyle: CSVQuoteStyle = .whenNeeded
    var includeHeader: Bool = true
    var includeMetadataComments: Bool = true
    
    enum CSVDelimiter: String, CaseIterable, Identifiable, Codable {
        case comma = ","
        case tab = "\t"
        case semicolon = ";"
        case pipe = "|"
        
        var id: String { rawValue }
        
        var displayName: String {
            switch self {
            case .comma: return String(localized: "Comma (,)")
            case .tab: return String(localized: "Tab")
            case .semicolon: return String(localized: "Semicolon (;)")
            case .pipe: return String(localized: "Pipe (|)")
            }
        }
    }

    enum CSVQuoteStyle: String, CaseIterable, Identifiable, Codable {
        case always
        case whenNeeded
        case never

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .always: return String(localized: "Always")
            case .whenNeeded: return String(localized: "When Needed")
            case .never: return String(localized: "Never")
            }
        }
    }
    
    /// Escape a value according to configured options
    func escape(_ value: String) -> String {
        switch quoteStyle {
        case .always:
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        case .whenNeeded:
            let needsQuoting = value.contains(delimiter.rawValue) ||
                              value.contains("\"") ||
                              value.contains("\n") ||
                              value.contains("\r")
            if needsQuoting {
                let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\""
            }
            return value
        case .never:
            return value
        }
    }
}

// MARK: - JSON Export Options

/// JSON format customization options
struct JSONExportOptions: Codable, Equatable {
    var structure: JSONStructure = .nested
    var prettyPrint: Bool = true
    var includeMetadata: Bool = true
    var sortKeys: Bool = true
    
    enum JSONStructure: String, CaseIterable, Identifiable, Codable {
        case flat       // Array of simple objects
        case nested     // Wrapped with metadata
        
        var id: String { rawValue }
        
        var displayName: String {
            switch self {
            case .flat: return String(localized: "Flat Array")
            case .nested: return String(localized: "Nested with Metadata")
            }
        }

        var description: String {
            switch self {
            case .flat: return "[{...}, {...}]"
            case .nested: return "{\"data\": [...], \"meta\": {...}}"
            }
        }
    }
    
    var writingOptions: JSONSerialization.WritingOptions {
        var options: JSONSerialization.WritingOptions = []
        if prettyPrint { options.insert(.prettyPrinted) }
        if sortKeys { options.insert(.sortedKeys) }
        return options
    }
}

// MARK: - Markdown Export Options

/// Markdown format customization options
struct MarkdownExportOptions: Codable, Equatable {
    var includeTableOfContents: Bool = true
    var includeMetadataHeader: Bool = true
    var tableStyle: MarkdownTableStyle = .github
    var headingStyle: MarkdownHeadingStyle = .atx
    var includeHorizontalRules: Bool = true
    var includeEmoji: Bool = true
    var linkAppsToNotes: Bool = false  // For Obsidian: create [[App Name]] links
    
    enum MarkdownTableStyle: String, CaseIterable, Identifiable, Codable {
        case github     // GFM tables with | pipes |
        case simple     // Plain text aligned columns
        case html       // HTML tables (for complex styling)
        
        var id: String { rawValue }
        
        var displayName: String {
            switch self {
            case .github: return String(localized: "GitHub (GFM)")
            case .simple: return String(localized: "Simple Text")
            case .html: return String(localized: "HTML Tables")
            }
        }
    }

    enum MarkdownHeadingStyle: String, CaseIterable, Identifiable, Codable {
        case atx        // # Heading
        case setext     // Heading\n======

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .atx: return String(localized: "ATX (# style)")
            case .setext: return String(localized: "Setext (underline)")
            }
        }
    }
}

// MARK: - Obsidian Export Options

/// Obsidian-specific export options with frontmatter support
struct ObsidianExportOptions: Codable, Equatable {
    var includeFrontmatter: Bool = true
    var frontmatterStyle: FrontmatterStyle = .yaml
    var includeWikiLinks: Bool = true      // [[App Name]] style links
    var includeTags: Bool = true           // #timemd #screentime etc
    var includeAliases: Bool = false       // Frontmatter aliases
    var dailyNoteFormat: String = "yyyy-MM-dd"  // For date linking
    var appNoteFolder: String = "Apps"     // Folder for app notes (Apps/Safari.md)
    var createBacklinks: Bool = true       // Link back to daily notes
    var includeDataview: Bool = true       // Dataview-compatible frontmatter
    var customTags: [String] = []          // Additional custom tags
    
    enum FrontmatterStyle: String, CaseIterable, Identifiable, Codable {
        case yaml       // ---\nkey: value\n---
        case toml       // +++\nkey = "value"\n+++
        
        var id: String { rawValue }
        
        var displayName: String {
            switch self {
            case .yaml: return String(localized: "YAML (---)")
            case .toml: return String(localized: "TOML (+++)")
            }
        }
        
        var delimiter: String {
            switch self {
            case .yaml: return "---"
            case .toml: return "+++"
            }
        }
    }
    
    /// Generate frontmatter for a screen time note
    func generateFrontmatter(
        title: String,
        date: Date,
        totalSeconds: Double,
        topApps: [String],
        filters: String,
        additionalFields: [String: Any] = [:]
    ) -> String {
        let delimiter = frontmatterStyle.delimiter
        var lines: [String] = [delimiter]
        
        switch frontmatterStyle {
        case .yaml:
            lines.append("title: \"\(title)\"")
            lines.append("date: \(formatDate(date))")
            lines.append("type: screentime-export")
            lines.append("\(ExportSchema.key): \(ExportSchema.currentVersion)")
            lines.append("total_hours: \(String(format: "%.2f", totalSeconds / 3600))")
            lines.append("total_minutes: \(Int(totalSeconds / 60))")
            
            if includeDataview {
                lines.append("created: \(formatDateTime(date))")
                lines.append("modified: \(formatDateTime(Date()))")
            }
            
            if !topApps.isEmpty {
                lines.append("top_apps:")
                for app in topApps.prefix(5) {
                    lines.append("  - \"\(app)\"")
                }
            }
            
            if includeTags {
                var tags = ["timemd", "screentime"]
                tags.append(contentsOf: customTags)
                lines.append("tags:")
                for tag in tags {
                    lines.append("  - \(tag)")
                }
            }
            
            if includeAliases {
                lines.append("aliases:")
                lines.append("  - \"Screen Time \(formatDate(date))\"")
            }
            
            lines.append("filters: \"\(filters)\"")
            
            for (key, value) in additionalFields {
                if let stringValue = value as? String {
                    lines.append("\(key): \"\(stringValue)\"")
                } else if let numberValue = value as? Double {
                    lines.append("\(key): \(numberValue)")
                } else if let intValue = value as? Int {
                    lines.append("\(key): \(intValue)")
                } else if let boolValue = value as? Bool {
                    lines.append("\(key): \(boolValue)")
                }
            }
            
        case .toml:
            lines.append("title = \"\(title)\"")
            lines.append("date = \"\(formatDate(date))\"")
            lines.append("type = \"screentime-export\"")
            lines.append("\(ExportSchema.key) = \(ExportSchema.currentVersion)")
            lines.append("total_hours = \(String(format: "%.2f", totalSeconds / 3600))")
            lines.append("total_minutes = \(Int(totalSeconds / 60))")
            
            if !topApps.isEmpty {
                let appsStr = topApps.prefix(5).map { "\"\($0)\"" }.joined(separator: ", ")
                lines.append("top_apps = [\(appsStr)]")
            }
            
            if includeTags {
                var tags = ["timemd", "screentime"]
                tags.append(contentsOf: customTags)
                let tagsStr = tags.map { "\"\($0)\"" }.joined(separator: ", ")
                lines.append("tags = [\(tagsStr)]")
            }
            
            lines.append("filters = \"\(filters)\"")
        }
        
        lines.append(delimiter)
        lines.append("")
        
        return lines.joined(separator: "\n")
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
    
    private func formatDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }
}

// MARK: - Export Sections (for Combined Exports)

/// Individual data sections that can be included in a combined export
enum ExportSection: String, CaseIterable, Identifiable, Codable {
    // Basic data sections
    case summary = "summary"
    case apps = "apps"
    case categories = "categories"
    case trends = "trends"
    case sessions = "sessions"
    case heatmap = "heatmap"
    case rawSessions = "raw_sessions"

    // Web browsing sections
    case webHistory = "web_history"
    case topDomains = "top_domains"

    // Analytics sections
    case contextSwitches = "context_switches"
    case appTransitions = "app_transitions"
    case periodComparison = "period_comparison"

    // Input tracking sections
    case inputTopWords = "input_top_words"
    case inputTopKeys = "input_top_keys"
    case inputCursorHeatmap = "input_cursor_heatmap"
    case inputTypingIntensity = "input_typing_intensity"
    case inputRawKeystrokes = "input_raw_keystrokes"
    case inputRawMouseEvents = "input_raw_mouse_events"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .summary: return String(localized: "Summary")
        case .apps: return String(localized: "Top Apps")
        case .categories: return String(localized: "Categories")
        case .trends: return String(localized: "Trends")
        case .sessions: return String(localized: "Session Distribution")
        case .heatmap: return String(localized: "Heatmap")
        case .rawSessions: return String(localized: "Raw Sessions")
        case .webHistory: return String(localized: "Web History")
        case .topDomains: return String(localized: "Top Domains")
        case .contextSwitches: return String(localized: "Context Switches")
        case .appTransitions: return String(localized: "App Transitions")
        case .periodComparison: return String(localized: "Period Comparison")
        case .inputTopWords: return String(localized: "Top Typed Words")
        case .inputTopKeys: return String(localized: "Top Typed Keys")
        case .inputCursorHeatmap: return String(localized: "Cursor Heatmap Bins")
        case .inputTypingIntensity: return String(localized: "Typing Intensity")
        case .inputRawKeystrokes: return String(localized: "Raw Keystrokes")
        case .inputRawMouseEvents: return String(localized: "Raw Mouse Events")
        }
    }

    var systemImage: String {
        switch self {
        case .summary: return "chart.bar.doc.horizontal"
        case .apps: return "app.badge"
        case .categories: return "folder"
        case .trends: return "chart.line.uptrend.xyaxis"
        case .sessions: return "clock"
        case .heatmap: return "square.grid.3x3"
        case .rawSessions: return "list.bullet"
        case .webHistory: return "globe"
        case .topDomains: return "link"
        case .contextSwitches: return "arrow.triangle.swap"
        case .appTransitions: return "arrow.right.arrow.left"
        case .periodComparison: return "chart.bar.xaxis.ascending"
        case .inputTopWords: return "text.word.spacing"
        case .inputTopKeys: return "keyboard"
        case .inputCursorHeatmap: return "square.grid.3x3.topleft.filled"
        case .inputTypingIntensity: return "waveform.path.ecg"
        case .inputRawKeystrokes: return "keyboard.badge.eye"
        case .inputRawMouseEvents: return "cursorarrow.motionlines"
        }
    }

    var description: String {
        switch self {
        case .summary: return String(localized: "Total time and averages")
        case .apps: return String(localized: "Usage time per application")
        case .categories: return String(localized: "Usage time by category")
        case .trends: return String(localized: "Daily/weekly usage over time")
        case .sessions: return String(localized: "Session length distribution")
        case .heatmap: return String(localized: "Usage by weekday and hour")
        case .rawSessions: return String(localized: "Individual session records")
        case .webHistory: return String(localized: "Browser history visits")
        case .topDomains: return String(localized: "Most visited domains")
        case .contextSwitches: return String(localized: "App switching frequency by hour")
        case .appTransitions: return String(localized: "Most common app-to-app switches")
        case .periodComparison: return String(localized: "Current vs previous period delta")
        case .inputTopWords: return String(localized: "Most-typed words (requires Full content)")
        case .inputTopKeys: return String(localized: "Press counts per virtual key code")
        case .inputCursorHeatmap: return String(localized: "Cursor density bins per screen")
        case .inputTypingIntensity: return String(localized: "Keystrokes per minute over time")
        case .inputRawKeystrokes: return String(localized: "Every keystroke event row (very large)")
        case .inputRawMouseEvents: return String(localized: "Every mouse event row (very large)")
        }
    }

    /// Estimated row count weight for this section (relative)
    var rowWeight: Int {
        switch self {
        case .summary: return 1
        case .apps: return 50
        case .categories: return 10
        case .trends: return 30
        case .sessions: return 6
        case .heatmap: return 168  // 7 days * 24 hours
        case .rawSessions: return 1000  // Can be very large
        case .webHistory: return 500  // Can be large
        case .topDomains: return 50
        case .contextSwitches: return 100
        case .appTransitions: return 50
        case .periodComparison: return 20
        case .inputTopWords: return 500
        case .inputTopKeys: return 50
        case .inputCursorHeatmap: return 2000
        case .inputTypingIntensity: return 500
        case .inputRawKeystrokes: return 50_000
        case .inputRawMouseEvents: return 200_000
        }
    }

    /// Whether this section supports field customization
    var supportsFieldSelection: Bool {
        switch self {
        case .rawSessions, .inputRawKeystrokes, .inputRawMouseEvents:
            return true
        default:
            return false
        }
    }

    /// Whether this is an analytics (computed) section
    var isAnalytics: Bool {
        switch self {
        case .contextSwitches, .appTransitions, .periodComparison:
            return true
        default:
            return false
        }
    }

    /// Whether this is a web browsing section
    var isWebBrowsing: Bool {
        switch self {
        case .webHistory, .topDomains:
            return true
        default:
            return false
        }
    }

    /// Whether this is an input tracking section
    var isInputTracking: Bool {
        switch self {
        case .inputTopWords, .inputTopKeys, .inputCursorHeatmap,
             .inputTypingIntensity, .inputRawKeystrokes, .inputRawMouseEvents:
            return true
        default:
            return false
        }
    }

    /// Basic data sections only
    static let basicSections: [ExportSection] = [
        .summary, .apps, .categories, .trends, .sessions, .heatmap, .rawSessions
    ]

    /// Web browsing sections only
    static let webBrowsingSections: [ExportSection] = [
        .webHistory, .topDomains
    ]

    /// Analytics sections only
    static let analyticsSections: [ExportSection] = [
        .contextSwitches, .appTransitions, .periodComparison
    ]

    /// Input tracking sections only
    static let inputTrackingSections: [ExportSection] = [
        .inputTopWords, .inputTopKeys, .inputCursorHeatmap, .inputTypingIntensity,
        .inputRawKeystrokes, .inputRawMouseEvents
    ]

    /// Input tracking aggregates only (no raw rows)
    static let inputTrackingAggregateSections: [ExportSection] = [
        .inputTopWords, .inputTopKeys, .inputCursorHeatmap, .inputTypingIntensity
    ]
}

/// A set of sections to include in a combined export
struct ExportSectionSelection: Codable, Equatable {
    var sections: [ExportSection]  // Ordered list (order matters for output)
    
    init(sections: [ExportSection] = ExportSection.allCases.filter { $0 != .rawSessions }) {
        self.sections = sections
    }
    
    var isEmpty: Bool { sections.isEmpty }
    var count: Int { sections.count }
    
    func contains(_ section: ExportSection) -> Bool {
        sections.contains(section)
    }
    
    mutating func toggle(_ section: ExportSection) {
        if let index = sections.firstIndex(of: section) {
            sections.remove(at: index)
        } else {
            sections.append(section)
        }
    }
    
    mutating func move(from source: IndexSet, to destination: Int) {
        sections.move(fromOffsets: source, toOffset: destination)
    }
    
    static let allExceptRaw = ExportSectionSelection(
        sections: ExportSection.basicSections.filter { $0 != .rawSessions }
    )
    
    static let quickSummary = ExportSectionSelection(
        sections: [.summary, .apps, .trends]
    )
    
    static let full = ExportSectionSelection(
        sections: ExportSection.allCases
    )
    
    /// All basic data sections (no analytics)
    static let basicOnly = ExportSectionSelection(
        sections: ExportSection.basicSections
    )
    
    /// Web browsing sections only
    static let webBrowsingOnly = ExportSectionSelection(
        sections: ExportSection.webBrowsingSections
    )
    
    /// Analytics sections only
    static let analyticsOnly = ExportSectionSelection(
        sections: ExportSection.analyticsSections
    )
    
    /// Standard data + analytics (no raw sessions)
    static let withAnalytics = ExportSectionSelection(
        sections: ExportSection.basicSections.filter { $0 != .rawSessions } + ExportSection.analyticsSections
    )
    
    /// Full export with web browsing
    static let withWebBrowsing = ExportSectionSelection(
        sections: ExportSection.basicSections.filter { $0 != .rawSessions } + ExportSection.webBrowsingSections
    )
}

/// Configuration for a combined export operation
struct CombinedExportConfig: Codable {
    var sections: ExportSectionSelection
    var format: ExportFormat
    var filenameTemplate: String
    var includeTimestamp: Bool
    
    init(
        sections: ExportSectionSelection = .allExceptRaw,
        format: ExportFormat = .csv,
        filenameTemplate: String = "timemd-export",
        includeTimestamp: Bool = true
    ) {
        self.sections = sections
        self.format = format
        self.filenameTemplate = filenameTemplate
        self.includeTimestamp = includeTimestamp
    }
    
    /// Generate the filename for this export
    func generateFilename(date: Date = Date()) -> String {
        var name = filenameTemplate
        
        if includeTimestamp {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            name += "-\(formatter.string(from: date))"
        }
        
        return name
    }
}

// MARK: - Timestamp Formats

/// Configurable timestamp format for export output.
enum ExportTimestampFormat: String, CaseIterable, Identifiable, Codable {
    case iso8601Full       // 2026-02-23T17:53:16-04:00
    case iso8601DateHour   // 2026-02-23T17
    case dateOnly          // 2026-02-23
    case unixEpoch         // 1740343996

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .iso8601Full: return String(localized: "ISO 8601 Full")
        case .iso8601DateHour: return String(localized: "ISO 8601 Date+Hour")
        case .dateOnly: return String(localized: "Date Only")
        case .unixEpoch: return String(localized: "Unix Timestamp")
        }
    }

    var example: String {
        format(Date())
    }

    func format(_ date: Date) -> String {
        switch self {
        case .iso8601Full:
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            formatter.timeZone = .current
            return formatter.string(from: date)

        case .iso8601DateHour:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd'T'HH"
            return formatter.string(from: date)

        case .dateOnly:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: date)

        case .unixEpoch:
            return String(Int(date.timeIntervalSince1970))
        }
    }
}

// MARK: - Export Estimation

/// File size and row count estimation for pending exports.
struct ExportEstimate: Sendable {
    let rowCount: Int
    let estimatedBytes: Int

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(estimatedBytes), countStyle: .file)
    }

    var formattedRowCount: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: rowCount)) ?? "\(rowCount)"
    }

    var isLarge: Bool {
        rowCount > 1000
    }

    /// Rough estimate: CSV ~50 bytes/row, JSON ~80 bytes/row, Markdown ~70 bytes/row
    static func estimate(rowCount: Int, format: ExportFormat) -> ExportEstimate {
        let bytesPerRow: Int
        switch format {
        case .csv: bytesPerRow = 50
        case .json: bytesPerRow = 80
        case .yaml: bytesPerRow = 90
        case .markdown: bytesPerRow = 70
        case .obsidian: bytesPerRow = 100 // Extra for frontmatter and wiki links
        }

        let estimated = rowCount * bytesPerRow
        return ExportEstimate(rowCount: rowCount, estimatedBytes: estimated)
    }
}

// MARK: - Export Progress

/// Progress tracking for long-running exports.
@MainActor
@Observable
final class ExportProgress {
    var currentRow: Int = 0
    var totalRows: Int = 0
    var isCancelled: Bool = false
    var isComplete: Bool = false

    var fractionComplete: Double {
        guard totalRows > 0 else { return 0 }
        return Double(currentRow) / Double(totalRows)
    }

    var statusText: String {
        if isComplete {
            return "Export complete"
        }
        if isCancelled {
            return "Export cancelled"
        }
        if totalRows == 0 {
            return "Preparing..."
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let currentStr = formatter.string(from: NSNumber(value: currentRow)) ?? "\(currentRow)"
        let totalStr = formatter.string(from: NSNumber(value: totalRows)) ?? "\(totalRows)"
        return "Exporting \(currentStr) of \(totalStr)..."
    }

    func cancel() {
        isCancelled = true
    }

    func reset() {
        currentRow = 0
        totalRows = 0
        isCancelled = false
        isComplete = false
    }

    func update(current: Int, total: Int) {
        currentRow = current
        totalRows = total
    }

    func markComplete() {
        isComplete = true
        currentRow = totalRows
    }
}

// MARK: - Export Settings

/// User preferences for export behavior. Persisted to UserDefaults.
struct ExportSettings: Codable {
    var timestampFormat: ExportTimestampFormat = .iso8601Full
    var csvOptions: CSVExportOptions = CSVExportOptions()
    var jsonOptions: JSONExportOptions = JSONExportOptions()
    var markdownOptions: MarkdownExportOptions = MarkdownExportOptions()
    var obsidianOptions: ObsidianExportOptions = ObsidianExportOptions()

    /// Custom default export directory path chosen by the user (nil = ~/Downloads/time.md Exports/)
    var defaultExportDirectoryPath: String?

    /// Destination for manual/scheduled exports. Nil keeps older settings on local-folder behavior.
    var deliveryDestination: ExportDeliveryDestination?

    /// Last configured external API destination, retained when temporarily switching back to local folders.
    var externalAPIDestination: ExternalAPIExportDestination?

    /// Per-scope field selections (persisted separately for flexibility)
    var fieldSelections: [String: ExportFieldSelection] = [:]

    /// User-configurable base filename for explicit/manual exports.
    /// Optional for backward-compatible decoding of older settings blobs.
    var exportFilenameTemplate: String?

    /// Live auto-save mirrors the export screen's last chosen format/sections/range.
    /// Optional for backward-compatible decoding of older settings blobs.
    var autoSaveExportFormat: ExportFormat?
    var autoSaveExportSections: ExportSectionSelection?
    var autoSaveRelativeDateRange: RelativeDateRange?
    var autoSaveFilenameTemplate: String?
    /// Explicit opt-in for the background formatted auto-export. Nil/false keeps
    /// legacy settings readable without turning on the expensive writer by default.
    var autoSaveFormattedExportEnabled: Bool?

    // Legacy UserDefaults key retained so existing users keep their export preferences.
    private static let key = "com.timeprint.exportSettings"
    static let defaultExportFilenameTemplate = "timemd-export"
    static let defaultAutoSaveFilenameTemplate = "screen-time-auto"
    static let defaultAutoSaveSections = ExportSectionSelection(sections: [.summary, .apps, .categories, .trends])

    static func load() -> ExportSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(ExportSettings.self, from: data) else {
            return ExportSettings()
        }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    var resolvedExportFilenameTemplate: String {
        Self.normalizedFilenameTemplate(exportFilenameTemplate, fallback: Self.defaultExportFilenameTemplate)
    }

    var resolvedAutoSaveExportFormat: ExportFormat {
        autoSaveExportFormat ?? .csv
    }

    var resolvedAutoSaveExportSections: ExportSectionSelection {
        autoSaveExportSections ?? Self.defaultAutoSaveSections
    }

    var resolvedAutoSaveRelativeDateRange: RelativeDateRange {
        autoSaveRelativeDateRange ?? .today
    }

    var resolvedAutoSaveFilenameTemplate: String {
        Self.normalizedFilenameTemplate(autoSaveFilenameTemplate, fallback: Self.defaultAutoSaveFilenameTemplate)
    }

    static func normalizedFilenameTemplate(_ template: String?, fallback: String) -> String {
        let trimmed = (template ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let source = trimmed.isEmpty ? fallback : trimmed
        let invalidScalars = CharacterSet(charactersIn: "/\\:")
            .union(.controlCharacters)
        let sanitizedScalars = source.unicodeScalars.map { scalar in
            invalidScalars.contains(scalar) ? "-" : String(scalar)
        }
        let sanitized = sanitizedScalars
            .joined()
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        guard !sanitized.isEmpty else { return fallback }
        return String(sanitized.prefix(120))
    }

    var resolvedDeliveryDestination: ExportDeliveryDestination {
        deliveryDestination ?? .localFolder(path: defaultExportDirectoryPath)
    }

    var rememberedExternalAPIDestination: ExternalAPIExportDestination? {
        resolvedDeliveryDestination.externalAPI ?? externalAPIDestination
    }

    mutating func setDeliveryDestination(_ destination: ExportDeliveryDestination) {
        deliveryDestination = destination
        switch destination {
        case .localFolder(let path):
            defaultExportDirectoryPath = path
        case .externalAPI(let apiDestination):
            externalAPIDestination = apiDestination
        }
        save()
    }

    var isFormattedAutoSaveExplicitlyEnabled: Bool {
        autoSaveFormattedExportEnabled == true
    }

    var hasMeaningfulFormattedAutoSaveConfiguration: Bool {
        guard isFormattedAutoSaveExplicitlyEnabled,
              autoSaveExportFormat != nil,
              let autoSaveExportSections, !autoSaveExportSections.isEmpty,
              autoSaveRelativeDateRange != nil else {
            return false
        }
        return true
    }

    mutating func setAutoSaveExport(
        format: ExportFormat,
        sections: ExportSectionSelection,
        relativeDateRange: RelativeDateRange,
        enableFormattedExport: Bool = true
    ) {
        autoSaveExportFormat = format
        autoSaveExportSections = sections
        autoSaveRelativeDateRange = relativeDateRange
        if autoSaveFilenameTemplate == nil || resolvedAutoSaveFilenameTemplate.isEmpty {
            autoSaveFilenameTemplate = Self.defaultAutoSaveFilenameTemplate
        }
        autoSaveFormattedExportEnabled = enableFormattedExport
        save()
    }

    mutating func setExportFilenameTemplate(_ template: String) {
        exportFilenameTemplate = Self.normalizedFilenameTemplate(template, fallback: Self.defaultExportFilenameTemplate)
        save()
    }

    mutating func setAutoSaveFilenameTemplate(_ template: String) {
        autoSaveFilenameTemplate = Self.normalizedFilenameTemplate(template, fallback: Self.defaultAutoSaveFilenameTemplate)
        save()
    }

    /// Resolve the saved default export directory to a URL.
    func resolveDefaultExportDirectory() -> URL? {
        guard let path = defaultExportDirectoryPath else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Save a user-chosen export directory path.
    mutating func setDefaultExportDirectory(_ url: URL?) {
        defaultExportDirectoryPath = url?.path
        deliveryDestination = .localFolder(path: url?.path)
        save()
    }

    /// Get field selection for a specific scope, with defaults
    func fieldSelection(for scope: NavigationDestination) -> ExportFieldSelection {
        if let selection = fieldSelections[scope.rawValue] {
            return selection
        }
        // Return default (all fields selected)
        return ExportFieldSelection.defaultSelection(for: availableFields(for: scope))
    }
    
    /// Update field selection for a specific scope
    mutating func setFieldSelection(_ selection: ExportFieldSelection, for scope: NavigationDestination) {
        fieldSelections[scope.rawValue] = selection
    }
    
    /// Get available fields for a given scope
    func availableFields(for scope: NavigationDestination) -> [ExportField] {
        switch scope {
        case .details:
            return ExportField.rawSessionFields
        case .projects:
            return ExportField.appFields + ExportField.categoryFields
        case .review:
            return ExportField.trendFields + ExportField.appFields
        case .overview:
            return ExportField.overviewFields + ExportField.trendFields
        case .reports:
            return ExportField.trendFields + ExportField.appFields
        case .input:
            return ExportField.inputWordFields
                + ExportField.inputKeyFields
                + ExportField.inputCursorHeatmapFields
                + ExportField.inputIntensityFields
                + ExportField.inputRawKeystrokeFields
                + ExportField.inputRawMouseFields
        case .webHistory, .herdr, .rules, .blocking, .settings, .export:
            return []
        }
    }
}

// MARK: - Export Presets

/// The type of date range to use in a preset
enum PresetDateRangeType: String, Codable, CaseIterable, Identifiable {
    case relative
    case absolute
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .relative: return String(localized: "Relative")
        case .absolute: return String(localized: "Fixed Dates")
        }
    }
}

/// Relative date range options
enum RelativeDateRange: String, Codable, CaseIterable, Identifiable {
    case today
    case yesterday
    case last7Days
    case last30Days
    case thisWeek
    case lastWeek
    case thisMonth
    case lastMonth
    case thisYear
    
    var id: String { rawValue }
    
    var displayName: String {
        switch self {
        case .today: return String(localized: "Today")
        case .yesterday: return String(localized: "Yesterday")
        case .last7Days: return String(localized: "Last 7 Days")
        case .last30Days: return String(localized: "Last 30 Days")
        case .thisWeek: return String(localized: "This Week")
        case .lastWeek: return String(localized: "Last Week")
        case .thisMonth: return String(localized: "This Month")
        case .lastMonth: return String(localized: "Last Month")
        case .thisYear: return String(localized: "This Year")
        }
    }
    
    var automationLookbackDays: Int {
        switch self {
        case .today, .yesterday:
            return 1
        case .last7Days, .thisWeek, .lastWeek:
            return 7
        case .last30Days, .thisMonth, .lastMonth, .thisYear:
            return 30
        }
    }

    func dateRange(from date: Date = Date()) -> (start: Date, end: Date) {
        let calendar = Calendar.current
        let now = date
        
        switch self {
        case .today:
            return (calendar.startOfDay(for: now), now)
        case .yesterday:
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
            return (calendar.startOfDay(for: yesterday), calendar.startOfDay(for: now))
        case .last7Days:
            let start = calendar.date(byAdding: .day, value: -7, to: now)!
            return (calendar.startOfDay(for: start), now)
        case .last30Days:
            let start = calendar.date(byAdding: .day, value: -30, to: now)!
            return (calendar.startOfDay(for: start), now)
        case .thisWeek:
            let weekInterval = calendar.dateInterval(of: .weekOfYear, for: now)!
            return (weekInterval.start, now)
        case .lastWeek:
            let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: now)!
            let weekInterval = calendar.dateInterval(of: .weekOfYear, for: lastWeek)!
            return (weekInterval.start, weekInterval.end)
        case .thisMonth:
            let monthInterval = calendar.dateInterval(of: .month, for: now)!
            return (monthInterval.start, now)
        case .lastMonth:
            let lastMonth = calendar.date(byAdding: .month, value: -1, to: now)!
            let monthInterval = calendar.dateInterval(of: .month, for: lastMonth)!
            return (monthInterval.start, monthInterval.end)
        case .thisYear:
            let yearInterval = calendar.dateInterval(of: .year, for: now)!
            return (yearInterval.start, now)
        }
    }
}

/// A saved export configuration that can be reused
struct ExportPreset: Identifiable, Codable {
    var id: UUID
    var name: String
    var createdAt: Date
    var modifiedAt: Date
    
    // Export configuration
    var format: ExportFormat
    var sections: ExportSectionSelection
    var settings: ExportSettings
    
    // Date range configuration
    var dateRangeType: PresetDateRangeType
    var relativeDateRange: RelativeDateRange?
    var absoluteStartDate: Date?
    var absoluteEndDate: Date?
    
    // Metadata
    var isBuiltIn: Bool
    var description: String?
    
    init(
        id: UUID = UUID(),
        name: String,
        format: ExportFormat = .csv,
        sections: ExportSectionSelection = .allExceptRaw,
        settings: ExportSettings = ExportSettings(),
        dateRangeType: PresetDateRangeType = .relative,
        relativeDateRange: RelativeDateRange? = .last7Days,
        absoluteStartDate: Date? = nil,
        absoluteEndDate: Date? = nil,
        isBuiltIn: Bool = false,
        description: String? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = Date()
        self.modifiedAt = Date()
        self.format = format
        self.sections = sections
        self.settings = settings
        self.dateRangeType = dateRangeType
        self.relativeDateRange = relativeDateRange
        self.absoluteStartDate = absoluteStartDate
        self.absoluteEndDate = absoluteEndDate
        self.isBuiltIn = isBuiltIn
        self.description = description
    }
    
    /// Get the resolved date range for this preset
    func resolvedDateRange() -> (start: Date, end: Date) {
        switch dateRangeType {
        case .relative:
            if let relative = relativeDateRange {
                return relative.dateRange()
            }
            return RelativeDateRange.last7Days.dateRange()
        case .absolute:
            let start = absoluteStartDate ?? Calendar.current.date(byAdding: .day, value: -7, to: Date())!
            let end = absoluteEndDate ?? Date()
            return (start, end)
        }
    }
    
    // Built-in presets
    static let fullDataDump = ExportPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Full Data Dump",
        format: .json,
        sections: .full,
        dateRangeType: .relative,
        relativeDateRange: .last30Days,
        isBuiltIn: true,
        description: "All sections with all data in JSON format"
    )
    
    static let weeklySummary = ExportPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        name: "Weekly Summary",
        format: .markdown,
        sections: .quickSummary,
        dateRangeType: .relative,
        relativeDateRange: .thisWeek,
        isBuiltIn: true,
        description: "Summary, top apps, and trends for this week"
    )
    
    static let rawSessionsExport = ExportPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
        name: "Raw Sessions",
        format: .csv,
        sections: ExportSectionSelection(sections: [.rawSessions]),
        dateRangeType: .relative,
        relativeDateRange: .last7Days,
        isBuiltIn: true,
        description: "Individual session records in CSV format"
    )
    
    static let analyticsReport = ExportPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
        name: "Analytics Report",
        format: .json,
        sections: .analyticsOnly,
        dateRangeType: .relative,
        relativeDateRange: .last30Days,
        isBuiltIn: true,
        description: "Context switches, transitions, and patterns"
    )
    
    static let markdownExport = ExportPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!,
        name: "Markdown Report",
        format: .markdown,
        sections: .quickSummary,
        dateRangeType: .relative,
        relativeDateRange: .last7Days,
        isBuiltIn: true,
        description: "Clean markdown for notes and documentation"
    )
    
    static let obsidianExport = ExportPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!,
        name: "Obsidian Vault",
        format: .obsidian,
        sections: .withAnalytics,
        dateRangeType: .relative,
        relativeDateRange: .last7Days,
        isBuiltIn: true,
        description: "Full export with frontmatter and wiki links"
    )
    
    static let webBrowsingExport = ExportPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000007")!,
        name: "Web Browsing History",
        format: .csv,
        sections: .webBrowsingOnly,
        dateRangeType: .relative,
        relativeDateRange: .last7Days,
        isBuiltIn: true,
        description: "Browser history visits and top domains"
    )
    
    static let builtInPresets: [ExportPreset] = [
        .fullDataDump,
        .weeklySummary,
        .rawSessionsExport,
        .analyticsReport,
        .markdownExport,
        .obsidianExport,
        .webBrowsingExport
    ]
}

/// Manages preset storage and retrieval
@MainActor
@Observable
final class ExportPresetStore {
    private(set) var presets: [ExportPreset] = []
    private let storageURL: URL
    
    init() {
        // Get Application Support directory
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let timeMdDir = appSupport.appendingPathComponent("time.md", isDirectory: true)
        
        // Create directory if needed
        try? FileManager.default.createDirectory(at: timeMdDir, withIntermediateDirectories: true)
        
        storageURL = timeMdDir.appendingPathComponent("export-presets.json")
        
        loadPresets()
    }
    
    /// All presets including built-ins
    var allPresets: [ExportPreset] {
        ExportPreset.builtInPresets + presets
    }
    
    /// User-created presets only
    var userPresets: [ExportPreset] {
        presets
    }
    
    func addPreset(_ preset: ExportPreset) {
        var newPreset = preset
        newPreset.modifiedAt = Date()
        presets.append(newPreset)
        savePresets()
    }
    
    func updatePreset(_ preset: ExportPreset) {
        guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        var updated = preset
        updated.modifiedAt = Date()
        presets[index] = updated
        savePresets()
    }
    
    func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        savePresets()
    }
    
    func duplicatePreset(_ preset: ExportPreset) -> ExportPreset {
        var duplicate = preset
        duplicate.id = UUID()
        duplicate.name = "\(preset.name) Copy"
        duplicate.isBuiltIn = false
        duplicate.createdAt = Date()
        duplicate.modifiedAt = Date()
        
        presets.append(duplicate)
        savePresets()
        
        return duplicate
    }
    
    private func loadPresets() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        
        do {
            let data = try Data(contentsOf: storageURL)
            presets = try JSONDecoder().decode([ExportPreset].self, from: data)
        } catch {
            print("Failed to load presets: \(error)")
        }
    }
    
    private func savePresets() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(presets)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            print("Failed to save presets: \(error)")
        }
    }
}

// MARK: - Export Schedules

/// How often a scheduled export runs
enum ScheduleFrequency: String, Codable, CaseIterable, Identifiable {
    case daily
    case weekly
    case monthly
    
    var id: String { rawValue }

    var automationFrequency: AutomationScheduleFrequency? {
        switch self {
        case .daily:
            return .daily
        case .weekly:
            return .weekly
        case .monthly:
            // ExportAutomationKit currently owns daily/weekly primitives; time.md
            // keeps monthly trigger math app-local.
            return nil
        }
    }
    
    var displayName: String {
        switch self {
        case .daily: return String(localized: "Daily")
        case .weekly: return String(localized: "Weekly")
        case .monthly: return String(localized: "Monthly")
        }
    }
}

/// A scheduled export configuration. The app supports a single active schedule.
struct ExportSchedule: Codable {
    // Trigger
    var frequency: ScheduleFrequency
    var hour: Int  // 0-23
    var minute: Int  // 0-59
    var dayOfWeek: Int?  // 1-7 for weekly (1=Sun)
    var dayOfMonth: Int?  // 1-31 for monthly

    // What to export
    var format: ExportFormat
    var sections: ExportSectionSelection
    var relativeDateRange: RelativeDateRange

    // Where to write. Nil means the default ~/Downloads/time.md Exports directory.
    // Retained for backward compatibility with schedules saved before deliveryDestination existed.
    var outputPath: String?

    // Manual/scheduled export delivery target. Nil falls back to outputPath/local folder.
    var deliveryDestination: ExportDeliveryDestination?

    // State
    var isEnabled: Bool
    var lastRunAt: Date?
    var lastRunSuccess: Bool?
    var lastRunError: String?

    init(
        frequency: ScheduleFrequency = .daily,
        hour: Int = 8,
        minute: Int = 0,
        dayOfWeek: Int? = nil,
        dayOfMonth: Int? = nil,
        format: ExportFormat = .csv,
        sections: ExportSectionSelection = ExportSectionSelection(sections: [.summary, .apps, .categories, .trends]),
        relativeDateRange: RelativeDateRange = .yesterday,
        outputPath: String? = nil,
        deliveryDestination: ExportDeliveryDestination? = nil,
        isEnabled: Bool = true
    ) {
        self.frequency = frequency
        self.hour = hour
        self.minute = minute
        self.dayOfWeek = dayOfWeek
        self.dayOfMonth = dayOfMonth
        self.format = format
        self.sections = sections
        self.relativeDateRange = relativeDateRange
        self.outputPath = outputPath
        self.deliveryDestination = deliveryDestination ?? outputPath.map { .localFolder(path: $0) }
        self.isEnabled = isEnabled
    }

    static var defaultOutputPath: String {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        return downloads.appendingPathComponent("time.md Exports", isDirectory: true).path
    }

    var resolvedDeliveryDestination: ExportDeliveryDestination {
        deliveryDestination ?? .localFolder(path: outputPath)
    }

    /// Display path for UI; resolves to default if no custom directory is saved.
    var displayPath: String {
        switch resolvedDeliveryDestination {
        case .localFolder(let path):
            return path ?? Self.defaultOutputPath
        case .externalAPI(let destination):
            return destination.displayEndpoint
        }
    }

    /// Human-readable schedule description
    var scheduleDescription: String {
        let displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour)
        let timeStr = String(format: "%d:%02d", displayHour, minute)
        let ampm = hour >= 12 ? "PM" : "AM"

        switch frequency {
        case .daily:
            return "Daily at \(timeStr) \(ampm)"
        case .weekly:
            let days = ["", "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
            let day = dayOfWeek.flatMap { $0 >= 1 && $0 <= 7 ? days[$0] : nil } ?? "Sunday"
            return "Every \(day) at \(timeStr) \(ampm)"
        case .monthly:
            let ordinal = dayOfMonth.map { "\($0)\(Self.ordinalSuffix($0))" } ?? "1st"
            return "Monthly on the \(ordinal) at \(timeStr) \(ampm)"
        }
    }

    private static func ordinalSuffix(_ n: Int) -> String {
        let ones = n % 10
        let tens = (n / 10) % 10
        if tens == 1 { return "th" }
        switch ones {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
    }

    /// Generic ExportAutomationKit schedule snapshot for domain-free automation math.
    /// Existing time.md settings (sections, format, destination, relative range)
    /// remain app-owned and are not stored in ExportAutomationKit.
    var automationSchedule: AutomationSchedule? {
        guard let automationFrequency = frequency.automationFrequency else { return nil }
        return AutomationSchedule(
            isEnabled: isEnabled,
            frequency: automationFrequency,
            preferredHour: hour,
            preferredMinute: minute,
            weekday: dayOfWeek.map(Self.isoWeekday(fromCalendarWeekday:)) ?? 1,
            lookbackDays: relativeDateRange.automationLookbackDays,
            timeZoneIdentifier: TimeZone.current.identifier,
            lastExportDate: lastRunAt
        )
    }

    /// The most-recent moment at or before `date` when this schedule should have fired.
    /// Used by the runner to detect missed runs.
    func mostRecentFireDate(at date: Date = Date(), calendar: Calendar = .current) -> Date? {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        components.second = 0

        switch frequency {
        case .daily:
            if let automationSchedule {
                return AutomationScheduleDateMath.latestScheduledOccurrenceDate(
                    schedule: automationSchedule,
                    now: date,
                    calendar: calendar
                )
            }
            guard let todayFire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date) else {
                return nil
            }
            if todayFire <= date { return todayFire }
            return calendar.date(byAdding: .day, value: -1, to: todayFire)

        case .weekly:
            components.weekday = dayOfWeek ?? 1
            return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime, direction: .backward)

        case .monthly:
            components.day = dayOfMonth ?? 1
            return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime, direction: .backward)
        }
    }

    /// Calculate next run date from the current date
    func nextRunDate(from date: Date = Date(), calendar: Calendar = .current) -> Date? {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        components.second = 0

        switch frequency {
        case .daily:
            if let automationSchedule {
                return AutomationScheduleDateMath.calculateNextRunDate(
                    schedule: automationSchedule,
                    now: date,
                    calendar: calendar
                )
            }
            if let today = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date),
               today > date {
                return today
            }
            return calendar.date(byAdding: .day, value: 1, to: calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!)

        case .weekly:
            components.weekday = dayOfWeek ?? 1
            return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)

        case .monthly:
            components.day = dayOfMonth ?? 1
            return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
        }
    }

    private nonisolated static func isoWeekday(fromCalendarWeekday weekday: Int) -> Int {
        // Calendar weekday uses 1 = Sunday. AutomationSchedule stores ISO style
        // 1 = Monday ... 7 = Sunday for remote/generic schedule payloads.
        weekday == 1 ? 7 : max(1, min(7, weekday - 1))
    }

    /// Whether the schedule is due to run, given the last run date.
    func isDue(at date: Date = Date(), lastRun: Date? = nil) -> Bool {
        guard isEnabled, let fire = mostRecentFireDate(at: date) else { return false }
        guard let lastRun else { return true }
        return lastRun < fire
    }
}

/// Persists the user's single export schedule.
@MainActor
@Observable
final class ExportScheduleStore {
    private(set) var schedule: ExportSchedule?
    private let storageURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let timeMdDir = appSupport.appendingPathComponent("time.md", isDirectory: true)
        try? FileManager.default.createDirectory(at: timeMdDir, withIntermediateDirectories: true)
        storageURL = timeMdDir.appendingPathComponent("export-schedule.json")
        loadSchedule()
    }

    func save(_ schedule: ExportSchedule) {
        self.schedule = schedule
        persist()
    }

    func clear() {
        schedule = nil
        try? FileManager.default.removeItem(at: storageURL)
    }

    func setEnabled(_ enabled: Bool) {
        guard var current = schedule else { return }
        current.isEnabled = enabled
        save(current)
    }

    func recordRun(success: Bool, error: String? = nil) {
        guard var current = schedule else { return }
        current.lastRunAt = Date()
        current.lastRunSuccess = success
        current.lastRunError = error
        save(current)
    }

    private func loadSchedule() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            schedule = try JSONDecoder().decode(ExportSchedule.self, from: data)
        } catch {
            print("Failed to load schedule: \(error)")
        }
    }

    private func persist() {
        guard let schedule else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(schedule)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            print("Failed to save schedule: \(error)")
        }
    }
}
