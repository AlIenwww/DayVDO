import AppKit
import SwiftUI
import XCTest
@testable import DayVDO

@MainActor
final class TodoEditorWindowTests: XCTestCase {
    func testSavingOnlyTitleWhitespaceDismissesWithoutChangingTheItem() async throws {
        _ = NSApplication.shared
        let item = TodoItem(title: "Read")
        let store = TodoStore(practiceSnapshot: TodoSnapshot(items: [item], projects: [], tags: [], settings: AppSettings()))
        var draft = item
        draft.title = "  Read "
        var submitted: TodoItem?
        var presented = true
        let host = NSHostingView(rootView: Color.clear.frame(width: 640, height: 520)
            .sheet(isPresented: Binding(get: { presented }, set: { presented = $0 })) {
                TodoEditorView(item: draft, isEditing: true) { candidate in
                    submitted = candidate
                    return store.upsert(candidate)
                }
                .environmentObject(store)
            })
        let window = DayVDOTestWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.presentForTesting()
        defer { window.contentView = nil; window.close() }
        for _ in 0..<40 where window.attachedSheet == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        let sheet = try XCTUnwrap(window.attachedSheet)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        if !sheet.performKeyEquivalent(with: event) { sheet.sendEvent(event) }
        for _ in 0..<40 where presented {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(submitted, item)
        XCTAssertFalse(presented)
        XCTAssertEqual(store.items, [item])
    }
}
