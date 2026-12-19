import SwiftUI

// MARK: - Theme Presets

/// User-selectable color themes for the app UI.
/// BrutalTheme remains the public namespace used throughout the app, while this
/// preset model supplies the semantic color tokens behind it.
enum ThemePreset: String, CaseIterable, Identifiable {
    static let storageKey = "uiThemePreset"

    case timeMd = "time-md"
    case monochrome
    case warmConsole = "warm-console"
    case graphiteViolet = "graphite-violet"
    case system = "system"
    case editorDark = "editor-dark"
    case midnight = "midnight"
    case daybreak = "daybreak"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .timeMd: return "time.md"
        case .monochrome: return "Monochrome"
        case .warmConsole: return "Warm Console"
        case .graphiteViolet: return "Graphite Violet"
        case .system: return "System"
        case .editorDark: return "Editor Dark"
        case .midnight: return "Midnight"
        case .daybreak: return "Daybreak"
        }
    }

    var summary: String {
        switch self {
        case .timeMd: return "The original Geist-inspired blue system."
        case .monochrome: return "Strict black, white, and graphite neutrals."
        case .warmConsole: return "Warm industrial panels with red-orange controls."
        case .graphiteViolet: return "Charcoal notes-app surfaces with violet highlights."
        case .system: return "Polished platform grays with blue emphasis."
        case .editorDark: return "Dark code-editor chrome with blue focus."
        case .midnight: return "Deep navy nighttime palette with cyan focus."
        case .daybreak: return "Soft daylight palette with blue-gray contrast."
        }
    }

    var systemImage: String {
        switch self {
        case .timeMd: return "sparkles"
        case .monochrome: return "circle.lefthalf.filled"
        case .warmConsole: return "dial.low.fill"
        case .graphiteViolet: return "diamond.fill"
        case .system: return "macwindow"
        case .editorDark: return "chevron.left.forwardslash.chevron.right"
        case .midnight: return "moon.stars.fill"
        case .daybreak: return "sun.max.fill"
        }
    }

    /// Opinionated presets force the matching app appearance so their palette
    /// looks intentional. Neutral presets continue following the system.
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .warmConsole, .daybreak:
            return .light
        case .graphiteViolet, .editorDark, .midnight:
            return .dark
        case .timeMd, .monochrome, .system:
            return nil
        }
    }

    static var current: ThemePreset {
        let rawValue = UserDefaults.standard.string(forKey: storageKey) ?? ThemePreset.timeMd.rawValue
        return ThemePreset.storedValue(rawValue)
    }

    static func storedValue(_ rawValue: String) -> ThemePreset {
        switch rawValue {
        case "teenage-engineering": return .warmConsole
        case "obsidian": return .graphiteViolet
        case "apple": return .system
        case "vscode": return .editorDark
        case "night-owl": return .midnight
        case "day-owl": return .daybreak
        default: return ThemePreset(rawValue: rawValue) ?? .timeMd
        }
    }
}

private struct ThemeColorPair {
    let light: String
    let dark: String
}

private struct ThemePalette {
    let background: ThemeColorPair
    let surface: ThemeColorPair
    let surfaceAlt: ThemeColorPair
    let neutralSurface: ThemeColorPair
    let border: ThemeColorPair
    let borderStrong: ThemeColorPair
    let accent: ThemeColorPair
    let accentHover: ThemeColorPair
    let accentMuted: ThemeColorPair
    let textPrimary: ThemeColorPair
    let textSecondary: ThemeColorPair
    let textTertiary: ThemeColorPair
    let disabledText: ThemeColorPair
    let activeButtonText: ThemeColorPair
    let danger: ThemeColorPair
    let dangerMuted: ThemeColorPair
    let warning: ThemeColorPair
    let warningMuted: ThemeColorPair
    let positive: ThemeColorPair
    let neutralSignal: ThemeColorPair
    let intensities: [ThemeColorPair]
    let appColors: [ThemeColorPair]
    let appColorOther: ThemeColorPair
    let heatmapGradient: [ThemeColorPair]

    static func pair(_ light: String, _ dark: String) -> ThemeColorPair {
        ThemeColorPair(light: light, dark: dark)
    }
}

private extension ThemePalette {
    static let timeMd = ThemePalette(
        background: pair("#ffffff", "#000000"),
        surface: pair("#ffffff", "#000000"),
        surfaceAlt: pair("#fafafa", "#1a1a1a"),
        neutralSurface: pair("#f2f2f2", "#1a1a1a"),
        border: pair("#00000014", "#ffffff24"),
        borderStrong: pair("#00000036", "#ffffff3d"),
        accent: pair("#006bff", "#006efe"),
        accentHover: pair("#0059ec", "#005be7"),
        accentMuted: pair("#e9f4ff", "#06193a"),
        textPrimary: pair("#171717", "#ededed"),
        textSecondary: pair("#4d4d4d", "#a0a0a0"),
        textTertiary: pair("#8f8f8f", "#8f8f8f"),
        disabledText: pair("#8f8f8f", "#878787"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#ea001d", "#e2162a"),
        dangerMuted: pair("#ffe8ea", "#330a11"),
        warning: pair("#ff9300", "#ff9300"),
        warningMuted: pair("#fff4cf", "#2a1700"),
        positive: pair("#28a948", "#00ac3a"),
        neutralSignal: pair("#7d7d7d", "#7d7d7d"),
        intensities: [
            pair("#f0f7ff", "#06193a"),
            pair("#dfefff", "#002f62"),
            pair("#94ccff", "#00418b"),
            pair("#48aeff", "#0090ff"),
            pair("#006bff", "#006efe")
        ],
        appColors: [
            pair("#006bff", "#47a8ff"), pair("#28a948", "#00ca50"),
            pair("#00ac96", "#00cfb7"), pair("#ffae00", "#ffae00"),
            pair("#a000f8", "#c472fb"), pair("#f22782", "#ff4d8d"),
            pair("#fc0035", "#ff565f"), pair("#0059ec", "#0090ff"),
            pair("#279141", "#009432"), pair("#00927f", "#00927f"),
            pair("#aa4d00", "#ed9a00"), pair("#8500d1", "#9440d5")
        ],
        appColorOther: pair("#a8a8a8", "#878787"),
        heatmapGradient: [
            pair("#f2f2f2", "#1a1a1a"), pair("#e9f4ff", "#022248"),
            pair("#cae7ff", "#003674"), pair("#94ccff", "#00418b"),
            pair("#48aeff", "#0090ff"), pair("#006bff", "#006efe"),
            pair("#002359", "#eaf6ff")
        ]
    )

    static let monochrome = ThemePalette(
        background: pair("#ffffff", "#050505"),
        surface: pair("#ffffff", "#0b0b0b"),
        surfaceAlt: pair("#f6f6f6", "#151515"),
        neutralSurface: pair("#eeeeee", "#1f1f1f"),
        border: pair("#00000018", "#ffffff1f"),
        borderStrong: pair("#00000044", "#ffffff45"),
        accent: pair("#111111", "#5f5f5f"),
        accentHover: pair("#333333", "#777777"),
        accentMuted: pair("#ededed", "#222222"),
        textPrimary: pair("#111111", "#f2f2f2"),
        textSecondary: pair("#444444", "#b8b8b8"),
        textTertiary: pair("#777777", "#838383"),
        disabledText: pair("#999999", "#777777"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#5f0000", "#ff6b6b"),
        dangerMuted: pair("#f3e3e3", "#2b1515"),
        warning: pair("#686000", "#d7cd7b"),
        warningMuted: pair("#f2eed2", "#282511"),
        positive: pair("#176a2f", "#86d49a"),
        neutralSignal: pair("#6d6d6d", "#999999"),
        intensities: [
            pair("#f2f2f2", "#1a1a1a"), pair("#dedede", "#333333"),
            pair("#b8b8b8", "#5b5b5b"), pair("#737373", "#9a9a9a"),
            pair("#111111", "#f5f5f5")
        ],
        appColors: [
            pair("#111111", "#f5f5f5"), pair("#3a3a3a", "#d8d8d8"),
            pair("#5a5a5a", "#bfbfbf"), pair("#777777", "#a8a8a8"),
            pair("#2a2a2a", "#e7e7e7"), pair("#4b4b4b", "#cfcfcf"),
            pair("#666666", "#b5b5b5"), pair("#858585", "#969696"),
            pair("#242424", "#eeeeee"), pair("#545454", "#c5c5c5"),
            pair("#707070", "#adadad"), pair("#999999", "#7c7c7c")
        ],
        appColorOther: pair("#a0a0a0", "#7d7d7d"),
        heatmapGradient: [
            pair("#f2f2f2", "#161616"), pair("#e0e0e0", "#2c2c2c"),
            pair("#c7c7c7", "#484848"), pair("#9e9e9e", "#6b6b6b"),
            pair("#747474", "#9b9b9b"), pair("#454545", "#c7c7c7"),
            pair("#111111", "#f5f5f5")
        ]
    )

    static let warmConsole = ThemePalette(
        background: pair("#f3f0e7", "#f3f0e7"),
        surface: pair("#fbf8ef", "#fbf8ef"),
        surfaceAlt: pair("#ebe5d6", "#ebe5d6"),
        neutralSurface: pair("#e4dcc8", "#e4dcc8"),
        border: pair("#1414142e", "#1414142e"),
        borderStrong: pair("#14141466", "#14141466"),
        accent: pair("#e64218", "#e64218"),
        accentHover: pair("#bf3311", "#bf3311"),
        accentMuted: pair("#ffe0d2", "#ffe0d2"),
        textPrimary: pair("#171410", "#171410"),
        textSecondary: pair("#4d473e", "#4d473e"),
        textTertiary: pair("#7f7768", "#7f7768"),
        disabledText: pair("#9a9282", "#9a9282"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#d21d00", "#d21d00"),
        dangerMuted: pair("#ffd7ce", "#ffd7ce"),
        warning: pair("#f0a000", "#f0a000"),
        warningMuted: pair("#fff0bd", "#fff0bd"),
        positive: pair("#1f8d50", "#1f8d50"),
        neutralSignal: pair("#706a5e", "#706a5e"),
        intensities: [
            pair("#ece5d1", "#ece5d1"), pair("#ffe0d2", "#ffe0d2"),
            pair("#ffb199", "#ffb199"), pair("#f47643", "#f47643"),
            pair("#e64218", "#e64218")
        ],
        appColors: [
            pair("#e64218", "#e64218"), pair("#f0a000", "#f0a000"),
            pair("#1f8d50", "#1f8d50"), pair("#007f8f", "#007f8f"),
            pair("#2359a3", "#2359a3"), pair("#8d3f7f", "#8d3f7f"),
            pair("#151515", "#151515"), pair("#b86100", "#b86100"),
            pair("#62805f", "#62805f"), pair("#5b6f8f", "#5b6f8f"),
            pair("#a33b24", "#a33b24"), pair("#77705f", "#77705f")
        ],
        appColorOther: pair("#9a9282", "#9a9282"),
        heatmapGradient: [
            pair("#ebe5d6", "#ebe5d6"), pair("#fff0bd", "#fff0bd"),
            pair("#ffd17d", "#ffd17d"), pair("#ffab55", "#ffab55"),
            pair("#f47643", "#f47643"), pair("#e64218", "#e64218"),
            pair("#5c1b0c", "#5c1b0c")
        ]
    )

    static let graphiteViolet = ThemePalette(
        background: pair("#19191f", "#19191f"),
        surface: pair("#202027", "#202027"),
        surfaceAlt: pair("#262631", "#262631"),
        neutralSurface: pair("#2d2d39", "#2d2d39"),
        border: pair("#ffffff1c", "#ffffff1c"),
        borderStrong: pair("#ffffff38", "#ffffff38"),
        accent: pair("#8f6df6", "#8f6df6"),
        accentHover: pair("#a98cff", "#a98cff"),
        accentMuted: pair("#2f234f", "#2f234f"),
        textPrimary: pair("#e8e3f0", "#e8e3f0"),
        textSecondary: pair("#b9b0c7", "#b9b0c7"),
        textTertiary: pair("#8f879b", "#8f879b"),
        disabledText: pair("#766f80", "#766f80"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#ff5f78", "#ff5f78"),
        dangerMuted: pair("#3e1822", "#3e1822"),
        warning: pair("#d9a441", "#d9a441"),
        warningMuted: pair("#38290f", "#38290f"),
        positive: pair("#74c48f", "#74c48f"),
        neutralSignal: pair("#8f879b", "#8f879b"),
        intensities: [
            pair("#282633", "#282633"), pair("#33274b", "#33274b"),
            pair("#49336e", "#49336e"), pair("#684aa0", "#684aa0"),
            pair("#8f6df6", "#8f6df6")
        ],
        appColors: [
            pair("#8f6df6", "#8f6df6"), pair("#5eb6f7", "#5eb6f7"),
            pair("#74c48f", "#74c48f"), pair("#d9a441", "#d9a441"),
            pair("#ff7ac6", "#ff7ac6"), pair("#ff5f78", "#ff5f78"),
            pair("#55d6be", "#55d6be"), pair("#c49bff", "#c49bff"),
            pair("#7aa2f7", "#7aa2f7"), pair("#9ece6a", "#9ece6a"),
            pair("#e0af68", "#e0af68"), pair("#bb9af7", "#bb9af7")
        ],
        appColorOther: pair("#827a8e", "#827a8e"),
        heatmapGradient: [
            pair("#252530", "#252530"), pair("#2f234f", "#2f234f"),
            pair("#3d2d66", "#3d2d66"), pair("#553b8f", "#553b8f"),
            pair("#7450c5", "#7450c5"), pair("#8f6df6", "#8f6df6"),
            pair("#e8e3f0", "#e8e3f0")
        ]
    )

    static let system = ThemePalette(
        background: pair("#f5f5f7", "#1c1c1e"),
        surface: pair("#ffffff", "#2c2c2e"),
        surfaceAlt: pair("#f2f2f7", "#3a3a3c"),
        neutralSurface: pair("#e9e9ee", "#3a3a3c"),
        border: pair("#00000016", "#ffffff22"),
        borderStrong: pair("#00000030", "#ffffff3a"),
        accent: pair("#007aff", "#0a84ff"),
        accentHover: pair("#0067d8", "#409cff"),
        accentMuted: pair("#e5f1ff", "#0b2945"),
        textPrimary: pair("#1d1d1f", "#f5f5f7"),
        textSecondary: pair("#515154", "#c7c7cc"),
        textTertiary: pair("#86868b", "#8e8e93"),
        disabledText: pair("#a1a1a6", "#6e6e73"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#ff3b30", "#ff453a"),
        dangerMuted: pair("#ffe5e3", "#3b1412"),
        warning: pair("#ff9500", "#ff9f0a"),
        warningMuted: pair("#fff1d6", "#392400"),
        positive: pair("#34c759", "#30d158"),
        neutralSignal: pair("#8e8e93", "#8e8e93"),
        intensities: [
            pair("#eaf4ff", "#0b2945"), pair("#d7ebff", "#123d66"),
            pair("#94caff", "#185a91"), pair("#4aa3ff", "#0a84ff"),
            pair("#007aff", "#409cff")
        ],
        appColors: [
            pair("#007aff", "#0a84ff"), pair("#34c759", "#30d158"),
            pair("#5ac8fa", "#64d2ff"), pair("#ff9500", "#ff9f0a"),
            pair("#af52de", "#bf5af2"), pair("#ff2d55", "#ff375f"),
            pair("#ff3b30", "#ff453a"), pair("#5856d6", "#5e5ce6"),
            pair("#00c7be", "#66d4cf"), pair("#ffcc00", "#ffd60a"),
            pair("#a2845e", "#ac8e68"), pair("#8e8e93", "#8e8e93")
        ],
        appColorOther: pair("#a1a1a6", "#6e6e73"),
        heatmapGradient: [
            pair("#e9e9ee", "#2c2c2e"), pair("#e5f1ff", "#0b2945"),
            pair("#c9e4ff", "#123d66"), pair("#94caff", "#185a91"),
            pair("#4aa3ff", "#0a84ff"), pair("#007aff", "#409cff"),
            pair("#003e83", "#d8ecff")
        ]
    )

    static let editorDark = ThemePalette(
        background: pair("#1e1e1e", "#1e1e1e"),
        surface: pair("#252526", "#252526"),
        surfaceAlt: pair("#2d2d30", "#2d2d30"),
        neutralSurface: pair("#333333", "#333333"),
        border: pair("#ffffff18", "#ffffff18"),
        borderStrong: pair("#ffffff33", "#ffffff33"),
        accent: pair("#007acc", "#007acc"),
        accentHover: pair("#0e8fe3", "#0e8fe3"),
        accentMuted: pair("#0d2f4f", "#0d2f4f"),
        textPrimary: pair("#d4d4d4", "#d4d4d4"),
        textSecondary: pair("#b5b5b5", "#b5b5b5"),
        textTertiary: pair("#858585", "#858585"),
        disabledText: pair("#6a6a6a", "#6a6a6a"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#f14c4c", "#f14c4c"),
        dangerMuted: pair("#3a1616", "#3a1616"),
        warning: pair("#cca700", "#cca700"),
        warningMuted: pair("#332a00", "#332a00"),
        positive: pair("#89d185", "#89d185"),
        neutralSignal: pair("#858585", "#858585"),
        intensities: [
            pair("#263238", "#263238"), pair("#123f5a", "#123f5a"),
            pair("#0e5f8f", "#0e5f8f"), pair("#007acc", "#007acc"),
            pair("#4fc1ff", "#4fc1ff")
        ],
        appColors: [
            pair("#4fc1ff", "#4fc1ff"), pair("#89d185", "#89d185"),
            pair("#4ec9b0", "#4ec9b0"), pair("#dcdcaa", "#dcdcaa"),
            pair("#c586c0", "#c586c0"), pair("#ce9178", "#ce9178"),
            pair("#f14c4c", "#f14c4c"), pair("#569cd6", "#569cd6"),
            pair("#b5cea8", "#b5cea8"), pair("#9cdcfe", "#9cdcfe"),
            pair("#d7ba7d", "#d7ba7d"), pair("#c8c8c8", "#c8c8c8")
        ],
        appColorOther: pair("#858585", "#858585"),
        heatmapGradient: [
            pair("#2d2d30", "#2d2d30"), pair("#0d2f4f", "#0d2f4f"),
            pair("#123f5a", "#123f5a"), pair("#0e5f8f", "#0e5f8f"),
            pair("#007acc", "#007acc"), pair("#4fc1ff", "#4fc1ff"),
            pair("#d4d4d4", "#d4d4d4")
        ]
    )

    static let midnight = ThemePalette(
        background: pair("#011627", "#011627"),
        surface: pair("#071d31", "#071d31"),
        surfaceAlt: pair("#0b253a", "#0b253a"),
        neutralSurface: pair("#102a43", "#102a43"),
        border: pair("#d6deeb22", "#d6deeb22"),
        borderStrong: pair("#d6deeb3d", "#d6deeb3d"),
        accent: pair("#2f5f87", "#2f5f87"),
        accentHover: pair("#3d75a7", "#3d75a7"),
        accentMuted: pair("#0e3156", "#0e3156"),
        textPrimary: pair("#d6deeb", "#d6deeb"),
        textSecondary: pair("#a7b9cc", "#a7b9cc"),
        textTertiary: pair("#637777", "#637777"),
        disabledText: pair("#5f6f7f", "#5f6f7f"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#ef5350", "#ef5350"),
        dangerMuted: pair("#35191d", "#35191d"),
        warning: pair("#ecc48d", "#ecc48d"),
        warningMuted: pair("#372814", "#372814"),
        positive: pair("#addb67", "#addb67"),
        neutralSignal: pair("#7fdbca", "#7fdbca"),
        intensities: [
            pair("#0b253a", "#0b253a"), pair("#0e3156", "#0e3156"),
            pair("#1f5f87", "#1f5f87"), pair("#5f7eaf", "#5f7eaf"),
            pair("#82aaff", "#82aaff")
        ],
        appColors: [
            pair("#82aaff", "#82aaff"), pair("#addb67", "#addb67"),
            pair("#7fdbca", "#7fdbca"), pair("#ecc48d", "#ecc48d"),
            pair("#c792ea", "#c792ea"), pair("#ff5874", "#ff5874"),
            pair("#ef5350", "#ef5350"), pair("#5f7eaf", "#5f7eaf"),
            pair("#22da6e", "#22da6e"), pair("#21c7a8", "#21c7a8"),
            pair("#f78c6c", "#f78c6c"), pair("#b392f0", "#b392f0")
        ],
        appColorOther: pair("#637777", "#637777"),
        heatmapGradient: [
            pair("#071d31", "#071d31"), pair("#0e3156", "#0e3156"),
            pair("#16456f", "#16456f"), pair("#1f5f87", "#1f5f87"),
            pair("#5f7eaf", "#5f7eaf"), pair("#82aaff", "#82aaff"),
            pair("#d6deeb", "#d6deeb")
        ]
    )

    static let daybreak = ThemePalette(
        background: pair("#fbfbfb", "#fbfbfb"),
        surface: pair("#ffffff", "#ffffff"),
        surfaceAlt: pair("#f0f2f5", "#f0f2f5"),
        neutralSurface: pair("#e6ebf2", "#e6ebf2"),
        border: pair("#01162718", "#01162718"),
        borderStrong: pair("#01162735", "#01162735"),
        accent: pair("#4876d6", "#4876d6"),
        accentHover: pair("#315fb8", "#315fb8"),
        accentMuted: pair("#e3ecff", "#e3ecff"),
        textPrimary: pair("#011627", "#011627"),
        textSecondary: pair("#405469", "#405469"),
        textTertiary: pair("#728095", "#728095"),
        disabledText: pair("#9aa7b7", "#9aa7b7"),
        activeButtonText: pair("#ffffff", "#ffffff"),
        danger: pair("#d3423e", "#d3423e"),
        dangerMuted: pair("#ffe6e5", "#ffe6e5"),
        warning: pair("#b87500", "#b87500"),
        warningMuted: pair("#fff1d3", "#fff1d3"),
        positive: pair("#2b8a3e", "#2b8a3e"),
        neutralSignal: pair("#728095", "#728095"),
        intensities: [
            pair("#eef4ff", "#eef4ff"), pair("#dce9ff", "#dce9ff"),
            pair("#b8d1ff", "#b8d1ff"), pair("#7aa5f0", "#7aa5f0"),
            pair("#4876d6", "#4876d6")
        ],
        appColors: [
            pair("#4876d6", "#4876d6"), pair("#2b8a3e", "#2b8a3e"),
            pair("#08979c", "#08979c"), pair("#b87500", "#b87500"),
            pair("#7d5cc6", "#7d5cc6"), pair("#c0447c", "#c0447c"),
            pair("#d3423e", "#d3423e"), pair("#2f5ca8", "#2f5ca8"),
            pair("#5c7f31", "#5c7f31"), pair("#007d74", "#007d74"),
            pair("#b35f2b", "#b35f2b"), pair("#8b6fcf", "#8b6fcf")
        ],
        appColorOther: pair("#9aa7b7", "#9aa7b7"),
        heatmapGradient: [
            pair("#e6ebf2", "#e6ebf2"), pair("#e3ecff", "#e3ecff"),
            pair("#c8dcff", "#c8dcff"), pair("#9abcf5", "#9abcf5"),
            pair("#7aa5f0", "#7aa5f0"), pair("#4876d6", "#4876d6"),
            pair("#123a80", "#123a80")
        ]
    )

    static func palette(for preset: ThemePreset) -> ThemePalette {
        switch preset {
        case .timeMd: return .timeMd
        case .monochrome: return .monochrome
        case .warmConsole: return .warmConsole
        case .graphiteViolet: return .graphiteViolet
        case .system: return .system
        case .editorDark: return .editorDark
        case .midnight: return .midnight
        case .daybreak: return .daybreak
        }
    }
}

// MARK: - time.md Design System
// Geist-inspired foundation based on Vercel's design.md/design.dark.md tokens.
// BrutalTheme is kept as the namespace for backward compatibility across the app.

enum BrutalTheme {
    // MARK: Colors — semantic tokens supplied by the active theme preset
    private static var activePalette: ThemePalette {
        ThemePalette.palette(for: ThemePreset.current)
    }

    static var background: Color { themedColor(\.background) }
    static var surface: Color { themedColor(\.surface) }
    static var surfaceAlt: Color { themedColor(\.surfaceAlt) }
    static var neutralSurface: Color { themedColor(\.neutralSurface) }

    static var border: Color { themedColor(\.border) }
    static var borderStrong: Color { themedColor(\.borderStrong) }

    static var accent: Color { themedColor(\.accent) }
    static var accentHover: Color { themedColor(\.accentHover) }
    static var accentMuted: Color { themedColor(\.accentMuted) }

    static var textPrimary: Color { themedColor(\.textPrimary) }
    static var textSecondary: Color { themedColor(\.textSecondary) }
    static var textTertiary: Color { themedColor(\.textTertiary) }
    static var disabledText: Color { themedColor(\.disabledText) }
    static var activeButtonText: Color { themedColor(\.activeButtonText) }

    static var danger: Color { themedColor(\.danger) }
    static var dangerMuted: Color { themedColor(\.dangerMuted) }
    static var warning: Color { themedColor(\.warning) }
    static var warningMuted: Color { themedColor(\.warningMuted) }
    static var positive: Color { themedColor(\.positive) }
    static var negative: Color { danger }
    static var neutralSignal: Color { themedColor(\.neutralSignal) }

    // Legacy alias used by older views.
    static var neutralColor: Color { neutralSignal }
    static var neutral: Color { neutralSignal }

    // Intensity scale for heatmaps / bars.
    static var intensity0: Color { themedIntensity(0) }
    static var intensity1: Color { themedIntensity(1) }
    static var intensity2: Color { themedIntensity(2) }
    static var intensity3: Color { themedIntensity(3) }
    static var intensity4: Color { themedIntensity(4) }

    // MARK: Typography — Geist Sans/Mono-inspired tokens
    // The app uses San Francisco as the native fallback for Geist Sans.
    // Point sizes are unchanged; use `.font(token)` so they scale with the
    // `dynamicTypeSize` environment value (see `ScaledFont`).
    static let displayFont = ScaledFont(size: 32, weight: .semibold)
    static let headingFont = ScaledFont(size: 14, weight: .semibold)
    static let bodyMono = ScaledFont(size: 14)
    static let copyFont = ScaledFont(size: 14)
    static let labelFont = ScaledFont(size: 13)
    static let captionMono = ScaledFont(size: 12)
    static let metricFont = ScaledFont(size: 24, weight: .semibold, design: .monospaced)
    static let metricSmall = ScaledFont(size: 16, weight: .semibold, design: .monospaced)
    static let tableHeader = ScaledFont(size: 12, weight: .medium)
    static let tableBody = ScaledFont(size: 13)

    // MARK: App Color Palette
    static var appColors: [Color] { activePalette.appColors.map(color(from:)) }
    static var appColorOther: Color { themedColor(\.appColorOther) }

    static func previewColors(for preset: ThemePreset) -> [Color] {
        let palette = ThemePalette.palette(for: preset)
        return [
            palette.background,
            palette.surfaceAlt,
            palette.textPrimary,
            palette.accent,
            palette.positive,
            palette.warning
        ].map(color(from:))
    }

    /// Deterministic color for an app name. Same app always gets the same color
    /// regardless of sort order, across all charts and sessions.
    static func color(for appName: String) -> Color {
        if appName == "Other" { return appColorOther }
        let colors = appColors
        let hash = appName.utf8.reduce(0) { ($0 &* 31) &+ UInt(Int8(bitPattern: $1)) }
        return colors[Int(hash % UInt(colors.count))]
    }

    /// Legacy overload — positional fallback when ordered list matters (stacked charts).
    static func color(for appName: String, in orderedApps: [String]) -> Color {
        if appName == "Other" { return appColorOther }
        guard let index = orderedApps.firstIndex(of: appName) else { return color(for: appName) }
        let colors = appColors
        return colors[index % colors.count]
    }

    // MARK: Heatmap gradient — 7-stop smooth scale
    static var heatmapGradient: [Color] { activePalette.heatmapGradient.map(color(from:)) }

    /// Interpolated heatmap color for a 0.0–1.0 intensity value.
    static func heatmapColor(intensity: Double) -> Color {
        let gradient = heatmapGradient
        let clamped = min(max(intensity, 0), 1)
        let scaled = clamped * Double(gradient.count - 1)
        let lower = Int(scaled)
        let upper = min(lower + 1, gradient.count - 1)
        let frac = scaled - Double(lower)

        return lower == upper ? gradient[lower] :
            Color(
                red: lerp(gradient[lower], gradient[upper], frac, \.redComponent),
                green: lerp(gradient[lower], gradient[upper], frac, \.greenComponent),
                blue: lerp(gradient[lower], gradient[upper], frac, \.blueComponent)
            )
    }

    /// Linear interpolation helper for NSColor component extraction.
    private static func lerp(_ a: Color, _ b: Color, _ t: Double, _ component: KeyPath<NSColor, CGFloat>) -> Double {
        let nsA = NSColor(a).usingColorSpace(.deviceRGB) ?? NSColor(a)
        let nsB = NSColor(b).usingColorSpace(.deviceRGB) ?? NSColor(b)
        return Double(nsA[keyPath: component]) * (1 - t) + Double(nsB[keyPath: component]) * t
    }

    // MARK: Layout
    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space6: CGFloat = 24
    static let space8: CGFloat = 32
    static let space10: CGFloat = 40

    static let cardPadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 32
    static let borderWidth: CGFloat = 1.0

    // MARK: Shapes
    static let smallCornerRadius: CGFloat = 6
    static let cardCornerRadius: CGFloat = 12
    static let largeCornerRadius: CGFloat = 16
    static let pillCornerRadius: CGFloat = 999

    // MARK: Numbered Section Label
    static func sectionLabel(_ number: Int, _ title: String) -> String {
        let padded = String(format: "%02d", number)
        let acronyms: Set<String> = ["api", "cli", "csv", "json", "ui", "url"]
        let normalized = title
            .replacingOccurrences(of: "_", with: " ")
            .lowercased()
            .split(separator: " ")
            .map { word -> String in
                let lowercased = String(word)
                if acronyms.contains(lowercased) { return lowercased.uppercased() }
                return word.prefix(1).uppercased() + String(word.dropFirst())
            }
            .joined(separator: " ")
        return "\(padded) / \(normalized)"
    }

    // MARK: Dynamic color helpers
    private static func themedColor(_ keyPath: KeyPath<ThemePalette, ThemeColorPair>) -> Color {
        color(from: activePalette[keyPath: keyPath])
    }

    private static func themedIntensity(_ index: Int) -> Color {
        let pairs = activePalette.intensities
        return color(from: pairs[min(max(index, 0), pairs.count - 1)])
    }

    private static func color(from pair: ThemeColorPair) -> Color {
        adaptive(light: pair.light, dark: pair.dark)
    }

    private static func adaptive(light: String, dark: String) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(vercelHex: isDark ? dark : light)
        })
    }
}

// MARK: - View Extensions

extension View {
    /// Geist section header with numbered prefix.
    func brutalSectionHeader(_ number: Int, _ title: String) -> some View {
        HStack(spacing: 0) {
            Text(BrutalTheme.sectionLabel(number, title))
                .font(BrutalTheme.headingFont)
                .foregroundColor(BrutalTheme.textSecondary)
                .tracking(-0.28)
        }
    }

    func geistPageTitle() -> some View {
        font(BrutalTheme.displayFont)
            .foregroundColor(BrutalTheme.textPrimary)
            .tracking(-1.28)
    }

    func geistSectionTitle() -> some View {
        font(BrutalTheme.headingFont)
            .foregroundColor(BrutalTheme.textSecondary)
            .tracking(-0.28)
    }

    func geistMetadata() -> some View {
        font(BrutalTheme.captionMono)
            .foregroundColor(BrutalTheme.textTertiary)
    }

    func geistInsetSurface(cornerRadius: CGFloat = BrutalTheme.smallCornerRadius) -> some View {
        background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(BrutalTheme.neutralSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
        )
    }
}

struct GeistSegmentedButtonStyle: ButtonStyle {
    var isSelected: Bool
    var tint: Color = BrutalTheme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(BrutalTheme.labelFont)
            .foregroundColor(isSelected ? BrutalTheme.activeButtonText : BrutalTheme.textSecondary)
            .padding(.horizontal, BrutalTheme.space3)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(isSelected ? tint : BrutalTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .stroke(isSelected ? Color.clear : BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
            )
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

struct GeistPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ScaledFont(size: 14, weight: .medium))
            .minimumScaleFactor(0.8)
            .foregroundColor(BrutalTheme.background)
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(BrutalTheme.textPrimary)
            )
            .opacity(configuration.isPressed ? 0.76 : 1)
    }
}

struct GeistSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(ScaledFont(size: 14, weight: .medium))
            .minimumScaleFactor(0.8)
            .foregroundColor(BrutalTheme.textPrimary)
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .fill(BrutalTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: BrutalTheme.smallCornerRadius, style: .continuous)
                    .stroke(BrutalTheme.border, lineWidth: BrutalTheme.borderWidth)
            )
            .opacity(configuration.isPressed ? 0.76 : 1)
    }
}

private extension NSColor {
    convenience init(vercelHex rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: trimmed).scanHexInt64(&value)

        let r: UInt64
        let g: UInt64
        let b: UInt64
        let a: UInt64

        switch trimmed.count {
        case 8:
            r = (value & 0xff00_0000) >> 24
            g = (value & 0x00ff_0000) >> 16
            b = (value & 0x0000_ff00) >> 8
            a = value & 0x0000_00ff
        case 6:
            r = (value & 0xff0000) >> 16
            g = (value & 0x00ff00) >> 8
            b = value & 0x0000ff
            a = 0xff
        case 3:
            r = ((value & 0xf00) >> 8) * 17
            g = ((value & 0x0f0) >> 4) * 17
            b = (value & 0x00f) * 17
            a = 0xff
        default:
            r = 0
            g = 0
            b = 0
            a = 0xff
        }

        self.init(
            srgbRed: CGFloat(r) / 255,
            green: CGFloat(g) / 255,
            blue: CGFloat(b) / 255,
            alpha: CGFloat(a) / 255
        )
    }
}

// MARK: - Scaled typography

/// A fixed base-size font that scales with the `dynamicTypeSize` environment value.
/// macOS semantic text styles use fixed sizes, so the scaling is done here instead.
struct ScaledFont: Equatable {
    var size: CGFloat
    var weight: Font.Weight = .regular
    var design: Font.Design = .default

    /// Multiplier applied to the base size; `.large` (the macOS default) is 1.0.
    static func scale(for size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall: return 0.85
        case .small: return 0.92
        case .medium, .large: return 1.0
        case .xLarge: return 1.1
        case .xxLarge: return 1.2
        case .xxxLarge: return 1.3
        case .accessibility1: return 1.5
        case .accessibility2: return 1.7
        case .accessibility3: return 1.9
        case .accessibility4: return 2.1
        case .accessibility5: return 2.3
        @unknown default: return 1.0
        }
    }

    func font(at dynamicTypeSize: DynamicTypeSize) -> Font {
        .system(size: size * Self.scale(for: dynamicTypeSize), weight: weight, design: design)
    }
}

private struct ScaledFontModifier: ViewModifier {
    let scaledFont: ScaledFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.font(scaledFont.font(at: dynamicTypeSize))
    }
}

extension View {
    func font(_ scaledFont: ScaledFont) -> some View {
        modifier(ScaledFontModifier(scaledFont: scaledFont))
    }
}
