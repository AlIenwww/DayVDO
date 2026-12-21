import AppKit
import SwiftUI

/// Let the toolbar follow the snap destination before the calendar commits
/// its visible range and restyles the loaded rows.
@MainActor @Observable
final class CalendarTitlePreview {
    var destination: Date?
}

struct CalendarView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let minimumToolbarHeight: CGFloat = 54
    private static let weekdayHeight: CGFloat = 32
    @State private var toolbarHeight = Self.minimumToolbarHeight
    @EnvironmentObject private var store: TodoStore
    @Binding var editingItem: TodoItem?
    @Binding var filter: TodoFilterState
    let visibility: TodoFilterContext
    @Binding var columnVisibility: NavigationSplitViewVisibility
    @Binding var selectedDate: Date
    @Binding var currentMonth: Date
    @AppStorage("calendarDisplayMode") private var storedDisplayMode = CalendarDisplayMode.month.rawValue
    @StateObject private var selection = CalendarTodoSelection()
    let weekPosition: CalendarWeekViewportPosition
    @State private var monthNavigation: CalendarNavigationRequest?
    @State private var weekNavigation: CalendarNavigationRequest?
    @State private var preloadAlternate = false
    @State private var visibleWeekFirstDay: LocalDay?
    @State private var titlePreview = CalendarTitlePreview()
    @State private var requestedWeekFirstDay: LocalDay?
    @State private var isDatePickerPresented = false
    @State private var datePickerSelection = Date.now
    @Binding var isInspectorPresented: Bool
    let windowCache: CalendarWindowCache
    let weekCache: CalendarWindowCache
    let weekPresentationCache: CalendarWeekPresentationCache
    let timelineSession: CalendarTimelineSession
    var practiceDisplayMode: Binding<String>? = nil

    private var displayMode: String { (practiceDisplayMode ?? $storedDisplayMode).wrappedValue }

    private var calendar: Calendar {
        AppCalendar.make(
            locale: L10n.locale,
            startsOnMonday: store.settings.startWeekOnMonday
        )
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }

    @ViewBuilder private func grid(_ mode: CalendarDisplayMode) -> some View {
        if mode == .week {
            CalendarWeekView(
                calendar: calendar, visibility: visibility, selectedDate: $selectedDate,
                position: weekPosition,
                windowCache: weekCache,
                presentationCache: weekPresentationCache,
                navigationID: weekNavigation?.id, navigationDate: weekNavigation?.date,
                visibleRangeChanged: { day in
                    visibleWeekFirstDay = day
                    let month = monthStart(for: day.adding(days: 3).date(timeZone: calendar.timeZone))
                    if !calendar.isDate(currentMonth, equalTo: month, toGranularity: .month) { currentMonth = month }
                },
                rangeSettled: { requestedWeekFirstDay = nil },
                createTodo: createTodo, changeTodo: changeTodo,
                editTodo: { editingItem = $0 },
                showMore: showDayDetails
            )
        } else if CalendarNativeMonthExperiment.isEnabled {
            GeometryReader { viewport in
                CalendarNativeMonthView(
                    calendar: calendar, visibility: visibility,
                    topInset: toolbarHeight + Self.weekdayHeight,
                    displayedMonth: currentMonth, selectedDate: selectedDate,
                    navigationID: monthNavigation?.id, navigationDate: monthNavigation?.date,
                    session: timelineSession,
                    select: { selectedDate = $0.date() },
                    visibleMonthChanged: { currentMonth = $0 },
                    create: createTodo, change: changeTodo,
                    edit: { editingItem = $0 },
                    showMore: showDayDetails
                )
                .id(CalendarViewportIdentity(firstWeekday: calendar.firstWeekday,
                    timeZoneIdentifier: calendar.timeZone.identifier))
            }
            // Extend the measuring container too, so its safe-area inset
            // includes the fixed controls and the native view can draw
            // scrolling rows behind the entire title/weekday strip.
            .ignoresSafeArea(.container, edges: .top)
        } else {
            GeometryReader { viewport in
                // NavigationSplitView first proposes an ideal height too small
                // for the six date headers. Build the grid at its real size.
                if viewport.size.height >= CalendarTimeline.minimumViewportHeight {
                    CalendarTimeline(
                        calendar: calendar,
                        visibility: visibility,
                        displayedMonth: currentMonth,
                        selectedDate: selectedDate,
                        navigationRequest: monthNavigation,
                        store: store,
                        windowCache: windowCache,
                        session: timelineSession,
                        onSelectDate: { selectedDate = $0 },
                        onVisibleMonthChange: { currentMonth = $0 },
                        createTodo: createTodo, changeTodo: changeTodo,
                        editTodo: { editingItem = $0 },
                        showMore: showDayDetails
                    )
                    .id(CalendarViewportIdentity(
                        firstWeekday: calendar.firstWeekday,
                        timeZoneIdentifier: calendar.timeZone.identifier
                    ))
                    // Recreate row layout when all week heights change; the
                    // session restores the same top week into the new viewport.
                    .id(viewport.size.height)
                }
            }
        }
    }

    var body: some View {
        CalendarGridHost(mode: CalendarDisplayMode(rawValue: displayMode) ?? .month,
                         preloadAlternate: preloadAlternate) { mode in
            // The scroll view and its entire top inset must share a hosting
            // view for the system to blend the rows beneath both bars.
            grid(mode)
                .pageTopBar(blendsNativeContent: CalendarNativeMonthExperiment.isEnabled && mode == .month) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: toolbarHeight)
                        if mode == .month { weekdayHeader }
                    }
                }
        }
        // Let each hosted scroll edge blend beneath the window toolbar too.
        // Keep the date controls below the toolbar by adding them afterwards.
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            // Keep a single set of controls and one date popover across pages.
            calendarToolbar
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { toolbarHeight = $0 }
        }
        .environment(titlePreview)
        .task(id: displayMode, priority: .utility) {
            guard !preloadAlternate, !CalendarNativeMonthExperiment.isEnabled else { return }
            // Finish the initial calendar layout before preparing the other grid.
            let other = displayMode == CalendarDisplayMode.week.rawValue ? CalendarDisplayMode.month : .week
            prepareMode(other.rawValue)
            // Do not start a second layout in the middle of a click or a
            // trackpad gesture. A mode change cancels this task as well.
            repeat {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard !Task.isCancelled else { return }
                guard let event = NSApp.currentEvent, event.window != nil,
                      [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .scrollWheel, .magnify].contains(event.type),
                      ProcessInfo.processInfo.systemUptime - event.timestamp < 0.35 else { break }
            } while true
            preloadAlternate = true
        }
        .environmentObject(selection)
        .onAppear { selection.day = LocalDay(selectedDate) }
        .onChange(of: selectedDate) { _, date in selection.day = LocalDay(date) }
        .onChange(of: editingItem) { _, item in
            if item == nil { selection.draft = nil }
        }
        .onChange(of: visibility) { _, _ in clearHiddenSelection() }
        .onChange(of: store.dateContentRevision) { _, _ in
            clearHiddenSelection()
            if let draft = selection.draft, store.item(withID: draft.id) != nil { selection.draft = nil }
            if let id = selection.selectedID, store.item(withID: id) == nil { selection.selectedID = nil }
        }
        .confirmationDialog(L10n.format("删除“%@”？", selection.pendingDelete?.title ?? ""),
            isPresented: Binding(get: { selection.pendingDelete != nil }, set: { if !$0 { selection.pendingDelete = nil } }),
            titleVisibility: .visible) {
                Button(L10n.string("删除"), role: .destructive) {
                    if let item = selection.pendingDelete { _ = store.delete(item) }
                    selection.pendingDelete = nil; selection.selectedID = nil
                }
                Button(L10n.string("取消"), role: .cancel) { selection.pendingDelete = nil }
            } message: { Text(L10n.string("删除后可以从“编辑”菜单撤销。")) }
        .allowAppTerminationDuringDialog()
        .dateChangeConfirmation($selection.dateChange) { _ in selection.selectedID = nil }
        .onChange(of: displayMode) { _, _ in
            titlePreview.destination = nil
            requestedWeekFirstDay = nil
            visibleWeekFirstDay = nil
            let nextMonth = monthStart(for: selectedDate)
            if currentMonth != nextMonth { currentMonth = nextMonth }
            navigate(to: selectedDate)
        }
        .inspector(isPresented: $isInspectorPresented) {
            dayDetail
                .inspectorColumnWidth(min: 230, ideal: 300, max: 360)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                CalendarDisplayModePicker(selection: practiceDisplayMode ?? $storedDisplayMode,
                                          animates: store.settings.animates(.calendarScroll),
                                          prepare: prepareMode).guideTarget(.mode)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                TodoFilterButton(filter: $filter).guideTarget(.filter)
                Button { createTodo(LocalDay(selectedDate), LocalDay(selectedDate)) } label: {
                    Label(L10n.string("新建待办…"), systemImage: "plus")
                }
                .help(L10n.string("新建待办") + " (" + store.settings.shortcut(for: .newTodo).display + ")")
            }
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    setInspectorPresented(!isInspectorPresented)
                } label: {
                    Image(systemName: "list.bullet.rectangle.portrait")
                }
                .help(L10n.string(isInspectorPresented ? "隐藏日期详情" : "显示日期详情"))
                .accessibilityLabel(L10n.string(isInspectorPresented ? "隐藏日期详情" : "显示日期详情"))
                .accessibilityValue(L10n.string(isInspectorPresented ? "已展开" : "已收回"))
            }
        }
        .navigationTitle(L10n.string("日历"))
        .onChange(of: columnVisibility) { _, newVisibility in
            guard newVisibility != .detailOnly, isInspectorPresented else { return }
            setInspectorPresented(false)
        }
    }

    private func prepareMode(_ mode: String) {
        let calendar = calendar
        let cache: CalendarWindowCache
        let first: LocalDay
        let last: LocalDay
        if mode == CalendarDisplayMode.week.rawValue {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: selectedDate)?.start else { return }
            let week = LocalDay(start, timeZone: calendar.timeZone)
            first = week.adding(days: -21)
            last = week.adding(days: 27)
            cache = weekCache
        } else {
            guard let start = CalendarMonthGrid.dates(containing: selectedDate, calendar: calendar).first else { return }
            let top = LocalDay(start, timeZone: calendar.timeZone)
            let rows = CalendarTimeline.initialLoadedWeekRange
            first = top.adding(days: rows.lowerBound * 7)
            last = top.adding(days: rows.upperBound * 7 + 6)
            cache = windowCache
        }
        let key = CalendarWindowSnapshot.Key(revision: store.dateContentRevision, firstDay: first, lastDay: last,
                                            timeZoneIdentifier: calendar.timeZone.identifier,
                                            firstWeekday: calendar.firstWeekday, visibility: visibility)
        cache.prepare(.init(key: key, items: store.items, tags: store.tags), priority: .userInitiated)
    }

    private func showDayDetails(_ day: LocalDay) {
        selectedDate = day.date(timeZone: calendar.timeZone)
        setInspectorPresented(true)
    }

    private func setInspectorPresented(_ presented: Bool) {
        let animation = store.settings.animation(.snappy(duration: 0.28), for: .calendarInspector, reduceMotion: reduceMotion)
        var transaction = Transaction(animation: animation)
        transaction.disablesAnimations = animation == nil
        withTransaction(transaction) {
            isInspectorPresented = presented
            if presented { columnVisibility = .detailOnly }
        }
    }

    private var calendarToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                calendarDateButton.fixedSize()
                Spacer(minLength: 8)
                calendarNavigationControls.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                calendarDateButton
                HStack { Spacer(minLength: 0); calendarNavigationControls }
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(minHeight: Self.minimumToolbarHeight)
    }

    private var calendarDateButton: some View {
        let month = titlePreview.destination ?? currentMonth
        let title = month.formatted(.dateTime.year().month(.wide).locale(L10n.locale).attributedStyle)
        let parts = title.runs.map { String(title[$0.range].characters) }
        // SwiftUI's digit roll has its own pacing. Scale playback as well
        // as the fade so both finish during the page turn.
        let animation = store.settings.animation(.easeOut(duration: 0.36).speed(3),
                                                 for: .calendarScroll, reduceMotion: reduceMotion)
        return Button {
            datePickerSelection = selectedDate
            isDatePickerPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                // Animate fields independently so a change in the number of
                // digits doesn't roll the year and month separators together.
                HStack(spacing: L10n.prefersCompactControls ? 1.5 : 0) {
                    ForEach(parts.indices, id: \.self) { index in
                        let part = parts[index]
                        Text(verbatim: part)
                            .contentTransition(part.allSatisfy(\.isNumber)
                                ? .numericText(value: month.timeIntervalSinceReferenceDate) : .opacity)
                            .clipped()
                    }
                }
                .font(.title2.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            // Distant jumps disable animation on the grid. Give only the
            // title and its chevron a transition when the displayed month changes.
            .transaction(value: parts) { $0.animation = animation }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .help(L10n.string("选择日期"))
        .popover(isPresented: $isDatePickerPresented, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.string("跳转到日期"))
                    .font(.headline)
                BorderlessCalendarPicker(
                    selection: $datePickerSelection,
                    startsOnMonday: store.settings.startWeekOnMonday
                )
                    .fixedSize()
            }
            .padding(16)
            .onChange(of: datePickerSelection) { _, newDate in
                selectedDate = newDate
                navigate(to: newDate)
                isDatePickerPresented = false
            }
        }

    }

    private var calendarNavigationControls: some View {
        ControlGroup {
            Button(L10n.string("今天")) {
                let today = Date.now
                selectedDate = today
                navigate(to: today)
            }

            Button {
                moveMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .help(L10n.string(displayMode == CalendarDisplayMode.week.rawValue ? "上一周" : "上个月"))

            Button {
                moveMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .help(L10n.string(displayMode == CalendarDisplayMode.week.rawValue ? "下一周" : "下个月"))
        }
        .controlGroupStyle(.navigation)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: Self.weekdayHeight, maxHeight: Self.weekdayHeight)
            }
        }
        .padding(.horizontal, 12)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var dayDetail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text("\(calendar.component(.day, from: selectedDate))")
                    .font(.system(size: 42, weight: .medium, design: .rounded))
                    .foregroundStyle(calendar.isDateInToday(selectedDate) ? Color.accentColor : Color.primary)
                    .frame(minWidth: 50)

                VStack(alignment: .leading, spacing: 3) {
                    Text(selectedDate.formatted(.dateTime.year().month(.wide).locale(L10n.locale)))
                        .font(.headline)
                    Text(selectedDate.formatted(.dateTime.weekday(.wide).locale(L10n.locale)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)

            Divider()

            HStack {
                Text(L10n.string("待办事项"))
                    .font(.headline)
                Spacer()
                Button {
                    editingItem = store.newItem(dueDate: selectedDate)
                } label: {
                    Label(L10n.string("添加"), systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .help(L10n.string("为这一天添加待办"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            Divider()

            let items = store.calendarItems(on: selectedDate, visibility: visibility)
            if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle" : "checkmark.circle")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(L10n.string(filter.isActive ? "没有找到结果" : "这一天暂无安排"))
                        .font(.callout.weight(.medium))
                    Text(L10n.string(filter.isActive ? "请尝试其他关键词或筛选条件。" : "你可以在这里添加一项待办。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(items.map(\.id), id: \.self) { id in
                    CalendarDetailTodoRow(id: id, day: LocalDay(selectedDate)) { editingItem = $0 }
                }
                .listStyle(.inset)
                .id(LocalDay(selectedDate, timeZone: calendar.timeZone))
            }
        }
    }

    private func clearHiddenSelection() {
        if let id = selection.selectedID,
           store.item(withID: id).map({ visibility.includes($0) }) != true {
            selection.selectedID = nil
        }
    }

    private func monthStart(for date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private func createTodo(_ start: LocalDay, _ end: LocalDay) {
        let draft = store.newItem(startDate: start.date(), dueDate: end.date())
        selection.draft = draft
        editingItem = draft
    }

    private func changeTodo(_ proposed: TodoItem) {
        selection.applyDates(proposed, store: store)
    }

    private func navigate(to date: Date) {
        if selection.selectedID != nil { selection.selectedID = nil }
        let destination = displayMode == CalendarDisplayMode.week.rawValue
            ? (calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date) : date
        if displayMode == CalendarDisplayMode.week.rawValue {
            requestedWeekFirstDay = LocalDay(destination, timeZone: calendar.timeZone)
            weekNavigation = CalendarNavigationRequest(date: destination)
        } else {
            monthNavigation = CalendarNavigationRequest(date: destination)
        }
    }

    private func moveMonth(by value: Int) {
        if displayMode == CalendarDisplayMode.week.rawValue {
            let weekStart = calendar.dateInterval(of: .weekOfYear, for: selectedDate)?.start ?? selectedDate
            let first = requestedWeekFirstDay ?? visibleWeekFirstDay ?? LocalDay(weekStart, timeZone: calendar.timeZone)
            let destination = first.adding(days: value * 7)
            requestedWeekFirstDay = destination
            weekNavigation = CalendarNavigationRequest(date: destination.date(timeZone: calendar.timeZone))
            selection.selectedID = nil
            return
        }
        // The displayed grid may still be between months from the previous tap.
        let base = titlePreview.destination ?? currentMonth
        guard let target = calendar.date(byAdding: .month, value: value, to: monthStart(for: base)) else { return }
        navigate(to: target)
    }
}

/// Both pages own their complete layout (including the month's weekday
/// strip). Changing mode should not resize either scroll view.
private struct CalendarGridHost<Content: View>: NSViewRepresentable {
    let mode: CalendarDisplayMode
    let preloadAlternate: Bool
    let content: (CalendarDisplayMode) -> Content

    func makeNSView(context: Context) -> Container { Container() }

    func updateNSView(_ container: Container, context: Context) {
        func install(_ value: CalendarDisplayMode) {
            let root = AnyView(content(value).environment(\.self, context.environment))
            if let page = container.pages[value] {
                page.rootView = root
                return
            }
            let page = NSHostingView(rootView: root)
            page.sizingOptions = []
            page.isHidden = value != mode
            page.frame = container.bounds
            container.pages[value] = page
            container.addSubview(page)
            if page.isHidden { page.layoutSubtreeIfNeeded() }
        }
        let other: CalendarDisplayMode = mode == .week ? .month : .week
        if CalendarNativeMonthExperiment.isEnabled {
            // The experimental native viewport owns a separate window monitor.
            container.pages.removeValue(forKey: other)?.removeFromSuperview()
        }
        install(mode)
        if preloadAlternate && container.pages[other] == nil { install(other) }
        if let page = container.pages[other], !page.isHidden { page.isHidden = true }
        if let page = container.pages[mode], page.isHidden { page.isHidden = false }
    }

    final class Container: NSView {
        var pages = [CalendarDisplayMode: NSHostingView<AnyView>]()

        override func layout() {
            super.layout()
            for page in pages.values where page.frame != bounds { page.frame = bounds }
        }
    }
}

private struct CalendarDetailTodoRow: View {
    @EnvironmentObject private var store: TodoStore
    let id: UUID
    let day: LocalDay
    let edit: (TodoItem) -> Void

    var body: some View {
        if let item = store.item(withID: id) {
            TodoRow(item: item, showsDate: false, animatesCalendarStatus: true, day: day) {
                if let latest = store.item(withID: id) {
                    edit(latest)
                }
            }
            .onDrag { PlanningTodoTransfer.provider(for: item.id) }
        }
    }
}

struct CalendarViewportIdentity: Hashable {
    let firstWeekday: Int
    let timeZoneIdentifier: String
}

private struct CalendarNavigationRequest {
    let id = UUID()
    let date: Date
}

private struct CalendarTimeline: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let weekCount = 30
    private static let visibleWeekCount = 6
    static let minimumViewportHeight = CGFloat(visibleWeekCount) * CalendarDateWeekRow.dateHeaderHeight
    private static let centerIndex = 12
    private static let movingBufferWeeks = 2
    private static let virtualEdgeBuffer = 52
    // Keep enough runway for gestures before the idle rebase without
    // constructing years of unnecessary virtual rows.
    private static let virtualWeekRange = -104...104
    static let initialLoadedWeekRange = -centerIndex...(weekCount - centerIndex - 1)

    let calendar: Calendar
    let visibility: TodoFilterContext
    let displayedMonth: Date
    let selectedDate: Date
    let navigationRequest: CalendarNavigationRequest?
    let store: TodoStore
    @ObservedObject var windowCache: CalendarWindowCache
    let session: CalendarTimelineSession
    let onSelectDate: (Date) -> Void
    let onVisibleMonthChange: (Date) -> Void
    let createTodo: (LocalDay, LocalDay) -> Void
    let changeTodo: (TodoItem) -> Void
    let editTodo: (TodoItem) -> Void
    let showMore: (LocalDay) -> Void
    @StateObject private var dateInteraction = CalendarDateInteraction()
    @Namespace private var dragPositions

    @State private var timelineAnchorWeek: Date
    @State private var loadedWeekRange = Self.initialLoadedWeekRange
    // Lay out one adjacent month on either side ahead of time. The virtual
    // document keeps its full height while the small set of live weeks moves.
    private static let bufferWeeks = 5
    private static let initialRows = -bufferWeeks...(visibleWeekCount + bufferWeeks - 1)
    @State private var renderedWeeks = Self.initialRows
    // Every week has the same height. Pixel positioning avoids resolving all
    // virtual rows as scroll targets whenever the month view is recreated.
    @State private var position = ScrollPosition()
    // Bookkeeping changes every scroll tick, but does not change row content.
    @State private var scrollState: CalendarTimelineScrollState
    @State private var navigationOffset: CGFloat = 0
    @State private var navigationOpacity = 1.0

    init(
        calendar: Calendar,
        visibility: TodoFilterContext,
        displayedMonth: Date,
        selectedDate: Date,
        navigationRequest: CalendarNavigationRequest?,
        store: TodoStore,
        windowCache: CalendarWindowCache,
        session: CalendarTimelineSession,
        onSelectDate: @escaping (Date) -> Void,
        onVisibleMonthChange: @escaping (Date) -> Void,
        createTodo: @escaping (LocalDay, LocalDay) -> Void,
        changeTodo: @escaping (TodoItem) -> Void,
        editTodo: @escaping (TodoItem) -> Void,
        showMore: @escaping (LocalDay) -> Void
    ) {
        self.calendar = calendar
        self.visibility = visibility
        self.displayedMonth = displayedMonth
        self.selectedDate = selectedDate
        self.navigationRequest = navigationRequest
        self.store = store
        self.windowCache = windowCache
        self.session = session
        self.onSelectDate = onSelectDate
        self.onVisibleMonthChange = onVisibleMonthChange
        self.createTodo = createTodo; self.changeTodo = changeTodo
        self.editTodo = editTodo; self.showMore = showMore

        let month = calendar.dateInterval(of: .month, for: displayedMonth)?.start ?? displayedMonth
        let restoredTop = session.topWeek.map {
            let date = $0.date(timeZone: calendar.timeZone)
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        }
        let initialTop = restoredTop
            ?? CalendarMonthGrid.dates(containing: month, calendar: calendar).first
            ?? month
        _timelineAnchorWeek = State(initialValue: initialTop)
        _scrollState = State(initialValue: CalendarTimelineScrollState(month: month))
    }

    var body: some View {
        GeometryReader { geometry in
            let rowHeight = max(1, geometry.size.height / CGFloat(Self.visibleWeekCount))
            let snapshot = currentSnapshot

            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(renderedWeeks, id: \.self) { weekOffset in
                        let day = LocalDay(week(at: weekOffset), timeZone: calendar.timeZone)
                        CalendarDateWeekRow(
                            interaction: dateInteraction,
                            week: day,
                            selected: LocalDay(selectedDate, timeZone: calendar.timeZone),
                            month: calendar.component(.month, from: displayedMonth),
                            items: snapshot?.items(inWeek: day) ?? [],
                            visibility: visibility,
                            preparedLayout: snapshot?.dateLayoutsByWeek[day],
                            dragPositions: dragPositions,
                            select: { onSelectDate($0.date()) }, showMore: showMore,
                            edit: editTodo
                        )
                        .frame(height: rowHeight)
                    }
                }
                // Putting the mouse responder inside the moving content keeps
                // hit targets in card coordinates without a per-pixel rebuild.
                .coordinateSpace(name: "calendarDateViewport")
                .onGeometryChange(for: CGSize.self) { $0.size } action: { dateInteraction.viewport = $0 }
                .onPreferenceChange(CalendarWeekFrames.self) { dateInteraction.frames = $0 }
                .onPreferenceChange(CalendarDateHitRegions.self) { regions in
                    dateInteraction.hitRegions = regions.keys.sorted().flatMap { regions[$0] ?? [] }
                }
                .overlay {
                    CalendarDateInput(interaction: dateInteraction, store: store, visibility: visibility,
                        select: { onSelectDate($0.date()) }, showMore: showMore,
                        create: createTodo, change: changeTodo, edit: editTodo)
                }
                .padding(.top, CGFloat(renderedWeeks.lowerBound - Self.virtualWeekRange.lowerBound) * rowHeight)
                .frame(height: CGFloat(Self.virtualWeekRange.count) * rowHeight, alignment: .top)
                .padding(.horizontal, 12)
                .background {
                    CalendarMonthScrollBridge(
                        state: scrollState,
                        targets: CalendarMonthTargets(calendar: calendar, timelineAnchorWeek: timelineAnchorWeek,
                            virtualWeekRange: Self.virtualWeekRange, visibleWeekCount: Self.visibleWeekCount),
                        rowHeight: rowHeight,
                        enabled: dateInteraction.drag == nil && !dateInteraction.suppressed,
                        animated: !reduceMotion && store.settings.animates(.calendarScroll),
                        released: prepareForRelease,
                        settled: finishScrolling
                    )
                }
                // Animate the rows only. Moving the scroll view itself changes
                // the header inset and leaves distant jumps between rows.
                .offset(y: navigationOffset)
                .opacity(navigationOpacity)
            }
            .scrollClipDisabled()
            .scrollDisabled(dateInteraction.drag != nil || dateInteraction.suppressed)
            .onChange(of: geometry.size) { _, _ in
                if dateInteraction.drag != nil { dateInteraction.cancel() }
            }
            .scrollPosition($position)
            .defaultScrollAnchor(UnitPoint(x: 0, y: CalendarScrollPolicy.initialWeekAnchor(
                range: Self.virtualWeekRange, visibleCount: Self.visibleWeekCount
            )), for: .initialOffset)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CalendarViewportGeometry.self) { scrollGeometry in
                let currentRowHeight = max(
                    1,
                    scrollGeometry.containerSize.height / CGFloat(Self.visibleWeekCount)
                )
                return CalendarViewportGeometry(
                    rowPosition: CGFloat(Self.virtualWeekRange.lowerBound)
                        + (scrollGeometry.contentOffset.y + scrollGeometry.contentInsets.top) / currentRowHeight,
                    rowHeight: currentRowHeight,
                    topInset: scrollGeometry.contentInsets.top
                )
            } action: { _, viewport in
                // SwiftUI can report the start of the virtual document while the
                // native clip already has a header inset. That transient position
                // is 104 weeks before the intended month, not a scroll.
                if !scrollState.hasEstablishedInitialPosition,
                   let scroll = scrollState.input?.enclosingScrollView,
                   abs(scroll.contentInsets.top - viewport.topInset) > 0.5 { return }
                // ScrollGeometry includes the bar in its offset; ScrollPosition
                // and scroll targets already use content coordinates. Restore
                // the stable week when the system resolves a new top inset.
                if scrollState.scrollTopInset != viewport.topInset {
                    scrollState.scrollTopInset = viewport.topInset
                    scrollState.lastViewportHeight = viewport.rowHeight
                    let row = clampedTopRow(Int(scrollState.latestWeekOffset.rounded()))
                    if abs(viewport.rowPosition - CGFloat(row)) * viewport.rowHeight <= 0.5 {
                        geometryChanged(to: CGFloat(row))
                    } else {
                        preserveViewport(at: row)
                    }
                    return
                }
                viewportGeometryChanged(viewport)
            }
            .onScrollPhaseChange { _, phase in
                // Programmatic navigation still uses SwiftUI's scroll position.
                if phase == .idle, scrollState.input?.isMoving != true {
                    finishScrolling(at: scrollState.latestWeekOffset)
                }
            }
            .onChange(of: navigationRequest?.id) { _, _ in
                guard let navigationRequest,
                      navigationRequest.id != scrollState.lastNavigationID else { return }
                scrollState.lastNavigationID = navigationRequest.id
                navigate(to: navigationRequest.date)
            }
            .task { prepareSnapshot() }
            .onChange(of: loadedWeekRange) { _, _ in prepareSnapshot() }
            .onChange(of: timelineAnchorWeek) { _, _ in prepareSnapshot() }
            .onChange(of: store.dateContentRevision) { _, _ in prepareSnapshot() }
            .onChange(of: visibility) { _, _ in
                // Unchanged rows don't send a new preference after filtering.
                // Their hit regions remain valid until the layout replaces them.
                dateInteraction.release()
                prepareSnapshot()
            }
        }
        .onDisappear {
            scrollState.input?.cancel()
            dateInteraction.release()
        }
    }

    private func prepareForRelease(_ snapshot: CalendarGestureSnapshot) {
        let limit = CGFloat(CalendarScrollPolicy.maximumPredictiveDistance)
        let movement = min(limit, max(-limit, snapshot.releaseVelocity * 0.22))
        refreshLoadedWeeks(around: snapshot.currentRow, direction: CalendarScrollDirection(signedMovement: movement),
                           predictedRow: snapshot.currentRow + movement)
    }

    private func finishScrolling(at row: CGFloat) {
        reportVisibleMonth(at: row)
        refreshLoadedWeeks(around: row, direction: scrollState.lastMovementDirection)
        updateRenderedWeeks(around: row, settled: true)
        rebaseVirtualTimelineIfNeeded(at: row)
    }

    private func viewportGeometryChanged(
        _ viewport: CalendarViewportGeometry
    ) {
        // Initial ideal-size proposals must not replace the saved logical week.
        guard scrollState.hasEstablishedInitialPosition
                || CalendarScrollPolicy.viewportHasSettled(reportedRow: viewport.rowPosition, at: 0) else { return }
        let heightChanged = CalendarScrollPolicy.viewportHeightChanged(
            from: scrollState.lastViewportHeight,
            to: viewport.rowHeight
        )
        scrollState.lastViewportHeight = viewport.rowHeight

        if heightChanged {
            let preservedRow = scrollState.viewportResizeAnchorRow
                ?? clampedTopRow(Int(scrollState.latestWeekOffset.rounded()))
            scrollState.viewportResizeAnchorRow = preservedRow
            preserveViewport(at: preservedRow)
            return
        }

        if let preservedRow = scrollState.viewportResizeAnchorRow {
            guard CalendarScrollPolicy.viewportHasSettled(
                reportedRow: viewport.rowPosition,
                at: preservedRow
            ) else {
                preserveViewport(at: preservedRow)
                return
            }
            scrollState.viewportResizeAnchorRow = nil
            geometryChanged(to: CGFloat(preservedRow))
            return
        }

        geometryChanged(to: viewport.rowPosition)
    }

    private func preserveViewport(
        at preservedRow: Int
    ) {
        // During live window resizing SwiftUI can report the old pixel offset with
        // the new row height. Converting that transient pair into a week index can
        // move the 30-week cache away from the visible content and leave a blank
        // calendar. Keep the last stable week anchored until layout catches up.
        scrollState.input?.cancel()
        scrollState.lastMovementDirection = nil
        refreshLoadedWeeks(
            around: CGFloat(preservedRow),
            direction: nil,
            force: true
        )

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            scrollState.latestWeekOffset = CGFloat(preservedRow)
            scroll(to: preservedRow)
        }
    }

    private func geometryChanged(to rowPosition: CGFloat) {
        guard rowPosition.isFinite else { return }
        let isInitialPosition = !scrollState.hasEstablishedInitialPosition
        if !scrollState.hasEstablishedInitialPosition {
            guard abs(rowPosition) <= 1 else { return }
            scrollState.hasEstablishedInitialPosition = true
        }
        let direction = CalendarScrollDirection(
            signedMovement: rowPosition - scrollState.latestWeekOffset
        ) ?? scrollState.lastMovementDirection
        if !isInitialPosition {
            updateRenderedWeeks(around: rowPosition)
            refreshLoadedWeeks(around: rowPosition, direction: direction)
        }

        if let movementDirection = CalendarScrollDirection(
            signedMovement: rowPosition - scrollState.latestWeekOffset
        ) {
            scrollState.lastMovementDirection = movementDirection
        }
        scrollState.latestWeekOffset = rowPosition
        guard scrollState.input?.isHiddenOrHasHiddenAncestor != true else { return }
        session.topWeek = LocalDay(
            week(at: clampedTopRow(Int(rowPosition.rounded()))),
            timeZone: calendar.timeZone
        )

        // Changing the month restyles every loaded date. Keep the prepared
        // rows intact through the snap, then publish the final month once.
        if scrollState.input?.snapping != true { reportVisibleMonth(at: rowPosition) }
    }

    private func reportVisibleMonth(at rowPosition: CGFloat) {
        guard scrollState.input?.isHiddenOrHasHiddenAncestor != true else { return }
        let centerDayOffset = Int(((rowPosition + 3) * 7).rounded())
        guard let centerDate = calendar.date(
            byAdding: .day,
            value: centerDayOffset,
            to: timelineAnchorWeek
        ) else { return }
        let month = monthStart(for: centerDate)
        guard !calendar.isDate(month, equalTo: scrollState.lastReportedMonth, toGranularity: .month) else {
            return
        }

        scrollState.lastReportedMonth = month
        onVisibleMonthChange(month)
    }

    private func updateRenderedWeeks(around row: CGFloat, settled: Bool = false) {
        guard row.isFinite else { return }
        let top = settled ? Int(row.rounded()) : Int(floor(row))
        let bottom = Int(ceil(row)) + Self.visibleWeekCount - 1
        guard settled || top < renderedWeeks.lowerBound || bottom > renderedWeeks.upperBound else { return }
        let range = CalendarScrollPolicy.cacheWindow(around: top, direction: nil,
            cacheCount: Self.initialRows.count, visibleCount: Self.visibleWeekCount, limits: Self.virtualWeekRange)
        guard range != renderedWeeks else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { renderedWeeks = range }
    }

    private func refreshLoadedWeeks(
        around rowPosition: CGFloat,
        direction: CalendarScrollDirection?,
        predictedRow: CGFloat? = nil,
        force: Bool = false
    ) {
        guard rowPosition.isFinite else { return }
        let visibleTop = Int(floor(rowPosition))
        let visibleBottom = Int(ceil(rowPosition)) + Self.visibleWeekCount - 1
        let cacheMiss = visibleTop < loadedWeekRange.lowerBound
            || visibleBottom > loadedWeekRange.upperBound
        // Avoid re-laying out all cards to pad a window mid-snap. Load
        // immediately if the destination is outside it. During free scrolling
        // keep a small runway, then restore the full buffer once settled.
        let input = scrollState.input
        let margin = input?.isMoving == true ? Self.movingBufferWeeks : Self.bufferWeeks
        let approachesEdge = (direction != .later && visibleTop - loadedWeekRange.lowerBound <= margin)
            || (direction != .earlier && loadedWeekRange.upperBound - visibleBottom <= margin)
        let destination = input?.snapTargetRow.map { CGFloat($0) } ?? predictedRow
        let predictionMiss = destination.map { predicted in
            predicted < CGFloat(loadedWeekRange.lowerBound)
                || predicted + CGFloat(Self.visibleWeekCount - 1) > CGFloat(loadedWeekRange.upperBound)
        } ?? false
        guard force || cacheMiss || predictionMiss || (approachesEdge && input?.snapping != true) else { return }

        let newRange: ClosedRange<Int>
        if let predictedRow = destination, predictedRow.isFinite {
            newRange = CalendarScrollPolicy.predictiveCacheWindow(
                currentTop: visibleTop,
                predictedTop: Int(predictedRow.rounded()),
                direction: direction,
                cacheCount: Self.weekCount,
                visibleCount: Self.visibleWeekCount,
                limits: Self.virtualWeekRange
            )
        } else {
            newRange = CalendarScrollPolicy.cacheWindow(
                around: visibleTop,
                direction: direction,
                cacheCount: Self.weekCount,
                visibleCount: Self.visibleWeekCount,
                limits: Self.virtualWeekRange
            )
        }
        guard newRange != loadedWeekRange else { return }

        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            loadedWeekRange = newRange
        }
    }

    private func rebaseVirtualTimelineIfNeeded(at rowPosition: CGFloat) {
        guard scrollState.hasEstablishedInitialPosition, !scrollState.isRecentering, rowPosition.isFinite else { return }
        let maximumTopRow = Self.virtualWeekRange.upperBound - Self.visibleWeekCount + 1
        let needsRecentering = rowPosition
            <= CGFloat(Self.virtualWeekRange.lowerBound + Self.virtualEdgeBuffer)
            || rowPosition >= CGFloat(maximumTopRow - Self.virtualEdgeBuffer)
        guard needsRecentering else { return }

        let visibleWeek = week(at: Int(rowPosition.rounded()))

        scrollState.isRecentering = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            timelineAnchorWeek = visibleWeek
            loadedWeekRange = Self.initialLoadedWeekRange
            renderedWeeks = Self.initialRows
            recenter()
            scrollState.latestWeekOffset = 0
            scrollState.lastMovementDirection = nil
        }

        Task { @MainActor in
            await Task.yield()
            scrollState.isRecentering = false
        }
    }

    private func navigate(to date: Date) {
        guard let targetWeek = monthAnchorWeek(for: date) else { return }
        scrollState.viewportResizeAnchorRow = nil
        scrollState.input?.cancel()
        scrollState.lastMovementDirection = nil

        let targetIndex = index(of: targetWeek)
        let currentIndex = Int(scrollState.latestWeekOffset.rounded())
        let currentWeek = week(at: currentIndex)
        let distance = abs(targetIndex - currentIndex)
        let maximumTopRow = Self.virtualWeekRange.upperBound - Self.visibleWeekCount + 1
        let animate = !reduceMotion && store.settings.animates(.calendarScroll)

        if distance == 0, abs(scrollState.latestWeekOffset - CGFloat(targetIndex)) < 0.001 {
            session.topWeek = LocalDay(targetWeek, timeZone: calendar.timeZone)
            return
        }
        if (Self.virtualWeekRange.lowerBound...maximumTopRow).contains(targetIndex), distance <= 10 {
            let navigationRange = CalendarScrollPolicy.cacheWindowCovering(
                currentTop: currentIndex,
                targetTop: targetIndex,
                cacheCount: Self.weekCount,
                visibleCount: Self.visibleWeekCount,
                limits: Self.virtualWeekRange
            )
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                loadedWeekRange = navigationRange
            }
            // Arrows, Today and trackpad gestures share the same cancellable
            // animation. A new input takes over the actual current position.
            if let input = scrollState.input, input.enclosingScrollView != nil {
                input.scroll(to: targetIndex)
            } else {
                scroll(to: targetIndex)
            }
            return
        }

        let direction: CGFloat = targetWeek >= currentWeek ? 1 : -1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            timelineAnchorWeek = targetWeek
            // A distant jump can keep logical row zero unchanged. Publish the
            // new month and saved week even if no scroll-geometry event follows.
            scrollState.lastReportedMonth = monthStart(for: date)
            onVisibleMonthChange(scrollState.lastReportedMonth)
            session.topWeek = LocalDay(targetWeek, timeZone: calendar.timeZone)
            loadedWeekRange = Self.initialLoadedWeekRange
            renderedWeeks = Self.initialRows
            recenter()
            scrollState.latestWeekOffset = 0
            scrollState.lastMovementDirection = nil
            navigationOffset = animate ? direction * 18 : 0
            navigationOpacity = animate ? 0 : 1
        }

        guard animate else { return }
        Task { @MainActor in
            await Task.yield()
            withAnimation(.easeOut(duration: 0.2)) {
                navigationOffset = 0
                navigationOpacity = 1
            }
        }
    }

    private func recenter() {
        // The anchor week changes, but the native document keeps the same
        // dimensions. Discard any fractional offset from an interrupted snap.
        if let input = scrollState.input, input.enclosingScrollView != nil {
            input.scroll(to: 0, recentering: true)
        } else {
            scroll(to: 0)
        }
    }

    private func scroll(to row: Int) {
        guard let rowHeight = scrollState.lastViewportHeight else { return }
        position.scrollTo(y: CGFloat(row - Self.virtualWeekRange.lowerBound) * rowHeight)
    }

    private func week(at index: Int) -> Date {
        calendar.date(byAdding: .weekOfYear, value: index, to: timelineAnchorWeek)
            ?? timelineAnchorWeek
    }

    private func index(of week: Date) -> Int {
        CalendarScrollPolicy.weekOffset(from: timelineAnchorWeek, to: week, calendar: calendar)
    }

    private func monthAnchorWeek(for date: Date) -> Date? {
        CalendarMonthGrid.dates(containing: monthStart(for: date), calendar: calendar).first
    }

    private func monthStart(for date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private func clampedTopRow(_ row: Int) -> Int {
        let maximumTopRow = Self.virtualWeekRange.upperBound - Self.visibleWeekCount + 1
        return min(max(row, Self.virtualWeekRange.lowerBound), maximumTopRow)
    }

    private var currentSnapshot: CalendarWindowSnapshot? {
        guard let key = snapshotRequest?.key else { return nil }
        return windowCache.snapshotForDisplay(matching: key)
    }

    private func prepareSnapshot() {
        if let request = snapshotRequest { windowCache.prepare(request) }
    }

    private var snapshotRequest: CalendarWindowRequest? {
        let cacheRange = loadedWeekRange
        let firstDate = week(at: cacheRange.lowerBound)
        guard let lastDate = calendar.date(
            byAdding: .day,
            value: (cacheRange.count * 7) - 1,
            to: firstDate
        ) else { return nil }
        let firstDay = LocalDay(firstDate, timeZone: calendar.timeZone)
        let lastDay = LocalDay(lastDate, timeZone: calendar.timeZone)
        return CalendarWindowRequest(
            key: CalendarWindowSnapshot.Key(
                revision: store.dateContentRevision,
                firstDay: firstDay,
                lastDay: lastDay,
                timeZoneIdentifier: calendar.timeZone.identifier,
                firstWeekday: calendar.firstWeekday,
                visibility: visibility
            ),
            items: store.items,
            tags: store.tags
        )
    }
}

/// Keep per-pixel scroll bookkeeping out of SwiftUI's view dependencies.
/// Only the loaded range and visible month publish actual content changes.
private final class CalendarTimelineScrollState {
    weak var input: CalendarMonthScrollInput?
    var latestWeekOffset: CGFloat = 0
    var lastMovementDirection: CalendarScrollDirection?
    var hasEstablishedInitialPosition = false
    var lastNavigationID: UUID?
    var lastReportedMonth: Date
    var isRecentering = false
    var scrollTopInset: CGFloat = 0
    var lastViewportHeight: CGFloat?
    var viewportResizeAnchorRow: Int?

    init(month: Date) { lastReportedMonth = month }
}

private struct CalendarViewportGeometry: Equatable {
    let rowPosition: CGFloat
    let rowHeight: CGFloat
    let topInset: CGFloat
}

struct CalendarMonthTargets {
    let calendar: Calendar
    let timelineAnchorWeek: Date
    let virtualWeekRange: ClosedRange<Int>
    let visibleWeekCount: Int

    func snapRow(for snapshot: CalendarGestureSnapshot, afterMomentum row: CGFloat) -> Int {
        let decision = CalendarScrollPolicy.destination(for: snapshot, in: .month)
        let adjacent: Int?
        switch decision {
        case .adjacentPage(let direction), .momentumPage(let direction):
            adjacent = adjacentMonthRow(from: snapshot.startRow, direction: direction)
        default:
            adjacent = nil
        }
        let candidates: [Int]
        if case .momentumPage = decision {
            candidates = candidateMonthRows(near: row)
        } else {
            candidates = []
        }
        let target = CalendarScrollPolicy.targetIndex(
            for: decision, currentRow: snapshot.currentRow, proposedMomentumRow: row,
            adjacentPageIndex: adjacent, pageCandidates: candidates
        )
        return min(max(target, virtualWeekRange.lowerBound), virtualWeekRange.upperBound - visibleWeekCount + 1)
    }

    private func adjacentMonthRow(
        from startRow: CGFloat,
        direction: CalendarScrollDirection
    ) -> Int? {
        let startMonth = viewportMonth(at: startRow)
        guard let targetMonth = calendar.date(
            byAdding: .month,
            value: direction.rawValue,
            to: startMonth
        ) else { return nil }
        return row(forMonth: targetMonth)
    }

    private func candidateMonthRows(near proposedRow: CGFloat) -> [Int] {
        let projectedMonth = viewportMonth(at: proposedRow)
        let maximumTopRow = virtualWeekRange.upperBound - visibleWeekCount + 1
        return (-1...1).compactMap { monthDelta -> Int? in
            guard let month = calendar.date(
                byAdding: .month,
                value: monthDelta,
                to: projectedMonth
            ), let row = row(forMonth: month),
                  (virtualWeekRange.lowerBound...maximumTopRow).contains(row) else {
                return nil
            }
            return row
        }
    }

    fileprivate func viewportMonth(at row: CGFloat) -> Date {
        let centerDayOffset = Int(((row + 3) * 7).rounded())
        let centerDate = calendar.date(
            byAdding: .day,
            value: centerDayOffset,
            to: timelineAnchorWeek
        ) ?? timelineAnchorWeek
        return calendar.dateInterval(of: .month, for: centerDate)?.start ?? centerDate
    }

    private func row(forMonth month: Date) -> Int? {
        guard let anchor = CalendarMonthGrid.dates(
            containing: calendar.dateInterval(of: .month, for: month)?.start ?? month,
            calendar: calendar
        ).first else { return nil }
        return CalendarScrollPolicy.weekOffset(from: timelineAnchorWeek, to: anchor, calendar: calendar)
    }
}

private struct CalendarMonthScrollBridge: NSViewRepresentable {
    let state: CalendarTimelineScrollState
    let targets: CalendarMonthTargets
    let rowHeight: CGFloat
    let enabled: Bool
    let animated: Bool
    let released: (CalendarGestureSnapshot) -> Void
    let settled: (CGFloat) -> Void

    func makeNSView(context: Context) -> CalendarMonthScrollInput { CalendarMonthScrollInput() }
    func updateNSView(_ view: CalendarMonthScrollInput, context: Context) {
        state.input = view
        view.titlePreview = context.environment[CalendarTitlePreview.self]
        view.configure(self)
    }
    static func dismantleNSView(_ view: CalendarMonthScrollInput, coordinator: ()) { view.stop() }
}

/// Own the entire vertical gesture. On macOS a SwiftUI scroll target can be
/// applied in one step on release, even when it is several weeks away.
final class CalendarMonthScrollInput: NSView {
    fileprivate weak var titlePreview: CalendarTitlePreview?
    private var config: CalendarMonthScrollBridge?
    private let animator = CalendarNativeScrollAnimator()
    private var monitor: Any?
    private var fallback: Timer?
    private var gesture: CalendarScrollGesture?
    private var momentum: CalendarScrollMomentum?
    private(set) var snapTargetRow: Int?
    var snapping: Bool { snapTargetRow != nil }
    var isMoving: Bool { gesture != nil || momentum != nil || snapping }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidHide() {
        super.viewDidHide()
        cancel()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        hideScroller()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.route(event) == true ? nil : event
        }
    }

    fileprivate func configure(_ config: CalendarMonthScrollBridge) {
        if !config.enabled || self.config?.rowHeight != config.rowHeight { cancel() }
        self.config = config
        hideScroller()
    }

    private func hideScroller() {
        enclosingScrollView?.hasVerticalScroller = false
        enclosingScrollView?.verticalScroller?.isHidden = true
    }

    private func row(in scroll: NSScrollView, _ config: CalendarMonthScrollBridge) -> CGFloat {
        CGFloat(config.targets.virtualWeekRange.lowerBound)
            + (scroll.contentView.bounds.minY + scroll.contentInsets.top) / config.rowHeight
    }

    @discardableResult
    func route(_ event: NSEvent, pressedMouseButtons: Int = NSEvent.pressedMouseButtons) -> Bool {
        guard let config, config.enabled, let scroll = enclosingScrollView,
              let window, window === event.window, !isHiddenOrHasHiddenAncestor,
              !event.modifierFlags.contains(.control), pressedMouseButtons == 0,
              scroll.visibleRect.contains(scroll.convert(event.locationInWindow, from: nil)) else { return false }

        if !event.momentumPhase.isEmpty {
            // Residual inertia after a short flick must not fight the snap.
            guard momentum != nil else { return true }
            fallback?.invalidate()
            move(event, in: scroll)
            if !event.momentumPhase.isDisjoint(with: [.ended, .cancelled]) {
                finishMomentum()
            } else if let projected = momentum?.advance(to: row(in: scroll, config),
                                                        time: event.timestamp, grid: .month) {
                finishMomentum(projected: projected)
            } else {
                scheduleFallback(after: CalendarScrollMomentum.inactivityTimeout) { [weak self] in self?.finishMomentum() }
            }
            return true
        }

        let beginning = !event.phase.isDisjoint(with: [.mayBegin, .began])
        let ending = !event.phase.isDisjoint(with: [.ended, .cancelled])
        if beginning || gesture == nil {
            if ending { return true }
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { return false }
            cancel()
            config.state.viewportResizeAnchorRow = nil
            config.state.lastMovementDirection = nil
            gesture = CalendarScrollGesture(row: row(in: scroll, config), time: event.timestamp)
        }

        move(event, in: scroll)
        gesture?.record(row: row(in: scroll, config), time: event.timestamp)
        if ending {
            finish(at: event.timestamp, precise: event.hasPreciseScrollingDeltas && !event.phase.contains(.cancelled))
        } else if event.phase.isEmpty {
            // An unphased mouse wheel has no release event.
            let time = event.timestamp
            scheduleFallback { [weak self] in self?.finish(at: time, precise: false) }
        }
        return true
    }

    private func move(_ event: NSEvent, in scroll: NSScrollView) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : scroll.verticalLineScroll)
        guard delta != 0 else { return }
        let clip = scroll.contentView
        var bounds = clip.bounds
        bounds.origin.y -= delta
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scroll.reflectScrolledClipView(clip)
    }

    private func finish(at time: TimeInterval, precise: Bool) {
        guard let gesture, let config, let scroll = enclosingScrollView else { return }
        let release = gesture.release(row: row(in: scroll, config), time: time, precise: precise)
        self.gesture = nil
        if case .momentumPage = CalendarScrollPolicy.destination(for: release, in: .month) {
            momentum = CalendarScrollMomentum(release: release, time: time)
            config.released(release)
            scheduleFallback { [weak self] in self?.finishMomentum() }
        } else {
            snap(release, velocity: release.releaseVelocity)
        }
    }

    private func finishMomentum(projected: CGFloat? = nil) {
        guard let momentum else { return }
        snap(momentum.release, velocity: momentum.velocity, projected: projected)
    }

    private func scheduleFallback(after delay: TimeInterval = CalendarScrollMomentum.initialWait,
                                  _ action: @escaping @MainActor () -> Void) {
        fallback?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { action() } }
        fallback = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func snap(_ release: CalendarGestureSnapshot, velocity: CGFloat, projected: CGFloat? = nil) {
        guard let config, let scroll = enclosingScrollView else { return }
        fallback?.invalidate()
        momentum = nil
        let current = row(in: scroll, config)
        let targetRow = config.targets.snapRow(for: release, afterMomentum: projected ?? current)
        self.scroll(to: targetRow, velocity: velocity)
    }

    fileprivate func scroll(to targetRow: Int, velocity: CGFloat = 0, recentering: Bool = false) {
        guard let config, let scroll = enclosingScrollView else { return }
        let from = scroll.contentView.bounds.origin
        // The six rows rarely divide into whole pixels. Align only the
        // resting position so text stays as sharp as on initial layout.
        let scale = scroll.window?.backingScaleFactor ?? 1
        let y = CGFloat(targetRow - config.targets.virtualWeekRange.lowerBound) * config.rowHeight
            - scroll.contentInsets.top
        let target = CGPoint(x: from.x, y: (y * scale).rounded() / scale)
        let apply: (CGPoint) -> Void = { [weak scroll] point in
            guard let scroll else { return }
            scroll.contentView.scroll(to: point)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        // During a rebase the old date mapping is still installed. The
        // caller publishes the new month, so don't preview the old one.
        if recentering {
            apply(target)
            return
        }
        let current = row(in: scroll, config)
        snapTargetRow = targetRow
        titlePreview?.destination = config.targets.viewportMonth(at: CGFloat(targetRow))
        let complete = { [weak self] in
            guard let self else { return }
            self.snapTargetRow = nil
            self.config?.settled(CGFloat(targetRow))
            self.titlePreview?.destination = nil
        }
        if config.animated {
            animator.start(from: from, to: target, framesPerSecond: window?.screen?.maximumFramesPerSecond ?? 60,
                           view: scroll, timing: CalendarSnapTiming(distance: CGFloat(targetRow) - current,
                                                                    velocity: velocity, grid: .month),
                           update: apply, completion: complete)
        } else {
            apply(target)
            complete()
        }
    }

    func cancel() {
        fallback?.invalidate()
        fallback = nil
        animator.cancel()
        gesture = nil
        momentum = nil
        if snapping { titlePreview?.destination = nil }
        snapTargetRow = nil
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        cancel()
    }
}
