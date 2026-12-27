import AppKit
import Observation
import SwiftUI
import XCTest
@testable import DayVDO

@MainActor
final class TimelineInteractionWindowTests: XCTestCase {
    private let day = LocalDay(year: 2026, month: 10, day: 5)

    func testNewArrangementSnapsAtBothEdgesAndKeepsPreviewOnRelease() throws {
        let next = DaySchedule(startDay: day, startMinute: 660, durationMinutes: 30,
                               content: .independent(title: "Next", notes: ""))
        let fixture = makeWindow(additionalSchedules: [next], acceptsActivationDrag: true)
        defer { close(fixture) }
        // At this zoom the 10:00 and 11:00 edges are at 192 and 282 points.
        func point(_ y: CGFloat) -> CGPoint { screenPoint(x: 330, yFromTop: y, in: fixture.window) }
        mouse(.leftMouseDown, at: point(201), in: fixture.window)
        mouse(.leftMouseDragged, at: point(210), in: fixture.window)
        mouse(.leftMouseDragged, at: point(273), in: fixture.window)
        settle()
        mouse(.leftMouseDragged, at: point(269), in: fixture.window)
        settle()
        mouse(.leftMouseUp, at: point(269), in: fixture.window)
        settle()
        let draft = try XCTUnwrap(fixture.probe.draft)
        XCTAssertEqual(draft.startMinute, 600)
        XCTAssertEqual(draft.endMinute, 660)
        XCTAssertEqual(fixture.store.schedules.count, 2)
    }

    func testBlankTimelineClickDoesNotOpenCreationDraft() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        fixture.store.settings.defaultScheduleMinutes = 37
        settle()
        click(screenPoint(x: 300, yFromTop: 260, in: fixture.window), in: fixture.window)
        settle()
        XCTAssertNil(fixture.probe.draft)
        XCTAssertNil(fixture.probe.presentation)
        XCTAssertEqual(fixture.store.schedules, [fixture.schedule])
    }

    func testBlankTimelineClickClearsSelectionBeforeDelete() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let card = screenPoint(x: 620, yFromTop: 145, in: fixture.window)
        for x: CGFloat in [300, 20] {
            click(card, in: fixture.window)
            settle()
            click(screenPoint(x: x, yFromTop: 260, in: fixture.window), in: fixture.window)
            settle()
            pressDelete(in: fixture.window)
            settle()
            XCTAssertEqual(fixture.store.schedules, [fixture.schedule])
        }
        click(card, in: fixture.window)
        settle()
        pressDelete(in: fixture.window)
        settle()
        XCTAssertTrue(fixture.store.schedules.isEmpty)
    }

    func testConsecutiveArrangementsKeepTheirAbsoluteTimeHitRegions() throws {
        let additional = [(600, 30), (630, 25), (655, 90)].map { minute, duration in
            DaySchedule(startDay: day, startMinute: minute, durationMinutes: duration,
                content: .independent(title: "Plan \(minute)", notes: ""))
        }
        let fixture = makeWindow(additionalSchedules: additional)
        defer { close(fixture) }
        let schedules = [fixture.schedule] + additional
        let view = try XCTUnwrap(fixture.window.contentView)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scaleX = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / view.bounds.height
        for schedule in schedules {
            let middle = CGFloat(schedule.startMinute - 480) * 1.5 + 12
                + CGFloat(schedule.durationMinutes) * 0.75
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(620 * scaleX), y: Int(middle * scaleY)))
            assertCardPaint(color, schedule: schedule)
        }
        if let path = ProcessInfo.processInfo.environment["DAYVDO_TIMELINE_SNAPSHOT"] {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        for schedule in schedules {
            let middle = CGFloat(schedule.startMinute - 480) * 1.5 + 12
                + CGFloat(schedule.durationMinutes) * 0.75
            doubleClick(screenPoint(x: 620, yFromTop: middle, in: fixture.window), in: fixture.window)
            settle()
            XCTAssertEqual(fixture.probe.presentation?.scheduleID, schedule.id,
                "Card hit region must match its time, without stacking previous card heights")
            if let editor = editorWindow(fixture) { escape(in: editor); settle() }
        }
        XCTAssertEqual(Set(fixture.store.schedules.map(\.id)), Set(schedules.map(\.id)))
    }

    func testWeekArrangementsPaintAtTheirAbsoluteTimes() throws {
        let additional = [(600, 30), (630, 25), (655, 90)].map { minute, duration in
            DaySchedule(startDay: day, startMinute: minute, durationMinutes: duration,
                content: .independent(title: "Plan \(minute)", notes: ""))
        }
        let fixture = makeWindow(additionalSchedules: additional)
        defer { close(fixture) }
        let host = NSHostingView(rootView: CalendarWeekTimeline(week: day,
            visibility: .init(showCompleted: true), hourHeight: .constant(90),
            scrollMinute: .constant(480), presentationCache: CalendarWeekPresentationCache(),
            editTodo: { _ in }).environmentObject(fixture.store))
        fixture.window.contentView = host
        settle()
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scaleX = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / host.bounds.height
        for schedule in [fixture.schedule] + additional {
            let middle = CGFloat(schedule.startMinute - 480) * 1.5 + 12
                + CGFloat(schedule.durationMinutes) * 0.75
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(130 * scaleX), y: Int(middle * scaleY)))
            assertCardPaint(color, schedule: schedule)
        }
    }

    func testWeekTimelineBlankClickDoesNotShowFocusBorder() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let host = NSHostingView(rootView: CalendarWeekView(
            calendar: AppCalendar.make(locale: L10n.locale, startsOnMonday: true),
            visibility: .init(showCompleted: true), selectedDate: .constant(day.date()),
            position: CalendarWeekViewportPosition(scrollMinute: 480), windowCache: CalendarWindowCache(),
            presentationCache: CalendarWeekPresentationCache(), createTodo: { _, _ in }, changeTodo: { _ in },
            editTodo: { _ in }, showMore: { _ in })
            .environmentObject(fixture.store).environmentObject(CalendarTodoSelection()))
        fixture.window.contentView = host
        settle()

        func viewport(in view: NSView) -> CalendarWeekNativeViewport? {
            (view as? CalendarWeekNativeViewport) ?? view.subviews.lazy.compactMap { viewport(in: $0) }.first
        }
        XCTAssertEqual(try XCTUnwrap(viewport(in: host)).scroll.focusRingType, .none)
        XCTAssertTrue(fixture.window.makeFirstResponder(nil))
        let responder = fixture.window.firstResponder
        for x: CGFloat in [300, 34] {
            click(screenPoint(x: x, yFromTop: host.bounds.height - 34, in: fixture.window), in: fixture.window)
            settle()
            XCTAssertTrue(fixture.window.firstResponder === responder)
        }
    }

    func testBothTimelinesResizeFromTheTopAndBottomEdges() throws {
        for week in [false, true] {
            let fixture = makeWindow(acceptsActivationDrag: true)
            defer { close(fixture) }
            let window = fixture.window
            if week {
                window.contentView = NSHostingView(rootView: CalendarWeekTimeline(week: day,
                    visibility: .init(showCompleted: true), hourHeight: .constant(90),
                    scrollMinute: .constant(480), presentationCache: CalendarWeekPresentationCache(),
                    editTodo: { _ in }).allowsWindowActivationEvents(true).environmentObject(fixture.store))
                settle()
            }
            func point(_ y: CGFloat) -> CGPoint {
                screenPoint(x: week ? 130 : 330, yFromTop: y, in: window)
            }
            func resize(at y: CGFloat) throws -> DaySchedule {
                mouse(.leftMouseDown, at: point(y), in: window)
                mouse(.leftMouseDragged, at: point(y + 7), in: window)
                mouse(.leftMouseDragged, at: point(y + 15), in: window)
                mouse(.leftMouseUp, at: point(y + 15), in: window)
                settle()
                return try XCTUnwrap(fixture.store.schedule(withID: fixture.schedule.id))
            }
            // 09:00–10:00 occupies y=102...192 at 90 pt/hour. Drag each edge by 10 minutes.
            let start = try resize(at: 104)
            XCTAssertEqual(start.startMinute, 550, "week=\(week)")
            XCTAssertEqual(start.endMinute, 600, "week=\(week)")
            let end = try resize(at: 190)
            XCTAssertEqual(end.startMinute, 550, "week=\(week)")
            XCTAssertEqual(end.endMinute, 610, "week=\(week)")
        }
    }

    func testWeekArrangementCanMoveAcrossDaysAndCancelAnotherMove() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let cache = CalendarWeekPresentationCache()
        fixture.window.contentView = NSHostingView(rootView: CalendarWeekTimeline(week: day,
            visibility: .init(showCompleted: true), hourHeight: .constant(90),
            scrollMinute: .constant(480), presentationCache: cache,
            editTodo: { _ in }).allowsWindowActivationEvents(true).environmentObject(fixture.store))
        settle()

        let source = screenPoint(x: 130, yFromTop: 145, in: fixture.window)
        let target = screenPoint(x: 220, yFromTop: 175, in: fixture.window)
        mouse(.leftMouseDown, at: source, in: fixture.window)
        mouse(.leftMouseDragged, at: screenPoint(x: 137, yFromTop: 151, in: fixture.window),
              in: fixture.window)
        mouse(.leftMouseDragged, at: target, in: fixture.window)
        settle()
        XCTAssertEqual(cache.dragPreview?.startDay, day.adding(days: 1))
        XCTAssertEqual(fixture.store.schedule(withID: fixture.schedule.id), fixture.schedule)
        mouse(.leftMouseUp, at: target, in: fixture.window)
        settle()
        let moved = try XCTUnwrap(fixture.store.schedule(withID: fixture.schedule.id))
        XCTAssertEqual(moved.startDay, day.adding(days: 1))
        XCTAssertEqual(moved.startMinute, 560)
        XCTAssertNil(cache.dragPreview)

        mouse(.leftMouseDown, at: target, in: fixture.window)
        mouse(.leftMouseDragged, at: source, in: fixture.window)
        settle()
        XCTAssertNotNil(cache.dragPreview)
        escape(in: fixture.window)
        mouse(.leftMouseUp, at: source, in: fixture.window)
        settle()
        XCTAssertNil(cache.dragPreview)
        XCTAssertEqual(fixture.store.schedule(withID: moved.id), moved)

        let bottomHandle = screenPoint(x: 220, yFromTop: 218, in: fixture.window)
        let extended = screenPoint(x: 220, yFromTop: 248, in: fixture.window)
        mouse(.leftMouseDown, at: bottomHandle, in: fixture.window)
        mouse(.leftMouseDragged, at: extended, in: fixture.window)
        settle()
        XCTAssertEqual(cache.dragPreview?.durationMinutes, 80)
        mouse(.leftMouseUp, at: extended, in: fixture.window)
        settle()
        XCTAssertEqual(fixture.store.schedule(withID: moved.id)?.durationMinutes, 80)

        let blank = screenPoint(x: 310, yFromTop: 270, in: fixture.window)
        let blankEnd = screenPoint(x: 310, yFromTop: 315, in: fixture.window)
        for _ in 0..<2 {
            click(blank, in: fixture.window)
            settle()
            XCTAssertNil(editorWindow(fixture), "Clicking empty time must not open a creation editor")
        }
        mouse(.leftMouseDown, at: blank, in: fixture.window)
        mouse(.leftMouseDragged, at: blankEnd, in: fixture.window)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        mouse(.leftMouseUp, at: blankEnd, in: fixture.window)
        settle()
        XCTAssertNotNil(editorWindow(fixture))
        XCTAssertEqual(fixture.store.schedules.count, 1, "Creating a draft must wait for confirmation")
    }

    private func assertCardPaint(_ color: NSColor, schedule: DaySchedule,
                                 file: StaticString = #filePath, line: UInt = #line) {
        if schedule.todoID == nil {
            // Independent cards use secondaryLabelColor (itself translucent)
            // at 14% opacity. These sample points avoid text, borders and grid lines.
            XCTAssertEqual(color.alphaComponent, NSColor.secondaryLabelColor.alphaComponent * 0.14,
                accuracy: 0.01, "Card must paint at minute \(schedule.startMinute)", file: file, line: line)
        } else {
            XCTAssertGreaterThan(color.alphaComponent, 0.1,
                "Linked card must paint at minute \(schedule.startMinute)", file: file, line: line)
        }
    }

    func testWeekPracticeAdvancesOnlyWhenTheArrangementEditorOpens() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let guide = OnboardingSession(formal: fixture.store)
        guide.open()
        guide.startTour()
        let practice = try XCTUnwrap(guide.practice)
        let day = guide.progress.day
        let item = TodoItem(title: "Practice task", dueDate: day.date())
        guide.bindDraft(item.id)
        XCTAssertTrue(practice.upsert(item))
        guide.acknowledgeTimeline()
        let schedule = DaySchedule(startDay: day, startMinute: 540, durationMinutes: 60, content: .todo(item.id))
        XCTAssertTrue(practice.upsertSchedule(schedule))
        guide.displayed(.calendar, week: false)
        guide.displayed(.calendar, week: true)
        fixture.window.contentView = NSHostingView(rootView: CalendarWeekTimeline(week: day,
            visibility: .init(showCompleted: true), hourHeight: .constant(90),
            scrollMinute: .constant(480), presentationCache: CalendarWeekPresentationCache(),
            editTodo: { _ in }).environmentObject(practice).environment(\.lessonSession, guide))
        settle()
        let block = screenPoint(x: 128, yFromTop: 145, in: fixture.window)
        let title = screenPoint(x: 95, yFromTop: 113, in: fixture.window)
        let originalWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        click(block, in: fixture.window)
        settle()
        XCTAssertEqual(Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)).subtracting(originalWindows), [])
        XCTAssertEqual(guide.progress.step, .locate)

        doubleClick(title, in: fixture.window)
        settle()
        let taskEditor = try XCTUnwrap(editorWindow(fixture))
        XCTAssertEqual(guide.progress.step, .locate)
        escape(in: taskEditor)
        settle()

        doubleClick(block, in: fixture.window)
        settle()
        XCTAssertNotNil(editorWindow(fixture))
        XCTAssertEqual(guide.progress.step, .complete)
        XCTAssertEqual(practice.schedule(withID: schedule.id), schedule)
    }

    func testBothTimelinesAnchorTheSameArrangementEditorToTheDoubleClick() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        var todayFrames: [CGRect] = []
        var todayTaskFrame: CGRect?
        for week in [false, true] {
            if week {
                fixture.window.contentView = NSHostingView(rootView: CalendarWeekTimeline(week: day,
                    visibility: .init(showCompleted: true), hourHeight: .constant(90),
                    scrollMinute: .constant(480), presentationCache: CalendarWeekPresentationCache(),
                    editTodo: { _ in }).environmentObject(fixture.store))
                settle()
            }
            // Both clicks are inside the same 09:00 block in a viewport scrolled to 08:00.
            var frames: [CGRect] = []
            for (x, y): (CGFloat, CGFloat) in [(80, 141), (128, 166)] {
                let point = screenPoint(x: x, yFromTop: y, in: fixture.window)
                doubleClick(point, in: fixture.window)
                settle()
                let popover = try XCTUnwrap(editorWindow(fixture), "Missing editor for week=\(week), x=\(x), y=\(y)")
                frames.append(popover.frame)
                escape(in: popover)
                settle()
            }
            XCTAssertEqual(frames[1].minX - frames[0].minX, 48, accuracy: 2)
            XCTAssertEqual(frames[1].minY - frames[0].minY, -25, accuracy: 2)
            var firstTaskFrame: CGRect?
            for x: CGFloat in [95, 114] {
                doubleClick(screenPoint(x: x, yFromTop: 113, in: fixture.window), in: fixture.window)
                settle()
                let taskWindow = try XCTUnwrap(editorWindow(fixture))
                let titleField = try XCTUnwrap(fields(in: try XCTUnwrap(taskWindow.contentView))
                    .first { $0.stringValue == fixture.item.title })
                XCTAssertNil(fixture.window.attachedSheet)
                if let firstTaskFrame {
                    XCTAssertEqual(taskWindow.frame.minX - firstTaskFrame.minX, 19, accuracy: 2)
                } else {
                    firstTaskFrame = taskWindow.frame
                    if let todayTaskFrame { XCTAssertEqual(taskWindow.frame, todayTaskFrame) }
                    else { todayTaskFrame = taskWindow.frame }
                }
                if week && x == 114 {
                    edit(titleField, text: "Updated from calendar", in: taskWindow)
                    let submit = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: taskWindow.windowNumber, context: nil, characters: "\r",
                        charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
                    dispatch(submit)
                    settle()
                    XCTAssertEqual(fixture.store.item(withID: fixture.item.id)?.title, "Updated from calendar")
                } else {
                    escape(in: taskWindow)
                    settle()
                }
            }
            if week {
                for (actual, expected) in zip(frames, todayFrames) {
                    XCTAssertEqual(actual.minX, expected.minX, accuracy: 2)
                    XCTAssertEqual(actual.minY, expected.minY, accuracy: 2)
                    XCTAssertEqual(actual.size, expected.size)
                }
            } else {
                todayFrames = frames
            }
        }
    }

    func testBothTimelinesMoveTheOpenArrangementEditorWhenScrolling() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        for week in [false, true] {
            if week {
                fixture.window.contentView = NSHostingView(rootView: CalendarWeekTimeline(week: day,
                    visibility: .init(showCompleted: true), hourHeight: .constant(90),
                    scrollMinute: .constant(480), presentationCache: CalendarWeekPresentationCache(),
                    editTodo: { _ in }).environmentObject(fixture.store))
                settle()
            }
            let root = try XCTUnwrap(fixture.window.contentView)
            let scroll = try XCTUnwrap(timelineScrollView(in: root))
            doubleClick(screenPoint(x: 90, yFromTop: 141, in: fixture.window), in: fixture.window)
            settle()
            let editor = try XCTUnwrap(editorWindow(fixture), "Missing editor for week=\(week)")
            let originalFrame = editor.frame
            let clip = scroll.contentView
            let oldOffset = clip.bounds.minY
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: oldOffset + 36))
            scroll.reflectScrolledClipView(clip)
            settle()
            XCTAssertEqual(clip.bounds.minY - oldOffset, 36, accuracy: 1)
            XCTAssertTrue(editorWindow(fixture) === editor, "Scrolling must retain the open editor")
            XCTAssertEqual(editor.frame.minY - originalFrame.minY, 36, accuracy: 2, "week=\(week)")
            XCTAssertEqual(editor.frame.minX, originalFrame.minX, accuracy: 2)
            escape(in: editor)
            settle()
        }
    }

    private func timelineScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, (scroll.documentView?.bounds.height ?? 0) > 1500 { return scroll }
        return view.subviews.lazy.compactMap { self.timelineScrollView(in: $0) }.first
    }

    func testWeekPopoverFollowsTheNativeHorizontalViewport() throws {
        let schedule = DaySchedule(startDay: day.adding(days: 2), startMinute: 540, durationMinutes: 60,
                                   content: .independent(title: "Horizontal scroll", notes: ""))
        let fixture = makeWindow(additionalSchedules: [schedule])
        defer { close(fixture) }
        let cache = CalendarWeekPresentationCache()
        let host = NSHostingView(rootView: CalendarWeekDateViewport(week: day, firstDay: day, leadingInset: 54,
            settledAtDay: { _ in }) { week in
                CalendarWeekTimeline(week: week, visibility: .init(showCompleted: true), hourHeight: .constant(90),
                    scrollMinute: .constant(480), presentationCache: cache, gutter: 0, editTodo: { _ in })
                    .environmentObject(fixture.store)
            })
        fixture.window.contentView = host
        settle()
        let pager = try XCTUnwrap(weekPager(in: host))
        let x = pager.leadingInset + 2.5 * pager.columnWidth
        doubleClick(screenPoint(x: x, yFromTop: 141, in: fixture.window), in: fixture.window)
        settle()
        let editor = try XCTUnwrap(editorWindow(fixture))
        let initial = editor.frame
        let oldOffset = pager.contentView.bounds.minX
        pager.scroll(to: CGPoint(x: oldOffset + pager.columnWidth, y: 0), animated: false) {}
        settle()
        XCTAssertTrue(editorWindow(fixture) === editor)
        XCTAssertEqual(editor.frame.minX - initial.minX, -pager.columnWidth, accuracy: 2)
        XCTAssertEqual(editor.frame.minY, initial.minY, accuracy: 2)
        escape(in: editor)
        settle()
    }

    private func weekPager(in view: NSView) -> CalendarWeekHorizontalScrollView? {
        (view as? CalendarWeekHorizontalScrollView) ?? view.subviews.lazy.compactMap { self.weekPager(in: $0) }.first
    }

    private func pressDelete(in window: NSWindow) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}",
            isARepeat: false, keyCode: 51)!
        dispatch(event)
    }

    func testSavedHorizontalPositionUpdatesNativeCardHitRegions() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        for index in 0..<2 {
            XCTAssertTrue(fixture.store.upsertSchedule(DaySchedule(startDay: day, startMinute: 540,
                durationMinutes: 60, content: .independent(title: "Overlap \(index)", notes: ""))))
        }
        settle()
        for targetColumn in [0, 1, 2, 0] {
            var moved = fixture.schedule
            moved.setHorizontalPosition((Double(targetColumn) + 0.5) / 3)
            XCTAssertTrue(fixture.store.upsertSchedule(moved))
            settle()
            let width: CGFloat = (680 - 54 - 8) / 3
            doubleClick(screenPoint(x: 54 + (CGFloat(targetColumn) + 0.5) * width,
                yFromTop: 145, in: fixture.window), in: fixture.window)
            settle()
            XCTAssertEqual(fixture.probe.presentation?.scheduleID, moved.id)
            XCTAssertEqual(fixture.probe.presentation?.mode, .editor)
            escape(in: try XCTUnwrap(editorWindow(fixture)))
            settle()
        }
    }

    func testMouseClicksRouteTitleAndBackgroundExclusivelyAndKeepStatusButtonWorking() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        // Fixed 680-point viewport, 90 points/hour, restored to 08:00.
        // Coordinates were checked against the rendered native window.
        let title = screenPoint(x: 150, yFromTop: 113, in: fixture.window)
        let background = screenPoint(x: 620, yFromTop: 145, in: fixture.window)
        click(background, in: fixture.window)
        settle()
        XCTAssertNil(fixture.probe.presentation)
        XCTAssertNil(fixture.probe.editingItem)
        doubleClick(title, in: fixture.window)
        settle()
        XCTAssertEqual(fixture.probe.presentation?.mode, .todoEditor)
        XCTAssertNil(fixture.probe.editingItem)
        escape(in: try XCTUnwrap(editorWindow(fixture)))
        settle()
        doubleClick(background, in: fixture.window)
        settle()
        XCTAssertEqual(fixture.probe.presentation?.mode, .editor)
        XCTAssertTrue(fixture.probe.editedIDs.isEmpty)
        escape(in: try XCTUnwrap(editorWindow(fixture)))
        settle()
        XCTAssertNil(fixture.probe.presentation)
        click(screenPoint(x: 67, yFromTop: 113, in: fixture.window), in: fixture.window)
        settle()
        XCTAssertTrue(fixture.store.item(withID: fixture.item.id)?.isCompleted == true)
        XCTAssertNil(fixture.probe.presentation)
    }

    func testEscapeWithFocusedInputDiscardsNewArrangementAndCanReopen() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let draft = DaySchedule(startDay: day, startMinute: 720, durationMinutes: 30,
                                content: .independent(title: "", notes: ""))
        for forwardsToParent in [false, true] {
            fixture.probe.draft = draft
            settle()
            let popup = try XCTUnwrap(editorWindow(fixture))
            let field = try XCTUnwrap(fields(in: try XCTUnwrap(popup.contentView)).first)
            edit(field, text: "Unsaved arrangement", in: popup)
            escape(in: forwardsToParent ? fixture.window : popup)
            settle()
            XCTAssertNil(fixture.probe.draft)
            XCTAssertEqual(fixture.store.schedules, [fixture.schedule])
        }
        escape(in: fixture.window)
        settle()
        XCTAssertEqual(fixture.store.schedules, [fixture.schedule])
    }

    func testProjectDeadlinePickerStaysInPlaceAcrossMonths() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let project = TodoProject(title: "Project", dueDate: day.date())
        let window = fixture.window
        window.contentView = NSHostingView(rootView: ProjectEditorView(project: project, isEditing: true) { _ in true }
            .environmentObject(fixture.store))
        settle()
        let content = try XCTUnwrap(window.contentView)
        let height = content.bounds.height / 2 + content.fittingSize.height / 2
        click(screenPoint(x: content.bounds.midX + 205, yFromTop: height - 80, in: window), in: window)
        settle()
        let popup = try XCTUnwrap(window.childWindows?.first(where: \.isVisible))
        func calendar(in view: NSView) -> NSDatePicker? {
            if let picker = view as? NSDatePicker { return picker }
            return view.subviews.lazy.compactMap { calendar(in: $0) }.first
        }
        let picker = try XCTUnwrap(calendar(in: try XCTUnwrap(popup.contentView)))
        let initial = popup.frame
        for offset in [18, -31, 90] {
            picker.dateValue = day.adding(days: offset).date()
            XCTAssertTrue(picker.sendAction(try XCTUnwrap(picker.action), to: picker.target))
            RunLoop.main.run(until: Date().addingTimeInterval(0.24))
            XCTAssertTrue(popup.isVisible)
            XCTAssertEqual(popup.frame, initial)
        }
        escape(in: popup)
    }

    func testTaskDateGridStaysUnderPointerAcrossChangesToSummaryWidth() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let item = TodoItem(title: "Change dates", dueDate: day.date())
        let (sheet, picker) = try openTaskDatePicker(for: item, in: fixture)
        func grid(in view: NSView) -> NSView? {
            if view.bounds.size == CGSize(width: 252, height: 192), view.isFlipped { return view }
            return view.subviews.lazy.compactMap { grid(in: $0) }.first
        }
        let board = try XCTUnwrap(grid(in: try XCTUnwrap(picker.contentView)))
        func screenFrame() -> CGRect {
            picker.convertToScreen(board.convert(board.bounds, to: nil))
        }
        let initial = screenFrame()
        // October 5, 2026 is a Monday. Add a contiguous and a separate date,
        // then deselect them, without recalculating the pointer from the popover.
        for column in [1, 4, 1, 4, 0, 3] {
            let point = CGPoint(x: initial.minX + CGFloat(column * 36 + 18), y: initial.maxY - 48)
            click(point, in: picker)
            RunLoop.main.run(until: Date().addingTimeInterval(0.24))
            XCTAssertTrue(picker.isVisible)
            XCTAssertEqual(screenFrame(), initial)
        }
        let first = CGPoint(x: initial.minX + 18, y: initial.maxY - 48)
        let second = CGPoint(x: first.x + 36, y: first.y)
        mouse(.leftMouseDown, at: first, in: picker)
        mouse(.leftMouseDragged, at: second, in: picker)
        mouse(.leftMouseUp, at: second, in: picker)
        settle()
        XCTAssertEqual(screenFrame(), initial)
        escape(in: picker)
        settle()
        let height = try XCTUnwrap(sheet.contentView).bounds.height
        click(screenPoint(x: 460, yFromTop: height - 26, in: sheet), in: sheet)
        settle()
        let saved = try XCTUnwrap(fixture.store.item(withID: item.id))
        let separate = day.adding(days: 3)
        XCTAssertEqual(saved.dates, TodoDates([day...day.adding(days: 1), separate...separate]))
    }

    func testTaskEditorEscapeClosesNestedPickerBeforeDiscardingTaskDraft() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        let (sheet, picker) = try openTaskDatePicker(for: fixture.item, in: fixture)
        if !DayVDOTestWindow.visibleTests {
            XCTAssertFalse(NSApp.isActive)
            XCTAssertLessThan(picker.level.rawValue, Int(CGWindowLevelForKey(.desktopWindow)))
        }
        escape(in: picker)
        settle()
        XCTAssertNotNil(fixture.probe.editingItem)
        XCTAssertTrue(sheet.isVisible)
        let field = try XCTUnwrap(fields(in: try XCTUnwrap(sheet.contentView)).first)
        edit(field, text: "Unsaved task name", in: sheet)
        escape(in: sheet)
        settle()
        XCTAssertNil(fixture.probe.editingItem)
        XCTAssertEqual(fixture.store.item(withID: fixture.item.id), fixture.item)
    }

    func testTimeTextAndIndependentTitleOpenOnlyArrangementEditor() throws {
        let fixture = makeWindow()
        defer { close(fixture) }
        doubleClick(screenPoint(x: 90, yFromTop: 129, in: fixture.window), in: fixture.window)
        settle()
        XCTAssertEqual(fixture.probe.presentation?.mode, .editor)
        XCTAssertTrue(fixture.probe.editedIDs.isEmpty)
        escape(in: try XCTUnwrap(editorWindow(fixture)))
        settle()
        var independent = fixture.schedule
        independent.content = .independent(title: "Independent", notes: "Original notes")
        XCTAssertTrue(fixture.store.upsertSchedule(independent))
        settle()
        doubleClick(screenPoint(x: 90, yFromTop: 113, in: fixture.window), in: fixture.window)
        settle()
        XCTAssertEqual(fixture.probe.presentation?.mode, .editor)
        XCTAssertTrue(fixture.probe.editedIDs.isEmpty)
        let popup = try XCTUnwrap(editorWindow(fixture))
        edit(try XCTUnwrap(fields(in: try XCTUnwrap(popup.contentView)).first), text: "Unsaved name", in: popup)
        escape(in: popup)
        settle()
        XCTAssertNil(fixture.probe.presentation)
        XCTAssertEqual(fixture.store.schedules, [independent])
    }

    func testContextMenuHasEditTaskAndOpensLatestTask() throws {
        try DayVDOTestWindow.requireVisibleDesktop("system context menu")
        let fixture = makeWindow()
        defer { close(fixture) }
        var renamed = fixture.item
        renamed.title = "Latest task name"
        XCTAssertTrue(fixture.store.upsert(renamed))
        settle()
        let observer = TimelineMenuObserver(probe: fixture.probe)
        NotificationCenter.default.addObserver(observer, selector: #selector(TimelineMenuObserver.didStartMenu(_:)),
            name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(observer) }
        let point = fixture.window.convertPoint(fromScreen: screenPoint(x: 620, yFromTop: 145, in: fixture.window))
        dispatch(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        settle()
        XCTAssertTrue(fixture.probe.menuTitles.contains(L10n.string("编辑任务")))
        XCTAssertTrue(fixture.probe.menuTitles.contains(L10n.string("编辑安排")))
        XCTAssertTrue(fixture.probe.menuTitles.contains(L10n.string("移除安排")))
        XCTAssertEqual(fixture.probe.editingItem, renamed)
        XCTAssertNil(fixture.probe.presentation)
    }

    private struct Fixture {
        var store: TodoStore
        var item: TodoItem
        var schedule: DaySchedule
        var probe: TimelineWindowProbe
        var window: NSWindow
    }

    private func makeWindow(additionalSchedules: [DaySchedule] = [], acceptsActivationDrag: Bool? = nil) -> Fixture {
        _ = NSApplication.shared
        let store = TodoStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("DayVDO-Interaction-\(UUID())/todos.json"))
        let item = TodoItem(title: "Window interaction task", dueDate: day.date())
        XCTAssertTrue(store.upsert(item))
        let schedule = DaySchedule(startDay: day, startMinute: 540, durationMinutes: 60, content: .todo(item.id))
        XCTAssertTrue(store.upsertSchedule(schedule))
        for value in additionalSchedules { XCTAssertTrue(store.upsertSchedule(value)) }
        let probe = TimelineWindowProbe()
        let window = DayVDOTestWindow(contentRect: NSRect(x: 180, y: 180, width: 680, height: 560),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: TimelineWindowHarness(day: day, probe: probe)
            // XCTest may deliver the first drag while its window is inactive.
            .allowsWindowActivationEvents(acceptsActivationDrag)
            .environmentObject(store))
        window.presentForTesting()
        settle()
        return Fixture(store: store, item: item, schedule: schedule, probe: probe, window: window)
    }


    private func close(_ fixture: Fixture) {
        fixture.probe.presentation = nil
        fixture.probe.draft = nil
        fixture.probe.editingItem = nil
        settle()
        fixture.window.close()
    }

    private func openTaskDatePicker(for item: TodoItem, in fixture: Fixture) throws -> (NSWindow, NSWindow) {
        fixture.probe.editingItem = item
        settle()
        let sheet = try XCTUnwrap(fixture.window.attachedSheet)
        // The date control is directly above the duration fields. Measure
        // from the bottom to accommodate changes in the editor header.
        let sheetHeight = try XCTUnwrap(sheet.contentView).bounds.height
        click(screenPoint(x: 440, yFromTop: sheetHeight - 218, in: sheet), in: sheet)
        settle()
        let picker = try XCTUnwrap(sheet.childWindows?.first(where: \.isVisible))
        return (sheet, picker)
    }

    private func editorWindow(_ fixture: Fixture) -> NSWindow? {
        (NSApp.windows + (fixture.window.childWindows ?? [])).first {
            $0.isVisible && $0 !== fixture.window && $0 !== fixture.window.attachedSheet
                && hasEditorControls(in: $0.contentView ?? NSView())
        }
    }

    private func hasEditorControls(in view: NSView) -> Bool {
        // Linked tasks keep their title read-only; their editor can consist
        // entirely of native date pickers, without an editable text field.
        if view is NSDatePicker { return true }
        if let field = view as? NSTextField, field.isEditable { return true }
        return view.subviews.contains { hasEditorControls(in: $0) }
    }

    private func fields(in view: NSView) -> [NSTextField] {
        let own = (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil }
        return (own.map { [$0] } ?? []) + view.subviews.flatMap(fields(in:))
    }

    private func screenPoint(x: CGFloat, yFromTop: CGFloat, in window: NSWindow) -> CGPoint {
        let view = window.contentView!
        let point = CGPoint(x: x, y: view.isFlipped ? yFromTop : view.bounds.height - yFromTop)
        return window.convertPoint(toScreen: view.convert(point, to: nil))
    }

    private func edit(_ field: NSTextField, text: String, in window: NSWindow) {
        window.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
        } else {
            XCTFail("Expected a focused native text editor")
        }
    }

    private func click(_ screenPoint: CGPoint, in window: NSWindow, count: Int = 1) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            mouse(type, at: screenPoint, in: window, count: count)
        }
    }

    private func mouse(_ type: NSEvent.EventType, at screenPoint: CGPoint, in window: NSWindow, count: Int = 1) {
        let event = NSEvent.mouseEvent(with: type, location: window.convertPoint(fromScreen: screenPoint), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
        dispatch(event)
    }

    private func doubleClick(_ point: CGPoint, in window: NSWindow) {
        click(point, in: window)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        click(point, in: window, count: 2)
    }

    private func escape(in window: NSWindow) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        dispatch(event)
    }

    private func dispatch(_ event: NSEvent) {
        NSApp.postEvent(event, atStart: true)
        if let queued = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.1),
                                       inMode: .default, dequeue: true) {
            NSApp.sendEvent(queued)
        }
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(max(0.65, NSEvent.doubleClickInterval + 0.1))) }
}

@MainActor
@Observable
private final class TimelineWindowProbe {
    var presentation: SchedulePopoverRequest?
    var draft: DaySchedule?
    var editingItem: TodoItem?
    var editedIDs: [UUID] = []
    var menuTitles: [String] = []
}

@MainActor
private final class TimelineMenuObserver: NSObject {
    let probe: TimelineWindowProbe
    init(probe: TimelineWindowProbe) { self.probe = probe }

    @objc func didStartMenu(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        probe.menuTitles = menu.items.map(\.title)
        let index = menu.items.firstIndex { $0.title == L10n.string("编辑任务") }
        DispatchQueue.main.async {
            menu.cancelTrackingWithoutAnimation()
            if let index { menu.performActionForItem(at: index) }
        }
    }
}

private struct TimelineWindowHarness: View {
    @EnvironmentObject private var store: TodoStore
    let day: LocalDay
    @Bindable var probe: TimelineWindowProbe

    var body: some View {
        DayTimelineView(day: day, hourHeight: .constant(90), restoredScrollMinute: .constant(480), now: day.date(),
            presentation: $probe.presentation,
            create: { minute, duration, horizontal in
                probe.draft = DaySchedule(startDay: day, startMinute: minute, durationMinutes: duration,
                                          content: .independent(title: "", notes: ""),
                                          horizontalPosition: horizontal, horizontalPositionUpdatedAt: .now)
            }, dropTodo: { _, _, _ in }, editTodo: {
                probe.editedIDs.append($0.id)
                probe.editingItem = $0
            }, activityChanged: { _ in })
        .popover(item: $probe.draft) { schedule in
            ScheduleEditorView(schedule: schedule, close: { probe.draft = nil }, editTodo: { _ in })
        }
        .sheet(item: $probe.editingItem) { item in
            TodoEditorView(item: item, isEditing: true) { store.upsert($0) }
        }
        .editorEscapeDismissal(enabled: probe.draft != nil || probe.presentation != nil) {
            probe.draft = nil
            probe.presentation = nil
        }
    }
}
