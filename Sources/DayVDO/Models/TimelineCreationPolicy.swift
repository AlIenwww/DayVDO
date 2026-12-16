import Foundation

/// Creating an arrangement aligns to visible edges before the five-minute grid.
enum TimelineCreationPolicy {
    /// Measured in view points so zooming does not change the capture distance.
    static let snapDistance: Double = 10
    private static let releaseDistance: Double = 14

    static func boundaries(in intervals: [Range<Int>]) -> [Int] {
        Array(Set(intervals.flatMap { [$0.lowerBound, $0.upperBound] })).sorted()
    }

    static func startMinute(at minute: Double, boundaries: [Int], pointsPerMinute: Double) -> Int {
        snapped(minute, boundaries: boundaries, pointsPerMinute: pointsPerMinute, within: 0...1440)
    }

    static func defaultRange(anchoredAt start: Int, duration: Int = 30) -> Range<Int> {
        let duration = min(1440, max(1, duration))
        let start = min(1440, max(0, start))
        if start > 1435 { return max(0, start - duration)..<start }
        return start..<min(1440, start + duration)
    }

    /// The fixed anchor can be off-grid; the moving edge follows the absolute
    /// pointer time, not a delta added to the snapped anchor.
    static func range(from origin: Double, anchoredAt start: Int, to minute: Double,
                      boundaries: [Int], pointsPerMinute: Double,
                      previousRange: Range<Int>? = nil) -> Range<Int> {
        // At midnight the anchor is the ending edge. Keep even a horizontal
        // or outward drag inside the day, with room for at least five minutes.
        if (minute < origin || start > 1435) && start >= 5 {
            let end = snapped(minute, boundaries: boundaries, pointsPerMinute: pointsPerMinute,
                              within: 0...(start - 5),
                              held: previousRange?.upperBound == start ? previousRange?.lowerBound : nil)
            return end..<start
        }
        let end = snapped(minute, boundaries: boundaries, pointsPerMinute: pointsPerMinute,
                          within: (start + 5)...1440,
                          held: previousRange?.lowerBound == start ? previousRange?.upperBound : nil)
        return start..<end
    }

    private static func snapped(_ minute: Double, boundaries: [Int], pointsPerMinute: Double,
                                within limits: ClosedRange<Int>, held: Int? = nil) -> Int {
        let scale = max(0.001, pointsPerMinute)
        func distance(_ edge: Int) -> Double { abs(Double(edge) - minute) * scale }
        // Release farther out than we capture. A closer edge can still take
        // over in a dense group, without oscillating at the midpoint.
        var target: Int?
        var best = snapDistance + 1e-8 // Allow for converting view points to fractional minutes.
        for edge in boundaries where limits.contains(edge) {
            let delta = distance(edge)
            if delta < best || (delta == best && edge < (target ?? .max)) {
                target = edge
                best = delta
            }
        }
        if let held, limits.contains(held), boundaries.contains(held),
           distance(held) <= releaseDistance, target == nil || (best > 0.5 && distance(held) <= best + 2) {
            return held
        }
        return target ?? DayPlanningPolicy.snapped(minute, within: limits)!
    }
}
