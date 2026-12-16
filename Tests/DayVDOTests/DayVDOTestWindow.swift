import AppKit
import XCTest

/// Keep the test runner out of the foreground. Layout-only tests can leave
/// their window unordered. Tests that need a window number call presentForTesting().
@MainActor
class DayVDOTestWindow: NSWindow {
    static let visibleTests = ProcessInfo.processInfo.environment["DAYVDO_VISIBLE_TESTS"] == "1"

    /// The system status bar and native context menus are outside the test
    /// window hierarchy. Only exercise those in an explicitly interactive run.
    static func requireVisibleDesktop(_ surface: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try XCTSkipUnless(visibleTests, "Set DAYVDO_VISIBLE_TESTS=1 to exercise the \(surface)", file: file, line: line)
        activateTestRunner()
    }

    private static func activateTestRunner() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate()
    }

    private static func conceal(_ window: NSWindow) {
        window.animationBehavior = .none
        // AppKit can animate an attached panel's opacity independently.
        // Keep the entire group below the desktop even during transitions.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.alphaValue = 0
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior.remove(.participatesInCycle)
        window.collectionBehavior.insert(.ignoresCycle)
    }

    func presentForTesting() {
        if Self.visibleTests {
            Self.activateTestRunner()
            makeKeyAndOrderFront(nil)
        } else {
            let app = NSApplication.shared
            if app.activationPolicy() != .prohibited {
                app.setActivationPolicy(.prohibited)
            }
            Self.conceal(self)
            orderBack(nil)
        }
    }

    override func addChildWindow(_ childWin: NSWindow, ordered place: NSWindow.OrderingMode) {
        if !Self.visibleTests { Self.conceal(childWin) }
        super.addChildWindow(childWin, ordered: place)
    }

    override func beginSheet(_ sheetWindow: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        if !Self.visibleTests { Self.conceal(sheetWindow) }
        super.beginSheet(sheetWindow, completionHandler: handler)
    }
}
