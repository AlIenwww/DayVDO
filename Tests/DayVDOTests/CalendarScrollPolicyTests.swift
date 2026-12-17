import XCTest
@testable import DayVDO

final class CalendarScrollPolicyTests: XCTestCase {
    func testRestoredNoonAnchorKeepsMonthNavigationOnTheCorrectWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        calendar.firstWeekday = 2
        let restored = LocalDay(year: 2026, month: 8, day: 31).date(timeZone: calendar.timeZone)

        for (year, month, expected) in [(2026, 10, 4), (2026, 11, 8), (2026, 12, 13), (2027, 1, 17)] {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: 1)))
            let target = try XCTUnwrap(CalendarMonthGrid.dates(containing: date, calendar: calendar).first)
            XCTAssertEqual(CalendarScrollPolicy.weekOffset(from: restored, to: target, calendar: calendar), expected)
            XCTAssertEqual(CalendarScrollPolicy.weekOffset(from: target, to: restored, calendar: calendar), -expected)
        }
    }

    func testMonthAndWeekLandOnConfiguredWeekStartAcrossYearAndLeapFebruary() throws {
        for weekday in [1, 2] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
            calendar.firstWeekday = weekday
            let december = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 12, day: 1)))
            let anchor = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: december)?.start)
            let targets = CalendarMonthTargets(calendar: calendar, timelineAnchorWeek: anchor,
                                                virtualWeekRange: -104...104, visibleWeekCount: 6)
            var previous = 0
            for step in 1...5 {
                let first = try XCTUnwrap(calendar.date(byAdding: .month, value: step, to: december))
                let start = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: first)?.start)
                let expected = CalendarScrollPolicy.weekOffset(from: anchor, to: start, calendar: calendar)
                func flick(_ from: Int, _ delta: CGFloat) -> CalendarGestureSnapshot {
                    CalendarGestureSnapshot(startRow: CGFloat(from), currentRow: CGFloat(from) + delta,
                                            releaseVelocity: delta * 16, usesPreciseDeltas: true)
                }
                XCTAssertEqual(targets.snapRow(for: flick(previous, 0.5), afterMomentum: 0), expected)
                XCTAssertEqual(targets.snapRow(for: flick(expected, -0.5), afterMomentum: 0), previous)
                XCTAssertEqual(targets.snapRow(for: flick(0, 2.5), afterMomentum: CGFloat(expected) - 0.4), expected)
                let column = CalendarWeekScrollPolicy.targetDay(release: flick(previous * 7, 0.7),
                                                                currentDay: CGFloat(previous * 7) + 0.7)
                let day = try XCTUnwrap(calendar.date(byAdding: .day, value: column, to: anchor))
                XCTAssertEqual(calendar.component(.weekday, from: day), weekday)
                XCTAssertEqual(column, (previous + 1) * 7)
                previous = expected
            }
        }
    }

    func testWeekOffsetIgnoresTimeOfDayAcrossDaylightSavingChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day) in [(3, 2), (10, 26)] {
            let anchor = LocalDay(year: 2026, month: month, day: day).date(timeZone: calendar.timeZone)
            let later = try XCTUnwrap(calendar.date(byAdding: .day, value: 14, to: anchor))
            let target = calendar.startOfDay(for: later)
            XCTAssertEqual(CalendarScrollPolicy.weekOffset(from: anchor, to: target, calendar: calendar), 2)
            XCTAssertEqual(CalendarScrollPolicy.weekOffset(from: target, to: anchor, calendar: calendar), -2)
        }
    }

    func testShortVirtualRunwayStillCoversTheVisibleWeeksNearRebaseEdges() {
        let limits = -104...104
        for top in [-52, 47] {
            for direction in [CalendarScrollDirection.earlier, .later] {
                let range = CalendarScrollPolicy.cacheWindow(
                    around: top, direction: direction,
                    cacheCount: 30, visibleCount: 6, limits: limits
                )
                XCTAssertEqual(range.count, 30)
                XCTAssertTrue(range.contains(top))
                XCTAssertTrue(range.contains(top + 5))
            }
        }
    }

    func testViewportHeightChangesAreSeparatedFromScrollMovement() {
        XCTAssertFalse(
            CalendarScrollPolicy.viewportHeightChanged(from: nil, to: 100)
        )
        XCTAssertFalse(
            CalendarScrollPolicy.viewportHeightChanged(from: 100, to: 100.4)
        )
        XCTAssertTrue(
            CalendarScrollPolicy.viewportHeightChanged(from: 100, to: 101)
        )
        XCTAssertTrue(
            CalendarScrollPolicy.viewportHeightChanged(from: 100, to: 180)
        )
    }

    func testViewportResizeAnchorRejectsTransientGeometryUntilSettled() {
        XCTAssertFalse(
            CalendarScrollPolicy.viewportHasSettled(reportedRow: -23, at: 12)
        )
        XCTAssertTrue(
            CalendarScrollPolicy.viewportHasSettled(reportedRow: 12.05, at: 12)
        )
    }

    func testStationaryGestureDoesNotChooseANewDestination() {
        XCTAssertEqual(
            destination(start: 12, current: 12.005, velocity: 0),
            .none
        )
    }

    func testSlowShortAndLongGesturesSnapToNearestWeek() {
        XCTAssertEqual(
            destination(start: 12, current: 12.4, velocity: 0.5),
            .nearestUnit(direction: .later)
        )
        XCTAssertEqual(
            destination(start: 18, current: 10, velocity: -1),
            .nearestUnit(direction: .earlier)
        )
    }

    func testLastHundredMillisecondsIgnoreOldMovementAndDiscardStaleVelocity() {
        var gesture = CalendarScrollGesture(row: 12, time: 0)
        gesture.record(row: 10, time: 0.25)
        gesture.record(row: 13, time: 0.35)
        gesture.record(row: 13.5, time: 0.40)
        let release = gesture.release(row: 13.5, time: 0.40, precise: true)
        XCTAssertEqual(release.releaseVelocity, 20, accuracy: 0.001)
        gesture.record(row: 13.5, time: 0.49)
        let paused = gesture.release(row: 13.5, time: 0.51, precise: true)
        XCTAssertEqual(paused.releaseVelocity, 0)
        XCTAssertEqual(CalendarScrollPolicy.destination(for: paused, in: .month), .nearestUnit(direction: .later))
        XCTAssertEqual(CalendarScrollPolicy.destination(for: paused, in: .week), .nearestUnit(direction: .later))
    }

    func testBothViewsUseTheSameFractionAndSpeedCutoffsInEitherDirection() {
        for grid in [CalendarScrollGrid.month, .week] {
            for direction in [CalendarScrollDirection.earlier, .later] {
                func decision(_ distance: CGFloat, speed: CGFloat) -> CalendarScrollDestination {
                    let scale = CGFloat(direction.rawValue) * grid.rawValue
                    let gesture = CalendarGestureSnapshot(startRow: 364, currentRow: 364 + scale * distance,
                        releaseVelocity: scale * speed, usesPreciseDeltas: true)
                    return CalendarScrollPolicy.destination(for: gesture, in: grid)
                }
                XCTAssertEqual(decision(0.059, speed: 6), .nearestUnit(direction: direction))
                XCTAssertEqual(decision(0.06, speed: 0.8), .adjacentPage(direction: direction))
                XCTAssertEqual(decision(0.5, speed: 0.799), .nearestUnit(direction: direction))
                XCTAssertEqual(decision(1 / 3, speed: 2), .adjacentPage(direction: direction))
                XCTAssertEqual(decision(0.334, speed: 2), .momentumPage(direction: direction))
                XCTAssertEqual(decision(0.75, speed: -2), .nearestUnit(direction: direction))
            }
        }
    }

    func testFirstEventCanCarryTheEntireFlick() {
        var gesture = CalendarScrollGesture(row: 0, time: 1)
        gesture.record(row: 0.9, time: 1)
        let release = gesture.release(row: 0.9, time: 1.06, precise: true)
        XCTAssertEqual(release.releaseVelocity, 15, accuracy: 0.001)
        XCTAssertEqual(CalendarScrollPolicy.destination(for: release, in: .week), .adjacentPage(direction: .later))
    }

    func testMomentumTailWaitsForSustainedSlowdownThenProjectsInUnits() {
        for grid in [CalendarScrollGrid.month, .week] {
            let scale = grid.rawValue
            let release = CalendarGestureSnapshot(startRow: 0, currentRow: scale, releaseVelocity: 2 * scale,
                                                  usesPreciseDeltas: true)
            var coast = CalendarScrollMomentum(release: release, time: 1)
            XCTAssertNil(coast.advance(to: 1.005 * scale, time: 1.01, grid: grid))
            XCTAssertNil(coast.advance(to: 1.030 * scale, time: 1.02, grid: grid))
            XCTAssertNil(coast.advance(to: 1.036 * scale, time: 1.03, grid: grid))
            let projected = coast.advance(to: 1.040 * scale, time: 1.04, grid: grid)
            XCTAssertEqual(projected ?? 0, 1.088 * scale, accuracy: 0.001)
        }
    }

    func testSnapTimingCarriesSpeedWithoutOvershootAndStopsSmoothly() {
        for grid in [CalendarScrollGrid.month, .week] {
            let small = CalendarSnapTiming(distance: 0.5, velocity: 0, grid: grid)
            let full = CalendarSnapTiming(distance: grid.rawValue, velocity: 3 * grid.rawValue, grid: grid)
            XCTAssertTrue((0.12...0.18).contains(small.duration))
            XCTAssertEqual(full.duration, grid == .week ? 0.33 : 0.36, accuracy: 0.001)
            XCTAssertEqual(full.value(at: 0.0001) / (0.0001 * full.duration), 3, accuracy: 0.01)
            for speed: CGFloat in [-500, -5, 0, 5, 500] {
                let timing = CalendarSnapTiming(distance: -2, velocity: speed, grid: grid)
                let values = (0...100).map { timing.value(at: Double($0) / 100) }
                XCTAssertEqual(values.first, 0)
                XCTAssertEqual(values.last, 1)
                XCTAssertTrue(zip(values, values.dropFirst()).allSatisfy { $0 <= $1 })
                XCTAssertLessThan(1 - timing.value(at: 0.999), 0.00001)
            }
        }
    }

    func testSnapAccelerationIsContinuousAtReleaseAndAtRest() {
        for grid in [CalendarScrollGrid.month, .week] {
            let distance = grid.rawValue * 0.75
            for speed: CGFloat in [-3, 0, 1.2, 3, 30] {
                let timing = CalendarSnapTiming(distance: distance, velocity: speed * grid.rawValue, grid: grid)
                let step = 0.0001
                for t in [0.0, 1 - 2 * step] {
                    let change = timing.value(at: t + 2 * step) - 2 * timing.value(at: t + step) + timing.value(at: t)
                    XCTAssertLessThan(abs(change) / (step * step), 0.02)
                }
                for fps in [60, 120] {
                    let dt = 1 / (Double(fps) * timing.duration)
                    let lastStep = 1 - timing.value(at: 1 - dt)
                    XCTAssertLessThan(lastStep, 0.001, "Abrupt stop at \(fps) Hz, \(speed) screens/s")
                    let samples = (0...Int(ceil(1 / dt))).map { timing.value(at: Double($0) * dt) }
                    let distances = zip(samples, samples.dropFirst()).map { $1 - $0 }
                    let peak = distances.firstIndex(of: distances.max()!)!
                    let tail = distances[peak...]
                    XCTAssertTrue(zip(tail, tail.dropFirst()).allSatisfy { $1 <= $0 + 1e-8 },
                                  "Accelerated again during braking: \(distances)")
                }
            }
        }
    }

    func testFastShortFlickMovesOneAdjacentMonth() {
        XCTAssertEqual(
            destination(start: 12, current: 13.99, velocity: 5),
            .adjacentPage(direction: .later)
        )
        XCTAssertEqual(
            destination(start: 12, current: 11.6, velocity: -7),
            .adjacentPage(direction: .earlier)
        )
    }

    func testFastLongFlickUsesTheSystemMomentumDestination() {
        XCTAssertEqual(
            destination(start: 12, current: 14.01, velocity: 5),
            .momentumPage(direction: .later)
        )
        XCTAssertEqual(
            destination(start: 16, current: 11.5, velocity: -8),
            .momentumPage(direction: .earlier)
        )
    }

    func testReversingTheGestureCannotFlingAPageBackwards() {
        XCTAssertEqual(
            destination(start: 12, current: 12.8, velocity: -5),
            .nearestUnit(direction: .later)
        )
    }

    func testCoarseWheelAlwaysUsesWeekSnapping() {
        XCTAssertEqual(
            destination(
                start: 12,
                current: 16,
                velocity: 20,
                precise: false
            ),
            .nearestUnit(direction: .later)
        )
    }

    func testNearestWeekKeepsHalfWeekTieTowardGestureStart() {
        XCTAssertEqual(
            CalendarScrollPolicy.nearestUnitIndex(for: 13.5, direction: .later),
            13
        )
        XCTAssertEqual(
            CalendarScrollPolicy.nearestUnitIndex(for: 10.5, direction: .earlier),
            11
        )
    }

    func testNearestMonthUsesDirectionOnlyToBreakATie() {
        XCTAssertEqual(
            CalendarScrollPolicy.nearestPageIndex(
                for: 12,
                candidates: [10, 14],
                direction: .later
            ),
            14
        )
        XCTAssertEqual(
            CalendarScrollPolicy.nearestPageIndex(
                for: 12,
                candidates: [10, 14],
                direction: .earlier
            ),
            10
        )
        XCTAssertEqual(
            CalendarScrollPolicy.nearestPageIndex(
                for: 11,
                candidates: [10, 14],
                direction: .later
            ),
            10
        )
    }

    func testFinalTargetUsesTheSystemProposedEndpointBeforeDeceleration() {
        XCTAssertEqual(
            CalendarScrollPolicy.targetIndex(
                for: .momentumPage(direction: .later),
                currentRow: 14,
                proposedMomentumRow: 19.2,
                adjacentPageIndex: 17,
                pageCandidates: [12, 17, 21]
            ),
            21
        )
        XCTAssertEqual(
            CalendarScrollPolicy.targetIndex(
                for: .adjacentPage(direction: .later),
                currentRow: 13.6,
                proposedMomentumRow: 20,
                adjacentPageIndex: 16,
                pageCandidates: [12, 16, 21]
            ),
            16
        )
        XCTAssertEqual(
            CalendarScrollPolicy.targetIndex(
                for: .nearestUnit(direction: .later),
                currentRow: 13.4,
                proposedMomentumRow: 20,
                adjacentPageIndex: nil,
                pageCandidates: [12, 16, 21]
            ),
            13
        )
    }

    func testDirectionalCacheWindowKeepsThirtyWeeksLoadedAheadOfMovement() {
        let later = CalendarScrollPolicy.cacheWindow(
            around: 100,
            direction: .later,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(later, 96...125)
        XCTAssertEqual(later.count, 30)
        XCTAssertEqual(later.upperBound - (100 + 5), 20)

        let earlier = CalendarScrollPolicy.cacheWindow(
            around: 100,
            direction: .earlier,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(earlier, 80...109)
        XCTAssertEqual(earlier.count, 30)
        XCTAssertEqual(100 - earlier.lowerBound, 20)
    }

    func testCacheWindowRecentersForANewOrReversedGesture() {
        let centered = CalendarScrollPolicy.cacheWindow(
            around: -37,
            direction: nil,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(centered, -49 ... -20)

        let reversed = CalendarScrollPolicy.cacheWindow(
            around: -37,
            direction: .earlier,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(reversed, -57 ... -28)
    }

    func testCacheWindowClampsWithoutChangingItsSize() {
        XCTAssertEqual(
            CalendarScrollPolicy.cacheWindow(
                around: -1039,
                direction: .earlier,
                cacheCount: 30,
                visibleCount: 6,
                limits: -1040...1040
            ),
            -1040 ... -1011
        )
        XCTAssertEqual(
            CalendarScrollPolicy.cacheWindow(
                around: 1035,
                direction: .later,
                cacheCount: 30,
                visibleCount: 6,
                limits: -1040...1040
            ),
            1011...1040
        )
    }

    func testNavigationCacheCoversBothVisibleEndpoints() {
        let range = CalendarScrollPolicy.cacheWindowCovering(
            currentTop: 40,
            targetTop: 50,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(range.count, 30)
        XCTAssertTrue(range.contains(40))
        XCTAssertTrue(range.contains(45))
        XCTAssertTrue(range.contains(50))
        XCTAssertTrue(range.contains(55))
    }

    func testPredictiveCacheKeepsCurrentAndMomentumViewportsLoaded() {
        let later = CalendarScrollPolicy.predictiveCacheWindow(
            currentTop: 100,
            predictedTop: 112,
            direction: .later,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(later.count, 30)
        XCTAssertTrue(later.contains(100))
        XCTAssertTrue(later.contains(105))
        XCTAssertTrue(later.contains(112))
        XCTAssertTrue(later.contains(117))

        let earlier = CalendarScrollPolicy.predictiveCacheWindow(
            currentTop: -20,
            predictedTop: -32,
            direction: .earlier,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(earlier.count, 30)
        XCTAssertTrue(earlier.contains(-32))
        XCTAssertTrue(earlier.contains(-27))
        XCTAssertTrue(earlier.contains(-20))
        XCTAssertTrue(earlier.contains(-15))
    }

    func testPredictiveCacheClampsExtremeMomentumToTwelveWeeks() {
        let range = CalendarScrollPolicy.predictiveCacheWindow(
            currentTop: 0,
            predictedTop: 500,
            direction: .later,
            cacheCount: 30,
            visibleCount: 6,
            limits: -1040...1040
        )
        XCTAssertEqual(range.count, 30)
        XCTAssertTrue(range.contains(0))
        XCTAssertTrue(range.contains(17))
    }

    private func destination(
        start: CGFloat,
        current: CGFloat,
        velocity: CGFloat,
        precise: Bool = true
    ) -> CalendarScrollDestination {
        CalendarScrollPolicy.destination(
            for: CalendarGestureSnapshot(
                startRow: start,
                currentRow: current,
                releaseVelocity: velocity,
                usesPreciseDeltas: precise
            ), in: .month
        )
    }
}
