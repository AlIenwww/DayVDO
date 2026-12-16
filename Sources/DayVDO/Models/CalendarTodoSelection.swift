import AppKit
import Combine

@MainActor
final class CalendarTodoSelection: ObservableObject {
    @Published var selectedID: UUID?
    @Published var draft: TodoItem?
    @Published var pendingDelete: TodoItem?
    @Published var day = LocalDay(.now)
    @Published var dateChange: TodoStore.DateChangeConfirmation?
    static let pasteboardType = NSPasteboard.PasteboardType("com.dayvdo.calendar.todo")

    func copy(_ store: TodoStore, to pasteboard: NSPasteboard = .general) {
        guard let item = store.item(withID: selectedID), let data = try? JSONEncoder().encode(item) else { return }
        pasteboard.clearContents()
        pasteboard.setData(data, forType: Self.pasteboardType)
        pasteboard.setString(item.title, forType: .string)
    }

    func paste(_ store: TodoStore, from pasteboard: NSPasteboard = .general) {
        guard store.canModify, let data = pasteboard.data(forType: Self.pasteboardType),
              let source = try? JSONDecoder().decode(TodoItem.self, from: data) else { return }
        let selected = store.item(withID: selectedID)
        let target = selected?.dates.contains(day) == true ? day : selected?.startDay ?? day
        let item = Self.duplicate(source, on: target)
        if store.upsert(item) { selectedID = item.id }
    }

    static func duplicate(_ source: TodoItem, on day: LocalDay) -> TodoItem {
        var copy = source
        copy.id = UUID(); copy.createdAt = .now; copy.projectSortOrder = nil
        copy.setManualStatus(.notStarted)
        if let start = source.startDay {
            copy.replaceDates(source.dates.shifted(by: start.distance(to: day)))
        } else {
            copy.replaceDates(TodoDates([day...day]))
        }
        return copy
    }

    func requestDelete(_ store: TodoStore, entireTask: Bool = false) {
        guard store.canModify, var item = store.item(withID: selectedID) else { return }
        if !entireTask, item.dates.isMultiple {
            guard item.dates.contains(day) else { return }
            item.replaceDates(item.dates.setting(day...day, selected: false))
            applyDates(item, store: store)
            return
        }
        if store.settings.confirmBeforeDeleting { pendingDelete = item }
        else { _ = store.delete(item); selectedID = nil }
    }

    func applyDates(_ candidate: TodoItem, store: TodoStore) {
        if let request = store.dateChangeConfirmation(for: candidate) {
            dateChange = request
        } else if store.upsert(candidate) {
            selectedID = nil
        }
    }
}
