import XCTest
@testable import time_md

final class AccessibilityLabelTests: XCTestCase {
    func testDayCellLabelIncludesTotalIntensityAndState() {
        let label = ChartAccessibility.dayCellLabel(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            totalSeconds: 3600, maxSeconds: 3600,
            isSelected: true, isToday: true,
            locale: Locale(identifier: "en_US")
        )
        XCTAssertTrue(label.contains("tracked"))
        XCTAssertTrue(label.contains("High activity"))
        XCTAssertTrue(label.contains("Today"))
        XCTAssertTrue(label.contains("Selected"))
    }

    func testDayCellLabelEmptyDay() {
        let label = ChartAccessibility.dayCellLabel(date: Date(), totalSeconds: 0, maxSeconds: 100)
        XCTAssertTrue(label.contains("No time tracked"))
        XCTAssertTrue(label.contains("No activity"))
        XCTAssertFalse(label.contains("Selected"))
    }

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
}
