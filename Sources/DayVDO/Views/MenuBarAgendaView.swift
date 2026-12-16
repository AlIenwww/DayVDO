import AppKit
import Combine
import SwiftUI

@MainActor
final class MenuBarAgendaController: NSObject, ObservableObject, NSPopoverDelegate {
    @Published private(set) var agenda: MenuBarAgenda
    let statusItem: NSStatusItem
    let popover = NSPopover()
    private let store: TodoStore
    private let openMainWindow: () -> Void
    private var subscriptions = Set<AnyCancellable>()

    init(store: TodoStore, openMainWindow: @escaping () -> Void) {
        self.store = store
        self.openMainWindow = openMainWindow
        agenda = MenuBarAgenda(store: store, now: .now)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        statusItem.autosaveName = "DayVDO"
        if let button = statusItem.button {
            button.image = L10n.resources.image(forResource: "MenuBarMark")
            button.setAccessibilityLabel("DayVDO")
            button.target = self
            button.action = #selector(togglePanel)
        }
        updateButton()

        store.$timelineContentRevision.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)
        }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &subscriptions)

        // A 14:30 arrangement should first appear at 14:30, regardless of the app's launch time.
        let nextMinute = Date(timeIntervalSince1970: (floor(Date.now.timeIntervalSince1970 / 60) + 1) * 60)
        let timer = Timer(fire: nextMinute, interval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        AnyCancellable { timer.invalidate() }.store(in: &subscriptions)
    }

    private func refresh() {
        let updated = MenuBarAgenda(store: store, now: .now)
        guard updated != agenda else { return }
        agenda = updated
        updateButton()
    }

    private func updateButton() {
        guard let button = statusItem.button else { return }
        button.title = agenda.shortTitle
        button.imagePosition = agenda.current.isEmpty ? .imageOnly : .imageLeading
        let titles = agenda.current.map(\.title).joined(separator: "\n")
        button.toolTip = titles.isEmpty ? "DayVDO" : titles
        button.setAccessibilityValue(titles)
    }

    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = statusItem.button else { return }
        refresh()
        let panel = MenuBarAgendaView(controller: self, store: store) { [weak self] in
            self?.popover.performClose(nil)
            self?.openMainWindow()
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { [weak popover] size in
            guard size.width > 0, size.height > 0, popover?.contentSize != size else { return }
            popover?.contentSize = size
        }
        let host = NSHostingController(rootView: panel)
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        // Release the panel and its observation of the full to-do list while closed.
        popover.contentViewController = nil
    }
}

private struct MenuBarAgendaView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var controller: MenuBarAgendaController
    @ObservedObject var store: TodoStore
    let openMainWindow: () -> Void
    private var agenda: MenuBarAgenda { controller.agenda }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.string("今日待办")).font(.headline)
                Spacer()
                Text(agenda.day.date().formatted(.dateTime.month().day().weekday(.abbreviated).locale(L10n.locale)))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(14)
            Divider()
            ViewThatFits(in: .vertical) {
                sections.fixedSize(horizontal: false, vertical: true)
                ScrollView { sections }
            }
            .frame(maxHeight: 340)
            Divider()
            Button(action: openMainWindow) {
                HStack {
                    Text(L10n.string("打开 DayVDO"))
                    Spacer()
                    Image(systemName: "arrow.up.forward").accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 328)
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.locale, store.settings.language.locale)
        .tint(store.settings.themeColor?.color)
    }

    private var sections: some View {
        let todos = agenda.remainingTodos(in: store)
        return VStack(alignment: .leading, spacing: 15) {
            if !agenda.current.isEmpty {
                scheduleSection("当前安排", entries: agenda.current, highlighted: true)
            }
            if !agenda.upcoming.isEmpty {
                scheduleSection("下一项安排", entries: agenda.upcoming, highlighted: false)
            }
            if !todos.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle(L10n.string("待办事项"))
                    ForEach(todos.prefix(5)) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            completeButton(for: item)
                            Text(item.title)
                        }
                    }
                    if todos.count > 5 {
                        Text(L10n.format("另有 %lld 项", todos.count - 5))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if agenda.current.isEmpty && agenda.upcoming.isEmpty {
                Text(L10n.string("今天暂无待处理事项")).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func scheduleSection(_ title: String, entries: [MenuBarAgenda.Entry], highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(L10n.string(title))
            ForEach(entries) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let item = store.item(withID: entry.schedule.todoID) {
                        completeButton(for: item)
                    } else {
                        Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title).font(highlighted ? .headline : .body)
                        Text(SchedulePresentation.time(entry.schedule))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func completeButton(for item: TodoItem) -> some View {
        Button {
            _ = store.toggle(item, on: agenda.day)
        } label: {
            if item.dates.isMultiple {
                TodoProgressRing(progress: item.progress, day: agenda.day, size: 13,
                                 animation: store.settings.completionAnimation(reduceMotion: reduceMotion))
            } else {
                Image(systemName: item.status.symbolName)
                    .foregroundStyle(item.status == .inProgress ? Color.accentColor : .secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(!store.canModify)
        .help(item.progress.description(on: agenda.day))
        .accessibilityLabel("\(item.progress.action(on: agenda.day)) \(item.title)")
        .contextMenu { TodoStatusMenuItems(item: item).environmentObject(store) }
    }
}
