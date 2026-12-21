import AppKit
import Combine
import SwiftUI

struct CalendarWeekFrames: PreferenceKey {
    static let defaultValue: [LocalDay: CGRect] = [:]
    static func reduce(value: inout [LocalDay: CGRect], nextValue: () -> [LocalDay: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

@MainActor
final class CalendarDateInteraction: ObservableObject {
    struct Drag {
        var item: TodoItem?
        var preview: TodoItem?
        var target: LocalDay
        var anchor: LocalDay
        var range: ClosedRange<LocalDay>
        var moveOffset: Int?
        var shiftsAll: Bool

        /// A moving card keeps the identity of its source even when it
        /// crosses a week or passes another date of the same task.
        func sourceDay(for id: UUID, on day: LocalDay) -> LocalDay {
            guard id == item?.id, let moveOffset else { return day }
            if shiftsAll { return day.adding(days: -moveOffset) }
            return day == target ? anchor : day
        }

        func affects(_ week: ClosedRange<LocalDay>) -> Bool {
            guard let item else { return range.overlaps(week) }
            return item.dates.overlaps(week) || preview?.dates.overlaps(week) == true
        }
    }
    @Published var drag: Drag?
    @Published var suppressed = false
    // Pointer geometry only updates the native responder. Publishing it as
    // view state makes every date row lay out again after its first layout.
    let hitRegionsChanged = PassthroughSubject<[CalendarDateHitRegion], Never>()
    var hitRegions: [CalendarDateHitRegion] = [] {
        didSet { if oldValue != hitRegions { hitRegionsChanged.send(hitRegions) } }
    }
    let draftID = UUID()
    var frames: [LocalDay: CGRect] = [:]
    var viewport: CGSize = .zero

    func day(at point: CGPoint) -> LocalDay? {
        guard CGRect(origin: .zero, size: viewport).contains(point),
              let (week, frame) = frames.first(where: { $0.value.contains(point) }), frame.width > 0 else { return nil }
        return week.adding(days: min(6, max(0, Int((point.x - frame.minX) / (frame.width / 7)))))
    }

    func update(origin: CGPoint, location: CGPoint, item: TodoItem?, mode: CalendarDateDragMode) {
        guard let anchor = drag?.anchor ?? day(at: origin), let target = day(at: location) else { return }
        update(anchor: anchor, target: target, item: item, mode: mode)
    }

    func update(anchor: LocalDay, target: LocalDay, item: TodoItem?, mode: CalendarDateDragMode,
                shift: Bool = false) {
        guard !suppressed, drag?.target != target else { return }
        let preview = item.map { CalendarDatePolicy.adjusted($0, anchor: anchor, target: target, mode: mode, shift: shift) }
        let range = (preview?.startDay ?? min(anchor, target))...(preview?.dueDay ?? max(anchor, target))
        let moving = mode == .move && item?.dates != preview?.dates
        drag = Drag(item: item, preview: preview, target: target, anchor: anchor, range: range,
                    moveOffset: moving ? anchor.distance(to: target) : nil, shiftsAll: shift)
    }

    func finish(at point: CGPoint, create: (LocalDay, LocalDay) -> Void, change: (TodoItem) -> Void) {
        finish(isValidTarget: day(at: point) != nil, create: create, change: change)
    }

    func finish(isValidTarget: Bool, create: (LocalDay, LocalDay) -> Void, change: (TodoItem) -> Void) {
        defer { drag = nil }
        guard !suppressed, isValidTarget, let drag else { return }
        if let item = drag.preview {
            guard item.dates != drag.item?.dates else { return }
            change(item)
        } else { create(drag.range.lowerBound, drag.range.upperBound) }
    }
    func cancel() { suppressed = true; drag = nil }
    func release() {
        if drag != nil { drag = nil }
        if suppressed { suppressed = false }
    }
}

struct CalendarDateWeekRow: View {
    static let dateHeaderHeight: CGFloat = 31
    private static let moreButtonHeight: CGFloat = 19

    @EnvironmentObject private var selection: CalendarTodoSelection
    @EnvironmentObject private var store: TodoStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var interaction: CalendarDateInteraction
    let week: LocalDay
    let selected: LocalDay
    let month: Int
    let items: [CalendarWindowSnapshot.Item]
    var visibility = TodoFilterContext(showCompleted: true)
    var showsDates = true
    var maxLanes: Int? = nil
    var preparedLayout: CalendarDateLayout? = nil
    var visibleLanes: Range<Int>? = nil
    var dragPositions: Namespace.ID? = nil
    var select: (LocalDay) -> Void
    var showMore: (LocalDay) -> Void
    var edit: (TodoItem) -> Void

    private var displayed: [CalendarWindowSnapshot.Item] {
        let weekEnd = week.adding(days: 6)
        // While a new snapshot builds, its predecessor has stale week membership
        // and ordering. Resolve the complete current week instead.
        var candidates = preparedLayout == nil ? store.items : items.compactMap { store.item(withID: $0.id) }
        if let id = interaction.drag?.item?.id, !candidates.contains(where: { $0.id == id }),
           let item = store.item(withID: id) {
            candidates.append(item)
        }
        return candidates.compactMap { candidate -> TodoItem? in
            var item = candidate
            if let preview = interaction.drag?.preview, preview.id == item.id { item = preview }
            guard item.dates.overlaps(week...weekEnd), visibility.includes(item) else { return nil }
            return item
        }.sorted(by: CalendarWindowSnapshot.areInIncreasingOrder).compactMap { item in
            guard let start = item.startDay, let end = item.dueDay else { return nil }
            return .init(id: item.id, startDay: start, dueDay: end,
                title: item.title, status: item.status, hasProject: item.projectID != nil,
                tagColor: store.tag(withID: item.tagID)?.color, selection: item.dates, workedDays: item.workedDays)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let header: CGFloat = showsDates ? Self.dateHeaderHeight : 4
            // The last card needs its own height, without the gap to another lane.
            let remaining = geometry.size.height - header - Self.moreButtonHeight - CalendarTodoBar.height
            let capacity = maxLanes ?? (1 + Int(max(0, remaining) / CalendarTodoBar.laneHeight))
            let days = (0..<7).map(week.adding(days:))
            let weekRange = week...days[6]
            let drag = interaction.drag
            let draft = self.draft.flatMap { $0.dates.overlaps(weekRange) ? $0 : nil }
            let previewID = drag.map { $0.item?.id ?? interaction.draftID } ?? draft?.id
            let needsPreview = drag?.affects(weekRange) == true || draft != nil
            let layout = (needsPreview ? nil : preparedLayout)
                ?? CalendarDateLayout(segments: CalendarDatePolicy.previewSegments(
                    displayed, draft: draft, previewID: previewID, week: week, maxLanes: capacity))
            let (bars, hiddenCounts) = layout.presentation(capacity: capacity, draftID: draft?.id,
                visibleLanes: selection.selectedID == nil && previewID == nil ? visibleLanes : nil)
            let columnWidth = geometry.size.width / 7
            let visible = bars.filter {
                (visibleLanes?.contains($0.lane) ?? true) || $0.id == selection.selectedID || $0.id == previewID
            }.flatMap(\.dailyCards).map { segment in
                let day = days[segment.firstColumn]
                let source = drag?.sourceDay(for: segment.id, on: day) ?? day
                return CalendarDayCard(segment: segment, day: day, source: source,
                                       frame: barFrame(segment, columnWidth: columnWidth, header: header))
            }
            let dragAnimation = store.settings.calendarDragAnimation(reduceMotion: reduceMotion)
            let statusAnimation = store.settings.calendarTaskStatusAnimation(reduceMotion: reduceMotion)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        dayBackground(days[column], column: column,
                            hidden: hiddenCounts[column])
                    }
                }
                ZStack(alignment: .topLeading) {
                    ForEach(visible) { card in
                        let segment = card.segment
                        let moving = segment.id == previewID && (drag?.moveOffset == nil || card.source != card.day)
                        CalendarDateTaskBar(segment: segment, day: card.day,
                            selected: selection.selectedID == segment.id && selection.day == card.source,
                            isDraft: segment.id == draft?.id,
                            statusAnimation: statusAnimation, edit: edit)
                            .equatable()
                            .modifier(CalendarDateDragPosition(id: card.id,
                                namespace: dragAnimation != nil && selection.selectedID == segment.id
                                    ? dragPositions : nil))
                            .frame(width: card.frame.width, height: CalendarTodoBar.height)
                            .shadow(color: .black.opacity(dragAnimation != nil && moving
                                && interaction.drag != nil ? 0.18 : 0), radius: 2, y: 1)
                            .offset(x: card.frame.minX, y: card.frame.minY)
                            .zIndex(moving ? 1 : 0)
                            .transition(draft == nil ? .identity : .opacity)
                    }
                }
                .animation(dragAnimation, value: interaction.drag?.target)
            }
            .background {
                CalendarRowGeometry(week: week, regions: visible.compactMap { card in
                    let segment = card.segment
                    guard segment.id != draft?.id else { return nil }
                    return CalendarDateHitRegion(frame: card.frame,
                        target: .item(segment.id, startsHere: segment.startsHere, endsHere: segment.endsHere),
                        joinsPrevious: segment.joinsPrevious)
                } + (0..<7).compactMap { column in
                    guard hiddenCounts[column] > 0 else { return nil }
                    return CalendarDateHitRegion(frame: CGRect(x: CGFloat(column) * columnWidth,
                        y: geometry.size.height - Self.moreButtonHeight, width: columnWidth,
                        height: Self.moreButtonHeight), target: .more(days[column]))
                })
            }
        }
    }

    private var draft: CalendarWindowSnapshot.Item? {
        if let drag = interaction.drag, drag.item == nil {
            return .init(id: interaction.draftID, startDay: drag.range.lowerBound, dueDay: drag.range.upperBound,
                         title: L10n.string("新建待办"), status: .notStarted, hasProject: false, tagColor: nil)
        }
        guard let pending = selection.draft, let start = pending.startDay, let end = pending.dueDay else { return nil }
        return .init(id: pending.id, startDay: start, dueDay: end,
                     title: pending.title.isEmpty ? L10n.string("新建待办") : pending.title,
                     status: .notStarted, hasProject: pending.projectID != nil, tagColor: nil)
    }

    private func barFrame(_ segment: CalendarDatePolicy.Segment, columnWidth: CGFloat, header: CGFloat) -> CGRect {
        let leading = segment.joinsPrevious ? 0 : CalendarTodoBar.inset
        let trailing = segment.joinsNext ? 0 : CalendarTodoBar.inset
        return CGRect(x: CGFloat(segment.firstColumn) * columnWidth + leading,
                      y: header + CGFloat(segment.lane) * CalendarTodoBar.laneHeight,
                      width: max(1, columnWidth - leading - trailing),
                      height: CalendarTodoBar.height)
    }

    private func dayBackground(_ day: LocalDay, column: Int, hidden: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDates {
                Text("\(day.day)").font(.caption.weight(day == selected ? .semibold : .regular))
                    .foregroundStyle(day == selected ? Color.white : (day == LocalDay(.now) ? .accentColor : .primary))
                    .frame(width: 23, height: 23)
                    .background(day == selected ? Color.accentColor : .clear, in: Circle())
                    .padding(.leading, 6).padding(.top, 4)
            }
            Spacer(minLength: 0)
            if hidden > 0 {
                Button(L10n.format("另有 %lld 项", hidden)) { showMore(day) }
                    .buttonStyle(.plain).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.horizontal, 6).padding(.bottom, 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(day == selected ? Color.accentColor.opacity(0.045) : .clear)
        .overlay(alignment: .trailing) { Rectangle().fill(Color.secondary.opacity(0.18)).frame(width: 0.5) }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 0.5) }
        .contentShape(Rectangle())
        .onTapGesture { select(day) }
        .opacity(!showsDates || day.month == month ? 1 : 0.55)
        .focusable().focusEffectDisabled()
        .onKeyPress(.return) { select(day); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityAction { select(day) }
        .accessibilityLabel(day.date().formatted(.dateTime.year().month().day().locale(L10n.locale)))
    }

}

/// Only geometry depends on the scroll origin. Scrolling within a lane
/// should not rebuild the daily cards or run their layout policy.
private struct CalendarRowGeometry: View {
    let week: LocalDay
    let regions: [CalendarDateHitRegion]

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named("calendarDateViewport"))
            Color.clear
                .preference(key: CalendarWeekFrames.self, value: [week: frame])
                .preference(key: CalendarDateHitRegions.self, value: [week: regions.map { $0.offset(by: frame.origin) }])
        }
        .allowsHitTesting(false)
    }
}

private struct CalendarDayCard: Identifiable {
    struct ID: Hashable {
        let task: UUID
        let source: LocalDay?
    }
    let segment: CalendarDatePolicy.Segment
    let day: LocalDay
    let source: LocalDay
    let frame: CGRect
    // A single-day task stays mounted through mouse-up as well as preview.
    var id: ID { ID(task: segment.id, source: segment.item.startDay == segment.item.dueDay ? nil : source) }
}

private struct CalendarDateDragPosition: ViewModifier {
    let id: CalendarDayCard.ID
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: id, in: namespace, properties: .position)
        } else {
            content
        }
    }
}

/// Pointer regions follow the scroll origin, while each card only changes with
/// its content, selection or draft state. Keep its keyboard and accessibility
/// tree intact while the surrounding geometry moves.
private struct CalendarDateTaskBar: View, Equatable {
    @EnvironmentObject private var store: TodoStore
    let segment: CalendarDatePolicy.Segment
    let day: LocalDay
    let selected: Bool
    let isDraft: Bool
    let statusAnimation: Animation?
    var edit: (TodoItem) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.segment == rhs.segment && lhs.day == rhs.day && lhs.selected == rhs.selected && lhs.isDraft == rhs.isDraft
            && lhs.statusAnimation == rhs.statusAnimation
    }

    var body: some View {
        CalendarTodoBar(item: segment.item, day: day, joinsPrevious: segment.joinsPrevious,
                        joinsNext: segment.joinsNext, statusAnimation: statusAnimation)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 3).stroke(Color.accentColor, lineWidth: 1.5)
                }
            }
            .focusable(!isDraft).focusEffectDisabled()
            .onKeyPress(.return) {
                if let latest = store.item(withID: segment.id) { edit(latest) }
                return .handled
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(segment.item.title)
            .accessibilityValue(segment.item.progress.description(on: day))
            .accessibilityHidden(isDraft)
            .accessibilityAction { if let latest = store.item(withID: segment.id) { edit(latest) } }
            .accessibilityAction(named: segment.item.progress.action(on: day)) {
                if let latest = store.item(withID: segment.id) { store.toggle(latest, on: day) }
            }
    }
}
