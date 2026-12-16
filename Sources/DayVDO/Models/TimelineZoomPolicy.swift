import CoreGraphics

struct TimelineZoomAnchor: Equatable {
    let minute: CGFloat
    let viewportY: CGFloat
}

enum TimelineZoomPolicy {
    static let minimumHourHeight: CGFloat = 45
    static let maximumHourHeight: CGFloat = 180
    static let verticalContentInset: CGFloat = 12

    static func nextFrame(current: CGFloat, target: CGFloat, framesPerSecond: Int = 60) -> CGFloat {
        let boundedTarget = clampedHourHeight(target)
        let distance = boundedTarget - current
        // Ordinary finger motion fits in one frame. Only spread large bursts
        // out over time, using the delivered frame rate instead of the screen's
        // advertised refresh rate. Cap catch-up after a stall at 20 pt/hour.
        let limit = 600 / CGFloat(max(30, framesPerSecond))
        if abs(distance) <= limit { return boundedTarget }
        return current + (distance > 0 ? limit : -limit)
    }

    static func clampedHourHeight(_ value: CGFloat) -> CGFloat {
        min(maximumHourHeight, max(minimumHourHeight, value))
    }

    static func anchor(
        scrollOffset: CGFloat,
        viewportHeight: CGFloat,
        hourHeight: CGFloat
    ) -> TimelineZoomAnchor {
        let viewportY = max(0, viewportHeight / 2)
        let minute = max(
            0,
            (scrollOffset + viewportY - verticalContentInset) / (hourHeight / 60)
        )
        return TimelineZoomAnchor(minute: minute, viewportY: viewportY)
    }

    static func scrollOffset(
        keeping anchor: TimelineZoomAnchor,
        hourHeight: CGFloat,
        viewportHeight: CGFloat
    ) -> CGFloat {
        let contentHeight = hourHeight * 24 + verticalContentInset * 2
        let maximumOffset = max(0, contentHeight - viewportHeight)
        let requestedOffset = anchor.minute * (hourHeight / 60)
            + verticalContentInset
            - anchor.viewportY
        return min(maximumOffset, max(0, requestedOffset))
    }
}
