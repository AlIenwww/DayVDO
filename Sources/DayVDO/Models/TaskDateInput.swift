import Foundation

/// The paused selection stays local to the editor. Turning dates off only
/// discards the saved dates and their records when the user saves the task.
struct TaskDateInput: Equatable {
    private(set) var hasDate: Bool
    private(set) var selection: TodoDates
    private(set) var provisional = false

    init(item: TodoItem) {
        selection = item.dates
        hasDate = selection.first != nil
    }

    mutating func setHasDate(_ enabled: Bool, defaultDay: LocalDay) {
        hasDate = enabled
        if enabled && selection.first == nil {
            selection = TodoDates([defaultDay...defaultDay])
            provisional = true
        }
    }

    mutating func choose(_ dates: TodoDates) {
        selection = dates
        hasDate = dates.first != nil
        provisional = false
    }

    func applying(to item: TodoItem) -> TodoItem {
        var copy = item
        copy.replaceDates(hasDate ? selection : TodoDates())
        return copy
    }
}
