import SwiftUI

/// Keep list input independent while its content shares the timeline's native
/// scroll backdrop. Unhandled input goes to the page, bypassing the timeline.
struct PlanningTodoViewport: NSViewRepresentable {
    var panel: PlanningTodoPanel
    var isDropTarget: Bool
    var castsShadow: Bool
    var zooming = false

    func makeNSView(context: Context) -> AnchorView {
        let anchor = AnchorView()
        updateNSView(anchor, context: context)
        return anchor
    }

    func updateNSView(_ anchor: AnchorView, context: Context) {
        // Changing the hour scale does not affect the list. Its native frame
        // continues following the clip, and the next idle update refreshes it.
        guard !zooming || anchor.content == nil else { return }
        anchor.content = { topInset in
            AnyView(panel
                .contentMargins(.top, topInset, for: .scrollContent)
                .background(.background, ignoresSafeAreaEdges: [])
                .overlay {
                    if isDropTarget {
                        Rectangle().fill(Color.accentColor.opacity(0.08))
                            .overlay { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) }
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .leading) {
                    Color(nsColor: .separatorColor).frame(width: 1)
                }
                .shadow(color: .black.opacity(castsShadow ? 0.08 : 0), radius: 8, x: -4)
                .environment(\.self, context.environment))
        }
    }

    static func dismantleNSView(_ anchor: AnchorView, coordinator: ()) {
        anchor.detach()
    }

    /// The list stays inside the shared scroll surface, but its frame follows
    /// native clip bounds immediately rather than a later SwiftUI scroll update.
    final class AnchorView: NSView {
        private let host = HostingView(rootView: AnyView(EmptyView()))
        private weak var clipView: NSClipView?
        private var topInset: CGFloat = 0
        var content: ((CGFloat) -> AnyView)? {
            didSet { updateContent() }
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            host.safeAreaRegions = []
            host.sizingOptions = []
            host.clipsToBounds = false
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachIfNeeded()
        }

        override func layout() {
            super.layout()
            attachIfNeeded()
            updateViewport()
        }

        private func attachIfNeeded() {
            guard window != nil, let clip = enclosingScrollView?.contentView else {
                detach()
                return
            }
            guard clipView !== clip else { return }
            detach()
            clipView = clip
            clip.postsBoundsChangedNotifications = true
            clip.postsFrameChangedNotifications = true
            for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged(_:)),
                                                       name: name, object: clip)
            }
            clip.addSubview(host, positioned: .above, relativeTo: clip.documentView)
            updateViewport()
        }

        @objc private func viewportChanged(_ notification: Notification) {
            updateViewport()
        }

        private func updateViewport() {
            guard let clip = clipView else { return }
            let inset = clip.enclosingScrollView?.contentInsets.top ?? 0
            if topInset != inset {
                topInset = inset
                updateContent()
            }
            let width = min(bounds.width, clip.bounds.width)
            let frame = NSRect(x: clip.bounds.maxX - width, y: clip.bounds.minY,
                               width: width, height: clip.bounds.height)
            if host.frame != frame { host.frame = frame }
        }

        private func updateContent() {
            if let content { host.rootView = content(topInset) }
        }

        func detach() {
            if let clip = clipView {
                for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                    NotificationCenter.default.removeObserver(self, name: name, object: clip)
                }
            }
            host.removeFromSuperview()
            clipView = nil
        }
    }

    final class HostingView: NSHostingView<AnyView> {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            routeInputToPage()
        }

        override func layout() {
            super.layout()
            routeInputToPage()
        }

        private func routeInputToPage() {
            if let timeline = enclosingScrollView {
                nextResponder = timeline.nextResponder
            }
        }
    }
}

enum PlanningTodoSectionKind: String, CaseIterable, Identifiable {
    case unscheduled = "未安排"
    case scheduled = "已安排"
    case completed = "已完成"

    var id: String { rawValue }

    var isExpandedByDefault: Bool {
        true
    }
}

struct PlanningTodoSection: Identifiable, Equatable {
    var kind: PlanningTodoSectionKind
    var items: [TodoItem]

    var id: PlanningTodoSectionKind { kind }
}

enum PlanningTodoPanelPolicy {
    static func sections(items: [TodoItem], schedules: [DaySchedule], showCompleted: Bool) -> [PlanningTodoSection] {
        let scheduledIDs = Set(schedules.compactMap(\.todoID))
        var unscheduled: [TodoItem] = [], scheduled: [TodoItem] = [], completed: [TodoItem] = []
        for item in items {
            if item.isCompleted {
                if showCompleted { completed.append(item) }
            } else if scheduledIDs.contains(item.id) {
                scheduled.append(item)
            } else {
                unscheduled.append(item)
            }
        }
        return [
            PlanningTodoSection(kind: .unscheduled, items: unscheduled),
            PlanningTodoSection(kind: .scheduled, items: scheduled),
            PlanningTodoSection(kind: .completed, items: completed)
        ].filter { !$0.items.isEmpty }
    }
}

struct PlanningTodoPanel: View {
    @EnvironmentObject private var store: TodoStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let day: LocalDay
    let today: LocalDay
    let sections: [PlanningTodoSection]
    @Binding var expandedSections: Set<PlanningTodoSectionKind>
    var edit: (TodoItem) -> Void
    @Namespace private var cardPositions
    var arrange: (TodoItem) -> Void = { _ in }
    @State private var selectedID: UUID?
    @State private var movingID: UUID?

    // A task keeps its view identity when completing it moves it to another section.
    private enum Entry: Identifiable {
        case header(PlanningTodoSectionKind, Int)
        case task(TodoItem)

        var id: AnyHashable {
            switch self {
            case let .header(kind, _): AnyHashable(kind)
            case let .task(item): AnyHashable(item.id)
            }
        }
    }

    private var entries: [Entry] {
        sections.flatMap { section in
            let header = Entry.header(section.kind, section.items.count)
            guard expandedSections.contains(section.kind) else { return [header] }
            return [header] + section.items.map(Entry.task)
        }
    }

    private var movement: Animation? {
        guard let animation = store.settings.animation(.smooth(duration: 0.32),
            for: .planningSections, reduceMotion: reduceMotion) else { return nil }
        // Let the checkmark appear before the card moves away from the pointer.
        return movingID != nil && store.settings.animates(.completion) ? animation.delay(0.10) : animation
    }

    private func toggle(_ item: TodoItem) {
        guard store.toggle(item, on: day), movement != nil,
              store.item(withID: item.id)?.isCompleted != item.isCompleted else { return }
        movingID = item.id
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(entries) { entry in
                        switch entry {
                        case let .header(kind, count):
                            sectionHeader(kind, count: count)
                                .zIndex(-1)
                        case let .task(item):
                            PlanningTodoRow(
                                snapshot: item,
                                day: day,
                                isOverdue: TaskDateRangePolicy.isOverdue(item, on: day, today: today),
                                isSelected: selectedID == item.id,
                                select: { selectedID = item.id },
                                toggle: toggle,
                                edit: edit, arrange: arrange
                            )
                            .geometryGroup()
                            .matchedGeometryEffect(id: item.id, in: cardPositions, properties: .position)
                            .zIndex(movingID == item.id ? 1 : 0)
                            .padding(.horizontal, 12).padding(.bottom, 10)
                            .transition(.opacity)
                        }
                    }
                    if sections.isEmpty {
                        Text(L10n.string("这一天暂无待办"))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    }
                }
                .animation(movement, value: sections)
                .id(day)
            }
            .scrollBounceBehavior(.always, axes: .vertical)
        }
        .onChange(of: day) { _, _ in
            selectedID = nil
            movingID = nil
        }
        .task(id: movingID) {
            guard movingID != nil else { return }
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { movingID = nil }
        }
    }

    private func sectionHeader(_ kind: PlanningTodoSectionKind, count: Int) -> some View {
        Button {
            withAnimation(store.settings.animation(.snappy(duration: 0.18), for: .planningSections, reduceMotion: reduceMotion)) {
                if expandedSections.contains(kind) {
                    expandedSections.remove(kind)
                } else {
                    expandedSections.insert(kind)
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .rotationEffect(
                        expandedSections.contains(kind)
                            ? .zero
                            : .degrees(-90)
                    )
                    .frame(width: 10)
                    .accessibilityHidden(true)
                Text(L10n.string(kind.rawValue))
                Spacer()
                Text("\(count)")
                    .monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 7)
        .accessibilityElement(children: .combine)
        .accessibilityValue(
            L10n.string(
                expandedSections.contains(kind)
                    ? "已展开"
                    : "已收回"
            )
        )
    }
}

private struct PlanningTodoRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: TodoStore
    let snapshot: TodoItem
    let day: LocalDay
    let isOverdue: Bool
    let isSelected: Bool
    var select: () -> Void
    var toggle: (TodoItem) -> Void
    var edit: (TodoItem) -> Void
    let arrange: (TodoItem) -> Void
    @State private var isHovered = false
    @State private var isDurationHovered = false
    @State private var isEditingDuration = false
    @State private var durationChange: EstimatedDurationUnit.Input.Value?
    @State private var confirmsDeletion = false
    @FocusState private var rowFocused: Bool

    private var item: TodoItem {
        store.item(withID: snapshot.id) ?? snapshot
    }

    private var sectionKind: PlanningTodoSectionKind {
        if item.isCompleted { return .completed }
        return store.schedules(on: day).contains { $0.todoID == item.id }
            ? .scheduled : .unscheduled
    }

    private var taskDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.title)
                    .overlay(alignment: .leading) {
                        Text(item.title)
                            .foregroundColor(.clear)
                            .strikethrough(color: .secondary)
                            .mask {
                                Rectangle().scaleEffect(x: item.isCompleted ? 1 : 0, anchor: .leading)
                            }
                            .accessibilityHidden(true)
                    }
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                    .layoutPriority(1)
                if isOverdue {
                    OverdueBadge()
                }
            }
            if let project = store.project(withID: item.projectID) {
                Label(project.title, systemImage: "folder")
                    .lineLimit(1)
            }
            if let tag = store.tag(withID: item.tagID) {
                TaskTagLabel(tag: tag)
                    .lineLimit(1)
            }
        }
    }

    private var cardContent: some View {
        HStack(alignment: .top, spacing: 8) {
            taskDetails
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 7) {
                Button {
                    isEditingDuration = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.caption2)
                        Text(estimateText ?? L10n.string("无"))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        isDurationHovered || isEditingDuration
                            ? Color.accentColor.opacity(0.1)
                            : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isDurationHovered || isEditingDuration
                                    ? Color.accentColor.opacity(0.45)
                                    : Color.clear,
                                lineWidth: 1
                            )
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(isDurationHovered || isEditingDuration ? Color.accentColor : Color.secondary)
                .onHover { isDurationHovered = $0 }
                .disabled(!store.canModify)
                .help(L10n.string("预计时长"))
                .accessibilityLabel(L10n.string("预计时长"))
                .accessibilityValue(
                    estimateText ?? L10n.string("无")
                )
                .popover(isPresented: $isEditingDuration, arrowEdge: .trailing) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.string("预计时长"))
                            .font(.headline)
                        DurationInput(minutes: item.estimatedMinutes, unit: store.settings.estimatedDurationUnit,
                                      zeroIsEmpty: true) { durationChange = $0 }
                    }
                    .padding(14)
                    .onSubmit { isEditingDuration = false }
                    .editorReturnSubmission(includesPresentingWindow: true) { isEditingDuration = false }
                }
                .onChange(of: isEditingDuration) { _, presented in
                    if !presented { finishDurationEdit() }
                }

                HStack(spacing: 4) {
                    if item.priority != .none {
                        Image(systemName: item.priority.symbolName)
                            .foregroundStyle(item.priority.swiftUIColor)
                    }
                    Text(L10n.string(item.priority.title))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .padding(.trailing, 7)
            }
            .font(.caption)
            .fixedSize(horizontal: true, vertical: false)
        }
        .opacity(sectionKind == .completed ? 0.72 : 1)
        .padding(.leading, 24)
        .padding(12)
    }

    var body: some View {
        let statusAnimation = store.settings.completionAnimation(reduceMotion: reduceMotion)
        cardContent
        .background(cardBackground, in: cardShape)
        .background(.background, in: cardShape)
        .overlay(alignment: .leading) {
            if sectionKind == .scheduled {
                Capsule()
                    .fill(Color.blue)
                    .frame(width: 3)
                    .padding(.vertical, 7)
                    .padding(.leading, 3)
                    .accessibilityHidden(true)
            }
        }
        .overlay { stateOutline }
        .animation(statusAnimation, value: item.isCompleted)
        .overlay {
            cardShape
                .stroke(
                    isSelected || rowFocused ? Color.accentColor.opacity(0.75) : .clear,
                    lineWidth: 1.5
                )
        }
        .contentShape(cardShape)
        .onTapGesture(count: 2) { edit(item) }
        .onTapGesture { select() }
        // Keep the checkbox outside the card's double-click recognizer.
        .overlay(alignment: .topLeading) {
            completionButton.padding(.leading, 8).padding(.top, 10)
        }
        .onHover { isHovered = $0 }
        .focusable()
        .focused($rowFocused)
        .onKeyPress(.space) {
            toggle(item)
            return .handled
        }
        .guideTarget(.row(item.id))
        .onKeyPress(.return, phases: .down) { _ in
            if isEditingDuration { isEditingDuration = false }
            else { arrange(item) }
            return .handled
        }
        .accessibilityAction(named: L10n.string("安排时间…")) { arrange(item) }
        .onDrag { PlanningTodoTransfer.provider(for: item.id) }
        .contextMenu {
            Button(L10n.string("安排时间…")) { arrange(item) }
            Button(L10n.string("编辑待办")) { edit(item) }
            Divider()
            TodoStatusMenuItems(item: item)
            Divider()
            Button(L10n.string("删除待办"), role: .destructive) {
                if store.settings.confirmBeforeDeleting { confirmsDeletion = true }
                else { store.delete(item) }
            }.disabled(!store.canModify)
        }
        .confirmationDialog(L10n.format("删除“%@”？", item.title), isPresented: $confirmsDeletion, titleVisibility: .visible) {
            Button(L10n.string("删除"), role: .destructive) { store.delete(item) }
            Button(L10n.string("取消"), role: .cancel) {}
        } message: {
            Text(L10n.string("删除后可以从“编辑”菜单撤销。"))
        }
        .allowAppTerminationDuringDialog()
        .accessibilityElement(children: .contain)
        .accessibilityValue(item.progress.description(on: day))
        .accessibilityAction(named: L10n.string("标记为未开始")) {
            _ = store.setStatus(.notStarted, for: item)
        }
        .accessibilityAction(named: L10n.string("标记为进行中")) {
            _ = store.setStatus(.inProgress, for: item)
        }
        .accessibilityAction(named: L10n.string("标记为已完成")) {
            _ = store.setStatus(.completed, for: item)
        }
        .accessibilityHint(
            Text(
                [
                    store.project(withID: item.projectID)?.title,
                    store.tag(withID: item.tagID)?.name,
                    estimateText,
                    L10n.string(item.priority.title)
                ].compactMap { $0 }.joined(separator: ", ")
            )
        )
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10)
    }

    private var completionButton: some View {
        let status = item.status
        let previous = item.isCompleted ? item.previousIncompleteStatus : status
        let feedback = store.settings.animation(.spring(duration: 0.23, bounce: 0.25),
                                                  for: .completion, reduceMotion: reduceMotion)
        return Button { toggle(item) } label: {
            ZStack {
                if item.dates.isMultiple {
                    TodoProgressRing(progress: item.progress, day: day, size: 15, animation: feedback)
                } else {
                    Image(systemName: previous.symbolName)
                        .foregroundStyle(previous.color)
                        .scaleEffect(status == .completed ? 0.7 : 1)
                        .opacity(status == .completed ? 0 : 1)
                    Image(systemName: TodoItem.Status.completed.symbolName)
                        .foregroundStyle(Color.accentColor)
                        .scaleEffect(status == .completed ? 1 : 0.55)
                        .opacity(status == .completed ? 1 : 0)
                }
            }
            .animation(feedback, value: status)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.progress.action(on: day))
        .help(item.progress.description(on: day))
        .contextMenu { TodoStatusMenuItems(item: item) }
    }

    private var estimateText: String? {
        item.estimatedMinutes.map(store.settings.estimatedDurationUnit.formatted)
    }

    private var cardBackground: Color {
        switch sectionKind {
        case .unscheduled:
            Color.secondary.opacity(isHovered ? 0.11 : 0.07)
        case .scheduled:
            Color.blue.opacity(isHovered ? 0.13 : 0.08)
        case .completed:
            Color.green.opacity(isHovered ? 0.10 : 0.06)
        }
    }

    @ViewBuilder
    private var stateOutline: some View {
        switch sectionKind {
        case .unscheduled:
            cardShape.stroke(
                Color.secondary.opacity(0.32),
                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
            )
        case .scheduled:
            cardShape.stroke(Color.secondary.opacity(0.24), lineWidth: 1)
        case .completed:
            cardShape.stroke(Color.secondary.opacity(0.24), lineWidth: 1)
        }
    }

    // The card outlives the popover. Save once when it closes, regardless of
    // whether the field editor resigns focus before or after dismissal.
    private func finishDurationEdit() {
        defer { durationChange = nil }
        guard let durationChange, store.canModify, var updated = store.item(withID: snapshot.id) else { return }
        let minutes = durationChange.applying(to: updated.estimatedMinutes)
        guard minutes != updated.estimatedMinutes else { return }
        updated.estimatedMinutes = minutes
        _ = store.upsert(updated)
    }
}
