import SwiftUI

// MARK: - Reduced Motion Modifier

/// Conditionally applies animation based on user's Reduce Motion preference.
struct ReducedMotionModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .none : animation)
    }
}

extension View {
    /// Applies animation only when Reduce Motion is off.
    func accessibleAnimation(_ animation: Animation = .easeInOut(duration: 0.3)) -> some View {
        modifier(ReducedMotionModifier(animation: animation))
    }
}

// MARK: - Chart Accessibility Description

/// Generates a VoiceOver summary for a set of chart data points.
enum ChartAccessibility {
    static func trendSummary(points: [(Date, Double)], label: String = "Usage") -> String {
        guard !points.isEmpty else { return "\(label): no data" }
        let total = points.map(\.1).reduce(0, +)
        let avg = total / Double(points.count)
        let maxVal = points.map(\.1).max() ?? 0
        let minVal = points.map(\.1).min() ?? 0
        return "\(label) chart: \(points.count) data points. Average \(DurationFormatter.short(avg)), range \(DurationFormatter.short(minVal)) to \(DurationFormatter.short(maxVal)), total \(DurationFormatter.short(total))"
    }

    static func heatmapSummary(cells: [HeatmapCell]) -> String {
        guard !cells.isEmpty else { return "Heatmap: no data" }
        let total = cells.map(\.totalSeconds).reduce(0, +)
        let busiest = cells.max(by: { $0.totalSeconds < $1.totalSeconds })
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        if let b = busiest {
            let day = b.weekday < weekdays.count ? weekdays[b.weekday] : "?"
            return "Activity heatmap: \(cells.count) cells, total \(DurationFormatter.short(total)). Busiest: \(day) at \(b.hour):00 (\(DurationFormatter.short(b.totalSeconds)))"
        }
        return "Activity heatmap: \(cells.count) cells, total \(DurationFormatter.short(total))"
    }

    static func barChartSummary(items: [(String, Int)]) -> String {
        guard !items.isEmpty else { return "Bar chart: no data" }
        let total = items.map(\.1).reduce(0, +)
        if let peak = items.max(by: { $0.1 < $1.1 }) {
            return "Bar chart: \(items.count) bars, total \(total). Peak: \(peak.0) with \(peak.1)"
        }
        return "Bar chart: \(items.count) bars, total \(total)"
    }

    /// Label for a calendar day cell: date, tracked total, intensity, and state.
    static func dayCellLabel(
        date: Date,
        totalSeconds: Double,
        maxSeconds: Double,
        isSelected: Bool = false,
        isToday: Bool = false,
        locale: Locale = .current
    ) -> String {
        var style = Date.FormatStyle(date: .complete, time: .omitted).locale(locale)
        style.timeZone = .current
        var parts = [date.formatted(style)]
        parts.append(totalSeconds > 0 ? "\(DurationFormatter.short(totalSeconds)) tracked" : "No time tracked")
        parts.append("\(intensityName(value: totalSeconds, max: maxSeconds)) activity")
        if isToday { parts.append("Today") }
        if isSelected { parts.append("Selected") }
        return parts.joined(separator: ", ")
    }

    /// Low / medium / high / none bucket for a value relative to a maximum.
    static func intensityName(value: Double, max maxValue: Double) -> String {
        guard value > 0, maxValue > 0 else { return "No" }
        let ratio = value / maxValue
        if ratio < 0.34 { return "Low" }
        if ratio < 0.67 { return "Medium" }
        return "High"
    }

    /// Summary for the cursor heatmap canvas (bins are 32px grid squares).
    static func cursorHeatmapSummary(bins: [CursorHeatmapBin], clickCount: Int) -> String {
        guard !bins.isEmpty else { return "Cursor heatmap: no data" }
        let total = bins.reduce(0) { $0 + $1.samples }
        let minX = bins.map(\.binX).min() ?? 0, maxX = bins.map(\.binX).max() ?? 0
        let minY = bins.map(\.binY).min() ?? 0, maxY = bins.map(\.binY).max() ?? 0
        let midX = Double(minX + maxX) / 2, midY = Double(minY + maxY) / 2
        var quadrants = [String: Int]()
        for b in bins {
            let v = Double(b.binY) < midY ? "top" : "bottom"
            let h = Double(b.binX) < midX ? "left" : "right"
            quadrants["\(v) \(h)", default: 0] += b.samples
        }
        let busiest = quadrants.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
        var text = "Cursor heatmap: \(bins.count) active areas, \(total) samples, \(clickCount) clicks."
        if let busiest, total > 0 {
            text += " Most activity in the \(busiest.key) of the screen (\(Int((Double(busiest.value) / Double(total) * 100).rounded())) percent)."
        }
        return text
    }

    /// Summary for a proportional (donut/pie) chart.
    static func shareSummary(items: [(String, Double)], label: String = "Share of time") -> String {
        let valid = items.filter { $0.1.isFinite && $0.1 > 0 }
        let total = valid.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return "\(label): no data" }
        let top = valid.sorted { $0.1 > $1.1 }.prefix(3).map {
            "\($0.0) \(Int(($0.1 / total * 100).rounded())) percent"
        }
        return "\(label): total \(DurationFormatter.short(total)). " + top.joined(separator: ", ")
    }
}
