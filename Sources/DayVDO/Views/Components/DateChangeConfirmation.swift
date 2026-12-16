import SwiftUI

private struct DateChangeConfirmationModifier: ViewModifier {
    @EnvironmentObject private var store: TodoStore
    @Binding var request: TodoStore.DateChangeConfirmation?
    var saved: (TodoItem) -> Void
    @State private var failed = false

    func body(content: Content) -> some View {
        content.alert(L10n.string("如何处理原时间安排？"), isPresented: Binding(
            get: { request != nil }, set: { if !$0 { request = nil } }
        ), presenting: request) { value in
            Button(L10n.string("保留为普通安排")) {
                resolve(value, action: .keepAsIndependent)
            }
            Button(L10n.string("删除安排"), role: .destructive) {
                resolve(value, action: .delete)
            }
            Button(L10n.string("取消"), role: .cancel) { request = nil }
        } message: { value in
            Text(L10n.format("原日期：%@\n新日期：%@\n需要处理 %lld 段安排。\n\n仅处理落在未选日期的安排。跨日安排只要有一部分落在未选日期，就会整段处理。",
                             range(value.original), range(value.candidate), value.affectedSchedules.count))
        }
        .allowAppTerminationDuringDialog()
        .alert(L10n.string("内容已变化，请重试。"), isPresented: $failed) {
            Button(L10n.string("完成"), role: .cancel) {}
        }
        .allowAppTerminationDuringDialog()
    }

    private func resolve(_ value: TodoStore.DateChangeConfirmation, action: TodoStore.DateChangeScheduleAction) {
        if store.confirmDateChange(value, scheduleAction: action) { saved(value.candidate) }
        else { failed = true }
        request = nil
    }

    private func range(_ item: TodoItem) -> String {
        item.dates.summary(compact: false)
    }
}

extension View {
    func dateChangeConfirmation(_ request: Binding<TodoStore.DateChangeConfirmation?>,
                                saved: @escaping (TodoItem) -> Void) -> some View {
        modifier(DateChangeConfirmationModifier(request: request, saved: saved))
    }
}
