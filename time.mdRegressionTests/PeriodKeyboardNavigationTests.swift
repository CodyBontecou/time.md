import XCTest
@testable import time_md

/// The period shortcuts (⌘[, ⌘], ⇧⌘J) call these store methods directly.
final class PeriodKeyboardNavigationTests: XCTestCase {
    private func makeStore() -> GlobalFilterStore {
        let store = GlobalFilterStore(granularity: .month)
        store.adjustDateRange(for: .month)
        return store
    }

    func testPreviousThenNextReturnsToCurrentPeriod() {
        let store = makeStore()
        XCTAssertTrue(store.isCurrentPeriod)

        store.stepBackward()
        XCTAssertFalse(store.isCurrentPeriod)

        store.stepForward()
        XCTAssertTrue(store.isCurrentPeriod)
    }

    func testNextAtLatestPeriodStaysOnLatestPeriod() {
        let store = makeStore()
        let start = store.startDate

        store.stepForward()

        XCTAssertTrue(store.isCurrentPeriod)
        XCTAssertEqual(store.startDate, start)
    }

    func testJumpToTodayAfterSteppingBackMultiplePeriods() {
        let store = makeStore()
        let start = store.startDate

        store.stepBackward()
        store.stepBackward()
        store.stepBackward()
        XCTAssertLessThan(store.startDate, start)

        store.goToToday()

        XCTAssertTrue(store.isCurrentPeriod)
        XCTAssertEqual(store.startDate, start)
        XCTAssertTrue(store.isFollowingCurrent)
    }
}
