import SwiftUI

extension TodoItem.Status {
    var color: Color {
        switch self {
        case .notStarted: .secondary
        case .inProgress: .orange
        case .completed: .accentColor
        }
    }
}

struct TodoStatusIcon: View {
    let status: TodoItem.Status
    let animation: Animation?

    var body: some View {
        StatusSymbol(status: status, animates: animation != nil)
            .animation(animation, value: status)
    }
}

private struct StatusSymbol: View {
    let status: TodoItem.Status
    let animates: Bool

    var body: some View {
        let image = Image(systemName: status.symbolName).foregroundStyle(status.color)
        Group {
            if animates {
                image.contentTransition(.symbolEffect(.replace))
            } else {
                image.id(status)
                    .contentTransition(.identity)
                    .transition(.identity)
                    .symbolEffectsRemoved()
            }
        }
        .accessibilityLabel(L10n.string(status.title))
    }
}

struct CalendarTaskStatusIcon: View {
    let status: TodoItem.Status
    let animates: Bool

    var body: some View {
        if animates {
            StatusSymbol(status: status, animates: true)
                .symbolEffect(.bounce, options: .speed(1.8), value: status)
        } else {
            StatusSymbol(status: status, animates: false)
        }
    }
}

struct TodoStatusTitle: View {
    let title: String
    let isCompleted: Bool

    var body: some View {
        Text(title)
            .opacity(isCompleted ? 0 : 1)
            .overlay(alignment: .leading) {
                Text(title)
                    .strikethrough()
                    .opacity(isCompleted ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .accessibilityLabel(title)
    }
}

struct TodoStatusMenuItems: View {
    @EnvironmentObject private var store: TodoStore
    let item: TodoItem

    var body: some View {
        ForEach(TodoItem.Status.allCases) { status in
            Button {
                _ = store.setStatus(status, for: item)
            } label: {
                Label(
                    L10n.string(item.statusMenuTitle(for: status)),
                    systemImage: item.status == status ? "checkmark" : status.symbolName
                )
            }
            .disabled(item.status == status || !store.canModify)
        }
    }
}

struct TodoProgress {
    let status: TodoItem.Status
    let dates: TodoDates
    let workedDays: [LocalDay]

    @MainActor func action(on day: LocalDay?) -> String {
        if status == .completed {
            let dailyUndo = dates.isMultiple && workedDays.count == dates.count && day.map(dates.contains) == true
            return L10n.string(dailyUndo ? "取消当天已做" : "标记为未完成")
        }
        guard dates.isMultiple else { return L10n.string("标记为已完成") }
        guard let day, dates.contains(day) else { return L10n.string("完成整个待办") }
        return L10n.string(workedDays.contains(day) ? "取消当天已做" : "标记当天已做")
    }

    @MainActor func description(on day: LocalDay?) -> String {
        guard dates.isMultiple else { return L10n.string(status.title) }
        let count = L10n.format("已做 %lld/%lld 天", workedDays.count, dates.count)
        let label = day.map { workedDays.contains($0) } == true && status != .completed
            ? L10n.string("当天已做") : L10n.string(status.title)
        return label + " · " + count
    }
}

extension TodoItem {
    func statusMenuTitle(for value: Status) -> String {
        if value == .completed && dates.isMultiple { return "完成整个待办" }
        if value == .notStarted && !workedDays.isEmpty { return "重置进度" }
        return value.title
    }

    var progress: TodoProgress { TodoProgress(status: status, dates: dates, workedDays: workedDays) }
}

extension CalendarWindowSnapshot.Item {
    var progress: TodoProgress { TodoProgress(status: status, dates: dates, workedDays: workedDays) }
}

struct TodoProgressRing: View {
    let progress: TodoProgress
    let day: LocalDay?
    let size: CGFloat
    let animation: Animation?

    var body: some View {
        let completed = progress.status == .completed
        let fraction = CGFloat(progress.workedDays.count) / CGFloat(max(1, progress.dates.count))
        let marked = day.map { progress.workedDays.contains($0) } == true
        let weight = max(1, size * 0.115)
        ZStack {
            ZStack {
                Circle().strokeBorder(progress.status == .inProgress ? Color.orange.opacity(0.32) : .secondary,
                                      lineWidth: weight)
                Circle().inset(by: weight / 2).trim(from: 0, to: fraction)
                    .stroke(.orange, style: StrokeStyle(lineWidth: weight, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.58, weight: .heavy))
                    .foregroundStyle(.orange)
                    .scaleEffect(marked ? 1 : 0)
            }
            .scaleEffect(completed ? 0.7 : 1)
            .opacity(completed ? 0 : 1)
            Image(systemName: "checkmark.circle.fill").resizable().scaledToFit()
                .foregroundStyle(Color.accentColor)
                .scaleEffect(completed ? 1 : 0.55)
                .opacity(completed ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(animation, value: fraction)
        .animation(animation, value: marked)
        .animation(animation, value: completed)
        .accessibilityHidden(true)
    }
}
