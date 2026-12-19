import XCTest
@testable import time_md

final class AccessibilityLabelTests: XCTestCase {
    func testIntensityBuckets() {
        XCTAssertEqual(ChartAccessibility.intensityName(value: 10, max: 100), "Low")
        XCTAssertEqual(ChartAccessibility.intensityName(value: 50, max: 100), "Medium")
        XCTAssertEqual(ChartAccessibility.intensityName(value: 90, max: 100), "High")
        XCTAssertEqual(ChartAccessibility.intensityName(value: 0, max: 100), "No")
    }

    func testCursorHeatmapSummary() {
        XCTAssertEqual(ChartAccessibility.cursorHeatmapSummary(bins: [], clickCount: 0), "Cursor heatmap: no data")
        let bins = [
            CursorHeatmapBin(screenID: 1, binX: 0, binY: 0, samples: 90),
            CursorHeatmapBin(screenID: 1, binX: 10, binY: 10, samples: 10),
        ]
        let text = ChartAccessibility.cursorHeatmapSummary(bins: bins, clickCount: 3)
        XCTAssertTrue(text.contains("100 samples"))
        XCTAssertTrue(text.contains("3 clicks"))
        XCTAssertTrue(text.contains("top left"))
        XCTAssertTrue(text.contains("90 percent"))
    }

    func testShareSummary() {
        XCTAssertEqual(ChartAccessibility.shareSummary(items: []), "Share of time: no data")
        let text = ChartAccessibility.shareSummary(items: [("Xcode", 300), ("Safari", 100)])
        XCTAssertTrue(text.contains("Xcode 75 percent"))
    }

    func testDurationBarSummary() {
        XCTAssertEqual(ChartAccessibility.durationBarSummary(items: [], label: "Daily focus"), "Daily focus: no data")
        let text = ChartAccessibility.durationBarSummary(items: [("Mon", 3600), ("Tue", 7200)], label: "Daily focus")
        XCTAssertTrue(text.hasPrefix("Daily focus: 2 bars"))
        XCTAssertTrue(text.contains("Peak: Tue"))
    }

    func testBarChartSummaryUsesLabel() {
        XCTAssertEqual(ChartAccessibility.barChartSummary(items: [], label: "Daily visits"), "Daily visits: no data")
        XCTAssertTrue(ChartAccessibility.barChartSummary(items: [("a", 1), ("b", 5)], label: "Visits").contains("Peak: b with 5"))
    }
}
