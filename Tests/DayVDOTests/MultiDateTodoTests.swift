import AppKit
import SwiftUI
import XCTest
@testable import DayVDO

@MainActor
final class MultiDateTodoTests: XCTestCase {
    private let start = LocalDay(year: 2026, month: 12, day: 10)
    private func d(_ n: Int) -> LocalDay { start.adding(days: n) }
    private var sample: TodoItem {
        var item = TodoItem(title: "写报告", estimatedMinutes: 90)
        item.replaceDates(TodoDates([d(4)...d(4), d(1)...d(1), start...d(1)]))
        return item
    }
    private func store(_ item: TodoItem) -> TodoStore {
        TodoStore(practiceSnapshot: .init(items: [item], projects: [], tags: [], settings: .init()))
    }

    func testHolesAreAbsentFromEveryDateQueryAndEndDateStillControlsOverdue() {
        let item = sample
        let model = store(item)
        XCTAssertEqual(item.dates.runs, [start...d(1), d(4)...d(4)])
        for n in 0...4 {
            let day = d(n)
            let expected = [0, 1, 4].contains(n)
            let filter = TodoDateFilter.custom(day...day)
            XCTAssertEqual(filter.includes(item, today: day, startsOnMonday: true), expected)
            XCTAssertEqual(TodoFilterContext(filter: .init(date: filter), showCompleted: true).includes(item), expected)
            XCTAssertEqual(model.calendarItems(on: day.date()).count, expected ? 1 : 0)
            XCTAssertEqual(model.planningItems(on: day, today: day).count, expected ? 1 : 0)
            XCTAssertEqual(MenuBarAgenda(store: model, now: day.date()).remainingTodos(in: model).count, expected ? 1 : 0)
        }
        XCTAssertEqual(model.planningItems(on: d(5), today: d(5)).count, 1)
        XCTAssertTrue(model.calendarItems(on: d(5).date()).isEmpty)
    }

    func testDailyUndoTargetsTheClickedDayAndKeepsRemainingProgress() {
        let item = sample
        let model = store(item)
        for day in [start, d(4), d(1)] { XCTAssertTrue(model.toggle(item, on: day)) }
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        XCTAssertTrue(model.toggle(item, on: start))
        undo.endUndoGrouping()
        XCTAssertEqual(model.items[0].workedDays, [d(4), d(1)])
        XCTAssertEqual(model.items[0].status, .inProgress)
        XCTAssertFalse(model.items[0].completedByProgress)
        XCTAssertNil(model.items[0].completedAt)
        undo.undo()
        XCTAssertEqual(model.items[0].workedDays, [start, d(4), d(1)])
        XCTAssertTrue(model.items[0].completedByProgress)
        undo.redo()
        XCTAssertEqual(model.items[0].workedDays, [d(4), d(1)])
    }

    func testRecordsAreOrderedUndoableAndManualCompletionCanBeRestored() throws {
        let item = sample
        let model = store(item)
        XCTAssertTrue(model.toggle(item, on: d(4)))
        XCTAssertTrue(model.toggle(item, on: start))
        XCTAssertEqual(model.items[0].status, .inProgress)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        XCTAssertTrue(model.toggle(item, on: d(1)))
        undo.endUndoGrouping()
        XCTAssertTrue(model.items[0].completedByProgress)
        XCTAssertTrue(model.items[0].isCompleted)
        XCTAssertNotNil(model.items[0].completedAt)
        undo.undo()
        XCTAssertEqual(model.items[0].workedDays, [d(4), start])
        undo.redo()
        let complete = model.items[0]
        model.undoManager = nil
        XCTAssertTrue(model.toggle(item))
        XCTAssertEqual(model.items[0].workedDays, [d(4), start])
        XCTAssertTrue(model.toggle(item, on: start))
        XCTAssertTrue(model.toggle(item))
        var manual = model.items[0]
        let expanded = item.dates.setting(d(6)...d(6), selected: true)
        manual.replaceDates(expanded)
        XCTAssertTrue(manual.isCompleted)
        XCTAssertTrue(model.upsert(manual))
        XCTAssertTrue(model.toggle(item))
        XCTAssertEqual(model.items[0].workedDays, [d(4)])
        XCTAssertTrue(model.toggle(item, on: d(4)))
        XCTAssertEqual(model.items[0].status, .notStarted)
        var auto = complete
        auto.replaceDates(expanded)
        XCTAssertEqual(auto.status, .inProgress)
        XCTAssertEqual(auto.dates.count, 4)
        XCTAssertEqual(auto.workedDays.count, 3)
        XCTAssertNil(auto.completedAt)
    }

    func testDragIdentityTracksOnlyMovedDaysAndSurvivesWeekBoundaries() throws {
        let interaction = CalendarDateInteraction()
        let item = sample
        interaction.update(anchor: d(1), target: d(8), item: item, mode: .move)
        let move = try XCTUnwrap(interaction.drag)
        XCTAssertEqual(move.sourceDay(for: item.id, on: d(8)), d(1))
        XCTAssertEqual(move.sourceDay(for: item.id, on: d(4)), d(4))
        XCTAssertEqual(move.sourceDay(for: UUID(), on: d(8)), d(8))
        XCTAssertFalse(move.affects(d(12)...d(18)))
        interaction.update(anchor: d(1), target: d(4), item: item, mode: .move)
        XCTAssertEqual(interaction.drag?.sourceDay(for: item.id, on: d(4)), d(4))
        interaction.release()
        interaction.update(anchor: start, target: d(1), item: item, mode: .move, shift: true)
        let shift = try XCTUnwrap(interaction.drag)
        XCTAssertEqual([1, 2, 5].map { shift.sourceDay(for: item.id, on: d($0)) }, [start, d(1), d(4)])
        interaction.cancel()
        XCTAssertNil(interaction.drag)
    }

    func testDragAndResizeOnlyAffectIntendedDatesAndCopyResetsProgress() {
        var item = sample
        item.toggleWork(on: d(1))
        func change(_ source: Int, _ target: Int, _ mode: CalendarDateDragMode, shift: Bool = false) -> TodoItem {
            CalendarDatePolicy.adjusted(item, anchor: d(source), target: d(target), mode: mode, shift: shift)
        }
        let moved = change(1, 3, .move)
        XCTAssertEqual(moved.dates.runs, [start...start, d(3)...d(4)])
        XCTAssertEqual(moved.workedDays, [d(3)])
        XCTAssertEqual(change(1, 4, .move), item)
        let shifted = change(1, 26, .move, shift: true)
        XCTAssertEqual(shifted.dates, item.dates.shifted(by: 25))
        XCTAssertEqual(shifted.workedDays, [d(26)])
        XCTAssertEqual(change(1, 2, .end).dates.runs, [start...d(2), d(4)...d(4)])
        XCTAssertEqual(change(4, 2, .start).dates.runs, [start...d(4)])
        let copy = CalendarTodoSelection.duplicate(item, on: d(25))
        XCTAssertEqual(copy.dates, shifted.dates)
        XCTAssertNotEqual(copy.id, item.id)
        XCTAssertEqual(copy.estimatedMinutes, 90)
        XCTAssertEqual(copy.status, .notStarted)
        XCTAssertTrue(copy.workedDays.isEmpty)
    }

    func testDeletingMiddleDateConfirmsCrossMidnightAndKeepsExactMidnight() throws {
        var item = sample
        item.toggleWork(on: d(1))
        let model = store(item)
        let midnight = DaySchedule(startDay: start, startMinute: 1380, durationMinutes: 60, content: .todo(item.id))
        let overnight = DaySchedule(startDay: start, startMinute: 1380, durationMinutes: 61, content: .todo(item.id))
        XCTAssertTrue(model.upsertSchedule(midnight))
        XCTAssertTrue(model.upsertSchedule(overnight))
        let selection = CalendarTodoSelection()
        selection.selectedID = item.id
        selection.day = d(1)
        selection.requestDelete(model)
        let request = try XCTUnwrap(selection.dateChange)
        XCTAssertEqual(request.affectedSchedules, [overnight])
        XCTAssertEqual(model.items[0], item)
        XCTAssertTrue(model.confirmDateChange(request, scheduleAction: .keepAsIndependent))
        XCTAssertEqual(model.schedules(for: item.id), [midnight])
        XCTAssertEqual(model.items[0].dates.runs, [start...start, d(4)...d(4)])
        XCTAssertTrue(model.items[0].workedDays.isEmpty)
        XCTAssertFalse(model.confirmDateChange(request, scheduleAction: .delete))
    }

    func testLegacyAndMultiDateBackupRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("todos.json")
        let legacy = TodoItem(title: "Old", startDate: start.date(), dueDate: d(4).date(), status: .inProgress)
        var snapshot = TodoSnapshot(items: [legacy], projects: [], tags: [], settings: .init())
        for version in 1...4 {
            snapshot.version = version
            let restored = try JSONDecoder().decode(TodoSnapshot.self, from: JSONEncoder().encode(snapshot))
            XCTAssertEqual(restored.items.first?.dates.count, 5)
            XCTAssertEqual(restored.items.first?.status, .inProgress)
        }
        try JSONEncoder().encode(snapshot).write(to: file)
        var item = sample
        for day in [start, d(4), d(1)] { item.toggleWork(on: day) }
        do {
            let model = TodoStore(fileURL: file)
            XCTAssertTrue(model.upsert(item))
            let backup = directory.appendingPathComponent("export.json")
            try await model.exportBackup(to: backup)
            let imported = try TodoPersistence.readManualBackup(from: backup)
            XCTAssertEqual(imported.version, 5)
            XCTAssertTrue(model.delete(item))
            try await model.restoreBackup(imported)
        }
        let reload = TodoStore(fileURL: file)
        XCTAssertEqual(reload.item(withID: legacy.id), legacy)
        XCTAssertEqual(reload.item(withID: item.id), item)
        XCTAssertTrue(reload.toggle(item))
        XCTAssertEqual(reload.item(withID: item.id)?.workedDays, [start, d(4)])
        _ = await reload.flushPersistence()
    }

    func testWindowOnlyBuildsSelectedDaysAndJoinsAdjacentCards() throws {
        let key = CalendarWindowSnapshot.Key(revision: 1, firstDay: d(-3), lastDay: d(3),
            timeZoneIdentifier: TimeZone.current.identifier, firstWeekday: 2, visibility: .init(showCompleted: true))
        var item = sample
        item.replaceDates(TodoDates([d(-10000)...d(-9), start...d(1), d(3)...d(10000)]))
        let snapshot = CalendarWindowSnapshot.build(key: key, items: [item], tags: [])
        XCTAssertEqual(snapshot.itemsByDay.count, 3)
        XCTAssertEqual(snapshot.items(inWeek: d(-3)).count, 1)
        let layout = try XCTUnwrap(snapshot.dateLayoutsByWeek[d(-3)])
        let cards = layout.segments.flatMap(\.dailyCards)
        XCTAssertEqual(cards.map(\.firstColumn), [3, 4, 6])
        XCTAssertEqual(cards.map(\.joinsPrevious), [false, true, false])
        XCTAssertEqual(cards.map(\.joinsNext), [true, false, false])
        XCTAssertEqual(Set(cards.map(\.displayID)).count, 3)
    }
}

@MainActor
final class MultiDateWindowTests: XCTestCase {
    private func show(_ host: NSView, size: CGSize) -> NSWindow {
        _ = NSApplication.shared
        let window = DayVDOTestWindow(contentRect: CGRect(origin: CGPoint(x: 180, y: 200), size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.presentForTesting()
        return window
    }

    private func send(_ type: NSEvent.EventType, to window: NSWindow, at point: CGPoint) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        NSApp.sendEvent(event)
    }

    private func capture(_ host: NSView, name: String) throws {
        guard ProcessInfo.processInfo.environment["DAYVDO_CAPTURE_DATE_TESTS"] == "1" else { return }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: "/private/tmp/dayvdo-dates-\(name).png"))
    }

    func testDatePickerDragThenClickCreatesGap() async throws {
        let first = LocalDay(year: 2026, month: 12, day: 10)
        var input = TaskDateInput(item: TodoItem(title: "Report"))
        input.setHasDate(true, defaultDay: first)
        let host = NSHostingView(rootView: TodoDatePicker(input: Binding(get: { input }, set: { input = $0 }),
            presented: .constant(true), startsOnMonday: true))
        let window = show(host, size: host.fittingSize)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(300))
        // December 2026 starts on Tuesday. Target the second week's Thursday and Friday.
        let y = host.bounds.height - 106
        let thursday = CGPoint(x: 140, y: y)
        let friday = CGPoint(x: 176, y: y)
        try send(.leftMouseDown, to: window, at: thursday)
        try await Task.sleep(for: .milliseconds(80))
        try send(.leftMouseDragged, to: window, at: friday)
        try await Task.sleep(for: .milliseconds(80))
        try send(.leftMouseUp, to: window, at: friday)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(input.selection.runs, [first...first.adding(days: 1)])
        let monday = CGPoint(x: 32, y: y - 32)
        try send(.leftMouseDown, to: window, at: monday)
        try send(.leftMouseUp, to: window, at: monday)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(input.selection.runs, [first...first.adding(days: 1), first.adding(days: 4)...first.adding(days: 4)])
        try capture(host, name: "selected")
        try send(.leftMouseDown, to: window, at: friday)
        try send(.leftMouseUp, to: window, at: friday)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(input.selection.count, 2)
        XCTAssertFalse(input.selection.contains(first.adding(days: 1)))
        // January 1 appears in the final Friday column of the fifth row.
        let nextMonth = CGPoint(x: 176, y: y - 96)
        try send(.leftMouseDown, to: window, at: nextMonth)
        try send(.leftMouseUp, to: window, at: nextMonth)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(input.selection.count, 3)
        XCTAssertTrue(input.selection.contains(LocalDay(year: 2027, month: 1, day: 1)))
    }

    func testTodayRingRecordsOnlySelectedDayAndCanReverse() async throws {
        let day = LocalDay(.now)
        var task = TodoItem(title: "写报告")
        task.replaceDates(TodoDates([day...day.adding(days: 1), day.adding(days: 4)...day.adding(days: 4)]))
        let store = TodoStore(practiceSnapshot: .init(items: [task], projects: [], tags: [], settings: .init()))
        let host = NSHostingView(rootView: TodayView(editingItem: .constant(nil), selectedDay: .constant(day),
            hourHeight: .constant(90), timelineScrollMinute: .constant(nil)).environmentObject(store))
        let window = show(host, size: .init(width: 900, height: 520))
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(450))
        for expected in [[day], []] {
            let point = CGPoint(x: 652, y: 427)
            try send(.leftMouseDown, to: window, at: point)
            try send(.leftMouseUp, to: window, at: point)
            try await Task.sleep(for: .milliseconds(350))
            XCTAssertEqual(store.items[0].workedDays, expected)
            XCTAssertFalse(store.items[0].isCompleted)
            if !expected.isEmpty { try capture(host, name: "today") }
        }
    }
}
