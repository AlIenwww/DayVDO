import AppKit
import Combine
import XCTest
@testable import DayVDO

@MainActor
final class MenuBarAgendaTests: XCTestCase {
    func testActiveOverlapsNextGroupAndExclusiveMidnightBoundary() throws {
        let day = LocalDay(year: 2026, month: 12, day: 10)
        let task = TodoItem(title: "Current assignment with a long title", dueDate: day.date())
        let other = TodoItem(title: "Unscheduled", dueDate: day.date())
        let ongoing = DaySchedule(startDay: day.adding(days: -1), startMinute: 1430, durationMinutes: 30,
                                  content: .todo(task.id))
        let overlap = DaySchedule(startDay: day, startMinute: 5, durationMinutes: 15,
                                  content: .independent(title: "Stand-up", notes: ""))
        let next = DaySchedule(startDay: day, startMinute: 20, durationMinutes: 30,
                               content: .independent(title: "Review", notes: ""))
        let tied = DaySchedule(startDay: day, startMinute: 20, durationMinutes: 15,
                               content: .independent(title: "Reading", notes: ""))
        let store = TodoStore(practiceSnapshot: .init(items: [task, other], projects: [], tags: [], settings: .init(),
                                                      schedules: [tied, next, overlap, ongoing]))
        let midnight = Calendar.current.startOfDay(for: day.date())
        let agenda = MenuBarAgenda(store: store, now: midnight.addingTimeInterval(5 * 60))
        XCTAssertEqual(agenda.current.map(\.id), [ongoing.id, overlap.id])
        XCTAssertEqual(agenda.shortTitle, "Current assi… +1")
        XCTAssertEqual(Set(agenda.upcoming.map(\.id)), [next.id, tied.id])
        XCTAssertEqual(agenda.remainingTodos(in: store).map(\.id), [other.id])

        XCTAssertTrue(store.setStatus(.completed, for: task))
        XCTAssertEqual(MenuBarAgenda(store: store, now: midnight).shortTitle, "")
        let boundary = MenuBarAgenda(store: store, now: midnight.addingTimeInterval(20 * 60))
        XCTAssertEqual(Set(boundary.current.map(\.id)), [next.id, tied.id])
        XCTAssertTrue(boundary.upcoming.isEmpty)
    }

    @available(macOS 27.0, *)
    private func makeDetachedItem() -> (DayVDOTestWindow, DetachedStatusItem) {
        _ = NSApplication.shared
        let window = DayVDOTestWindow(contentRect: NSRect(x: 200, y: 450, width: 420, height: 40),
                                     styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let button = NSStatusBarButton(frame: NSRect(x: 185, y: 8, width: 50, height: 24))
        window.contentView?.addSubview(button)
        return (window, DetachedStatusItem(button: button))
    }

    @available(macOS 27.0, *)
    private func makeAgenda(
        observeExternalClicks: @escaping MenuBarAgendaController.ExternalClickObserver = { _ in nil }
    ) -> (DayVDOTestWindow, DetachedStatusItem, MenuBarAgendaController) {
        let (window, item) = makeDetachedItem()
        let store = TodoStore(practiceSnapshot: .init(items: [], projects: [], tags: [], settings: .init()))
        let menu = MenuBarAgendaController(store: store, statusItem: item, observeExternalClicks: observeExternalClicks) {
            XCTFail("Unexpected main window")
        }
        menu.popover.animates = false
        return (window, item, menu)
    }

    func testAgendaUsesFullScreenSpacePolicyAndFollowsMenuTracking() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        let (window, item, menu) = makeAgenda()
        defer { menu.popover.close(); window.close() }
        window.presentForTesting()
        XCTAssertNotNil(item.expandedInterfaceDelegate)
        let needsSeparateAnchor = !window.isOnActiveSpace
        item.begin()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(menu.popover.isShown)
        let panel = try XCTUnwrap(menu.popover.contentViewController?.view.window)
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllApplications))
        XCTAssertTrue(panel.collectionBehavior.contains(.canJoinAllSpaces))
        let parent = try checkAnchor(of: panel, buttonWindow: window, separate: needsSeparateAnchor)
        if !DayVDOTestWindow.visibleTests {
            XCTAssertFalse(NSApp.isActive)
            XCTAssertLessThan(panel.level.rawValue, Int(CGWindowLevelForKey(.desktopWindow)))
        }
        item.end()
        XCTAssertFalse(menu.popover.isShown)
        if needsSeparateAnchor { XCTAssertFalse(parent.isVisible) }
        XCTAssertNil(menu.popover.contentViewController)

        item.begin()
        XCTAssertTrue(menu.popover.isShown)
        menu.popover.close()
        XCTAssertNil(item.expandedInterfaceSession)
    }

    func testAgendaWaitsForMenuBarRevealAndDiscardsCancelledOpens() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        let (window, item, menu) = makeAgenda()
        defer { menu.popover.close(); window.close() }
        item.begin()
        XCTAssertFalse(menu.popover.isShown)
        try await Task.sleep(for: .milliseconds(70))
        window.presentForTesting()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(menu.popover.isShown)
        item.end()

        window.orderOut(nil)
        item.begin()
        item.end()
        window.presentForTesting()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(menu.popover.isShown)
        XCTAssertNil(menu.popover.contentViewController)
    }

    func testAgendaDismissesWhenDayVDOLosesActivation() throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        let (window, item, menu) = makeAgenda()
        defer { menu.popover.close(); window.close() }
        window.presentForTesting()
        item.begin()
        XCTAssertTrue(menu.popover.isShown)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(menu.popover.isShown)
        XCTAssertNil(item.expandedInterfaceSession)
    }

    func testAgendaPassesOutsideClicksToTheOtherWindow() throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        let (window, item, menu) = makeAgenda()
        let other = ClickWindow(contentRect: NSRect(x: 80, y: 100, width: 60, height: 60),
                                styleMask: .borderless, backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { menu.popover.close(); other.close(); window.close() }
        window.presentForTesting()
        other.presentForTesting()
        for type: NSEvent.EventType in [.leftMouseDown, .rightMouseDown, .otherMouseDown] {
            item.begin()
            XCTAssertTrue(menu.popover.isShown)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 20, y: 20),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: other.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            NSApp.sendEvent(event)
            XCTAssertFalse(menu.popover.isShown)
            XCTAssertNil(item.expandedInterfaceSession)
            XCTAssertEqual(other.received, type)
        }
    }

    func testAgendaExternalClickClosesEvenWhenAlreadyInactiveAndCancelsPendingReveal() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        // Deliver the other app's mouse-down callback without clicking on the user's desktop.
        var click: (@MainActor (TimeInterval) -> Void)?
        let (window, item, menu) = makeAgenda { onClick in
            XCTAssertNil(click)
            click = onClick
            return AnyCancellable { click = nil }
        }
        defer { menu.popover.close(); window.close() }
        XCTAssertNil(click)
        window.presentForTesting()
        menu.popover.animates = true
        for _ in 0..<2 {
            let openingClick = ProcessInfo.processInfo.systemUptime
            item.begin()
            try XCTUnwrap(click)(openingClick)
            XCTAssertTrue(menu.popover.isShown)
            if !DayVDOTestWindow.visibleTests { XCTAssertFalse(NSApp.isActive) }
            try XCTUnwrap(click)(ProcessInfo.processInfo.systemUptime)
            XCTAssertFalse(menu.popover.isShown)
            XCTAssertNil(item.expandedInterfaceSession)
            XCTAssertNil(menu.popover.contentViewController)
            XCTAssertNil(click)
        }

        item.begin()
        item.end()
        XCTAssertNil(click)

        window.orderOut(nil)
        item.begin()
        XCTAssertFalse(menu.popover.isShown)
        try XCTUnwrap(click)(ProcessInfo.processInfo.systemUptime)
        window.presentForTesting()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(menu.popover.isShown)
        XCTAssertNil(item.expandedInterfaceSession)
        XCTAssertNil(click)
    }

    func testAgendaReopensDuringAnimatedCloseUnlessDismissedOutside() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        var click: (@MainActor (TimeInterval) -> Void)?
        let (window, item, menu) = makeAgenda { onClick in
            click = onClick
            return AnyCancellable { click = nil }
        }
        defer { menu.popover.close(); window.close() }
        window.presentForTesting()
        menu.popover.animates = true

        for cancelReopen in [false, true] {
            item.begin()
            try await dispatchWindowEvents(for: 0.4)
            item.end(animated: true)
            let openingClick = ProcessInfo.processInfo.systemUptime
            item.begin()
            let session = try XCTUnwrap(item.expandedInterfaceSession)
            try XCTUnwrap(click)(openingClick)
            if cancelReopen { try XCTUnwrap(click)(ProcessInfo.processInfo.systemUptime) }
            try await dispatchWindowEvents(for: 0.9)
            if !cancelReopen {
                XCTAssertTrue(menu.popover.isShown)
                XCTAssertTrue(item.expandedInterfaceSession === session)
                try XCTUnwrap(click)(ProcessInfo.processInfo.systemUptime)
            }
            XCTAssertFalse(menu.popover.isShown)
            XCTAssertNil(menu.popover.contentViewController)
            XCTAssertNil(item.expandedInterfaceSession)
            XCTAssertNil(click)
        }
    }

    func testAgendaReleasesUnavailableMenuBarAndOpensOnNextRequest() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        let (window, item, menu) = makeAgenda()
        defer { menu.popover.close(); window.close() }
        item.begin()
        for _ in 0..<40 where item.expandedInterfaceSession != nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNil(item.expandedInterfaceSession)
        XCTAssertNil(menu.popover.contentViewController)
        window.presentForTesting()
        item.begin()
        XCTAssertTrue(menu.popover.isShown)
    }

    func testInactiveStatusItemShowsAgendaOnCurrentDesktop() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        try XCTSkipUnless(DayVDOTestWindow.visibleTests)
        // Keep the other application in front, including when it owns a full-screen Space.
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let store = TodoStore(practiceSnapshot: .init(items: [], projects: [], tags: [], settings: .init()))
        let menu = MenuBarAgendaController(store: store, statusItem: item) { XCTFail("Unexpected main window") }
        defer { menu.popover.close(); NSStatusBar.system.removeStatusItem(item) }
        try await dispatchWindowEvents(for: 0.45)
        let anchor = try XCTUnwrap(item.button?.window)
        let needsSeparateAnchor = !anchor.isOnActiveSpace
        let active = app.isActive
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        item.expandedInterfaceDelegate?.statusItem(item, didBegin: NSStatusItemExpandedInterfaceSession())
        try await dispatchWindowEvents(for: 0.65)
        let panel = try XCTUnwrap(menu.popover.contentViewController?.view.window)
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let hit = NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0)
        // isVisible alone also passes for an ordered window on an unrelated desktop.
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.isOnActiveSpace)
        XCTAssertTrue(panel.occlusionState.contains(.visible))
        XCTAssertEqual(hit, panel.windowNumber)
        XCTAssertEqual(active, app.isActive)
        XCTAssertEqual(front, NSWorkspace.shared.frontmostApplication?.processIdentifier)
        let parent = try checkAnchor(of: panel, buttonWindow: anchor, separate: needsSeparateAnchor)
        item.expandedInterfaceDelegate?.statusItemDidEndExpandedInterfaceSession(item, animated: false)
        XCTAssertFalse(panel.isVisible)
        if needsSeparateAnchor { XCTAssertFalse(parent.isVisible) }
    }

    private func checkAnchor(of panel: NSWindow, buttonWindow: NSWindow, separate: Bool) throws -> NSWindow {
        let parent = try XCTUnwrap(panel.parent)
        XCTAssertEqual(parent !== buttonWindow, separate)
        if separate {
            XCTAssertTrue(parent.isOnActiveSpace)
            XCTAssertTrue(parent.ignoresMouseEvents)
            XCTAssertTrue(parent.styleMask.contains(.nonactivatingPanel))
        }
        return parent
    }

    private func dispatchWindowEvents(for seconds: TimeInterval) async throws {
        // XCTest does not dispatch the AppKit events that update window occlusion.
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01),
                                            inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testSystemStatusItemAnchorsAgendaAndReflectsStoreChanges() async throws {
        try DayVDOTestWindow.requireVisibleDesktop("macOS status item and menu bar popover")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        XCTAssertNotNil(item.statusBar)
        let button = try XCTUnwrap(item.button)
        try await checkAgendaActions(item: item) { menu in
            if #available(macOS 27.0, *) {
                // AppKit's menu bar starts the session outside NSButton's target/action path.
                // Drive those callbacks with a real status item and its actual positioning window.
                if menu.popover.isShown {
                    item.expandedInterfaceDelegate?.statusItemDidEndExpandedInterfaceSession(item, animated: true)
                } else {
                    item.expandedInterfaceDelegate?.statusItem(item, didBegin: NSStatusItemExpandedInterfaceSession())
                }
            } else {
                button.performClick(nil)
            }
        }
    }

    func testAgendaActionsDuringExpandedInterfaceSession() async throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("Requires menu bar interface sessions") }
        let (window, item) = makeDetachedItem()
        defer { window.close() }
        window.presentForTesting()
        try await checkAgendaActions(item: item) { _ in
            if item.expandedInterfaceSession == nil { item.begin() } else { item.end() }
        }
        XCTAssertNil(item.expandedInterfaceSession)
    }

    private func checkAgendaActions(item: NSStatusItem, toggle: (MenuBarAgendaController) -> Void) async throws {
        let day = LocalDay(.now)
        let task = TodoItem(title: "物理 EE 写作", dueDate: day.date())
        let later = TodoItem(title: "整理实验数据", dueDate: day.date())
        let schedule = DaySchedule(startDay: day, startMinute: 0, durationMinutes: 1440, content: .todo(task.id))
        let store = TodoStore(practiceSnapshot: .init(items: [task, later], projects: [], tags: [], settings: .init(),
                                                      schedules: [schedule]))
        var openedMainWindow = false
        let menu = MenuBarAgendaController(store: store, statusItem: item, observeExternalClicks: { onClick in
            // Only attach to real desktop clicks in the opt-in system status item test.
            guard item.statusBar != nil else { return nil }
            let monitor = MenuBarAgendaController.monitorOtherApps(onClick)
            XCTAssertNotNil(monitor)
            return monitor
        }) { openedMainWindow = true }
        let button = try XCTUnwrap(menu.statusItem.button)
        defer { menu.popover.close() }
        XCTAssertEqual(button.title, task.title)
        XCTAssertTrue(button.image?.isTemplate == true)
        // Let AppKit attach the newly created status item to its menu bar window.
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNotNil(button.window)
        toggle(menu)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(menu.popover.isShown)
        let view = try XCTUnwrap(menu.popover.contentViewController?.view)
        XCTAssertGreaterThan(view.bounds.height, 100)
        XCTAssertLessThan(view.bounds.height, 440)
        XCTAssertEqual(view.bounds.width, 328, accuracy: 1)
        XCTAssertEqual(menu.popover.contentSize.width, view.bounds.width, accuracy: 1)
        XCTAssertEqual(menu.popover.contentSize.height, view.bounds.height, accuracy: 1)
        let originalHeight = view.bounds.height

        // The first completion control is beside the current arrangement in this two-task fixture.
        try click(view, x: 21, fromTop: 88)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(menu.popover.isShown)
        XCTAssertLessThan(view.bounds.height, originalHeight)
        XCTAssertEqual(menu.popover.contentSize.height, view.bounds.height, accuracy: 1)
        XCTAssertEqual(store.item(withID: task.id)?.isCompleted, true)
        XCTAssertEqual(button.title, "")
        XCTAssertTrue(menu.agenda.current.isEmpty)
        XCTAssertEqual(menu.agenda.remainingTodos(in: store).map(\.id), [later.id])
        toggle(menu)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(menu.popover.isShown)

        toggle(menu)
        try await Task.sleep(for: .milliseconds(400))
        let reopened = try XCTUnwrap(menu.popover.contentViewController?.view)
        try click(reopened, x: 52, fromTop: reopened.bounds.height - 16)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertTrue(openedMainWindow)
        XCTAssertFalse(menu.popover.isShown)
    }

    private func click(_ view: NSView, x: CGFloat, fromTop y: CGFloat) throws {
        let window = try XCTUnwrap(view.window)
        let point = NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.sendEvent(event)
        }
    }
}

@MainActor
private final class ClickWindow: DayVDOTestWindow {
    var received: NSEvent.EventType?
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: received = event.type
        default: super.sendEvent(event)
        }
    }
}

/// Exercise AppKit's popover in an invisible window without installing a second menu bar item.
@available(macOS 27.0, *)
private final class DetachedStatusItem: NSStatusItem {
    private final class Session: NSStatusItemExpandedInterfaceSession {
        weak var item: DetachedStatusItem?
        override func cancel() { item?.end() }
    }

    private let anchor: NSStatusBarButton
    private var session: Session?
    override var button: NSStatusBarButton? { anchor }
    override var expandedInterfaceSession: NSStatusItemExpandedInterfaceSession? { session }

    init(button: NSStatusBarButton) {
        anchor = button
        super.init()
    }

    func begin() {
        let session = Session()
        session.item = self
        self.session = session
        expandedInterfaceDelegate?.statusItem(self, didBegin: session)
    }

    func end(animated: Bool = false) {
        session = nil
        expandedInterfaceDelegate?.statusItemDidEndExpandedInterfaceSession(self, animated: animated)
    }
}
