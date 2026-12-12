import AppKit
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

    func testStatusButtonOpensPanelAndReflectsStoreChanges() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate()
        let day = LocalDay(.now)
        let task = TodoItem(title: "物理 EE 写作", dueDate: day.date())
        let later = TodoItem(title: "整理实验数据", dueDate: day.date())
        let schedule = DaySchedule(startDay: day, startMinute: 0, durationMinutes: 1440, content: .todo(task.id))
        let store = TodoStore(practiceSnapshot: .init(items: [task, later], projects: [], tags: [], settings: .init(),
                                                      schedules: [schedule]))
        var openedMainWindow = false
        let menu = MenuBarAgendaController(store: store) { openedMainWindow = true }
        let button = try XCTUnwrap(menu.statusItem.button)
        defer {
            menu.popover.close()
            NSStatusBar.system.removeStatusItem(menu.statusItem)
        }
        XCTAssertEqual(button.title, task.title)
        XCTAssertTrue(button.image?.isTemplate == true)
        // Let AppKit attach the newly created status item to its menu bar window.
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNotNil(button.window)
        button.performClick(nil)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(menu.popover.isShown)
        let view = try XCTUnwrap(menu.popover.contentViewController?.view)
        XCTAssertGreaterThan(view.bounds.height, 100)
        XCTAssertLessThan(view.bounds.height, 440)
        XCTAssertEqual(view.bounds.width, 328, accuracy: 1)
        XCTAssertEqual(menu.popover.contentSize.width, view.bounds.width, accuracy: 1)
        XCTAssertEqual(menu.popover.contentSize.height, view.bounds.height, accuracy: 1)

        // The first completion control is beside the current arrangement in this two-task fixture.
        try click(view, x: 21, fromTop: 88)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(menu.popover.isShown)
        XCTAssertEqual(store.item(withID: task.id)?.isCompleted, true)
        XCTAssertEqual(button.title, "")
        XCTAssertTrue(menu.agenda.current.isEmpty)
        XCTAssertEqual(menu.agenda.remainingTodos(in: store).map(\.id), [later.id])
        button.performClick(nil)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(menu.popover.isShown)

        button.performClick(nil)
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
            window.sendEvent(event)
        }
    }
}
