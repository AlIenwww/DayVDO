import AppKit
import Combine
import SwiftUI

@MainActor
final class MenuBarAgendaController: NSObject, ObservableObject, NSPopoverDelegate {
    typealias ExternalClickObserver = @MainActor (@escaping @MainActor (TimeInterval) -> Void) -> AnyCancellable?
    private static let mouseDownEvents: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

    @Published private(set) var agenda: MenuBarAgenda
    let statusItem: NSStatusItem
    let popover = NSPopover()
    private let store: TodoStore
    private let openMainWindow: () -> Void
    private let observeExternalClicks: ExternalClickObserver
    private var subscriptions = Set<AnyCancellable>()
    private var dismissalObservers = Set<AnyCancellable>()
    // AppKit keeps isShown true throughout the closing animation.
    private var wantsPanel = false
    private var pendingShow: Task<Void, Never>?
    private var spaceAnchor: NSPanel?

    init(store: TodoStore,
         statusItem: NSStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength),
         observeExternalClicks: @escaping ExternalClickObserver = MenuBarAgendaController.monitorOtherApps,
         openMainWindow: @escaping () -> Void) {
        self.store = store
        self.observeExternalClicks = observeExternalClicks
        self.openMainWindow = openMainWindow
        agenda = MenuBarAgenda(store: store, now: .now)
        self.statusItem = statusItem
        super.init()
        popover.behavior = .transient
        popover.delegate = self
        statusItem.autosaveName = "DayVDO"
        if let button = statusItem.button {
            button.image = L10n.resources.image(forResource: "MenuBarMark")
            button.setAccessibilityLabel("DayVDO")
        }
        if #available(macOS 27.0, *) {
            // Keep the auto-hidden menu bar tracking this item while its panel is open.
            statusItem.expandedInterfaceDelegate = self
        } else if let button = statusItem.button {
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
        if wantsPanel {
            dismissPanel(animated: true)
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        wantsPanel = true
        observeDismissal()
        if !popover.isShown { presentWhenReady() }
    }

    private func presentWhenReady() {
        pendingShow?.cancel()
        pendingShow = nil
        if presentIfReady() { return }

        // During a full-screen menu bar reveal the button can briefly have no
        // visible anchor. NSPopover silently ignores show() in that interval.
        pendingShow = Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled, let self else { return }
                if self.presentIfReady() {
                    self.pendingShow = nil
                    return
                }
            }
            self?.dismissPanel(animated: false)
        }
    }

    private func presentIfReady() -> Bool {
        guard let button = statusItem.button, let window = button.window, window.isVisible,
              !button.visibleRect.isEmpty else { return false }
        refresh()
        let panel = MenuBarAgendaView(controller: self, store: store) { [weak self] in
            self?.popover.performClose(nil)
            self?.openMainWindow()
        }
        let host = NSHostingController(rootView: panel)
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        let anchor = positioningView(for: button, in: window)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        if !popover.isShown { releasePanel() }
        return popover.isShown
    }

    // AppKit attaches the popover as a child of the positioning window. The
    // menu bar can display a button whose backing window is in another Space.
    private func positioningView(for button: NSStatusBarButton, in window: NSWindow) -> NSView {
        guard !window.isOnActiveSpace else { return button }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let anchor = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        configureMenuWindow(anchor)
        anchor.hidesOnDeactivate = false
        anchor.ignoresMouseEvents = true
        anchor.isOpaque = false
        anchor.backgroundColor = .clear
        anchor.hasShadow = false
        anchor.orderFrontRegardless()
        spaceAnchor = anchor
        return anchor.contentView ?? button
    }

    private func releasePanel() {
        popover.contentViewController = nil
        spaceAnchor?.orderOut(nil)
        spaceAnchor = nil
    }

    // A status item can open without activating DayVDO. In that case a click in
    // the already active app never sends DayVDO a resign-active notification.
    static func monitorOtherApps(_ onClick: @escaping @MainActor (TimeInterval) -> Void) -> AnyCancellable? {
        guard let monitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDownEvents, handler: { event in
            MainActor.assumeIsolated { onClick(event.timestamp) }
        }) else { return nil }
        return AnyCancellable { NSEvent.removeMonitor(monitor) }
    }

    private func observeDismissal() {
        dismissalObservers.removeAll()
        let dismiss: @MainActor () -> Void = { [weak self] in self?.dismissPanel(animated: false) }
        // Global events are delivered asynchronously. The mouse-down that
        // opened the system menu bar must not dismiss its own session.
        let openedAt = ProcessInfo.processInfo.systemUptime
        observeExternalClicks { timestamp in
            if timestamp >= openedAt { dismiss() }
        }?.store(in: &dismissalObservers)
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification, object: NSApp)
            .sink { _ in dismiss() }
            .store(in: &dismissalObservers)

        // Local clicks must still reach their destination. Leave the button,
        // the panel and its child windows to AppKit's own menu tracking.
        let local = NSEvent.addLocalMonitorForEvents(matching: Self.mouseDownEvents) { [weak self] event in
            if let self, let window = event.window, !self.belongsToAgenda(window) { dismiss() }
            return event
        }
        if let local { AnyCancellable { NSEvent.removeMonitor(local) }.store(in: &dismissalObservers) }
    }

    private func belongsToAgenda(_ window: NSWindow) -> Bool {
        if window === statusItem.button?.window || window === popover.contentViewController?.view.window { return true }
        return window.parent.map(belongsToAgenda) ?? false
    }

    private func dismissPanel(animated: Bool) {
        wantsPanel = false
        pendingShow?.cancel()
        pendingShow = nil
        guard popover.isShown else { endMenuTracking(); return }
        let animates = popover.animates
        popover.animates = animated && animates
        popover.close()
        popover.animates = animates
    }

    private func endMenuTracking() {
        dismissalObservers.removeAll()
        if #available(macOS 27.0, *) { statusItem.expandedInterfaceSession?.cancel() }
    }

    func popoverWillShow(_ notification: Notification) {
        // Set this before AppKit orders the panel, including over another app's full-screen Space.
        guard let window = popover.contentViewController?.view.window else { return }
        configureMenuWindow(window)
    }

    private func configureMenuWindow(_ window: NSWindow) {
        window.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary,
                                     .transient, .ignoresCycle]
        window.level = .statusBar
    }

    func popoverWillClose(_ notification: Notification) {
        // A transient popover can also be closed directly by AppKit.
        wantsPanel = false
    }

    func popoverDidClose(_ notification: Notification) {
        releasePanel()
        // A later request owns the current menu session and its click monitors.
        if wantsPanel { presentWhenReady() } else { endMenuTracking() }
    }
}

@available(macOS 27.0, *)
extension MenuBarAgendaController: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem, didBegin session: NSStatusItemExpandedInterfaceSession) {
        showPanel()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        dismissPanel(animated: animated)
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
            let content = sections
            ViewThatFits(in: .vertical) {
                content.fixedSize(horizontal: false, vertical: true)
                ScrollView { content }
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
