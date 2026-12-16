import AppKit
import XCTest

@MainActor
final class BackgroundWindowTests: XCTestCase {
    func testRepeatedWindowPresentationDoesNotActivateRunnerOrInterceptClicks() async throws {
        guard !DayVDOTestWindow.visibleTests else { throw XCTSkip("Only applies to background runs") }
        let app = NSApplication.shared
        let observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: app, queue: .main
        ) { _ in XCTFail("The test runner took foreground focus") }
        defer { NotificationCenter.default.removeObserver(observer) }

        for _ in 0..<3 {
            let window = DayVDOTestWindow(contentRect: NSRect(x: 40, y: 40, width: 400, height: 240),
                                          styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.presentForTesting()
            let child = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 130, height: 90),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
            child.isReleasedWhenClosed = false
            window.addChildWindow(child, ordered: .above)
            defer { window.removeChildWindow(child); child.close() }
            try await Task.sleep(for: .milliseconds(70))
            XCTAssertFalse(app.isActive)
            XCTAssertEqual(app.activationPolicy(), .prohibited)
            XCTAssertFalse(window.isKeyWindow)
            let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 150, height: 90),
                                 styleMask: [.titled], backing: .buffered, defer: false)
            sheet.isReleasedWhenClosed = false
            window.beginSheet(sheet, completionHandler: nil)
            defer { window.endSheet(sheet) }
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(window.attachedSheet === sheet)
            XCTAssertFalse(app.isActive)
            for pane in [window, child, sheet] {
                XCTAssertTrue(pane.isVisible, "AppKit still needs a live test surface")
                XCTAssertEqual(pane.alphaValue, 0)
                XCTAssertLessThan(pane.level.rawValue, Int(CGWindowLevelForKey(.desktopWindow)))
                XCTAssertTrue(pane.ignoresMouseEvents)
                XCTAssertTrue(pane.collectionBehavior.contains(.ignoresCycle))
            }
        }
    }
}
