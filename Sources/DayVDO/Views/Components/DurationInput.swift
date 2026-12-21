import SwiftUI

/// Report each edit to the owner of the draft, including an explicit clear.
struct DurationInput: View {
    var minutes: Int?
    var unit: EstimatedDurationUnit
    var zeroIsEmpty = false
    var onEdit: (EstimatedDurationUnit.Input.Value) -> Void
    @State private var input = EstimatedDurationUnit.Input()
    @State private var invalid = false
    private enum Field: Hashable { case hours, minutes }
    @FocusState private var focused: Field?

    var body: some View {
        HStack(spacing: 4) {
            if unit != .minutes {
                TextField("0", text: field(\.hours))
                    .frame(width: unit == .mixed ? 60 : 90)
                    .accessibilityLabel(L10n.string("小时"))
                    .focused($focused, equals: .hours)
                Text(L10n.string("小时"))
            }
            if unit != .hours {
                TextField("0", text: field(\.minutes))
                    .frame(width: unit == .mixed ? 60 : 90)
                    .accessibilityLabel(L10n.string("分钟"))
                    .focused($focused, equals: .minutes)
                Text(L10n.string("分钟"))
            }
            if minutes != nil || !input.hours.isEmpty || !input.minutes.isEmpty {
                Button {
                    reload(nil)
                    onEdit(.empty)
                } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .help(L10n.string("清除预计时长"))
            }
        }
        .textFieldStyle(.roundedBorder)
        .controlSize(.small)
        .onChange(of: focused) { _, value in
            if value == nil, !invalid { reload(parsed.applying(to: minutes)) }
        }
        .onAppear { reload(minutes) }
        .onChange(of: unit) { _, _ in reload(minutes) }
        .onChange(of: minutes) { _, value in if focused == nil { reload(value) } }
        .overlay(alignment: .bottom) {
            if invalid {
                Text(L10n.string("请输入有效时长"))
                    .font(.caption2).foregroundStyle(.red).offset(y: 15)
            }
        }
    }

    private var parsed: EstimatedDurationUnit.Input.Value {
        input.value(in: unit, locale: L10n.locale, zeroIsEmpty: zeroIsEmpty)
    }

    private func field(_ keyPath: WritableKeyPath<EstimatedDurationUnit.Input, String>) -> Binding<String> {
        Binding(get: { input[keyPath: keyPath] }, set: { value in
            guard input[keyPath: keyPath] != value else { return }
            input[keyPath: keyPath] = value
            let result = parsed
            invalid = result == .invalid
            onEdit(result)
        })
    }

    private func reload(_ minutes: Int?) {
        input = .init(minutes: minutes, unit: unit, locale: L10n.locale)
        if zeroIsEmpty, unit == .mixed {
            // Leave zero components as placeholders so deleting "30" from 0 h 30 min clears the estimate.
            if input.hours == "0" { input.hours = "" }
            if input.minutes == "0" { input.minutes = "" }
        }
        invalid = false
    }
}

@MainActor
enum SchedulePresentation {
    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }
    static func time(_ schedule: DaySchedule) -> String {
        let end = schedule.endMinute == 1440 ? "24:00" : clock(schedule.endMinute)
        let suffix = schedule.endMinute > 1440 ? " " + L10n.string("次日") : ""
        return "\(clock(schedule.startMinute))–\(end)\(suffix)"
    }
    static func title(_ schedule: DaySchedule, store: TodoStore) -> String {
        switch schedule.content {
        case .todo(let id): store.items.first { $0.id == id }?.title ?? ""
        case .independent(let title, _): title
        }
    }
    static func notes(_ schedule: DaySchedule, store: TodoStore) -> String {
        switch schedule.content {
        case .todo(let id): store.items.first { $0.id == id }?.notes ?? ""
        case .independent(_, let notes): notes
        }
    }
}
