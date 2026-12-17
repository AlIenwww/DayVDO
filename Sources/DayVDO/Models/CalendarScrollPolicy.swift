import CoreGraphics
import Foundation

enum CalendarScrollDirection: Int, Equatable {
    case earlier = -1
    case later = 1

    init?(signedMovement: CGFloat) {
        guard abs(signedMovement) >= CalendarScrollPolicy.stationaryThreshold else { return nil }
        self = signedMovement > 0 ? .later : .earlier
    }
}

/// A unit is one date column in week view or one week row in month view.
enum CalendarScrollGrid: CGFloat {
    case week = 7
    case month = 6
}

struct CalendarGestureSnapshot: Equatable {
    let startRow: CGFloat
    let currentRow: CGFloat
    let releaseVelocity: CGFloat
    let usesPreciseDeltas: Bool

    var movement: CGFloat {
        currentRow - startRow
    }
}

/// Measure only actual movement. A zero-delta finger lift is not a velocity
/// sample, and a pause before lifting must clear the last flick.
struct CalendarScrollGesture {
    private let start: CGFloat
    private var samples: [(row: CGFloat, time: TimeInterval)]

    init(row: CGFloat, time: TimeInterval) {
        start = row
        samples = [(row, time)]
    }

    mutating func record(row: CGFloat, time: TimeInterval) {
        guard let last = samples.last, time >= last.time, row != last.row else { return }
        samples.append((row, time))
        let cutoff = time - CalendarScrollPolicy.velocitySampleWindow
        while samples.count > 2 && samples[1].time <= cutoff { samples.removeFirst() }
    }

    func release(row: CGFloat, time: TimeInterval, precise: Bool) -> CalendarGestureSnapshot {
        var velocity: CGFloat = 0
        let cutoff = time - CalendarScrollPolicy.velocitySampleWindow
        if samples.count > 1, let last = samples.last, time - last.time < CalendarScrollPolicy.velocitySampleWindow {
            // Interpolate the oldest interval across the 100 ms cutoff, so an
            // old slow or reversed segment does not dominate the last stroke.
            let index = samples.dropLast().lastIndex { $0.time <= cutoff } ?? 0
            let first = samples[index]
            let second = samples[index + 1]
            let elapsed = last.time - max(cutoff, first.time)
            if elapsed > 0 {
                let fraction = max(0, cutoff - first.time) / max(0.001, second.time - first.time)
                let origin = first.row + (second.row - first.row) * fraction
                velocity = (last.row - origin) / CGFloat(elapsed)
            } else if last.time == first.time, time > first.time {
                // A short flick may arrive entirely in the began event.
                velocity = (last.row - first.row) / CGFloat(time - first.time)
            }
        }
        return CalendarGestureSnapshot(startRow: start, currentRow: row, releaseVelocity: velocity,
                                       usesPreciseDeltas: precise)
    }
}

/// Follow native inertia at full speed. Once it has slowed for consecutive
/// samples, use the short remaining coast to choose the page before it stops.
struct CalendarScrollMomentum {
    static let initialWait: TimeInterval = 0.032
    static let inactivityTimeout: TimeInterval = 0.15

    let release: CalendarGestureSnapshot
    private var lastRow: CGFloat
    private var lastTime: TimeInterval
    private var slowSamples = 0
    private(set) var velocity: CGFloat

    init(release: CalendarGestureSnapshot, time: TimeInterval) {
        self.release = release
        lastRow = release.currentRow
        lastTime = time
        velocity = release.releaseVelocity
    }

    mutating func advance(to row: CGFloat, time: TimeInterval, grid: CalendarScrollGrid) -> CGFloat? {
        guard time > lastTime else { return nil }
        let speed = (row - lastRow) / CGFloat(time - lastTime)
        lastRow = row
        lastTime = time
        velocity = speed
        slowSamples = abs(speed) / grid.rawValue < CalendarScrollPolicy.fastFlickVelocity ? slowSamples + 1 : 0
        guard slowSamples >= 2 else { return nil }
        return row + speed * 0.12
    }
}

/// Blend two distance curves with the same endpoint and zero acceleration
/// at both ends. Only the animation uses these speeds, never the page choice.
struct CalendarSnapTiming {
    let duration: TimeInterval
    private let grid: CalendarScrollGrid
    private let carry: Double

    init(distance: CGFloat, velocity: CGFloat, grid: CalendarScrollGrid) {
        self.grid = grid
        let fraction = min(1, Double(abs(distance) / grid.rawValue))
        // Shorten page turns more than small alignment corrections.
        let pageDuration = grid == .week ? 0.33 : 0.36
        duration = 0.12 + (pageDuration - 0.12) * pow(fraction, 0.63)
        let slope = distance == 0 ? 0 : Double(velocity / distance) * duration
        carry = min(1, max(0, slope / 2))
    }

    func value(at progress: Double) -> Double {
        if progress <= 0 { return 0 }
        if progress >= 1 { return 1 }
        let t = progress
        // Integrate a smoothstep ramp on either side of the cruise.
        // Reach cruising speed earlier on the shorter horizontal turn,
        // leaving enough time to brake gently in both views.
        let rise = grid == .week ? 0.26 : 0.30
        let fall = grid == .week ? 0.54 : 0.48
        let cruise = 1 / (1 - (rise + fall) / 2)
        let fromRest: Double
        if t < rise {
            fromRest = cruise * rise * Self.integral(t / rise)
        } else if t > 1 - fall {
            fromRest = 1 - cruise * fall * Self.integral((1 - t) / fall)
        } else {
            fromRest = cruise * (t - rise / 2)
        }
        // A fast release already has speed. Start at twice the mean speed
        // and decelerate throughout, with no overshoot or rebound.
        let coasting = 2 * (t - Self.integral(t))
        return fromRest + carry * (coasting - fromRest)
    }

    private static func integral(_ t: Double) -> Double {
        t * t * t * (1 - 0.5 * t)
    }
}

enum CalendarScrollDestination: Equatable {
    case none
    case nearestUnit(direction: CalendarScrollDirection?)
    case adjacentPage(direction: CalendarScrollDirection)
    case momentumPage(direction: CalendarScrollDirection)
}

enum CalendarScrollPolicy {
    static func initialAnchor(offset: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        let distance = contentHeight - viewportHeight
        guard offset.isFinite, distance.isFinite, distance > 0 else { return 0 }
        return min(1, max(0, offset / distance))
    }

    static func initialWeekAnchor(range: ClosedRange<Int>, visibleCount: Int) -> CGFloat {
        initialAnchor(offset: CGFloat(-range.lowerBound),
                      contentHeight: CGFloat(range.count), viewportHeight: CGFloat(visibleCount))
    }

    static let stationaryThreshold: CGFloat = 0.01
    static let viewportResizeTolerance: CGFloat = 0.5
    static let viewportAnchorTolerance: CGFloat = 0.1
    static let minimumFlickFraction: CGFloat = 0.06
    static let fastFlickVelocity: CGFloat = 0.8
    static let longFlickFraction: CGFloat = 1.0 / 3
    static let velocitySampleWindow: TimeInterval = 0.1
    static let directionalCachePadding = 4
    static let maximumPredictiveDistance = 12

    static func weekOffset(from anchor: Date, to target: Date, calendar: Calendar) -> Int {
        // Restored LocalDay values are at noon; month-grid anchors are at midnight.
        // Count calendar days so that the time of day cannot truncate a full week.
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: anchor),
            to: calendar.startOfDay(for: target)
        ).day ?? 0
        return days / 7
    }

    static func viewportHeightChanged(
        from previousHeight: CGFloat?,
        to currentHeight: CGFloat
    ) -> Bool {
        guard let previousHeight,
              previousHeight.isFinite,
              currentHeight.isFinite else {
            return false
        }
        return abs(currentHeight - previousHeight) > viewportResizeTolerance
    }

    static func viewportHasSettled(
        reportedRow: CGFloat,
        at anchorRow: Int
    ) -> Bool {
        reportedRow.isFinite
            && abs(reportedRow - CGFloat(anchorRow)) <= viewportAnchorTolerance
    }

    static func destination(
        for snapshot: CalendarGestureSnapshot, in grid: CalendarScrollGrid
    ) -> CalendarScrollDestination {
        guard let direction = CalendarScrollDirection(signedMovement: snapshot.movement) else { return .none }
        let fraction = abs(snapshot.movement) / grid.rawValue
        let speed = snapshot.releaseVelocity * CGFloat(direction.rawValue) / grid.rawValue
        // A slow release, a reversal or a tiny brush can only align to a unit.
        // Allow for subtraction of large virtual document positions at cutoffs.
        let epsilon: CGFloat = 1e-9
        guard snapshot.usesPreciseDeltas, fraction + epsilon >= minimumFlickFraction,
              speed + epsilon >= fastFlickVelocity else {
            return .nearestUnit(direction: direction)
        }
        return fraction > longFlickFraction + epsilon
            ? .momentumPage(direction: direction) : .adjacentPage(direction: direction)
    }

    static func nearestUnitIndex(
        for rowPosition: CGFloat,
        direction: CalendarScrollDirection?
    ) -> Int {
        if direction == .later {
            return Int(floor(rowPosition + 0.499))
        }
        if direction == .earlier {
            return Int(ceil(rowPosition - 0.499))
        }
        return Int(rowPosition.rounded())
    }

    static func nearestPageIndex(
        for rowPosition: CGFloat,
        candidates: [Int],
        direction: CalendarScrollDirection?
    ) -> Int? {
        candidates.min { lhs, rhs in
            let lhsDistance = abs(CGFloat(lhs) - rowPosition)
            let rhsDistance = abs(CGFloat(rhs) - rowPosition)
            if abs(lhsDistance - rhsDistance) > 0.0001 {
                return lhsDistance < rhsDistance
            }

            switch direction {
            case .later:
                return lhs > rhs
            case .earlier:
                return lhs < rhs
            case nil:
                return lhs < rhs
            }
        }
    }

    static func targetIndex(
        for destination: CalendarScrollDestination,
        currentRow: CGFloat,
        proposedMomentumRow: CGFloat,
        adjacentPageIndex: Int?,
        pageCandidates: [Int]
    ) -> Int {
        switch destination {
        case .none:
            return nearestUnitIndex(for: currentRow, direction: nil)
        case let .nearestUnit(direction: direction):
            return nearestUnitIndex(for: currentRow, direction: direction)
        case let .adjacentPage(direction: direction):
            return adjacentPageIndex
                ?? nearestUnitIndex(for: currentRow, direction: direction)
        case let .momentumPage(direction: direction):
            let closest = nearestPageIndex(for: proposedMomentumRow, candidates: pageCandidates,
                                           direction: direction)
            // A long throw without enough system inertia should still advance
            // a page instead of springing back to the starting boundary.
            guard let adjacentPageIndex else {
                return closest ?? nearestUnitIndex(for: proposedMomentumRow, direction: direction)
            }
            guard let closest else { return adjacentPageIndex }
            return direction == .later ? max(closest, adjacentPageIndex) : min(closest, adjacentPageIndex)
        }
    }

    static func cacheWindow(
        around visibleTop: Int,
        direction: CalendarScrollDirection?,
        cacheCount: Int,
        visibleCount: Int,
        limits: ClosedRange<Int>
    ) -> ClosedRange<Int> {
        precondition(cacheCount >= visibleCount)
        precondition(limits.upperBound - limits.lowerBound + 1 >= cacheCount)

        let availablePadding = cacheCount - visibleCount
        let leadingPadding: Int
        switch direction {
        case .later:
            leadingPadding = min(directionalCachePadding, availablePadding)
        case .earlier:
            leadingPadding = max(0, availablePadding - directionalCachePadding)
        case nil:
            leadingPadding = availablePadding / 2
        }
        return clampedCacheWindow(
            proposedLowerBound: visibleTop - leadingPadding,
            cacheCount: cacheCount,
            limits: limits
        )
    }

    static func cacheWindowCovering(
        currentTop: Int,
        targetTop: Int,
        cacheCount: Int,
        visibleCount: Int,
        limits: ClosedRange<Int>
    ) -> ClosedRange<Int> {
        precondition(cacheCount >= visibleCount)
        precondition(limits.upperBound - limits.lowerBound + 1 >= cacheCount)

        let requiredLowerBound = min(currentTop, targetTop)
        let requiredUpperBound = max(currentTop, targetTop) + visibleCount - 1
        let requiredCount = requiredUpperBound - requiredLowerBound + 1
        guard requiredCount <= cacheCount else {
            return cacheWindow(
                around: targetTop,
                direction: nil,
                cacheCount: cacheCount,
                visibleCount: visibleCount,
                limits: limits
            )
        }

        let extraPadding = cacheCount - requiredCount
        return clampedCacheWindow(
            proposedLowerBound: requiredLowerBound - extraPadding / 2,
            cacheCount: cacheCount,
            limits: limits
        )
    }

    static func predictiveCacheWindow(
        currentTop: Int,
        predictedTop: Int,
        direction: CalendarScrollDirection?,
        cacheCount: Int,
        visibleCount: Int,
        limits: ClosedRange<Int>
    ) -> ClosedRange<Int> {
        precondition(cacheCount >= visibleCount)
        let clampedPrediction = min(
            max(predictedTop, currentTop - maximumPredictiveDistance),
            currentTop + maximumPredictiveDistance
        )
        let requiredLower = min(currentTop, clampedPrediction)
        let requiredUpper = max(currentTop, clampedPrediction) + visibleCount - 1
        let requiredCount = requiredUpper - requiredLower + 1

        guard requiredCount <= cacheCount else {
            return cacheWindow(
                around: currentTop,
                direction: direction,
                cacheCount: cacheCount,
                visibleCount: visibleCount,
                limits: limits
            )
        }

        let extra = cacheCount - requiredCount
        let leadingExtra: Int
        switch direction {
        case .later:
            leadingExtra = min(directionalCachePadding, extra)
        case .earlier:
            leadingExtra = max(0, extra - directionalCachePadding)
        case nil:
            leadingExtra = extra / 2
        }
        return clampedCacheWindow(
            proposedLowerBound: requiredLower - leadingExtra,
            cacheCount: cacheCount,
            limits: limits
        )
    }

    private static func clampedCacheWindow(
        proposedLowerBound: Int,
        cacheCount: Int,
        limits: ClosedRange<Int>
    ) -> ClosedRange<Int> {
        let latestLowerBound = limits.upperBound - cacheCount + 1
        let lowerBound = min(
            max(proposedLowerBound, limits.lowerBound),
            latestLowerBound
        )
        return lowerBound...(lowerBound + cacheCount - 1)
    }
}
