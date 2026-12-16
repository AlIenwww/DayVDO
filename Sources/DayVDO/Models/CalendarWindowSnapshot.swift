import Combine
import Foundation
import Observation

struct CalendarWindowSnapshot: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        var revision: UInt64
        var firstDay: LocalDay
        var lastDay: LocalDay
        var timeZoneIdentifier: String
        var firstWeekday: Int
        var visibility: TodoFilterContext

        func matchesContent(of other: Key) -> Bool {
            revision == other.revision && timeZoneIdentifier == other.timeZoneIdentifier
                && firstWeekday == other.firstWeekday && visibility == other.visibility
        }

        func covers(_ other: Key) -> Bool {
            matchesContent(of: other) && firstDay <= other.firstDay && lastDay >= other.lastDay
        }
    }

    struct Item: Identifiable, Equatable, Sendable {
        var id: UUID
        var startDay: LocalDay
        var dueDay: LocalDay
        var title: String
        var status: TodoItem.Status
        var hasProject: Bool
        var tagColor: TagColor?
        var selection: TodoDates?
        var workedDays: [LocalDay] = []
        var dates: TodoDates { selection ?? TodoDates(start: startDay, end: dueDay) }

        var isCompleted: Bool { status == .completed }
    }

    var key: Key
    var rangedItems: [Item]
    var itemsByDay: [LocalDay: [Item]]
    var itemsByWeek: [LocalDay: [Item]] = [:]
    var dateLayoutsByWeek: [LocalDay: CalendarDateLayout] = [:]

    func items(on day: LocalDay) -> [Item] {
        itemsByDay[day] ?? []
    }

    func items(inWeek week: LocalDay) -> [Item] {
        itemsByWeek[week] ?? []
    }

    static func build(
        key: Key,
        items: [TodoItem],
        tags: [TaskTag]
    ) -> CalendarWindowSnapshot {
        let colorsByTag = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0.color) })
        let sortedItems = items
            .filter {
                guard key.visibility.includes($0),
                      let start = $0.startDay, let end = $0.dueDay, start <= end else { return false }
                return $0.dates.overlaps(key.firstDay...key.lastDay)
            }
            .sorted(by: areInIncreasingOrder)
        // Resolve the bounded window's dates and week boundaries once. Long
        // and overlapping tasks then reuse them without repeating calendar work.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: key.timeZoneIdentifier) ?? .autoupdatingCurrent
        calendar.firstWeekday = key.firstWeekday
        let firstDate = key.firstDay.date(timeZone: calendar.timeZone)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: firstDate)?.start ?? firstDate
        var week = LocalDay(weekStart, timeZone: calendar.timeZone)
        var weekEnd = week.adding(days: 6)
        var days: [LocalDay] = []
        var dayIndices: [LocalDay: Int] = [:]
        var weekIndices: [Int] = []
        var weekStarts = [week]
        var day = key.firstDay
        while day <= key.lastDay && !Task.isCancelled {
            if day > weekEnd {
                week = week.adding(days: 7)
                weekEnd = week.adding(days: 6)
                weekStarts.append(week)
            }
            dayIndices[day] = days.count
            days.append(day)
            weekIndices.append(weekStarts.count - 1)
            day = day.adding(days: 1)
        }

        var result: [LocalDay: [Item]] = [:]
        var weeks: [LocalDay: [Item]] = [:]
        var ranged: [Item] = []
        ranged.reserveCapacity(sortedItems.count)
        for item in sortedItems {
            if Task.isCancelled { break }
            guard let itemStart = item.startDay, let itemEnd = item.dueDay else { continue }
            let dates = item.dates
            let summary = Item(
                id: item.id, startDay: itemStart, dueDay: itemEnd,
                title: item.title, status: item.status,
                hasProject: item.projectID != nil,
                tagColor: item.tagID.flatMap { colorsByTag[$0] },
                selection: dates, workedDays: item.workedDays
            )
            ranged.append(summary)
            var previousWeek: Int?
            for run in dates.runs where run.overlaps(key.firstDay...key.lastDay) {
                guard let first = dayIndices[max(run.lowerBound, key.firstDay)],
                      let last = dayIndices[min(run.upperBound, key.lastDay)] else { continue }
                for index in first...last {
                    result[days[index], default: []].append(summary)
                }
                for index in weekIndices[first]...weekIndices[last] where previousWeek != index {
                    weeks[weekStarts[index], default: []].append(summary)
                    previousWeek = index
                }
            }
        }
        // Distinguish a known empty week from an unavailable layout. A
        // scrolling row must not rescan the whole library for an empty week.
        let dateLayouts = Dictionary(uniqueKeysWithValues: weekStarts.map { week in
            (week, CalendarDateLayout(segments: CalendarDatePolicy.segments(weeks[week] ?? [], week: week)))
        })
        return CalendarWindowSnapshot(key: key, rangedItems: ranged,
                                      itemsByDay: result, itemsByWeek: weeks,
                                      dateLayoutsByWeek: dateLayouts)
    }

    static func areInIncreasingOrder(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
        if lhs.priority != rhs.priority { return lhs.priority.rawValue > rhs.priority.rawValue }
        if lhs.urgency != rhs.urgency { return lhs.urgency.rawValue > rhs.urgency.rawValue }
        switch (lhs.dueDay, rhs.dueDay) {
        case let (left?, right?) where left != right: return left < right
        case (_?, nil): return true
        case (nil, _?): return false
        default:
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

struct CalendarWindowRequest: Sendable {
    var key: CalendarWindowSnapshot.Key
    var items: [TodoItem]
    var tags: [TaskTag]
}

@MainActor
final class CalendarWindowCache: ObservableObject {
    @Published private(set) var snapshot: CalendarWindowSnapshot?

    private var requestedKey: CalendarWindowSnapshot.Key?
    private var buildTask: Task<Void, Never>?
    private var workerTask: Task<CalendarWindowSnapshot, Never>?
    private struct Waiter {
        let key: CalendarWindowSnapshot.Key
        let continuation: CheckedContinuation<Bool, Never>
        let timeout: Task<Void, Never>
    }
    private var waiters: [UUID: Waiter] = [:]

    func hasSnapshot(covering key: CalendarWindowSnapshot.Key) -> Bool {
        snapshot?.key.covers(key) == true
    }

    func snapshotForDisplay(matching key: CalendarWindowSnapshot.Key) -> CalendarWindowSnapshot? {
        guard var result = snapshot,
              result.key.timeZoneIdentifier == key.timeZoneIdentifier,
              result.key.firstWeekday == key.firstWeekday else { return nil }
        // Keep task identities on screen while the replacement builds. Rows
        // resolve current tasks and filters; stale layouts would bypass that.
        if !result.key.matchesContent(of: key) {
            result.dateLayoutsByWeek = [:]
        }
        return result
    }

    func prepare(_ request: CalendarWindowRequest, priority: TaskPriority = .utility) {
        if hasSnapshot(covering: request.key) {
            if buildTask != nil, requestedKey?.covers(request.key) != true {
                buildTask?.cancel()
                workerTask?.cancel()
                buildTask = nil
                workerTask = nil
            }
            return
        }
        if buildTask != nil, requestedKey?.covers(request.key) == true { return }
        requestedKey = request.key
        buildTask?.cancel()
        workerTask?.cancel()
        let worker = Task.detached(priority: priority) {
            CalendarWindowSnapshot.build(key: request.key, items: request.items, tags: request.tags)
        }
        workerTask = worker
        buildTask = Task(priority: priority) { [weak self] in
            let result = await worker.value
            guard !Task.isCancelled,
                  !worker.isCancelled,
                  let self,
                  self.requestedKey == request.key else { return }
            self.snapshot = result
            self.buildTask = nil
            self.workerTask = nil
            for (id, waiter) in self.waiters where result.key.covers(waiter.key) {
                self.finishWaiting(id, ready: true)
            }
        }
    }

    func waitForSnapshot(covering key: CalendarWindowSnapshot.Key,
                         until deadline: ContinuousClock.Instant) async -> Bool {
        if hasSnapshot(covering: key) { return true }
        guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                let timeout = Task { [weak self] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) }
                    catch { return }
                    self?.finishWaiting(id, ready: false)
                }
                waiters[id] = Waiter(key: key, continuation: continuation, timeout: timeout)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishWaiting(id, ready: false) }
        }
    }

    private func finishWaiting(_ id: UUID, ready: Bool) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timeout.cancel()
        waiter.continuation.resume(returning: ready)
    }

    func cancel() {
        buildTask?.cancel()
        workerTask?.cancel()
        buildTask = nil
        workerTask = nil
        requestedKey = nil
        for id in Array(waiters.keys) { finishWaiting(id, ready: false) }
    }
}

struct CalendarEntryPreparation: Sendable {
    let cache: CalendarWindowCache
    let key: CalendarWindowSnapshot.Key

    @MainActor func wait(until deadline: ContinuousClock.Instant) async -> Bool {
        await cache.waitForSnapshot(covering: key, until: deadline)
    }
}

@MainActor
final class CalendarTimelineSession: ObservableObject {
    var topWeek: LocalDay?
}

/// Changes are observed where the calendar reads them, rather than invalidating
/// the entire navigation split view on every vertical scroll or zoom step.
@MainActor
@Observable
final class CalendarWeekViewportPosition {
    var hourHeight: CGFloat
    var scrollMinute: CGFloat?
    // The fixed axis and each week live in separate hosting views. Deliver
    // one scroll command to all of them in the same transaction as the scale.
    let zoom = CalendarWeekZoom()

    init(hourHeight: CGFloat = 90, scrollMinute: CGFloat? = nil) {
        self.hourHeight = hourHeight
        self.scrollMinute = scrollMinute
    }
}

/// While a zoom is driving the panes, scroll callbacks from an earlier
/// layout must not feed the previous offset back into the next frame.
@MainActor
@Observable
final class CalendarWeekZoom {
    var isActive = false
    let offsets = PassthroughSubject<CGFloat, Never>()
}

/// Date-card scrolling is local to the week page and does not invalidate its time grid.
@MainActor
@Observable
final class CalendarWeekTodoPosition {
    var offset: CGFloat = 0
}
