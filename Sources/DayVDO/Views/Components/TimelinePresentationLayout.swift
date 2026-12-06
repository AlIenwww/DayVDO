import SwiftUI

enum TimelinePopoverAnchor {
    static func point(at cursor: CGPoint, in viewport: CGSize) -> UnitPoint {
        UnitPoint(x: min(1, max(0, cursor.x / max(1, viewport.width))),
                  y: min(1, max(0, cursor.y / max(1, viewport.height))))
    }
}

struct PositionedSchedulePopover<Content: View>: View {
    @Binding var presentation: SchedulePopoverRequest?
    let point: CGPoint
    @ViewBuilder let content: (SchedulePopoverRequest) -> Content

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityHidden(true)
            .popover(item: $presentation, attachmentAnchor: .point(.center),
                     arrowEdge: .trailing, content: content)
            .position(point)
    }
}

enum TimelineScheduleShape {
    static func shape(placement _: DayPlanningPolicy.Placement, radius: CGFloat) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius,
                               bottomTrailingRadius: radius, topTrailingRadius: radius)
    }
}
