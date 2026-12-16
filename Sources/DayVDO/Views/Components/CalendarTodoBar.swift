import SwiftUI

/// Daily hit targets share a continuous background within each visible run.
struct CalendarTodoBar: View {
    let item: CalendarWindowSnapshot.Item
    let day: LocalDay
    let joinsPrevious: Bool
    let joinsNext: Bool
    var statusAnimation: Animation?

    nonisolated static let inset: CGFloat = 6
    nonisolated static let height: CGFloat = 15
    nonisolated static let laneHeight: CGFloat = 20
    nonisolated static let statusLeadingInset: CGFloat = 7
    nonisolated static let statusWidth: CGFloat = 10

    var body: some View {
        let color = item.tagColor?.color ?? .accentColor
        HStack(spacing: 3) {
            if item.dates.isMultiple {
                Circle().strokeBorder(.secondary, lineWidth: 1.1)
                    .frame(width: Self.statusWidth, height: Self.statusWidth)
                    .opacity(item.status == .notStarted ? 1 : 0)
                    .overlay {
                        if item.status != .notStarted {
                            TodoProgressRing(progress: item.progress, day: day, size: Self.statusWidth,
                                             animation: statusAnimation)
                                .transition(.opacity.combined(with: .scale(scale: 0.8)))
                        }
                    }
                    .accessibilityHidden(true)
            } else {
                CalendarTaskStatusIcon(status: item.status, animates: statusAnimation != nil)
                    .font(.system(size: 8, weight: .semibold))
                    .frame(width: Self.statusWidth)
                    .accessibilityHidden(true)
            }
            if item.hasProject {
                Image(systemName: "folder.fill").font(.system(size: 7)).foregroundStyle(.secondary)
            }
            TodoStatusTitle(title: item.title, isCompleted: item.isCompleted).lineLimit(1)
        }
        .font(.caption2)
        .foregroundStyle(item.isCompleted ? .secondary : .primary)
        .padding(.leading, Self.statusLeadingInset + (joinsPrevious ? Self.inset : 0))
        .padding(.trailing, 4 + (joinsNext ? Self.inset : 0))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(color.opacity(item.isCompleted ? 0.05 : 0.13), in: UnevenRoundedRectangle(
            topLeadingRadius: joinsPrevious ? 0 : 3, bottomLeadingRadius: joinsPrevious ? 0 : 3,
            bottomTrailingRadius: joinsNext ? 0 : 3, topTrailingRadius: joinsNext ? 0 : 3))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1)
                .fill(color.opacity(item.isCompleted ? 0.45 : 0.9))
                .frame(width: 2).padding(.vertical, 2)
                .padding(.leading, joinsPrevious ? Self.inset : 0)
        }
        .animation(statusAnimation, value: item.status)
    }
}
