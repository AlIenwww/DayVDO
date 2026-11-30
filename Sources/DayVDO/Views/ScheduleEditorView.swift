import SwiftUI

struct SchedulePopoverView: View {
    @EnvironmentObject private var store: TodoStore
    let schedule: DaySchedule
    let mode: SchedulePopoverRequest.Mode
    var editTodo: (TodoItem) -> Void
    var close: () -> Void

    var body: some View {
        Group {
            switch mode {
            case .todoEditor:
                if let todo = store.item(withID: schedule.todoID) {
                    TodoEditorView(item: todo, isEditing: true) { item in
                        guard store.item(withID: item.id) != nil else { return false }
                        return store.upsert(item)
                    }
                }
            case .editor:
                ScheduleEditorView(schedule: schedule, close: close) { todo in
                    close()
                    DispatchQueue.main.async { editTodo(todo) }
                }
            }
        }
    }
}

struct ScheduleEditorView: View {
    @Environment(\.practiceDay) private var practiceDay
    @Environment(\.lessonSession) private var guide
    @EnvironmentObject private var store: TodoStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DaySchedule
    @State private var title: String
    @State private var notes: String
    @State private var startMinute: Int
    @State private var endMinute: Int
    @State private var nextDay: Bool
    @State private var failed = false
    @State private var wasStored = false
    var close: (() -> Void)?
    var editTodo: (TodoItem) -> Void

    init(schedule: DaySchedule, close: (() -> Void)? = nil, editTodo: @escaping (TodoItem) -> Void) {
        _draft = State(initialValue: schedule)
        if case .independent(let title, let notes) = schedule.content {
            _title = State(initialValue: title); _notes = State(initialValue: notes)
        } else {
            _title = State(initialValue: ""); _notes = State(initialValue: "")
        }
        _startMinute = State(initialValue: schedule.startMinute)
        _endMinute = State(initialValue: schedule.endMinute % 1440)
        _nextDay = State(initialValue: schedule.endMinute >= 1440)
        self.close = close
        self.editTodo = editTodo
    }

    private var linkedTodo: TodoItem? { store.items.first { $0.id == draft.todoID } }
    private var candidate: DaySchedule? {
        var value = draft
        value.startMinute = startMinute
        value.durationMinutes = durationMinutes
        if draft.todoID == nil { value.content = .independent(title: title, notes: notes) }
        return value.isValid ? value : nil
    }

    private var durationMinutes: Int { endMinute + (nextDay ? 1440 : 0) - startMinute }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    if let todo = linkedTodo {
                        Text(todo.title).font(.title2.weight(.semibold))
                            .lineLimit(3)
                            .help(todo.title)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if !todo.notes.isEmpty {
                            Text(todo.notes).foregroundStyle(.secondary).lineLimit(4)
                        }
                        Button(L10n.string("编辑原待办")) {
                            finishEditing()
                            if let latest = store.item(withID: todo.id) { editTodo(latest) }
                        }
                        .buttonStyle(.link)
                    } else {
                        TextField(L10n.string("安排名称"), text: $title)
                            .font(.title2.weight(.semibold))
                            .textFieldStyle(.plain)
                        TextField(L10n.string("备注"), text: $notes, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(1...4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(spacing: 0) {
                    LabeledContent(L10n.string("开始日期")) {
                        DatePicker(L10n.string("开始日期"), selection: Binding(
                            get: { draft.startDay.date() }, set: { draft.startDay = LocalDay($0) }
                        ), displayedComponents: .date)
                        .disabled(practiceDay != nil && guide?.course != .dates && guide?.course != .calendar)
                        .datePickerStyle(.stepperField)
                        .labelsHidden()
                        .fixedSize()
                    }
                    Divider()
                    LabeledContent(L10n.string("开始时间")) {
                        ScheduleTimePicker(title: L10n.string("开始时间"), minute: $startMinute)
                    }
                    Divider()
                    LabeledContent(L10n.string("结束时间")) {
                        HStack(spacing: 6) {
                            Picker(L10n.string("结束日期"), selection: $nextDay) {
                                Text(L10n.string("当天")).tag(false)
                                Text(L10n.string("次日")).tag(true)
                            }
                            .labelsHidden()
                            .fixedSize()
                            ScheduleTimePicker(title: L10n.string("结束时间"), minute: $endMinute)
                        }
                    }
                }
                .labeledContentStyle(SettingsRowStyle())
                .padding(.horizontal, 12)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))

                if !(1...1440).contains(durationMinutes) || failed {
                    Text(L10n.string("请检查名称及起止时间。"))
                        .font(.callout).foregroundStyle(.red)
                }
            }
            .padding(16)

            Divider()
            HStack(spacing: 8) {
                Spacer()
                Button(L10n.string("取消"), role: .cancel, action: dismissEditor)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.string("保存"), action: saveAndClose)
                    .keyboardShortcut(.defaultAction)
                    .disabled(candidate == nil || !store.canModify)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .controlSize(.regular)
        .frame(width: L10n.prefersCompactControls ? 340 : 400)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { wasStored = store.schedule(withID: draft.id) != nil }
        .onSubmit(saveAndClose)
        .editorReturnSubmission(submit: saveAndClose)
        .onReceive(NotificationCenter.default.publisher(for: .scheduleEditorSubmit)) { notification in
            if notification.object as? UUID == draft.id { saveAndClose() }
        }
        .editorEscapeDismissal(cancel: dismissEditor)
    }

    private func finishEditing() {
        dismissEditor()
    }

    private func dismissEditor() {
        if let close { close() }
        else { dismiss() }
    }

    private func saveAndClose() {
        guard saveIfValid() else { failed = true; return }
        dismissEditor()
    }

    private func saveIfValid() -> Bool {
        guard let value = candidate, store.canModify else { return false }
        // Closing after deletion or Undo must not recreate a removed schedule.
        guard !wasStored || store.schedule(withID: value.id) != nil else { return false }
        return store.schedule(withID: value.id) == value || store.upsertSchedule(value)
    }
}
