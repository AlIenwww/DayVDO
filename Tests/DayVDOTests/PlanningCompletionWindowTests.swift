import AppKit
import SwiftUI
import XCTest
@testable import DayVDO

@MainActor
final class PlanningCompletionWindowTests: XCTestCase {
    func testCheckboxRespondsBeforeDoubleClickTimeoutAndReturnsToPreviousStatus() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate()
        let day = LocalDay(.now)
        let task = TodoItem(title: "修改物理实验报告", dueDate: day.date(), priority: .high, status: .inProgress)
        let second = TodoItem(title: "整理参考文献", dueDate: day.date())
        let third = TodoItem(title: "英语阅读笔记", dueDate: day.date())
        let store = TodoStore(practiceSnapshot: .init(items: [task, second, third], projects: [], tags: [], settings: .init()))
        let host = NSHostingView(rootView: TodayView(editingItem: .constant(nil), selectedDay: .constant(day),
            hourHeight: .constant(90), timelineScrollMinute: .constant(nil)).environmentObject(store))
        let window = NSWindow(contentRect: .init(x: 200, y: 200, width: 900, height: 520),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(450))
        // Follow the same card from the first open row to the new completed section.
        for (expected, y) in [(TodoItem.Status.completed, 93), (.inProgress, 272)] {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 652, y: 520 - y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(80))
            XCTAssertEqual(store.item(withID: task.id)?.status, expected)
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(store.item(withID: task.id)?.status, expected)
            XCTAssertEqual(store.item(withID: second.id)?.status, .notStarted)
            XCTAssertEqual(store.item(withID: third.id)?.status, .notStarted)
            XCTAssertNil(window.attachedSheet)
        }
    }
}
