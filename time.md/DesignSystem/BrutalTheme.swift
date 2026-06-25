import SwiftUI

// MARK: - time.md Design System
// Geist-inspired foundation based on Vercel's design.md/design.dark.md tokens.
// BrutalTheme is kept as the namespace for backward compatibility across the app.

enum BrutalTheme {
    // MARK: Colors — Geist semantic tokens
    static let background = adaptive(light: "#ffffff", dark: "#000000")
    static let surface = adaptive(light: "#ffffff", dark: "#000000")
    static let surfaceAlt = adaptive(light: "#fafafa", dark: "#1a1a1a")
    static let neutralSurface = adaptive(light: "#f2f2f2", dark: "#1a1a1a")

    static let border = adaptive(light: "#00000014", dark: "#ffffff24")
    static let borderStrong = adaptive(light: "#00000036", dark: "#ffffff3d")

    static let accent = adaptive(light: "#006bff", dark: "#006efe")
    static let accentHover = adaptive(light: "#0059ec", dark: "#005be7")
    static let accentMuted = adaptive(light: "#e9f4ff", dark: "#06193a")

    static let textPrimary = adaptive(light: "#171717", dark: "#ededed")
    static let textSecondary = adaptive(light: "#4d4d4d", dark: "#a0a0a0")
    static let textTertiary = adaptive(light: "#8f8f8f", dark: "#8f8f8f")
    static let disabledText = adaptive(light: "#8f8f8f", dark: "#878787")
    static let activeButtonText = Color.white

    static let danger = adaptive(light: "#ea001d", dark: "#e2162a")
    static let dangerMuted = adaptive(light: "#ffe8ea", dark: "#330a11")
    static let warning = adaptive(light: "#ff9300", dark: "#ff9300")
    static let warningMuted = adaptive(light: "#fff4cf", dark: "#2a1700")
    static let positive = adaptive(light: "#28a948", dark: "#00ac3a")
    static let negative = danger
    static let neutralSignal = adaptive(light: "#7d7d7d", dark: "#7d7d7d")

    // Legacy alias used by older views.
    static let neutralColor = neutralSignal
    static let neutral = neutralSignal

    // Intensity scale for heatmaps / bars, following Geist blue state steps.
    static let intensity0 = adaptive(light: "#f0f7ff", dark: "#06193a")
    static let intensity1 = adaptive(light: "#dfefff", dark: "#002f62")
    static let intensity2 = adaptive(light: "#94ccff", dark: "#00418b")
    static let intensity3 = adaptive(light: "#48aeff", dark: "#0090ff")
    static let intensity4 = accent

    // MARK: Typography — Geist Sans/Mono-inspired tokens
    // The app uses San Francisco as the native fallback for Geist Sans.
    static let displayFont: Font = .system(size: 32, weight: .semibold, design: .default)
    static let headingFont: Font = .system(size: 14, weight: .semibold, design: .default)
    static let bodyMono: Font = .system(size: 14, weight: .regular, design: .default)
    static let copyFont: Font = .system(size: 14, weight: .regular, design: .default)
    static let labelFont: Font = .system(size: 13, weight: .regular, design: .default)
    static let captionMono: Font = .system(size: 12, weight: .regular, design: .default)
    static let metricFont: Font = .system(size: 24, weight: .semibold, design: .monospaced)
    static let metricSmall: Font = .system(size: 16, weight: .semibold, design: .monospaced)
    static let tableHeader: Font = .system(size: 12, weight: .medium, design: .default)
    static let tableBody: Font = .system(size: 13, weight: .regular, design: .default)

    // MARK: App Color Palette — Geist accent ring
    static let appColors: [Color] = [
        adaptive(light: "#006bff", dark: "#47a8ff"), // blue
        adaptive(light: "#28a948", dark: "#00ca50"), // green
        adaptive(light: "#00ac96", dark: "#00cfb7"), // teal
        adaptive(light: "#ffae00", dark: "#ffae00"), // amber
        adaptive(light: "#a000f8", dark: "#c472fb"), // purple
        adaptive(light: "#f22782", dark: "#ff4d8d"), // pink
        adaptive(light: "#fc0035", dark: "#ff565f"), // red
        adaptive(light: "#0059ec", dark: "#0090ff"), // deep blue
        adaptive(light: "#279141", dark: "#009432"), // deep green
        adaptive(light: "#00927f", dark: "#00927f"), // deep teal
        adaptive(light: "#aa4d00", dark: "#ed9a00"), // warm brown
        adaptive(light: "#8500d1", dark: "#9440d5"), // deep purple
    ]
    static let appColorOther = adaptive(light: "#a8a8a8", dark: "#878787")

    /// Deterministic color for an app name. Same app always gets the same color
    /// regardless of sort order, across all charts and sessions.
    static func color(for appName: String) -> Color {
        if appName == "Other" { return appColorOther }
        let hash = appName.utf8.reduce(0) { ($0 &* 31) &+ UInt(Int8(bitPattern: $1)) }
        return appColors[Int(hash % UInt(appColors.count))]
    }

    /// Legacy overload — positional fallback when ordered list matters (stacked charts).
    static func color(for appName: String, in orderedApps: [String]) -> Color {
        if appName == "Other" { return appColorOther }
        guard let index = orderedApps.firstIndex(of: appName) else { return color(for: appName) }
        return appColors[index % appColors.count]
    }

    // MARK: Heatmap gradient — 7-stop smooth scale
    static let heatmapGradient: [Color] = [
        adaptive(light: "#f2f2f2", dark: "#1a1a1a"),
        adaptive(light: "#e9f4ff", dark: "#022248"),
        adaptive(light: "#cae7ff", dark: "#003674"),
        adaptive(light: "#94ccff", dark: "#00418b"),
        adaptive(light: "#48aeff", dark: "#0090ff"),
        adaptive(light: "#006bff", dark: "#006efe"),
        adaptive(light: "#002359", dark: "#eaf6ff"),
    ]

    /// Interpolated heatmap color for a 0.0–1.0 intensity value.
    static func heatmapColor(intensity: Double) -> Color {
        let clamped = min(max(intensity, 0), 1)
        let scaled = clamped * Double(heatmapGradient.count - 1)
        let lower = Int(scaled)
        let upper = min(lower + 1, heatmapGradient.count - 1)
        let frac = scaled - Double(lower)

        return lower == upper ? heatmapGradient[lower] :
            Color(
                red: lerp(heatmapGradient[lower], heatmapGradient[upper], frac, \.redComponent),
                green: lerp(heatmapGradient[lower], heatmapGradient[upper], frac, \.greenComponent),
                blue: lerp(heatmapGradient[lower], heatmapGradient[upper], frac, \.blueComponent)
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
        let acronyms: Set<String> = ["api", "cli", "csv", "json", "mcp", "ui", "url"]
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

    // MARK: Dynamic color helper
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
            .foregroundColor(isSelected ? Color.white : BrutalTheme.textSecondary)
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
            .font(.system(size: 14, weight: .medium, design: .default))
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
            .font(.system(size: 14, weight: .medium, design: .default))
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
