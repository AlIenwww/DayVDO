import AppKit
import SwiftUI
import XCTest
@testable import DayVDO

@MainActor
final class PlanningDurationPopoverTests: XCTestCase {
    func testOutsideClickClearsEstimateAndReturnSavesAndDismisses() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.activate(ignoringOtherApps: true)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("todos.json")
        let store = TodoStore(fileURL: url)
        let day = LocalDay(.now)
        let item = TodoItem(title: "Test estimate", dueDate: day.date(), estimatedMinutes: 30)
        XCTAssertTrue(store.upsert(item))
        let host = NSHostingView(rootView: TodayView(editingItem: .constant(nil),
            selectedDay: .constant(day), hourHeight: .constant(90), timelineScrollMinute: .constant(nil))
            .environmentObject(store))
        let window = NSWindow(contentRect: NSRect(x: 150, y: 200, width: 900, height: 520),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        try await settle()

        func openPopover() async throws -> NSWindow {
            // The estimate is at the trailing edge of the first card below the date header.
            click(NSPoint(x: host.bounds.width - 38, y: host.bounds.height - 94), in: window)
            try await settle()
            return try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
        }

        func minutesEditor(in popup: NSWindow) throws -> NSTextView {
            let content = try XCTUnwrap(popup.contentView)
            let fields = textFields(in: content)
            XCTAssertEqual(fields.count, 2)
            let field = try XCTUnwrap(fields.max { lhs, rhs in
                lhs.convert(lhs.bounds, to: nil).midX < rhs.convert(rhs.bounds, to: nil).midX
            })
            popup.makeFirstResponder(field)
            return try XCTUnwrap(field.currentEditor() as? NSTextView)
        }

        let first = try await openPopover()
        let editor = try minutesEditor(in: first)
        XCTAssertEqual(editor.string, "30")
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        click(NSPoint(x: window.frame.width - 50, y: 50), in: window)
        try await settle()
        XCTAssertFalse(first.isVisible)
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
        let cleared = try XCTUnwrap(TodoStore(fileURL: url).item(withID: item.id))
        XCTAssertNil(cleared.estimatedMinutes)

        let second = try await openPopover()
        let empty = try minutesEditor(in: second)
        XCTAssertEqual(empty.string, "")
        empty.insertText("45", replacementRange: empty.selectedRange())
        pressReturn(in: second)
        try await settle()
        XCTAssertFalse(second.isVisible)
        XCTAssertNil(window.attachedSheet, "Return in the popover must not arrange the task")
        XCTAssertEqual(store.item(withID: item.id)?.estimatedMinutes, 45)

        let third = try await openPopover()
        // AppKit can deliver the key to the presenting window while the popover is visible.
        pressReturn(in: window)
        try await settle()
        XCTAssertFalse(third.isVisible, "Return also dismisses an untouched estimate")
        XCTAssertNil(window.attachedSheet)

        let fourth = try await openPopover()
        let edited = try minutesEditor(in: fourth)
        edited.selectAll(nil)
        edited.insertText("50", replacementRange: edited.selectedRange())
        pressReturn(in: window)
        try await settle()
        XCTAssertFalse(fourth.isVisible)
        XCTAssertNil(window.attachedSheet, "Return delivered to the presenting window must only submit the estimate")
        let persisted = await store.flushPersistence()
        XCTAssertTrue(persisted)
        XCTAssertEqual(TodoStore(fileURL: url).item(withID: item.id)?.estimatedMinutes, 50)

        // A fresh Return on the focused card still opens its scheduling sheet.
        click(NSPoint(x: host.bounds.width - 160, y: host.bounds.height - 94), in: window)
        try await settle()
        pressReturn(in: window)
        try await settle()
        XCTAssertNotNil(window.attachedSheet)
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField, field.isEditable { return [field] }
        return view.subviews.flatMap(textFields(in:))
    }

    private func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            dispatch(event)
        }
    }

    private func pressReturn(in window: NSWindow) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        dispatch(event)
    }

    private func dispatch(_ event: NSEvent) {
        NSApp.postEvent(event, atStart: true)
        let mask = NSEvent.EventTypeMask(rawValue: 1 << event.type.rawValue)
        if let next = NSApp.nextEvent(matching: mask, until: Date().addingTimeInterval(0.1),
                                      inMode: .default, dequeue: true) {
            NSApp.sendEvent(next)
        }
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }
}
