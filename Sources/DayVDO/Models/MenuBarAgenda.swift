import Foundation

struct MenuBarAgenda: Equatable {
    struct Entry: Identifiable, Equatable {
        let schedule: DaySchedule
        let title: String
        var id: UUID { schedule.id }
    }

    let day: LocalDay
    let current: [Entry]
    let upcoming: [Entry]

    @MainActor
    init(store: TodoStore, now: Date) {
        day = LocalDay(now)
        let time = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: now)
        let minute = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        var active: [Entry] = []
        var next: [Entry] = []
        var nextStart = 1440
        for schedule in store.schedules(on: day) {
            guard let interval = schedule.interval(on: day), interval.upperBound > minute else { continue }
            let title: String
            switch schedule.content {
            case let .todo(id):
                guard let item = store.item(withID: id), !item.isCompleted else { continue }
                title = item.title
            case let .independent(name, _):
                title = name
            }
            let entry = Entry(schedule: schedule, title: title)
            if interval.contains(minute) {
                active.append(entry)
            } else if interval.lowerBound <= nextStart {
                if interval.lowerBound < nextStart {
                    nextStart = interval.lowerBound
                    next.removeAll(keepingCapacity: true)
                }
                next.append(entry)
            }
        }
        func ordered(_ lhs: Entry, _ rhs: Entry) -> Bool {
            (lhs.schedule.startDay, lhs.schedule.startMinute, lhs.id.uuidString)
                < (rhs.schedule.startDay, rhs.schedule.startMinute, rhs.id.uuidString)
        }
        current = active.sorted(by: ordered)
        upcoming = next.sorted(by: ordered)
    }

    var shortTitle: String {
        guard let first = current.first else { return "" }
        let name = first.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let label = name.count > 12 ? String(name.prefix(12)) + "…" : name
        return current.count > 1 ? "\(label) +\(current.count - 1)" : label
    }

    @MainActor
    func remainingTodos(in store: TodoStore) -> [TodoItem] {
        let shown = Set((current + upcoming).compactMap(\.schedule.todoID))
        return store.planningItems(on: day, today: day).filter { !$0.isCompleted && !shown.contains($0.id) }
    }
}
