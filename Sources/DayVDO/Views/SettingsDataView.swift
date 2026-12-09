import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsDataView: View {
    @EnvironmentObject private var store: TodoStore
    @State private var backup: ResolvedTodoSnapshot?
    @State private var isConfirmingRestore = false
    @State private var isWorking = false
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string("备份包括待办、项目、标签、时间块和设置。"))
                .foregroundStyle(.secondary)
            HStack {
                Button(L10n.string("导出备份…"), action: exportBackup)
                    .disabled(!store.canExportBackup)
                Button(L10n.string("从备份恢复…"), action: selectBackup)
                    .disabled(!store.canUseManualBackup)
                if isWorking { ProgressView().controlSize(.small) }
            }
            .disabled(isWorking)
        }
        .alert(L10n.string("替换当前数据？"), isPresented: $isConfirmingRestore, presenting: backup) { backup in
            Button(L10n.string("取消"), role: .cancel) { self.backup = nil }
            Button(L10n.string("恢复备份"), role: .destructive) { restore(backup) }
        } message: { backup in
            Text(Self.restoreMessage(for: backup))
        }
        .alert(L10n.string("备份与恢复"), isPresented: Binding(
            get: { notice != nil }, set: { if !$0 { notice = nil } }
        )) {
            Button(L10n.string("好")) { notice = nil }
        } message: {
            Text(notice ?? "")
        }
        .allowAppTerminationDuringDialog()
    }

    static func restoreMessage(for backup: ResolvedTodoSnapshot) -> String {
        let snapshot = backup.snapshot
        var lines = [L10n.format("将恢复 %lld 项待办、%lld 个项目、%lld 个标签和 %lld 个时间块。恢复前会备份当前可读数据。",
                                 Int64(snapshot.items.count), Int64(snapshot.projects.count),
                                 Int64(snapshot.tags.count), Int64(snapshot.schedules.count))]
        if backup.skippedSchedules > 0 {
            lines.append(L10n.format("将跳过 %lld 个找不到关联待办的时间块。", Int64(backup.skippedSchedules)))
        }
        if backup.clearedLinks > 0 {
            lines.append(L10n.format("将移除 %lld 处失效的项目或标签关联。", Int64(backup.clearedLinks)))
        }
        return lines.joined(separator: "\n")
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let day = LocalDay(.now)
        panel.nameFieldStringValue = String(format: "DayVDO-%04d-%02d-%02d.json", day.year, day.month, day.day)

        present(panel) { url in
            Task {
                isWorking = true
                defer { isWorking = false }
                do {
                    try await store.exportBackup(to: url)
                    notice = L10n.string("备份已导出。")
                } catch {
                    notice = L10n.format("无法导出备份：%@", error.localizedDescription)
                }
            }
        }
    }

    private func selectBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]

        present(panel) { url in
            Task {
                isWorking = true
                defer { isWorking = false }
                do {
                    backup = try await Task.detached(priority: .userInitiated) {
                        try ResolvedTodoSnapshot(TodoPersistence.readManualBackup(from: url))
                    }.value
                    isConfirmingRestore = true
                } catch {
                    notice = L10n.format("无法读取备份：%@", error.localizedDescription)
                }
            }
        }
    }

    private func present(_ panel: NSSavePanel, onSelection: @escaping (URL) -> Void) {
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { onSelection(url) }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private func restore(_ backup: ResolvedTodoSnapshot) {
        self.backup = nil
        Task {
            isWorking = true
            defer { isWorking = false }
            do {
                try await store.restoreBackup(backup)
                notice = L10n.string("备份已恢复。")
            } catch {
                notice = L10n.format("无法恢复备份：%@", error.localizedDescription)
            }
        }
    }
}
