import XCTest
@testable import time_md

final class InputEventTrackerAttributionTests: XCTestCase {

    private func state(_ id: String?, secure: Bool = false) -> ActiveAppTracker.CurrentAppSnapshot {
        .init(bundleID: id, switchTime: nil, secureInput: secure, isScreenActive: true)
    }

    private func makeTracker() -> InputEventTracker {
        InputEventTracker(appStateProvider: { ActiveAppTracker.CurrentAppSnapshot(
            bundleID: nil, switchTime: nil, secureInput: false, isScreenActive: true) })
    }

    func test_excludedAppEventsAreNeverBuffered_evenAfterSwitch() {
        let t = makeTracker()
        t.enqueueKeystroke(ts: 1, keyCode: 4, modifiers: 0, char: "s", appState: state("com.1password.1password"))
        t.enqueueKeystroke(ts: 2, keyCode: 5, modifiers: 0, char: "x", appState: state("com.apple.TextEdit"))
        let out = t.drainKeystrokesForTesting()
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out.first?.bundleID, "com.apple.TextEdit")
        XCTAssertEqual(out.first?.char, "x")
    }

    func test_eventsKeepTheirOwnAttribution() {
        let t = makeTracker()
        t.enqueueKeystroke(ts: 1, keyCode: 1, modifiers: 0, char: "a", appState: state("com.apple.Notes"))
        t.enqueueKeystroke(ts: 2, keyCode: 2, modifiers: 0, char: "b", appState: state("com.apple.TextEdit"))
        XCTAssertEqual(t.drainKeystrokesForTesting().map(\.bundleID), ["com.apple.Notes", "com.apple.TextEdit"])
    }

    func test_secureInputDropsContentKeyCodeAndModifiers_evenIfItEndsBeforeFlush() {
        let t = makeTracker()
        t.enqueueKeystroke(ts: 1, keyCode: 7, modifiers: 256, char: "p", appState: state("com.apple.Safari", secure: true))
        t.enqueueKeystroke(ts: 2, keyCode: 8, modifiers: 0, char: "q", appState: state("com.apple.Safari", secure: false))
        let out = t.drainKeystrokesForTesting()
        XCTAssertEqual(out.count, 2)
        XCTAssertTrue(out[0].secureInput)
        XCTAssertNil(out[0].char)
        XCTAssertEqual(out[0].keyCode, 0)
        XCTAssertEqual(out[0].modifiers, 0)
        XCTAssertFalse(out[1].secureInput)
        XCTAssertEqual(out[1].char, "q")
    }
}
