import AppKit
import SwiftUI
import XCTest
@testable import DayVDO

final class CalendarWeekScrollPolicyTests: XCTestCase {
    func testSlowDragStopsAtADayAndTinyFlicksReturnToStart() {
        XCTAssertEqual(target(start: 364, end: 365.2, velocity: 5), 365)
        XCTAssertEqual(target(start: 364, end: 362.8, velocity: -5), 363)
        XCTAssertEqual(target(start: 364, end: 364.41, velocity: 40), 364)
        XCTAssertEqual(target(start: 364, end: 363.59, velocity: -40), 364)
    }
    func testShortFlickAdvancesToTheAdjacentWeekUnlessReversed() {
        XCTAssertEqual(target(start: 364, end: 365.1, velocity: 9), 371)
        XCTAssertEqual(target(start: 364, end: 361.9, velocity: -20), 357)
        XCTAssertEqual(target(start: 366, end: 367.1, velocity: 9), 371)
        XCTAssertEqual(target(start: 365, end: 365.8, velocity: -9), 366)
    }
    func testLongFlickUsesDeceleratedPositionAndSnapsToWeek() {
        XCTAssertEqual(target(start: 364, end: 369, velocity: 20, current: 385.6), 385)
        XCTAssertEqual(target(start: 364, end: 359, velocity: -20, current: 343.4), 343)
    }
    func testLongFlickAlwaysFindsAWeekBoundaryUnlessReversed() {
        XCTAssertEqual(target(start: 364, end: 367, velocity: 20), 371)
        XCTAssertEqual(target(start: 364, end: 359, velocity: -20, current: 346.4), 343)
        XCTAssertEqual(target(start: 364, end: 368, velocity: -20), 368)
    }
    func testCoarseWheelAndStationaryGestureDoNotJumpAWeek() {
        XCTAssertEqual(target(start: 364, end: 365.1, velocity: 9, precise: false), 365)
        XCTAssertEqual(target(start: 364, end: 364.005, velocity: 0), 364)
    }
    private func target(start: CGFloat, end: CGFloat, velocity: CGFloat,
                        precise: Bool = true, current: CGFloat? = nil) -> Int {
        CalendarWeekScrollPolicy.targetDay(release: .init(startRow: start, currentRow: end,
            releaseVelocity: velocity, usesPreciseDeltas: precise),
            currentDay: current ?? end)
    }
}

@MainActor
final class CalendarWeekScrollWindowTests: XCTestCase {
    func testDateTaskCanKeepDraggingAcrossWeeksAndCancelWithoutSaving() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-WeekDrag-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        let probe = WeekViewProbe()
        let task = TodoItem(title: "Cross-week task", dueDate: probe.original.adding(days: 6).date())
        store.upsert(task)
        let cache = CalendarWindowCache()
        let host = NSHostingView(rootView: WeekViewHarness(probe: probe, cache: cache, changeTodo: { store.upsert($0) })
            .environmentObject(store).environmentObject(CalendarTodoSelection()))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 754, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { cache.cancel(); window.contentView = nil; window.close() }
        try await settle(host)
        let viewport = try XCTUnwrap(findRouter(host)?.superview as? CalendarWeekNativeViewport)
        let input = try XCTUnwrap(inputs(host).first { input in
            input.regions.contains { if case let .item(id, _, _) = $0.target { return id == task.id }; return false }
                && input.convert(input.bounds, to: viewport).intersects(viewport.bounds)
        })
        let source = try XCTUnwrap(input.regions.first { if case let .item(id, _, _) = $0.target { return id == task.id }; return false }?.frame)
        let edge = CGPoint(x: viewport.bounds.maxX - 10,
            y: input.convert(CGPoint(x: source.midX, y: source.midY), to: viewport).y)
        input.pointerDown(at: CGPoint(x: source.midX, y: source.midY), clickCount: 1)
        input.pointerDragged(to: input.convert(edge, from: viewport))
        // A stationary pointer must advance without another mouse-drag event.
        try await settle(host)
        let targetDay = try XCTUnwrap(viewport.day(at: edge))
        XCTAssertGreaterThan(targetDay, probe.original.adding(days: 6))
        XCTAssertEqual(input.interaction?.drag?.range, targetDay...targetDay)
        XCTAssertEqual(store.item(withID: task.id), task, "Hovering must only preview the move")
        input.pointerUp(at: input.convert(edge, from: viewport))
        XCTAssertEqual(store.item(withID: task.id)?.startDay, targetDay)
        XCTAssertNil(viewport.dragOwner)
        XCTAssertNil(input.interaction?.drag)
        try await settle(host)

        let current = try XCTUnwrap(inputs(host).first { $0.regions.contains {
            if case let .item(id, _, _) = $0.target { return id == task.id }; return false
        } && $0.convert($0.bounds, to: viewport).intersects(viewport.bounds) })
        let frame = try XCTUnwrap(current.regions.first { if case let .item(id, _, _) = $0.target { return id == task.id }; return false }?.frame)
        current.pointerDown(at: CGPoint(x: frame.midX, y: frame.midY), clickCount: 1)
        current.pointerDragged(to: current.convert(edge, from: viewport))
        current.cancelPress()
        try await settle(host)
        current.pointerUp(at: current.convert(edge, from: viewport))
        XCTAssertEqual(store.item(withID: task.id)?.startDay, targetDay)
        XCTAssertNil(viewport.dragOwner)
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
    }

    func testHeldMouseButtonRejectsWheelWithoutChangingGestureOrPosition() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let router = CalendarWeekHorizontalScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        router.columnWidth = 100
        router.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 2100, height: 500))
        window.contentView = router
        defer { router.stop(); window.contentView = nil; window.close() }
        let initial = router.contentView.bounds.origin
        let event = wheel(dx: -20, dy: 0, phase: 1, in: window)
        // The wheel events and mouse-button state belong to the same synthetic
        // gesture. Real hardware activity must not alter its test input.
        XCTAssertFalse(router.route(event, pressedMouseButtons: 1))
        XCTAssertEqual(router.contentView.bounds.origin, initial)
        XCTAssertTrue(router.route(event, pressedMouseButtons: 0))
        XCTAssertGreaterThan(router.contentView.bounds.minX, initial.x)
    }

    func testSlowNativeGestureMovesOneDayAndVerticalScrollStaysInItsPane() async throws {
        _ = NSApplication.shared
        let probe = WeekPagerProbe()
        let host = NSHostingView(rootView: WeekPagerHarness(probe: probe))
        let window = DayVDOTestWindow(contentRect: NSRect(x: 50, y: 50, width: 700, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.presentForTesting()
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        let pager = try XCTUnwrap(scrollViews(host).first { ($0.documentView?.bounds.width ?? 0) > 1400 })
        let router = try XCTUnwrap(findRouter(host))
        XCTAssertTrue(router === pager)
        let initialX = pager.contentView.bounds.minX
        XCTAssertEqual(initialX, 52 * 700, accuracy: 1)
        for sign: CGFloat in [-1, 1] {
            let pane = try XCTUnwrap(scrollViews(host).first {
                $0 !== pager && $0.convert($0.bounds, to: host).contains(CGPoint(x: 350, y: 250))
            })
            for step in 0...20 {
                let event = wheel(dx: step == 0 || step == 20 ? 0 : sign * 5.3, dy: 0,
                                  phase: step == 0 ? 1 : (step == 20 ? 4 : 2), in: window)
                if step == 20 { XCTAssertEqual(event.phase, .ended) }
                let handled = router.route(event, pressedMouseButtons: 0)
                if step > 0 { XCTAssertTrue(handled, "Window \(event.windowNumber) vs \(window.windowNumber), phase \(event.phase)") }
                if !handled { pane.scrollWheel(with: event) }
                try await Task.sleep(for: .milliseconds(30))
            }
            try await settle(host)
            XCTAssertEqual(pager.contentView.bounds.minX, initialX + (sign < 0 ? 100 : 0), accuracy: 1)
            XCTAssertEqual(probe.firstDay, probe.original.adding(days: sign < 0 ? 1 : 0))
        }
        let pane = try XCTUnwrap(scrollViews(host).first {
            $0 !== pager && $0.convert($0.bounds, to: host).contains(CGPoint(x: 350, y: 250))
        })
        for step in 0...10 {
            let event = wheel(dx: 0, dy: step == 0 || step == 10 ? 0 : -25,
                              phase: step == 0 ? 1 : (step == 10 ? 4 : 2), in: window)
            XCTAssertFalse(router.route(event, pressedMouseButtons: 0))
            pane.scrollWheel(with: event)
            try await Task.sleep(for: .milliseconds(12))
        }
        try await settle(host)
        XCTAssertGreaterThan(pane.contentView.bounds.minY, 100)
        XCTAssertEqual(pager.contentView.bounds.minX, initialX, accuracy: 1)
        probe.firstDay = probe.original.adding(days: 701)
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, initialX + 100, accuracy: 1,
                       "Rebasing retains the day within the week")
        window.setContentSize(NSSize(width: 840, height: 500))
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, 52 * 840 + 120, accuracy: 1)
    }

    func testMonthTrackpadReleaseMovesThroughIntermediateRowsAndCanBeInterrupted() async throws {
        _ = NSApplication.shared
        let monday = LocalDay(year: 2026, month: 9, day: 28)
        let marker = TaskTag(name: "Marker", color: .init(red: 1, green: 0, blue: 0.8))
        let items = (-7..<84).map { i in
            var item = TodoItem(title: "Run \(i)", startDate: monday.adding(days: i).date(),
                                dueDate: monday.adding(days: i + 2).date())
            if i == 28 { item.tagID = marker.id }
            return item
        }
        let store = TodoStore(practiceSnapshot: .init(items: items, projects: [], tags: [marker], settings: .init()))
        store.settings.startWeekOnMonday = true
        let session = CalendarTimelineSession()
        session.topWeek = monday
        let cache = CalendarWindowCache()
        let host = NSHostingView(rootView: MonthScrollWorkload(session: session, cache: cache).environmentObject(store))
        let window = DayVDOTestWindow(contentRect: NSRect(x: 20, y: 30, width: 930, height: 750),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.presentForTesting()
        defer { cache.cancel(); window.contentView = nil; window.close() }
        try await settle(host)
        func findInput(_ view: NSView) -> CalendarMonthScrollInput? {
            (view as? CalendarMonthScrollInput) ?? view.subviews.lazy.compactMap(findInput).first
        }
        let input = try XCTUnwrap(findInput(host))
        let pane = try XCTUnwrap(input.enclosingScrollView)
        XCTAssertNotNil(input.window?.screen)
        let height = (pane.contentView.bounds.height - pane.contentInsets.top - pane.contentInsets.bottom) / 6
        let initial = pane.contentView.bounds.minY
        var row: CGFloat { (pane.contentView.bounds.minY - initial) / height }
        var time = ProcessInfo.processInfo.systemUptime
        func send(_ dy: CGFloat, _ phase: Int64, _ dt: Double, momentum: Int64 = 0) {
            time += dt
            let event = wheel(dx: 0, dy: dy, phase: phase, momentum: momentum, at: time, in: window)
            // Don't let unrelated physical clicks suppress a synthetic gesture.
            if NSEvent.pressedMouseButtons == 0 {
                NSApp.sendEvent(event)
            } else {
                XCTAssertTrue(input.route(event, pressedMouseButtons: 0))
            }
        }
        func paintedMarker() throws -> CGFloat? {
            let rect = CGRect(x: 0, y: 0, width: 52, height: host.bounds.height)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
            host.cacheDisplay(in: rect, to: bitmap)
            let scale = CGFloat(bitmap.pixelsHigh) / rect.height
            for y in 0..<bitmap.pixelsHigh {
                for x in [18, 19] {
                    if let c = bitmap.colorAt(x: Int(CGFloat(x) * scale), y: y)?.usingColorSpace(.sRGB),
                       c.redComponent - c.greenComponent > 0.35,
                       c.blueComponent - c.greenComponent > 0.25, c.alphaComponent > 0.5 {
                        return CGFloat(y) / scale
                    }
                }
            }
            return nil
        }
        func checkSnap(to end: CGFloat, checkPaint: Bool = false) async throws {
            let from = row
            let trace = SnapTrace(pane.contentView, axis: \.minY)
            let direction: CGFloat = end > from ? 1 : -1
            var steps = [from]
            // Capture the actual colored stripe, including under a slow draw.
            // A moving clip origin alone does not guarantee the cards moved.
            var paint: [CGFloat] = []
            if checkPaint { paint.append(try XCTUnwrap(paintedMarker())) }
            for _ in 0..<48 {
                try await Task.sleep(for: .milliseconds(13))
                host.layoutSubtreeIfNeeded()
                if abs(row - steps.last!) > 0.005 {
                    steps.append(row)
                    if checkPaint {
                        let y = try XCTUnwrap(paintedMarker())
                        XCTAssertEqual(y, paint[0] - (row - from) * height, accuracy: 2)
                        paint.append(y)
                    }
                }
                if !input.isMoving { break }
            }
            trace.checkSteps()
            print("SNAP start=\(from) end=\(end) intermediate=\(steps.count - 2)")
            if checkPaint {
                print("SNAP_PAINT", paint)
                XCTAssertGreaterThan(Set(paint).count, 4)
                let largestStep = zip(paint, paint.dropFirst()).map { abs($1 - $0) }.max() ?? 0
                XCTAssertLessThan(largestStep, abs(end - from) * height * 0.5, "\(paint)")
            }
            XCTAssertGreaterThan(steps.count, 4, "Missing intermediate movement: \(steps)")
            XCTAssertTrue(zip(steps, steps.dropFirst()).allSatisfy { ($1 - $0) * direction > 0 }, "\(steps)")
            XCTAssertEqual(row, end, accuracy: 0.012, "\(steps)")
        }

        send(0, 1, 0)
        send(-height * 0.65, 2, 0.48)
        send(0, 4, 0.15)
        XCTAssertEqual(row, 0.65, accuracy: 0.02)
        try await checkSnap(to: 1)
        send(0, 1, 1)
        send(-height * 0.45, 2, 0.05)
        send(0, 4, 0.01)
        send(-height, 0, 0.01, momentum: 1)
        XCTAssertEqual(row, 1.45, accuracy: 0.02)
        try await checkSnap(to: 4, checkPaint: true) // October 26 is the first week of November.
        XCTAssertEqual(session.topWeek, monday.adding(days: 28))

        send(0, 1, 1)
        send(height * 0.45, 2, 0.05)
        send(0, 4, 0.01)
        try await checkSnap(to: 0, checkPaint: true)
        XCTAssertEqual(session.topWeek, monday)
        send(0, 1, 1)
        send(-height * 0.45, 2, 0.05)
        send(0, 4, 0.01)
        try await checkSnap(to: 4)

        send(0, 1, 1)
        send(height * 0.5, 2, 0.05)
        send(0, 4, 0.01)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertLessThan(row, 3.49)
        XCTAssertGreaterThan(row, 0)
        send(0, 1, 0.08)
        let interrupted = row
        try await Task.sleep(for: .milliseconds(270))
        XCTAssertEqual(row, interrupted, accuracy: 0.01)
        send(-height * (3.63 - interrupted), 2, 0.52)
        send(0, 4, 0.15)
        try await checkSnap(to: 4)

        send(0, 1, 1)
        send(-height * 2.2, 2, 0.1)
        send(0, 4, 0.01)
        send(-height * 0.8, 0, 0.01, momentum: 1)
        send(-height, 0, 0.03, momentum: 2)
        send(0, 0, 0.04, momentum: 3)
        XCTAssertEqual(row, 8, accuracy: 0.03)
        try await checkSnap(to: 9)

        // A paused release must keep the current month, even after a fast move.
        send(0, 1, 1)
        send(height * 0.8, 2, 0.04)
        send(0, 4, 0.13)
        try await checkSnap(to: 8)
        // A tiny high-speed brush returns to the starting row.
        send(0, 1, 1)
        send(-height * 0.25, 2, 0.02)
        send(0, 4, 0.01)
        try await checkSnap(to: 8)

        // Slow native momentum hands off before its last, zero-delta event.
        send(0, 1, 1)
        send(height * 2.4, 2, 0.08)
        send(0, 4, 0.01)
        send(height * 0.96, 0, 0.01, momentum: 1)
        send(3, 0, 0.018, momentum: 2)
        send(1, 0, 0.018, momentum: 2)
        XCTAssertTrue(input.snapping)
        let handoff = row
        send(20, 0, 0.02, momentum: 2)
        send(0, 0, 0.01, momentum: 3)
        XCTAssertEqual(row, handoff, accuracy: 0.01)
        try await checkSnap(to: 4)

        store.settings.disabledAnimations.insert(.calendarScroll)
        try await settle(host)
        send(0, 1, 1)
        send(-height * 0.66, 2, 0.05)
        send(0, 4, 0.01)
        XCTAssertEqual(row, 9, accuracy: 0.012)
    }

    func testZoomKeepsCenterAndAxisTogetherInWeekAndDay() async throws {
        try await checkZoom(pinching: false)
    }

    func testRapidPinchesInDayAndWeekReverseWithoutDrift() async throws {
        try await checkZoom(pinching: true)
    }

    private func checkZoom(pinching: Bool) async throws {
        _ = NSApplication.shared
        for week in [true, false] {
            let probe = WeekViewProbe()
            let cache = CalendarWindowCache()
            if pinching { probe.minute = 1080 }
            let tasks = (0..<24).map { TodoItem(title: "Plan \($0)", dueDate: probe.original.date()) }
            let schedules = (0..<24).map {
                DaySchedule(startDay: probe.original, startMinute: $0 * 60, durationMinutes: 36,
                            content: .todo(tasks[$0].id))
            }
            let store = TodoStore(practiceSnapshot: .init(items: pinching ? tasks : [], projects: [], tags: [], settings: .init(),
                                                        schedules: pinching ? schedules : []))
            let root = Group {
                if week {
                    WeekViewHarness(probe: probe, cache: cache)
                } else {
                    ZoomDayHarness(position: probe.position, day: probe.original)
                }
            }
            let host = NSHostingView(rootView: root.environmentObject(store).environmentObject(CalendarTodoSelection()))
            let window = DayVDOTestWindow(contentRect: NSRect(x: 50, y: 50, width: 754, height: 600),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { cache.cancel(); window.contentView = nil; window.close() }
            if pinching { window.presentForTesting() }
            try await settle(host)
            func monitor(in view: NSView) -> TimelineZoomMonitor.ZoomInputView? {
                if let monitor = view as? TimelineZoomMonitor.ZoomInputView,
                   monitor.convert(monitor.bounds, to: host).intersection(host.bounds).width > 300 {
                    return monitor
                }
                for child in view.subviews {
                    if let found = monitor(in: child) { return found }
                }
                return nil
            }
            let input = try XCTUnwrap(monitor(in: host))
            if pinching { XCTAssertNotNil(input.window?.screen) }
            let panes = scrollViews(host).filter {
                ($0.documentView?.bounds.height ?? 0) > 2000 && $0.convert($0.bounds, to: host).intersects(host.bounds)
            }
            let point = input.convert(CGPoint(x: input.bounds.midX, y: input.bounds.midY), to: nil)
            let pane = try XCTUnwrap(panes.first { $0.bounds.contains($0.convert(point, from: nil)) })
            let axis = panes.first { $0.bounds.width == 54 }
            if week { XCTAssertNotNil(axis) }
            let height = pane.contentView.bounds.height - pane.contentInsets.top - pane.contentInsets.bottom
            let anchor = TimelineZoomPolicy.anchor(scrollOffset: pane.contentView.bounds.minY + pane.contentInsets.top,
                viewportHeight: height, hourHeight: probe.height)
            if pinching {
                let list = week ? nil : try XCTUnwrap(scrollViews(host).first { $0.bounds.width == 280 })
                let listFrame = list.map { $0.convert($0.bounds, to: host) }
                let listOffset = list?.contentView.bounds.minY
                func pinch(_ phase: NSEvent.Phase, _ amount: CGFloat = 0) {
                    let event = WindowPinchEvent()
                    event.eventWindow = window
                    event.location = point
                    event.amount = amount
                    event.step = phase
                    NSApp.sendEvent(event)
                }
                var worst: CGFloat = 0
                var axisGap: CGFloat = 0
                func sample(_ count: Int, direction: CGFloat, until target: CGFloat? = nil) async throws {
                    var previous = probe.height
                    let start = CACurrentMediaTime()
                    var changes: [Double] = []
                    for _ in 0..<count {
                        try await Task.sleep(for: .milliseconds(9))
                        host.layoutSubtreeIfNeeded()
                        let rendered = ((pane.documentView?.bounds.height ?? 0) - 24) / 24
                        let y = pane.contentView.bounds.minY + pane.contentInsets.top
                        let expected = TimelineZoomPolicy.scrollOffset(keeping: anchor, hourHeight: rendered,
                                                                      viewportHeight: height)
                        worst = max(worst, abs(y - expected))
                        if let axis { axisGap = max(axisGap, abs(axis.contentView.bounds.minY - y)) }
                        if let list, let listFrame, let listOffset {
                            XCTAssertEqual(list.convert(list.bounds, to: host).minY, listFrame.minY, accuracy: 1)
                            XCTAssertEqual(list.contentView.bounds.minY, listOffset, accuracy: 1)
                        }
                        XCTAssertGreaterThanOrEqual((probe.height - previous) * direction, -0.01,
                                                    "Moved in the old direction, week = \(week)")
                        if previous != probe.height { changes.append((CACurrentMediaTime() - start) * 1000) }
                        previous = probe.height
                        if probe.height == target { break }
                    }
                    if count > 10 {
                        print("ZOOM_BURST", week, direction, changes.map { Int($0) })
                    }
                }
                pinch(.began)
                for _ in 0..<10 { pinch(.changed, 0.16) }
                XCTAssertEqual(probe.height, 90, accuracy: 0.01)
                // Reverse at the first observed change. A fixed sample count
                // can let the burst finish before the test changes direction.
                for _ in 0..<6 where probe.height == 90 { try await sample(1, direction: 1) }
                let mid = probe.height
                XCTAssertGreaterThan(mid, 90)
                XCTAssertLessThan(mid, 180)
                pinch(.changed, -0.12)
                try await sample(4, direction: -1)
                XCTAssertLessThan(probe.height, mid)
                for _ in 0..<9 { pinch(.changed, -0.22) }
                pinch(.ended)
                try await sample(1, direction: -1)
                // Recontact before the first animation has settled.
                pinch(.began)
                for _ in 0..<16 { pinch(.changed, 0.18) }
                try await sample(47, direction: 1)
                XCTAssertEqual(probe.height, 180, accuracy: 0.01)
                for _ in 0..<16 { pinch(.changed, -0.21) }
                pinch(.ended)
                try await sample(47, direction: -1, until: 45)
                XCTAssertEqual(probe.height, 45, accuracy: 0.01)
                // Regrip after reaching the bottom clamp. The center minute
                // should return when we enlarge the timeline again.
                pinch(.began)
                pinch(.changed, 1)
                try await sample(20, direction: 1, until: 90)
                XCTAssertEqual(probe.height, 90, accuracy: 0.01)
                // Continuous small events must not stall after reaching a target.
                var observed: Set<CGFloat> = []
                for _ in 0..<16 {
                    pinch(.changed, 0.012)
                    try await sample(1, direction: 1)
                    observed.insert(probe.height)
                }
                try await sample(5, direction: 1)
                XCTAssertEqual(probe.height, 90 * pow(1.012, 16), accuracy: 0.01)
                XCTAssertGreaterThan(observed.count, 3)
                pinch(.changed, -0.7)
                pinch(.ended)
                try await sample(20, direction: -1)
                XCTAssertEqual(probe.height, 45, accuracy: 0.01)
                print("PINCH week=\(week) maxDrift=\(worst) axisGap=\(axisGap)")
                XCTAssertLessThan(worst, 2, "Pinch center drift, week = \(week)")
                XCTAssertLessThan(axisGap, 2, "Pinch axis drift")

                // Native wheel dispatch needs a full AppKit event. Check that
                // the pane scrolls again after the pinch reaches minimum scale.
                let before = pane.contentView.bounds.minY
                XCTAssertFalse(probe.position.zoom.isActive)
                for phase: Int64 in [1, 2, 2, 2, 4] {
                    let event = wheel(dx: 0, dy: phase == 2 ? 27 : 0, phase: phase, point: point, in: window)
                    let native = try XCTUnwrap(event.cgEvent.flatMap { NSEvent(cgEvent: $0) })
                    pane.scrollWheel(with: native)
                    try await Task.sleep(for: .milliseconds(25))
                }
                try await Task.sleep(for: .milliseconds(160))
                XCTAssertLessThan(pane.contentView.bounds.minY, before - 20, "Locked after pinch, week = \(week)")
                if let axis {
                    XCTAssertEqual(axis.contentView.bounds.minY, pane.contentView.bounds.minY, accuracy: 2)
                }
                continue
            }
            for deltas: [CGFloat] in [[50], [-75], [25], [20, -40, 50, -30]] {
                let target = probe.height + deltas.reduce(0, +) * 0.8
                var worst: CGFloat = 0
                var axisGap: CGFloat = 0
                for step in 0..<35 {
                    if step < deltas.count { input.zoom(deltas[step], true) }
                    try await Task.sleep(for: .milliseconds(18))
                    host.layoutSubtreeIfNeeded()
                    let y = pane.contentView.bounds.minY + pane.contentInsets.top
                    let expected = TimelineZoomPolicy.scrollOffset(keeping: anchor, hourHeight: probe.height,
                        viewportHeight: height)
                    worst = max(worst, abs(y - expected))
                    if let axis { axisGap = max(axisGap, abs(axis.contentView.bounds.minY - y)) }
                }
                XCTAssertEqual(probe.height, target, accuracy: 0.01, "week = \(week)")
                XCTAssertLessThan(worst, 2, "center drift, week = \(week)")
                XCTAssertLessThan(axisGap, 2, "axis drift")
            }
        }
    }

    func testRealWeekKeepsAxisFixedAndSynchronizesAdjacentTimelines() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("DayVDO-WeekColumns-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        let probe = WeekViewProbe()
        let day = probe.original.adding(days: 1)
        let task = TodoItem(title: "Tuesday marker", dueDate: day.date())
        store.upsert(task)
        for number in 0..<38 {
            store.upsert(TodoItem(title: "Same week task \(number)", dueDate: day.date()))
        }
        store.upsertSchedule(DaySchedule(startDay: day, startMinute: 540, durationMinutes: 45,
            content: .todo(task.id)))
        let cache = CalendarWindowCache()
        let host = NSHostingView(rootView: WeekViewHarness(probe: probe, cache: cache)
            .environmentObject(store).environmentObject(CalendarTodoSelection()))
        let window = DayVDOTestWindow(contentRect: NSRect(x: 50, y: 50, width: 754, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.presentForTesting()
        defer { cache.cancel(); window.contentView = nil; window.close() }
        try await settle(host)
        let pager = try XCTUnwrap(scrollViews(host).first { ($0.documentView?.bounds.width ?? 0) > 1400 })
        let router = try XCTUnwrap(findRouter(host))
        let axis = try XCTUnwrap(scrollViews(host).first { abs($0.bounds.width - 54) < 1 })
        let axisFrame = axis.convert(axis.bounds, to: host)
        XCTAssertEqual(pager.bounds.width, 754, accuracy: 1)
        XCTAssertEqual(pager.convert(pager.bounds, to: host).minX, 0, accuracy: 1)
        XCTAssertEqual(pager.contentInsets.left, 54, accuracy: 1)
        let taskInput = try XCTUnwrap(inputs(host).first { input in
            input.regions.contains { if case let .item(id, _, _) = $0.target { return id == task.id }; return false }
        })
        let taskRegion = try XCTUnwrap(taskInput.regions.first { if case let .item(id, _, _) = $0.target { return id == task.id }; return false })
        let taskX = taskInput.convert(CGPoint(x: taskRegion.frame.midX, y: taskRegion.frame.midY), to: host).x
        XCTAssertEqual(taskX, 204, accuracy: 1)
        XCTAssertTrue(router === pager)
        pager.contentView.scroll(to: CGPoint(x: 52 * 700 - 54 + 95, y: 0))
        pager.reflectScrolledClipView(pager.contentView)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: pager)
        try await settle(host)
        XCTAssertEqual(LocalDay(probe.selectedDate), probe.original, "Horizontal scrolling must not change the selected date")
        XCTAssertEqual(pager.contentView.bounds.minX, 52 * 700 - 54 + 100, accuracy: 1)
        XCTAssertEqual(axis.convert(axis.bounds, to: host), axisFrame)
        XCTAssertEqual(taskInput.convert(CGPoint(x: taskRegion.frame.midX, y: taskRegion.frame.midY), to: host).x,
            taskX - 100, accuracy: 1, "Task bars move by exactly the same day column as the header")
        let timelines = scrollViews(host).filter { $0 !== pager && $0 !== axis
            && ($0.documentView?.bounds.height ?? 0) > 2000 }
        XCTAssertGreaterThanOrEqual(timelines.count, 2)
        let dateViewport = CGRect(x: 54, y: 0, width: 700, height: host.bounds.height)
        let pane = try XCTUnwrap(timelines.first {
            $0.convert($0.bounds, to: host).intersection(dateViewport).width > 1
        })
        pane.contentView.scroll(to: CGPoint(x: 0, y: 810))
        pane.reflectScrolledClipView(pane.contentView)
        try await settle(host)
        XCTAssertEqual(probe.minute ?? 0, 540, accuracy: 1)
        XCTAssertEqual(axis.contentView.bounds.minY, 810, accuracy: 1)
        for timeline in scrollViews(host).filter({ $0 !== axis && $0 !== pager && ($0.documentView?.bounds.height ?? 0) > 2000 && $0.convert($0.bounds, to: host).intersection(dateViewport).width > 1 }) { XCTAssertEqual(timeline.contentView.bounds.minY, 810, accuracy: 1) }
        XCTAssertEqual(axis.convert(axis.bounds, to: host), axisFrame)
        let todoPanes = scrollViews(host).filter { $0 !== pager && $0 !== axis
            && ($0.documentView?.bounds.height ?? 0) < 2000 }
        let todoPane = try XCTUnwrap(todoPanes.first {
            $0.convert($0.bounds, to: host).intersection(dateViewport).width > 1
        })
        todoPane.contentView.scroll(to: CGPoint(x: 0, y: 100))
        todoPane.reflectScrolledClipView(todoPane.contentView)
        try await settle(host)
        XCTAssertEqual(todoPane.contentView.bounds.minY, 100, accuracy: 1,
                       "Synchronizing panes must not feed the fixed header inset back into the scroll offset")
        for pane in scrollViews(host).filter({ $0 !== axis && $0 !== pager && ($0.documentView?.bounds.height ?? 0) < 2000 && $0.convert($0.bounds, to: host).intersection(dateViewport).width > 1 }) {
            XCTAssertEqual(pane.contentView.bounds.minY, todoPane.contentView.bounds.minY, accuracy: 1,
                "Empty and populated adjacent weeks share a vertical task viewport")
        }
        // Flick from the lower timeline while the task list is scrolled.
        // Both panes must travel by the same amount throughout the snap.
        let baseX = pager.contentView.bounds.minX
        let listX = todoPane.convert(todoPane.bounds, to: host).minX
        let timelineX = pane.convert(pane.bounds, to: host).minX
        let paneY = pane.convert(pane.bounds, to: host).midY
        let point = host.convert(CGPoint(x: dateViewport.midX, y: paneY), to: nil)
        let time = ProcessInfo.processInfo.systemUptime
        for (phase, dx, elapsed) in [(1, 0, 0.0), (2, -85, 0.055), (4, 0, 0.065)] {
            _ = router.route(wheel(dx: CGFloat(dx), dy: 0, phase: Int64(phase), point: point,
                                   at: time + elapsed, in: window), pressedMouseButtons: 0)
        }
        let trace = SnapTrace(pager.contentView, axis: \.minX)
        var positions = Set<CGFloat>()
        for _ in 0..<32 {
            try await Task.sleep(for: .milliseconds(15))
            host.layoutSubtreeIfNeeded()
            let delta = pager.contentView.bounds.minX - baseX
            positions.insert(delta)
            XCTAssertEqual(todoPane.convert(todoPane.bounds, to: host).minX, listX - delta, accuracy: 1)
            XCTAssertEqual(pane.convert(pane.bounds, to: host).minX, timelineX - delta, accuracy: 1)
            XCTAssertEqual(axis.convert(axis.bounds, to: host), axisFrame)
            XCTAssertEqual(axis.contentView.bounds.minY, 810, accuracy: 1)
            XCTAssertEqual(todoPane.contentView.bounds.minY, 100, accuracy: 1)
        }
        trace.checkSteps()
        XCTAssertGreaterThan(positions.count, 4)
        XCTAssertEqual(pager.contentView.bounds.minX, 53 * 700 - 54, accuracy: 1)
        probe.navigationDate = day.adding(days: 7).date()
        probe.navigationID = UUID()
        try await settle(host)
        XCTAssertEqual(LocalDay(probe.selectedDate), probe.original, "Week browsing also leaves the selected date unchanged")
        XCTAssertEqual(pager.contentView.bounds.minX, 53 * 700 - 54 + 100, accuracy: 1,
                       "The next-week button preserves a day-aligned visible range")
        XCTAssertEqual(axis.convert(axis.bounds, to: host), axisFrame)
        XCTAssertEqual(axis.contentView.bounds.minY, 810, accuracy: 1)
        probe.navigationDate = probe.original.date()
        probe.navigationID = UUID()
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, 52 * 700 - 54, accuracy: 1,
            "Returning to an unchanged selection must still reset the visible range")
        XCTAssertEqual(LocalDay(probe.selectedDate), probe.original)
        let saved = await store.flushPersistence()
        XCTAssertTrue(saved)
    }

    func testFastFlicksUseWeekBoundariesAfterSimulatedMomentum() async throws {
        _ = NSApplication.shared
        let probe = WeekPagerProbe()
        let host = NSHostingView(rootView: WeekPagerHarness(probe: probe))
        let window = DayVDOTestWindow(contentRect: NSRect(x: 50, y: 50, width: 700, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.presentForTesting()
        defer { window.contentView = nil; window.close() }
        try await settle(host)
        let pager = try XCTUnwrap(scrollViews(host).first { ($0.documentView?.bounds.width ?? 0) > 1400 })
        let router = try XCTUnwrap(findRouter(host))
        var time = ProcessInfo.processInfo.systemUptime
        func send(_ dx: CGFloat, phase: Int64 = 0, momentum: Int64 = 0) {
            time += 0.01
            _ = router.route(wheel(dx: dx, dy: 0, phase: phase, momentum: momentum,
                                    at: time, in: window), pressedMouseButtons: 0)
        }
        send(0, phase: 1)
        for _ in 0..<11 { send(-8, phase: 2) }
        send(0, phase: 4)
        try await settle(host)
        XCTAssertEqual(probe.firstDay, probe.original.adding(days: 7))
        XCTAssertEqual(pager.contentView.bounds.minX, 53 * 700, accuracy: 1)

        send(0, phase: 1)
        for _ in 0..<11 { send(-50, phase: 2) }
        send(0, phase: 4)
        send(-50, momentum: 1)
        for _ in 0..<12 { send(-50, momentum: 2) }
        XCTAssertEqual(router.motion, .momentum)
        XCTAssertEqual(probe.firstDay, probe.original.adding(days: 7))
        send(-4, momentum: 2)
        send(-2, momentum: 2)
        XCTAssertEqual(router.motion, .snapping, "Take over the tail before the OS sends its final event")
        let handoff = pager.contentView.bounds.minX
        send(-20, momentum: 2)
        send(0, momentum: 3)
        XCTAssertEqual(pager.contentView.bounds.minX, handoff, accuracy: 0.01)
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, 55 * 700, accuracy: 1)
        XCTAssertEqual(probe.firstDay, probe.original.adding(days: 21))
    }

    func testScrollOnlyRefreshReusesHostedWeeksAndContentChangesStillUpdateThem() {
        _ = NSApplication.shared
        let day = LocalDay(year: 2026, month: 10, day: 19)
        var builds = 0
        var input = CalendarWeekDateViewport(week: day, firstDay: day,
            contentVersion: 1, settledAtDay: { _ in }) { _ in
                builds += 1
                return Color.clear
            }
        let coordinator = input.makeCoordinator()
        let view = CalendarWeekNativeViewport(frame: CGRect(x: 0, y: 0, width: 700, height: 500))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
        coordinator.attach(view)
        coordinator.update(input, environment: EnvironmentValues())
        view.layoutSubtreeIfNeeded()
        defer { coordinator.stop(); window.contentView = nil; window.close() }
        let initial = builds
        XCTAssertGreaterThan(initial, 0)
        for _ in 0..<20 { coordinator.update(input, environment: EnvironmentValues()) }
        XCTAssertEqual(builds, initial, "A scroll binding update must not replace all week roots")
        input.contentVersion = 2
        coordinator.update(input, environment: EnvironmentValues())
        XCTAssertGreaterThan(builds, initial)
        let changed = builds
        var disabled = EnvironmentValues()
        disabled.isEnabled = false
        coordinator.update(input, environment: disabled)
        XCTAssertGreaterThan(builds, changed, "Native hosts must still receive changed environment values")
    }

    func testParentRefreshCannotUndoPendingProgrammaticWeekNavigation() async throws {
        _ = NSApplication.shared
        let day = LocalDay(year: 2026, month: 10, day: 12)
        let destination = day.adding(days: 14)
        var reported: LocalDay?
        var input = CalendarWeekDateViewport(week: day, firstDay: day,
            animatesScroll: false, settledAtDay: { reported = $0 }) { _ in Color.clear }
        let coordinator = input.makeCoordinator()
        let view = CalendarWeekNativeViewport(frame: CGRect(x: 0, y: 0, width: 700, height: 500))
        let window = DayVDOTestWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
        coordinator.attach(view)
        coordinator.update(input, environment: EnvironmentValues())
        window.presentForTesting()
        view.layoutSubtreeIfNeeded()
        defer { coordinator.stop(); window.contentView = nil; window.close() }
        input.navigationID = UUID(); input.navigationDay = destination
        coordinator.update(input, environment: EnvironmentValues())
        XCTAssertEqual(view.scroll.contentView.bounds.minX, 54 * 700, accuracy: 1)
        // A toolbar/geometry refresh arrives before the deferred range binding
        // publication. Its unchanged firstDay is stale input, not a new command.
        coordinator.update(input, environment: EnvironmentValues())
        coordinator.update(input, environment: EnvironmentValues())
        XCTAssertEqual(view.scroll.contentView.bounds.minX, 54 * 700, accuracy: 1)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(reported, destination)
        XCTAssertEqual(view.scroll.contentView.bounds.minX, 54 * 700, accuracy: 1)

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        input = CalendarWeekDateViewport(week: day, firstDay: destination,
            navigationID: UUID(), navigationDay: day, animatesScroll: true,
            settledAtDay: { reported = $0 }) { _ in Color.clear }
        coordinator.update(input, environment: EnvironmentValues())
        try await Task.sleep(for: .milliseconds(60))
        let intermediate = view.scroll.contentView.bounds.minX
        XCTAssertGreaterThan(intermediate, 52 * 700)
        XCTAssertLessThan(intermediate, 54 * 700)
        coordinator.update(input, environment: EnvironmentValues())
        try await Task.sleep(for: .milliseconds(310))
        XCTAssertEqual(reported, day)
        XCTAssertEqual(view.scroll.contentView.bounds.minX, 52 * 700, accuracy: 1)
    }

    func testReleaseStartsSnapImmediatelyAndConsumesResidualMomentum() async throws {
        let (host, window, pager) = try await fixture()
        defer { window.contentView = nil; window.close() }
        let time = ProcessInfo.processInfo.systemUptime
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 1, at: time, in: window), pressedMouseButtons: 0)
        _ = pager.route(wheel(dx: -88, dy: 0, phase: 2, at: time + 0.1, in: window), pressedMouseButtons: 0)
        let released = pager.contentView.bounds.minX
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 4, at: time + 0.12, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.motion, .snapping, "No debounce follows a short flick")
        _ = pager.route(wheel(dx: -100, dy: 0, phase: 0, momentum: 1, at: time + 0.13, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.contentView.bounds.minX, released, accuracy: 0.01)
        try await Task.sleep(for: .milliseconds(25))
        XCTAssertGreaterThan(pager.contentView.bounds.minX, released, "The next display frame advances the snap")
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 4, at: time + 0.14, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.motion, .snapping, "A duplicate release cannot restart the gesture")
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, 53 * 700, accuracy: 1)

        let slow = time + 1
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 1, at: slow, in: window), pressedMouseButtons: 0)
        _ = pager.route(wheel(dx: -88, dy: 0, phase: 2, at: slow + 0.5, in: window), pressedMouseButtons: 0)
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 4, at: slow + 0.8, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.motion, .snapping, "Slow release also starts immediately")
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, 53 * 700 + 100, accuracy: 1)
    }

    func testCalendarTitleTransition() async throws {
        _ = NSApplication.shared
        defer { L10n.configure(language: .system) }
        for mode in [CalendarDisplayMode.month, .week] {
            let probe = CalendarModeProbe()
            probe.mode = mode.rawValue
            probe.month = LocalDay(year: 2026, month: 9, day: 21).date()
            probe.selected = probe.month
            let store = TodoStore(practiceSnapshot: .init(items: [], projects: [], tags: [], settings: .init()))
            store.settings.startWeekOnMonday = true
            L10n.configure(language: mode == .month ? .simplifiedChinese : .english)
            let host = NSHostingView(rootView: CalendarModeHarness(probe: probe).environmentObject(store)
                .background(.white).environment(\.colorScheme, .light))
            let window = DayVDOTestWindow(contentRect: NSRect(x: 20, y: 20, width: 940, height: 720),
                                         styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.presentForTesting()
            defer {
                probe.monthCache.cancel()
                probe.weekCache.cancel()
                window.contentView = nil
                window.close()
            }
            try await settle(host)

            // Only sample the month glyphs. The grid behind the bar also
            // changes during a flick, so comparing whole images is misleading.
            func monthInk() throws -> Int {
                host.layoutSubtreeIfNeeded()
                let rect = NSRect(x: mode == .month ? 80 : 20, y: 10, width: mode == .month ? 26 : 88, height: 32)
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: rect))
                host.cacheDisplay(in: rect, to: bitmap)
                var ink = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                           color.alphaComponent > 0.5, color.brightnessComponent < 0.5 { ink += 1 }
                    }
                }
                return ink
            }

            let before = try monthInk()
            XCTAssertGreaterThan(before, 0)
            let pager = findRouter(host)
            let input = monthInput(host)
            var time = ProcessInfo.processInfo.systemUptime
            func send(_ phase: Int64, delta: CGFloat = 0, after dt: Double = 0) throws {
                time += dt
                let event = wheel(dx: mode == .week ? delta : 0, dy: mode == .month ? delta : 0,
                                  phase: phase, at: time, in: window)
                if mode == .week {
                    _ = try XCTUnwrap(pager).route(event, pressedMouseButtons: 0)
                } else {
                    XCTAssertTrue(try XCTUnwrap(input).route(event, pressedMouseButtons: 0))
                }
            }
            func flick(_ delta: CGFloat) throws {
                try send(1, after: 1)
                try send(2, delta: delta, after: 0.06)
                try send(4, after: 0.01)
            }
            try flick(-110)
            // Sample starting at release. Waiting for probe.month here
            // would skip the entire interval where the title used to lag.
            var frames = Set([before])
            var changedWhileSnapping = false
            for _ in 0..<28 {
                try await Task.sleep(for: .milliseconds(18))
                let snapping = mode == .month ? input?.snapping == true : pager?.motion == .snapping
                let ink = try monthInk()
                if snapping && abs(ink - before) > before / 20 { changedWhileSnapping = true }
                frames.insert(ink)
                if !snapping { break }
            }
            try await settle(host)
            XCTAssertEqual(LocalDay(probe.month).month, 10)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertTrue(changedWhileSnapping, "Title waited for \(mode) to stop")
                XCTAssertGreaterThan(frames.count, 2, "Missing intermediate \(mode) title")
                // Catch another page turn and reverse it before it lands.
                func offset() throws -> CGFloat {
                    if let pager { return pager.contentView.bounds.minX }
                    return try XCTUnwrap(input?.enclosingScrollView).contentView.bounds.minY
                }
                let october = try monthInk()
                let start = try offset()
                try flick(110)
                try await Task.sleep(for: .milliseconds(65))
                try send(1, after: 0.065)
                try send(2, delta: offset() - start, after: 0.35)
                try send(4, after: 0.15)
                try await settle(host)
                XCTAssertEqual(LocalDay(probe.month).month, 10)
                XCTAssertEqual(try monthInk(), october, accuracy: 5, "Stale title after interruption in \(mode)")
            }

            store.settings.disabledAnimations.insert(.calendarScroll)
            try await settle(host)
            probe.month = LocalDay(year: 2027, month: 1, day: 1).date()
            try await Task.sleep(for: .milliseconds(55))
            let immediate = try monthInk()
            try await settle(host)
            XCTAssertEqual(try monthInk(), immediate)
        }
    }

    private func monthInput(_ view: NSView) -> CalendarMonthScrollInput? {
        (view as? CalendarMonthScrollInput) ?? view.subviews.lazy.compactMap(monthInput).first
    }

    func testMonthResizeSwitchingViewsAndTodayCancelPendingSnaps() async throws {
        _ = NSApplication.shared
        let probe = CalendarModeProbe()
        let store = TodoStore(practiceSnapshot: .init(items: [], projects: [], tags: [], settings: .init()))
        store.settings.startWeekOnMonday = false
        let calendar = AppCalendar.make(locale: L10n.locale, startsOnMonday: false)
        let host = NSHostingView(rootView: CalendarModeHarness(probe: probe).environmentObject(store))
        let window = DayVDOTestWindow(contentRect: NSRect(x: 50, y: 50, width: 940, height: 720),
                                     styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.presentForTesting()
        defer {
            probe.monthCache.cancel()
            probe.weekCache.cancel()
            window.contentView = nil
            window.close()
        }
        func todayControl(_ node: NSView) -> NSSegmentedControl? {
            if let control = node as? NSSegmentedControl, control.segmentCount == 3,
               control.label(forSegment: 0) == L10n.string("今天") { return control }
            return node.subviews.lazy.compactMap(todayControl).first
        }
        func pressToday() throws {
            let control = try XCTUnwrap(todayControl(host))
            let cell = try XCTUnwrap(control.cell)
            let buttons = (cell.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
            let today = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == L10n.string("今天") })
            // On a non-key window AppKit can dispatch the segment action and
            // return false. Verify the resulting selected date and viewport.
            _ = today.accessibilityPerformPress()
        }
        func flickMonth() throws {
            let input = try XCTUnwrap(monthInput(host))
            let time = ProcessInfo.processInfo.systemUptime
            for (phase, dy, dt) in [(1, 0, 0.0), (2, -95, 0.06), (4, 0, 0.07)] {
                let event = wheel(dx: 0, dy: CGFloat(dy), phase: Int64(phase), at: time + dt, in: window)
                XCTAssertTrue(input.route(event, pressedMouseButtons: 0))
            }
            XCTAssertTrue(input.snapping)
        }
        try await settle(host)
        let initial = probe.session.topWeek
        try flickMonth()
        try await settle(host)
        let landed = try XCTUnwrap(probe.session.topWeek)
        XCTAssertNotEqual(landed, initial)
        window.setContentSize(NSSize(width: 1000, height: 810))
        try await settle(host)
        XCTAssertEqual(probe.session.topWeek, landed)
        try flickMonth()
        try await Task.sleep(for: .milliseconds(50))
        probe.mode = CalendarDisplayMode.week.rawValue
        try await settle(host)
        let pager = try XCTUnwrap(findRouter(host))
        let viewport = try XCTUnwrap(pager.superview as? CalendarWeekNativeViewport)
        let firstColumn = CGPoint(x: 64, y: 90)
        func firstDay(of date: Date) throws -> LocalDay {
            LocalDay(try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: date)?.start))
        }
        XCTAssertNil(monthInput(host))
        XCTAssertEqual(viewport.day(at: firstColumn), try firstDay(of: probe.selected))
        let time = ProcessInfo.processInfo.systemUptime
        for (phase, dx, dt) in [(1, 0, 0.0), (2, -110, 0.06), (4, 0, 0.07)] {
            _ = pager.route(wheel(dx: CGFloat(dx), dy: 0, phase: Int64(phase), at: time + dt, in: window),
                            pressedMouseButtons: 0)
        }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertNotEqual(LocalDay(probe.selected), LocalDay(.now))
        try pressToday()
        try await settle(host)
        XCTAssertEqual(LocalDay(probe.selected), LocalDay(.now))
        XCTAssertEqual(viewport.day(at: firstColumn), try firstDay(of: .now))
        probe.mode = CalendarDisplayMode.month.rawValue
        try await settle(host)
        XCTAssertNil(findRouter(host))
        let expected = try XCTUnwrap(CalendarMonthGrid.dates(containing: .now, calendar: calendar).first)
        XCTAssertEqual(probe.session.topWeek, LocalDay(expected))
        try flickMonth()
        try await Task.sleep(for: .milliseconds(60))
        try pressToday()
        try await settle(host)
        XCTAssertEqual(probe.session.topWeek, LocalDay(expected))
    }

    func testWeekPausesReverseFlicksAndRepeatedPageTurns() async throws {
        let (host, window, pager) = try await fixture()
        defer { window.contentView = nil; window.close() }
        let start = pager.contentView.bounds.minX
        var time = ProcessInfo.processInfo.systemUptime
        func send(_ dx: CGFloat, phase: Int64, delay: Double, momentum: Int64 = 0) {
            time += delay
            _ = pager.route(wheel(dx: dx, dy: 0, phase: phase, momentum: momentum, at: time, in: window),
                            pressedMouseButtons: 0)
        }
        func stroke(_ dx: CGFloat, pause: Double = 0.01) {
            send(0, phase: 1, delay: 0.4)
            send(dx, phase: 2, delay: 0.06)
            send(0, phase: 4, delay: pause)
        }
        // A quick initial movement that stops under the fingers is a day drag.
        stroke(-85, pause: 0.12)
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, start + 100, accuracy: 1)
        stroke(-90)
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, start + 700, accuracy: 1)
        stroke(-90)
        try await Task.sleep(for: .milliseconds(85))
        let intermediate = pager.contentView.bounds.minX
        XCTAssertGreaterThan(intermediate, start + 700)
        XCTAssertLessThan(intermediate, start + 1400)
        send(0, phase: 1, delay: 0.1)
        send(70, phase: 2, delay: 0.035)
        let finger = pager.contentView.bounds.minX
        XCTAssertEqual(finger, intermediate - 70, accuracy: 1)
        send(-80, phase: 0, delay: 0.005, momentum: 2)
        XCTAssertEqual(pager.contentView.bounds.minX, finger, accuracy: 0.01)
        send(0, phase: 4, delay: 0.01)
        try await settle(host)
        let landing = pager.contentView.bounds.minX
        XCTAssertLessThan(landing, finger)
        XCTAssertEqual((landing - start).truncatingRemainder(dividingBy: 700), 0, accuracy: 1)
        // An old inertial tick between contact and the first vertical delta
        // cannot turn the new vertical scroll into a horizontal gesture.
        send(0, phase: 1, delay: 0.1)
        send(-70, phase: 0, delay: 0.01, momentum: 2)
        let vertical = wheel(dx: 0, dy: -50, phase: 2, at: time + 0.02, in: window)
        XCTAssertFalse(pager.route(vertical, pressedMouseButtons: 0))
        XCTAssertEqual(pager.contentView.bounds.minX, landing, accuracy: 1)
        pager.animatesScroll = false
        stroke(95)
        XCTAssertEqual(pager.contentView.bounds.minX, landing - 700, accuracy: 1)
        stroke(95)
        XCTAssertEqual(pager.contentView.bounds.minX, landing - 1400, accuracy: 1)
    }

    func testLongFlickWaitsOnlyForMomentumAndNewContactInterruptsSnap() async throws {
        let (host, window, pager) = try await fixture()
        defer { window.contentView = nil; window.close() }
        let time = ProcessInfo.processInfo.systemUptime
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 1, at: time, in: window), pressedMouseButtons: 0)
        for index in 1...6 {
            _ = pager.route(wheel(dx: -50, dy: 0, phase: 2, at: time + Double(index) * 0.01, in: window), pressedMouseButtons: 0)
        }
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 4, at: time + 0.08, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.motion, .waitingForMomentum)
        _ = pager.route(wheel(dx: -20, dy: 0, phase: 0, momentum: 1, at: time + 0.09, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.motion, .momentum)
        try await Task.sleep(for: .milliseconds(45))
        XCTAssertEqual(pager.motion, .momentum, "The missing-momentum fallback cannot pull back active inertia")
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 0, momentum: 3, at: time + 0.2, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.motion, .snapping)
        try await Task.sleep(for: .milliseconds(25))
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 1, at: time + 0.3, in: window), pressedMouseButtons: 0)
        let interrupted = pager.contentView.bounds.minX
        XCTAssertEqual(pager.motion, .idle)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(pager.contentView.bounds.minX, interrupted, accuracy: 0.01)

        // A long flick for which the OS supplies no inertia starts its snap in 32 ms.
        _ = pager.route(wheel(dx: -300, dy: 0, phase: 2, at: time + 0.35, in: window), pressedMouseButtons: 0)
        _ = pager.route(wheel(dx: 0, dy: 0, phase: 4, at: time + 0.4, in: window), pressedMouseButtons: 0)
        XCTAssertEqual(pager.motion, .waitingForMomentum)
        try await Task.sleep(for: .milliseconds(45))
        XCTAssertEqual(pager.motion, .snapping)
        pager.resetGesture()
        let reset = pager.contentView.bounds.minX
        try await settle(host)
        XCTAssertEqual(pager.contentView.bounds.minX, reset, accuracy: 0.01)
    }

    func testCoveredWeeksStayMountedUnderNativeMaterialWithBoundedHosting() async throws {
        let (host, window, pager) = try await fixture(inset: 54)
        defer { window.contentView = nil; window.close() }
        let viewport = try XCTUnwrap(pager.superview as? CalendarWeekNativeViewport)
        XCTAssertEqual(viewport.backdrop.material, .headerView)
        XCTAssertEqual(viewport.backdrop.blendingMode, .withinWindow)
        XCTAssertTrue(viewport.backdrop.superview === pager.superview)
        for column in [1, 6, 7, 20, -1, -15] {
            let x: CGFloat = 33538 + CGFloat(column) * (646.0 / 7.0)
            pager.contentView.scroll(to: CGPoint(x: x, y: 0))
            pager.reflectScrolledClipView(pager.contentView)
            host.layoutSubtreeIfNeeded()
            let mounted = viewport.document.subviews
            XCTAssertLessThanOrEqual(mounted.count, 5, "Scrolling cannot accumulate hidden weeks")
            let covered = CGRect(x: pager.contentView.bounds.minX, y: 0, width: 54, height: 500)
            XCTAssertTrue(mounted.contains { $0.frame.intersects(covered) }, "The content behind the entire axis remains drawn")
        }
        try await settle(host)
    }

    private func fixture(inset: CGFloat = 0) async throws -> (NSView, NSWindow, CalendarWeekHorizontalScrollView) {
        _ = NSApplication.shared
        let probe = WeekPagerProbe()
        let host = NSHostingView(rootView: WeekPagerHarness(probe: probe, inset: inset))
        let window = DayVDOTestWindow(contentRect: NSRect(x: 50, y: 50, width: 700, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.presentForTesting()
        try await settle(host)
        return (host, window, try XCTUnwrap(findRouter(host)))
    }

    private func inputs(_ view: NSView) -> [CalendarDateInput.InputView] {
        ((view as? CalendarDateInput.InputView).map { [$0] } ?? []) + view.subviews.flatMap(inputs)
    }

    private func wheel(dx: CGFloat, dy: CGFloat, phase: Int64, momentum: Int64 = 0,
                       point: CGPoint = CGPoint(x: 350, y: 250), at timestamp: TimeInterval? = nil, in window: NSWindow) -> NSEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                            wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0)!
        // Synthetic scroll input must be independent of the physical keyboard.
        event.flags = []
        event.timestamp = UInt64((timestamp ?? ProcessInfo.processInfo.systemUptime) * 1_000_000_000)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        let screenPoint = window.convertPoint(toScreen: point)
        event.location = CGPoint(x: screenPoint.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenPoint.y)
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(ProcessInfo.processInfo.processIdentifier))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        let bound = WindowWheelEvent()
        bound.base = NSEvent(cgEvent: event)!
        bound.eventWindow = window
        bound.eventWindowNumber = window.windowNumber
        bound.windowPoint = point
        return bound
    }

    private func findRouter(_ view: NSView) -> CalendarWeekHorizontalScrollView? {
        (view as? CalendarWeekHorizontalScrollView) ?? view.subviews.lazy.compactMap(findRouter).first
    }
    private func scrollViews(_ view: NSView) -> [NSScrollView] {
        ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
    }
    private func settle(_ view: NSView) async throws {
        for _ in 0..<40 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Observe every applied step, including refreshes between test samples.
@MainActor
private final class SnapTrace: NSObject {
    private let axis: KeyPath<CGRect, CGFloat>
    private var positions: [CGFloat]

    init(_ clip: NSClipView, axis: KeyPath<CGRect, CGFloat>) {
        self.axis = axis
        positions = [clip.bounds[keyPath: axis]]
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(moved(_:)),
                                               name: NSView.boundsDidChangeNotification, object: clip)
    }

    @objc private func moved(_ event: Notification) {
        guard let clip = event.object as? NSClipView else { return }
        let point = clip.bounds[keyPath: axis]
        if point != positions.last { positions.append(point) }
    }

    func checkSteps(file: StaticString = #filePath, line: UInt = #line) {
        NotificationCenter.default.removeObserver(self)
        let distance = abs(positions.last! - positions[0])
        let steps = zip(positions, positions.dropFirst()).map { abs($1 - $0) }
        XCTAssertGreaterThan(steps.count, 4, file: file, line: line)
        // A late frame cannot consume more than 10% of the duration at
        // twice the average speed. Allow one point for pixel rounding.
        XCTAssertLessThanOrEqual(steps.max() ?? 0, distance * 0.20 + 1, "\(steps)", file: file, line: line)
        XCTAssertLessThanOrEqual(steps.last ?? 0, distance * 0.01 + 1, "\(steps)", file: file, line: line)
    }
}

@MainActor
private final class CalendarModeProbe: ObservableObject {
    @Published var mode = CalendarDisplayMode.month.rawValue
    @Published var selected = LocalDay(.now).adding(days: -35).date()
    @Published var month = LocalDay(.now).adding(days: -35).date()
    let session = CalendarTimelineSession()
    let monthCache = CalendarWindowCache()
    let weekCache = CalendarWindowCache()
    let presentation = CalendarWeekPresentationCache()
    let position = CalendarWeekViewportPosition()
}

private struct CalendarModeHarness: View {
    @ObservedObject var probe: CalendarModeProbe
    var body: some View {
        CalendarView(editingItem: .constant(nil), filter: .constant(.init()), visibility: .init(showCompleted: true),
            columnVisibility: .constant(.all), selectedDate: $probe.selected, currentMonth: $probe.month,
            weekPosition: probe.position, isInspectorPresented: .constant(false), windowCache: probe.monthCache,
            weekCache: probe.weekCache, weekPresentationCache: probe.presentation, timelineSession: probe.session,
            practiceDisplayMode: $probe.mode)
    }
}

@MainActor
private final class WeekPagerProbe: ObservableObject {
    let original = LocalDay(year: 2026, month: 10, day: 12)
    @Published var firstDay = LocalDay(year: 2026, month: 10, day: 12)
}
private struct WeekPagerHarness: View {
    @ObservedObject var probe: WeekPagerProbe
    var inset: CGFloat = 0
    var body: some View {
        CalendarWeekDateViewport(week: probe.original, firstDay: probe.firstDay, leadingInset: inset, settledAtDay: { probe.firstDay = $0 }) { day in
            ScrollView(.vertical) {
                Text(verbatim: String(describing: day)).frame(maxWidth: .infinity).frame(height: 2000)
            }
        }
    }
}

private final class WindowPinchEvent: NSEvent {
    weak var eventWindow: NSWindow?
    var location = CGPoint.zero
    var amount: CGFloat = 0
    var step: NSEvent.Phase = []
    override var window: NSWindow? { eventWindow }
    override var locationInWindow: NSPoint { location }
    override var type: NSEvent.EventType { .magnify }
    override var phase: NSEvent.Phase { step }
    override var magnification: CGFloat { amount }
}

// CGEvent-backed NSEvents created in a test have no window association.
// Preserve their native deltas/phases, supplying only the missing routing metadata.
private final class WindowWheelEvent: NSEvent {
    var base: NSEvent!
    weak var eventWindow: NSWindow?
    var eventWindowNumber = 0
    var windowPoint = CGPoint.zero
    override var window: NSWindow? { eventWindow }
    override var windowNumber: Int { eventWindowNumber }
    override var locationInWindow: NSPoint { windowPoint }
    override var type: NSEvent.EventType { .scrollWheel }
    override var timestamp: TimeInterval { base.timestamp }
    override var modifierFlags: NSEvent.ModifierFlags { base.modifierFlags }
    override var scrollingDeltaX: CGFloat { base.scrollingDeltaX }
    override var scrollingDeltaY: CGFloat { base.scrollingDeltaY }
    override var deltaX: CGFloat { base.deltaX }
    override var deltaY: CGFloat { base.deltaY }
    override var phase: NSEvent.Phase { base.phase }
    override var momentumPhase: NSEvent.Phase { base.momentumPhase }
    override var hasPreciseScrollingDeltas: Bool { base.hasPreciseScrollingDeltas }
    override var cgEvent: CGEvent? { base.cgEvent }
}

@MainActor
private final class WeekViewProbe: ObservableObject {
    let original = LocalDay(year: 2026, month: 10, day: 12)
    @Published var selectedDate = LocalDay(year: 2026, month: 10, day: 12).date()
    let position = CalendarWeekViewportPosition(scrollMinute: 480)
    var height: CGFloat {
        get { position.hourHeight }
        set { position.hourHeight = newValue }
    }
    var minute: CGFloat? {
        get { position.scrollMinute }
        set { position.scrollMinute = newValue }
    }
    @Published var visibleDay: LocalDay?
    @Published var navigationID: UUID?
    @Published var navigationDate: Date?
}
private struct ZoomDayHarness: View {
    @Bindable var position: CalendarWeekViewportPosition
    let day: LocalDay
    var body: some View {
        TodayView(editingItem: .constant(nil), selectedDay: .constant(day),
            hourHeight: $position.hourHeight, timelineScrollMinute: $position.scrollMinute)
    }
}

private struct WeekViewHarness: View {
    @ObservedObject var probe: WeekViewProbe
    let cache: CalendarWindowCache
    var changeTodo: (TodoItem) -> Void = { _ in }
    private let presentation = CalendarWeekPresentationCache()
    var body: some View {
        CalendarWeekView(calendar: AppCalendar.make(locale: L10n.locale, startsOnMonday: true),
            visibility: .init(showCompleted: true), selectedDate: $probe.selectedDate,
            position: probe.position,
            windowCache: cache, presentationCache: presentation,
            navigationID: probe.navigationID, navigationDate: probe.navigationDate,
            visibleRangeChanged: { if probe.visibleDay != $0 { probe.visibleDay = $0 } }, createTodo: { _, _ in },
            changeTodo: changeTodo, editTodo: { _ in }, showMore: { _ in })
    }
}
