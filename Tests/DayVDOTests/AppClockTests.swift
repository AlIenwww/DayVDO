import AppKit
import Combine
import XCTest
@testable import DayVDO

@MainActor
final class AppClockTests: XCTestCase {
    func testNativeRefreshNotificationsAreSharedAndReconnectAfterCancellation() {
        var first = 0, second = 0, resumed = 0
        let dayChanged = expectation(description: "Both pages receive the day change on the main thread")
        dayChanged.expectedFulfillmentCount = 2
        let zoneChanged = expectation(description: "Remaining page receives the time zone change")
        let becameActive = expectation(description: "Reconnected page receives the activation")
        let one = AppClock.refreshes.sink { _ in
            XCTAssertTrue(Thread.isMainThread)
            first += 1
            dayChanged.fulfill()
        }
        let two = AppClock.refreshes.sink { _ in
            XCTAssertTrue(Thread.isMainThread)
            second += 1
            if second == 1 { dayChanged.fulfill() }
            else { zoneChanged.fulfill() }
        }
        DispatchQueue.global().async {
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
        }
        wait(for: [dayChanged], timeout: 2)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 1)
        one.cancel()
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        wait(for: [zoneChanged], timeout: 2)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 2)
        two.cancel()
        let three = AppClock.refreshes.sink { _ in
            resumed += 1
            becameActive.fulfill()
        }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        wait(for: [becameActive], timeout: 2)
        XCTAssertEqual(resumed, 1)
        three.cancel()
    }
}
