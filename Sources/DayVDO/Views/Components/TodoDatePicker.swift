import SwiftUI

extension TodoDates {
    @MainActor func summary(compact: Bool = true) -> String {
        guard let first else { return L10n.string("无日期") }
        let abbreviate = compact && runs.count > 2
        let sameYear = first.year == last?.year
        let labels = runs.prefix(abbreviate ? 1 : runs.count).enumerated().map { index, run in
            let start = run.lowerBound
            let end = run.upperBound
            let showYear = index == 0 || !sameYear
            if start == end {
                return showYear
                    ? start.date().formatted(.dateTime.year().month(.abbreviated).day().locale(L10n.locale))
                    : start.date().formatted(.dateTime.month(.abbreviated).day().locale(L10n.locale))
            }
            let format = Date.IntervalFormatStyle().month(.abbreviated).day().locale(L10n.locale)
            return (start.date()..<end.date()).formatted(showYear ? format.year() : format)
        }
        let text = labels.joined(separator: ["zh", "ja"].contains(L10n.languageCode) ? "、" : ", ")
        return abbreviate ? text + "… · " + L10n.format("共 %lld 天", count) : text
    }
}

struct TodoDatePicker: View {
    @Binding var input: TaskDateInput
    @Binding var presented: Bool
    let startsOnMonday: Bool
    @State private var month: LocalDay
    @State private var preview: TodoDates?
    private let width: CGFloat = 36
    private let height: CGFloat = 32

    init(input: Binding<TaskDateInput>, presented: Binding<Bool>, startsOnMonday: Bool) {
        _input = input
        _presented = presented
        self.startsOnMonday = startsOnMonday
        let day = input.wrappedValue.selection.first ?? LocalDay(.now)
        _month = State(initialValue: LocalDay(year: day.year, month: day.month, day: 1))
    }

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = L10n.locale
        value.firstWeekday = startsOnMonday ? 2 : 1
        return value
    }

    private var firstCell: LocalDay {
        let offset = (calendar.component(.weekday, from: month.date()) - calendar.firstWeekday + 7) % 7
        return month.adding(days: -offset)
    }

    private func step(_ delta: Int) {
        if let value = calendar.date(byAdding: .month, value: delta, to: month.date()) {
            month = LocalDay(value)
        }
    }

    var body: some View {
        let first = firstCell
        let days = (0..<42).map(first.adding(days:))
        let today = LocalDay(.now)
        let shown = preview ?? input.selection
        VStack(spacing: 8) {
            HStack {
                Text(month.date().formatted(.dateTime.year().month(.wide).locale(L10n.locale)))
                    .font(.headline)
                Spacer()
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel(L10n.string("上个月"))
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel(L10n.string("下个月"))
            }
            .buttonStyle(.borderless)
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                        .font(.caption).foregroundStyle(.secondary).frame(width: width)
                }
            }
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            let day = days[row * 7 + column]
                            cell(day, selected: shown.contains(day), today: day == today)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .overlay {
                DateGridInput { origin, point, finished in
                    let anchor = cellDay(origin, days)
                    let day = cellDay(point, days)
                    let base = input.provisional ? TodoDates() : input.selection
                    let range = min(anchor, day)...max(anchor, day)
                    let selected = !base.contains(anchor) || (!base.isMultiple && anchor != day)
                    let updated = base.setting(range, selected: selected)
                    if finished {
                        input.choose(updated)
                        preview = nil
                    } else {
                        preview = updated
                    }
                }
                .accessibilityHidden(true)
            }
            Divider()
            HStack {
                Button(L10n.string("清除全部")) { input.choose(TodoDates()) }
                    .buttonStyle(.borderless)
                Spacer()
                Text(shown.count == 1 ? L10n.string("共 1 天") : L10n.format("共 %lld 天", shown.count))
                    .font(.caption).foregroundStyle(.secondary)
                Button(L10n.string("完成")) { presented = false }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: width * 7)
        .padding(14)
        .editorEscapeDismissal { presented = false }
    }

    private func cellDay(_ point: CGPoint, _ days: [LocalDay]) -> LocalDay {
        days[min(5, max(0, Int(point.y / height))) * 7 + min(6, max(0, Int(point.x / width)))]
    }

    private func cell(_ day: LocalDay, selected: Bool, today: Bool) -> some View {
        return Text(String(day.day))
            .fontWeight(today || selected ? .semibold : .regular)
            .foregroundStyle(selected ? Color.white : today ? Color.accentColor :
                                day.month == month.month ? Color.primary : Color.secondary)
            .frame(width: width, height: height)
            .background { Circle().fill(selected ? Color.accentColor : .clear).padding(2) }
            .accessibilityLabel(day.date().formatted(.dateTime.year().month().day().locale(L10n.locale)))
            .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            .accessibilityAction {
                let base = input.provisional ? TodoDates() : input.selection
                input.choose(base.setting(day...day, selected: !base.contains(day)))
            }
    }
}

/// The same responder owns the press through release, including when the
/// pointer crosses cells or leaves the grid while the selection redraws.
private struct DateGridInput: NSViewRepresentable {
    let update: (CGPoint, CGPoint, Bool) -> Void

    func makeNSView(context: Context) -> MouseView { MouseView() }
    func updateNSView(_ view: MouseView, context: Context) { view.update = update }

    final class MouseView: NSView {
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        var update: ((CGPoint, CGPoint, Bool) -> Void)?
        private var origin: CGPoint?

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            origin = point
            update?(point, point, false)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin else { return }
            update?(origin, convert(event.locationInWindow, from: nil), false)
        }

        override func mouseUp(with event: NSEvent) {
            guard let origin else { return }
            self.origin = nil
            update?(origin, convert(event.locationInWindow, from: nil), true)
        }
    }
}
