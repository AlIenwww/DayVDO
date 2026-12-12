import Foundation

enum CalendarDisplayMode: String { case month, week }

enum CalendarDateDragMode { case create, move, start, end }

enum CalendarDatePolicy {
    static func range(start: LocalDay, end: LocalDay, anchor: LocalDay,
                      target: LocalDay, mode: CalendarDateDragMode) -> ClosedRange<LocalDay> {
        switch mode {
        case .create: min(anchor, target)...max(anchor, target)
        case .move: start.adding(days: anchor.distance(to: target))...end.adding(days: anchor.distance(to: target))
        case .start: min(target, end)...end
        case .end: start...max(start, target)
        }
    }

    struct Segment: Identifiable, Equatable, Sendable {
        var item: CalendarWindowSnapshot.Item
        var firstColumn: Int
        var lastColumn: Int
        var lane: Int
        var startsHere: Bool
        var endsHere: Bool
        var id: UUID { item.id }
        var fragment = 0

        struct DisplayID: Hashable {
            let item: UUID
            let fragment: Int
        }
        var displayID: DisplayID { DisplayID(item: id, fragment: fragment) }
    }

    /// Existing tasks keep their normal lane during a drag. Only new drafts and
    /// previews hidden by overflow need a reserved visible lane.
    static func previewSegments(_ items: [CalendarWindowSnapshot.Item], draft: CalendarWindowSnapshot.Item?,
                                previewID: UUID?, week: LocalDay, maxLanes: Int = .max) -> [Segment] {
        let values = items + (draft.map { [$0] } ?? [])
        let regular = segments(values, week: week)
        guard let previewID,
              draft?.id == previewID || regular.contains(where: { $0.id == previewID && $0.lane >= maxLanes })
        else { return regular }
        let ordered = values.filter { $0.id == previewID } + values.filter { $0.id != previewID }
        return segments(ordered, week: week)
    }

    /// Input order is stable across a snapshot. Each interval occupies its first free lane.
    static func segments(_ items: [CalendarWindowSnapshot.Item], week: LocalDay) -> [Segment] {
        var occupied: [UInt8] = []
        let weekEnd = week.adding(days: 6)
        return items.compactMap { item in
            guard item.startDay <= weekEnd, item.dueDay >= week else { return nil }
            let first = item.startDay <= week ? 0 : week.distance(to: item.startDay)
            let last = item.dueDay >= weekEnd ? 6 : week.distance(to: item.dueDay)
            let columns = UInt8(((1 << (last - first + 1)) - 1) << first)
            let lane = occupied.firstIndex { $0 & columns == 0 } ?? occupied.count
            if lane == occupied.count { occupied.append(columns) }
            else { occupied[lane] |= columns }
            return Segment(item: item, firstColumn: first, lastColumn: last, lane: lane,
                           startsHere: item.startDay >= week, endsHere: item.dueDay <= weekEnd)
        }
    }
}

struct CalendarDateLayout: Equatable, Sendable {
    let segments: [CalendarDatePolicy.Segment]
    let lanes: [[CalendarDatePolicy.Segment]]

    init(segments: [CalendarDatePolicy.Segment]) {
        self.segments = segments
        var lanes = Array(repeating: [CalendarDatePolicy.Segment](),
                          count: max(1, (segments.map(\.lane).max() ?? 0) + 1))
        for segment in segments { lanes[segment.lane].append(segment) }
        self.lanes = lanes
    }

    /// Keep continuous bars in their original lanes. Overflow is local to each
    /// date, so a crowded day must not hide the rest of a multi-day task.
    func presentation(capacity: Int, draftID: UUID?) -> (visible: [CalendarDatePolicy.Segment], hidden: [Int]) {
        var hidden = Array(repeating: 0, count: 7)
        guard lanes.count > capacity else { return (segments, hidden) }

        var visible = segments.filter { $0.lane < capacity }
        var available = Array(repeating: Set(0..<capacity), count: 7)
        for segment in visible {
            for column in segment.firstColumn...segment.lastColumn {
                available[column].remove(segment.lane)
            }
        }
        for segment in segments where segment.lane >= capacity {
            var column = segment.firstColumn
            var fragment = 0
            while column <= segment.lastColumn {
                // Prefer a lane that stays free for the longest continuous run.
                var candidates = available[column]
                var end = column
                while end < segment.lastColumn && !candidates.isDisjoint(with: available[end + 1]) {
                    end += 1
                    candidates.formIntersection(available[end])
                }
                guard let lane = candidates.min() else {
                    if segment.id != draftID { hidden[column] += 1 }
                    column += 1
                    continue
                }
                var part = segment
                part.lane = lane
                part.fragment = fragment
                part.firstColumn = column
                part.lastColumn = end
                for day in column...end { available[day].remove(lane) }
                part.startsHere = segment.startsHere && part.firstColumn == segment.firstColumn
                part.endsHere = segment.endsHere && part.lastColumn == segment.lastColumn
                visible.append(part)
                column = end + 1
                fragment += 1
            }
        }
        return (visible, hidden)
    }
}

enum CalendarDateLaneWindow {
    /// Keep neighboring rows ready while the native scroll view moves between updates.
    static func range(offset: CGFloat, height: CGFloat) -> Range<Int> {
        let first = max(0, Int(floor((offset - 4) / CalendarTodoBar.laneHeight)) - 3)
        let last = max(first + 1, Int(ceil((offset + height - 4) / CalendarTodoBar.laneHeight)) + 3)
        return first..<last
    }
}

enum WeekSchedulePolicy {
    enum Mode { case move, start, end }

    static func adjusted(_ schedule: DaySchedule, mode: Mode, dayDelta: Int,
                         minuteDelta: Double) -> DaySchedule {
        var value = schedule
        switch mode {
        case .move:
            value.startDay = schedule.startDay.adding(days: dayDelta)
            if abs(minuteDelta) > 0.001 {
                value.startMinute = DayPlanningPolicy.snapped(Double(schedule.startMinute) + minuteDelta,
                                                             within: 0...1439) ?? schedule.startMinute
            }
        case .start:
            let absolute = dayDelta * 1440 + DayPlanningPolicy.snapped(Double(schedule.startMinute) + minuteDelta)
            guard let newStart = DayPlanningPolicy.snapped(Double(absolute),
                within: (schedule.endMinute - 1440)...(schedule.endMinute - 1)) else { return schedule }
            let dayOffset = Int(floor(Double(newStart) / 1440))
            value.startDay = schedule.startDay.adding(days: dayOffset)
            value.startMinute = newStart - dayOffset * 1440
            value.durationMinutes = schedule.endMinute - newStart
        case .end:
            let absolute = dayDelta * 1440 + DayPlanningPolicy.snapped(Double(schedule.endMinute) + minuteDelta)
            guard let newEnd = DayPlanningPolicy.snapped(Double(absolute),
                within: (schedule.startMinute + 1)...(schedule.startMinute + 1440)) else { return schedule }
            value.durationMinutes = newEnd - schedule.startMinute
        }
        return value
    }
}
