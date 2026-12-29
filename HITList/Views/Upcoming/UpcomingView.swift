import SwiftUI
import SwiftData
import HITListCore

/// Todoist-style Upcoming. iPhone (and a narrow iPad): a swipeable week strip over a day-by-day list that
/// starts today, with overdue tasks in a collapsible section on top; the list covers 30 days and grows as
/// you scroll. Mac (and a full-width iPad): a board of seven day columns (`UpcomingBoard`). Shared tasks with a
/// date are rows, dots and cards among yours (brief 62).
struct UpcomingView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The open tasks, oldest first (review 154, finding 2(a)): Upcoming schedules only open ones
    /// (`UpcomingSchedule.isScheduled`) and drops only move open ones (`TaskRescheduling.drop`); a completed task it still
    /// shows while its completion animates comes from `heldTasks`. Sub-tasks stay in, as before, for a drop.
    @Query(UpcomingView.openTasks) private var allTasks: [TaskItem]
    /// The board's or the list's days, held between bodies (review 154, finding 2(b)).
    @State private var listing = ListCache<ListingKey, Listing>()

    static var openTasks: FetchDescriptor<TaskItem> {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted },
                                                   sortBy: [SortDescriptor(\.createdAt)])
        descriptor.relationshipKeyPathsForPrefetching = [\.labels]
        return descriptor
    }

    @Environment(PopoutController.self) private var popouts
    /// The person's text size, before the Week layout's cap: its Overdue list is rows to read, and grows with it.
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.appShell) private var shell
    /// iPhone: the island's "+" is the only way to add; lists show no "Add task" row.
    private var isCompact: Bool { sizeClass == .compact }
    /// iPad at full width and the iPhone Duo's inner display: the board (`showsBoard(idiom:sizeClass:shell:)`).
    private var showsBoard: Bool { Self.showsBoard(idiom: AppShell.currentIdiom, sizeClass: sizeClass, shell: shell) }
    #else
    private let isCompact = false
    private let showsBoard = true
    #endif

    /// The board or the week list. The Mac: the board. iPad: the board at full width. iPhone: the list, whose
    /// landscape Plus/Max sizes are regular too, except on the Duo's inner display (`AppShell.duo`, brief 50),
    /// which has the room for the board whatever size class it reports.
    static func showsBoard(idiom: AppShell.Idiom, sizeClass: UserInterfaceSizeClass?, shell: AppShell?) -> Bool {
        switch idiom {
        case .mac: true
        case .pad: sizeClass == .regular
        case .phone: shell == .duo
        }
    }
    @State private var now = Date()
    /// The board's seven days (Mac, iPad).
    @State private var window = UpcomingWindow()
    @State private var dayCount = max(UpcomingView.pageDays, PagePlaces.shared.place(of: .upcoming)?.days ?? 0)
    @State private var overdueExpanded = true
    /// The week strip's page, in weeks from the current one.
    @State private var visibleWeek: Int? = UpcomingView.keptWeek
    /// The day whose header is at the top of the list.
    @State private var focusedDay: Date? = UpcomingView.keptDay
    /// The toolbar's "Jump to today": bumped there, acted on inside the ScrollViewReader.
    @State private var jumpToTodayRequest = 0
    /// The day a dragged task is hovering over, in the strip or on a header.
    @State private var dropTarget: Date?
    /// The task whose Pick Date popover is open.
    @State private var pickingDateFor: UUID?
    @State private var headers = HeaderPositions()
    @State private var completions = CompletionAnimator<Date?>()
    @State private var toast = CompletionToastState()
    /// "You can see “Trip” but not change it.": a drop or a move a shared list refused, for a moment.
    @State private var refusal: String?
    private var sharedRows: SharedRows { SharedRows.shared }
    /// Each day's calendar events at the top of that day (brief 77); none while the setting is off.
    private var calendarEvents: CalendarEvents { CalendarEvents.shared }
    @AppStorage(Preferences.compactRows, store: AppGroup.defaults) private var compactRows = Preferences.compactRowsDefault
    /// Today's layout or Week (brief 161), kept per device; today's by default.
    @AppStorage(UpcomingLayout.key, store: AppGroup.defaults) private var layoutChoice = UpcomingLayout.defaultValue.rawValue
    private var layout: UpcomingLayout { UpcomingLayout(rawValue: layoutChoice) ?? UpcomingLayout.defaultValue }

    private static let pageDays = 30
    /// The strip's pages: a month back, a year ahead.
    private static let weeks = -4...52
    private let strip = WeekStrip(weekStart: Preferences.weekStartWeekday())

    /// The day and week the strip stood on when the list was left where it opens again (`keepsPlace`), so it need not slide there.
    private static var keptDay: Date? {
        PagePlaces.shared.place(of: .upcoming)?.focus.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: Date())) }
    }
    private static var keptWeek: Int {
        let now = Date()
        return WeekStrip(weekStart: Preferences.weekStartWeekday()).weekOffset(of: keptDay ?? now, from: now)
    }

    private var calendar: Calendar { strip.calendar }
    private var today: Date { calendar.startOfDay(for: now) }
    /// Enough days to reach the end of the strip's last week.
    private var maxDays: Int {
        let end = strip.week(Self.weeks.upperBound + 1, from: today)
        return calendar.dateComponents([.day], from: today, to: end).day ?? 365
    }

    /// Each task, yours or a shared one (brief 62), under the date the list shows it on: its own, or while its
    /// completion animates the one it had when tapped (a completed recurring task has already moved to its next
    /// date), and open while it animates.
    typealias Entry = TaskListRow

    private var entries: [Entry] {
        let anchors = completions.anchors
        let own = tasksWithHeld(anchors).map { task in
            if let anchor = anchors[task.id] {
                return Entry(task: task, filterDueDate: anchor, filterIsCompleted: false)
            }
            return Entry(task: task, filterDueDate: task.dueDate, filterIsCompleted: task.isCompleted)
        }
        let shared = sharedRows.rows.map { row in
            anchors[row.id].map { Entry(.shared(row), listedAt: $0, isCompleted: false) } ?? .shared(row)
        }
        return own + shared
    }

    /// The query's tasks, with those a completion holds that have left it (completed) each in its place among them by
    /// age, so every entry is where it was when the query held every task.
    private func tasksWithHeld(_ anchors: [UUID: Date?]) -> [TaskItem] {
        guard !anchors.isEmpty else { return allTasks }
        let inQuery = Set(allTasks.map(\.id))
        var tasks = allTasks
        for held in context.heldTasks(anchors.keys) where !inQuery.contains(held.id) {
            let place = tasks.firstIndex { $0.createdAt > held.createdAt } ?? tasks.endIndex
            tasks.insert(held, at: place)
        }
        return tasks
    }

    /// What the days are worked out from besides the models they read.
    struct ListingKey: Equatable {
        let showsBoard: Bool
        let window: UpcomingWindow
        let dayCount: Int
        let now: Date
        let overdueExpanded: Bool
        let anchors: [UUID: Date?]
        /// The shared tasks this list can show, as they are now. They live in the shared store, not in a query, so
        /// they are compared here: a shared task reopened by Undo once its row had gone changed nothing else the
        /// cache watched, and the row did not come back (round 32, the UI suite's `testSharedTasksAreOneGroup`).
        let shared: [SharedRow]
    }

    /// The board's columns (Mac, a full-width iPad), or the list's days and the week strip's dots (iPhone), and the next
    /// moment one of the tasks changes by itself (`ListClock`).
    struct Listing {
        let board: UpcomingBoardModel<Entry>?
        let schedule: UpcomingSchedule<Entry>?
        let counts: [Date: Int]
        let moment: Date?
    }

    /// The days: held while nothing they were worked out from has changed (`ListCache`), else worked out again.
    private var currentListing: Listing {
        listing.watch(context)
        let key = ListingKey(showsBoard: showsBoard, window: window, dayCount: dayCount, now: now,
                             overdueExpanded: overdueExpanded, anchors: completions.anchors, shared: sharedRows.rows)
        return listing.value(key: key, sources: [ListSources.of(allTasks)]) {
            let entries = entries
            let moment = ListClock.next(after: now, tasks: allTasks, shared: sharedRows.rows)
            if showsBoard {
                return Listing(board: UpcomingBoardModel(items: entries, window: window, now: now,
                                                         showOverdue: overdueExpanded, calendar: calendar),
                               schedule: nil, counts: [:], moment: moment)
            }
            return Listing(board: nil, schedule: UpcomingSchedule(items: entries, now: now, dayCount: dayCount, calendar: calendar),
                           counts: UpcomingSchedule.counts(of: entries, calendar: calendar), moment: moment)
        }
    }

    var body: some View {
        let listed = currentListing
        VStack(spacing: 0) {
            SwiftUI.Group {
                if layout == .week {
                    week
                } else if let model = listed.board {
                    board(model)
                } else if let schedule = listed.schedule {
                    weekList(schedule, counts: listed.counts)
                }
            }
            // An event's read-only card, over the list or the board (brief 136).
            .calendarEventCards(calendar: calendar)
            // iPhone: drawn by PopoutHost above the island and the "+".
            .completionToast(toast.isVisible ? toast.message : nil, onUndo: undoToast,
                             onDismiss: { withAnimation(HITMotion.exit) { _ = toast.takeAll() } })
        }
        .overlay(alignment: .bottom) {
            if let refusal { RefusalNote(text: refusal).transition(.opacity) }
        }
        .quickAddEntry(.upcoming)
        .background(Theme.background)
        // Rows, headers and the week strip's month on the large title's edge (brief 99).
        .followsSystemListMargin()
        .navigationTitle("Upcoming")
        // One control beside the magnifying glass or gear, as on every screen (brief 184): the layout is the view
        // options' first choice.
        .screenChrome {
            ViewOptionsMenu {
                layoutPicker
                Toggle(isOn: $overdueExpanded) { Label("Show overdue", systemImage: "exclamationmark.circle") }
                // The board always shows seven days.
                if !showsBoard, layout == .tasks {
                    daysShownPicker
                }
            }
        } menu: {
            Button { jumpToToday() } label: { Label("Jump to today", systemImage: "calendar") }
        }
        // No clock at rest (review 154, finding 3): drawn again at the next moment a row or today's event changes.
        .listClock(ListClock.soonest(listed.moment, ListClock.next(after: now, tasks: [], events: events(on: today))),
                   now: $now)
        .onReceive(CalendarChange.moments) { now = $0 } // brief 82: a new zone or day moves the days (and the Mac board) at once
        .onAppear {
            CompletionFeedback.shared.prepareSoon()
            sharedRows.start()
            calendarEvents.start()
            coverEvents()
        }
        // The events reach as far as the list or the board does.
        .onChange(of: dayCount) { _, _ in coverEvents() }
        .onChange(of: window) { _, _ in coverEvents() }
    }

    /// A day's events, in order (none while off): never tasks, so no count, dot or drop takes them.
    private func events(on day: Date) -> [DayEvent] { calendarEvents.events(on: day, calendar: calendar) }

    private func coverEvents() {
        let last = showsBoard ? window.days(now: now, calendar: calendar).last ?? today
            : calendar.date(byAdding: .day, value: dayCount, to: today) ?? today
        calendarEvents.cover(through: last)
    }

    private func jumpToToday() {
        if layout == .week {
            jumpToTodayRequest += 1
        } else if showsBoard {
            withAnimation(reduceMotion ? nil : .snappy) { window.goToToday() }
        } else {
            jumpToTodayRequest += 1
        }
    }

    // MARK: - Layout (brief 161)

    /// The layouts, the view options' first section (brief 184; a button of its own beside them until then), the current
    /// one ticked. The choice takes effect at once and is kept per device (`UpcomingLayout.key`). On the Mac an inline
    /// picker, headed by its label; on the iPhone a section of ticked rows under "Layout" (iOS heads a menu's section only
    /// when its rows are its own: an inline picker's rows came with no heading).
    private var layoutPicker: some View {
        #if os(iOS)
        Section {
            ForEach(UpcomingLayout.allCases) { choice in
                Toggle(isOn: ticks(layout == choice) { layoutChoice = choice.rawValue }) {
                    Label(choice.title(showsBoard: showsBoard), systemImage: choice.symbol(showsBoard: showsBoard))
                }
            }
        } header: {
            Text("Layout")
        }
        #else
        Picker(selection: $layoutChoice) {
            ForEach(UpcomingLayout.allCases) { choice in
                Label(choice.title(showsBoard: showsBoard), systemImage: choice.symbol(showsBoard: showsBoard))
                    .tag(choice.rawValue)
            }
        } label: {
            Text("Layout")
        }
        .pickerStyle(.inline)
        #endif
    }

    /// How far the list reaches. On the iPhone, under its own heading as the layouts are (the three lengths sat
    /// unlabelled under them); the Mac's menu keeps it a submenu, named.
    private var daysShownPicker: some View {
        #if os(iOS)
        Section {
            ForEach(Self.dayCounts, id: \.days) { length in
                Toggle(length.title, isOn: ticks(dayCount == length.days) { dayCount = length.days })
            }
        } header: {
            Text("Days shown")
        }
        #else
        Picker(selection: $dayCount) {
            ForEach(Self.dayCounts, id: \.days) { Text($0.title).tag($0.days) }
        } label: {
            Label("Days shown", systemImage: "calendar.day.timeline.leading")
        }
        #endif
    }

    /// The lengths Upcoming's list can reach.
    struct DayCount: Hashable { let days: Int; let title: String }
    static let dayCounts = [DayCount(days: 14, title: "2 weeks"), DayCount(days: 30, title: "1 month"),
                            DayCount(days: 60, title: "2 months")]

    /// A menu row ticked while `isOn`; choosing it runs `choose` (choosing a ticked row keeps it).
    private func ticks(_ isOn: Bool, choose: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: { isOn }, set: { if $0 { choose() } })
    }

    /// The Week layout: three days on an iPhone, the week's seven where the board would be.
    private var week: some View {
        UpcomingWeekView(entries: entries, now: now, calendar: calendar, strip: strip, wholeWeek: showsBoard,
                         todayRequest: jumpToTodayRequest, readingSize: typeSize,
                         phase: { completions.phase(of: $0) },
                         onToggleCompletion: { toggleCompletion($0) },
                         onOpen: { entry in
                             switch entry.kind {
                             case .own(let task): popouts.listSelection.wrappedValue = .task(task)
                             case .shared(let row): popouts.listSelection.wrappedValue = .shared(SharedTaskRef(row))
                             }
                         })
        // Its header, day names, hours and chips are packed into columns a third of an iPhone wide: they stop at
        // the cap (round 34, brief 173), its hours' height and gutter with them (`@ScaledMetric` reads the cap).
        .dynamicTypeSize(...HITType.controlSizeCap)
    }

    // MARK: - Board

    private func board(_ board: UpcomingBoardModel<Entry>) -> some View {
        UpcomingBoard(board: board, window: $window, now: now, calendar: calendar,
                             events: { events(on: $0) },
                             phase: { completions.phase(of: $0) },
                             onToggleCompletion: { toggleCompletion($0) },
                             onOpen: { open($0) },
                             onDrop: { drop($0, on: $1) },
                             // The floating quick add (a 270 pt column is too narrow for the inline card).
                             onAdd: { popouts.openQuickAdd(.day($0)) },
                             onRescheduleOverdue: { day in
                                 let held = completions.heldIDs
                                 let overdue = board.columns.first { $0.id == .overdue }?.items ?? []
                                 rescheduleAll(overdue.filter { !held.contains($0.id) }, to: day)
                             })
    }

    // MARK: - List

    private func weekList(_ schedule: UpcomingSchedule<Entry>, counts: [Date: Int]) -> some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                WeekStripView(strip: strip, today: today, focusedDay: focusedDay,
                              counts: counts,
                              weeks: Self.weeks, visibleWeek: $visibleWeek, dropTarget: $dropTarget,
                              onDrop: { drop($0, on: $1) }) { day in
                    jump(to: day, schedule: schedule, proxy: proxy)
                }
                Divider()
                list(schedule)
            }
            .onChange(of: jumpToTodayRequest) { _, _ in jump(to: today, schedule: schedule, proxy: proxy) }
        }
    }

    private func list(_ schedule: UpcomingSchedule<Entry>) -> some View {
        let mixes = !sharedRows.rows.isEmpty
        return List(selection: popouts.listSelection) {
            if !schedule.overdue.isEmpty {
                #if os(iOS)
                Section {
                    overdueHeader(schedule.overdue).headerRow()
                    if overdueExpanded {
                        ListRowsForEach(rows: schedule.overdue, mixes: mixes) { row($0) } shared: { sharedRow($0) }
                    }
                }
                #else
                Section {
                    if overdueExpanded {
                        ListRowsForEach(rows: schedule.overdue, mixes: mixes) { row($0) } shared: { sharedRow($0) }
                    }
                } header: {
                    // Outermost, like `headerRow()`: zero insets so the header text starts over the checkboxes.
                    overdueHeader(schedule.overdue).listRowInsets(EdgeInsets())
                }
                #endif
            }
            ForEach(schedule.days) { day in
                #if os(iOS)
                // iPhone: the header is the section's first row, not a pinned header. The week strip
                // already shows the day on top, and a jump lands exactly on the header (a pinned one
                // floats over the top of the rows it is scrolled to).
                Section {
                    dayHeader(day).headerRow()
                    eventRows(day.date)
                    ListRowsForEach(rows: day.items, mixes: mixes) { row($0) } shared: { sharedRow($0) }
                    addRow(day.date, isEmpty: day.items.isEmpty)
                }
                #else
                Section {
                    eventRows(day.date)
                    ListRowsForEach(rows: day.items, mixes: mixes) { row($0) } shared: { sharedRow($0) }
                    addRow(day.date, isEmpty: day.items.isEmpty)
                } header: {
                    dayHeader(day).listRowInsets(EdgeInsets())
                }
                #endif
            }
            if dayCount < maxDays {
                // Reaching the end loads the next month of days.
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .selectionDisabled()
                    .onAppear { dayCount = min(dayCount + Self.pageDays, maxDays) }
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        #else
        .listStyle(.plain)
        .listSectionSpacing(0)
        #endif
        .environment(\.defaultMinListHeaderHeight, 0)
        .slateList()
        #if os(iOS) // the Mac's Upcoming is the board, which always opens on today
        .keepsPlace(.upcoming, now: now, days: dayCount,
                    focus: focusedDay.flatMap { calendar.dateComponents([.day], from: today, to: $0).day }) { placeSections(schedule) }
        #endif
    }

    #if os(iOS)
    /// The list's sections and rows as it draws them: a day's header is its first row.
    private func placeSections(_ schedule: UpcomingSchedule<Entry>) -> [PlaceSection] {
        var sections: [PlaceSection] = []
        if !schedule.overdue.isEmpty {
            let rows = overdueExpanded ? schedule.overdue.map(\.id.uuidString) : []
            sections.append(PlaceSection(id: "overdue", hasHeader: false, rows: ["day-overdue"] + rows))
        }
        for day in schedule.days {
            let name = PagePlaces.day(day.date, calendar: calendar)
            var rows = ["day-\(name)"] + events(on: day.date).map { "event-\($0.id)-\(name)" } + day.items.map(\.id.uuidString)
            if !isCompact || day.items.isEmpty { rows.append("add-\(name)") }
            sections.append(PlaceSection(id: name, hasHeader: false, rows: rows))
        }
        if dayCount < maxDays { sections.append(PlaceSection(id: "more", hasHeader: false, rows: ["more"])) }
        return sections
    }
    #endif

    /// The day's calendar events above its tasks (brief 77): read-only rows, nothing to select, swipe or drag.
    private func eventRows(_ day: Date) -> some View {
        ForEach(events(on: day)) { event in
            CalendarEventRow(event: event, now: now, calendar: calendar)
                .calendarEventListRow(compact: compactRows)
                .id(EventRowID(day: day, event: event.id))
        }
    }

    private func row(_ task: TaskItem) -> some View {
        let phase = completions.phase(of: task.id)
        // The row's own menu and calendar (brief 183: one menu for a task row everywhere), opened here by the swipe's
        // Pick Date too, and moving through this list's way (animated).
        return TaskRow(task: task, now: now, completionPhase: phase,
                       pickingDate: pickingDate(task.id), onMove: { move(task, to: $0) },
                       onDelete: { if popouts.selectedTask?.id == task.id { popouts.selectedTask = nil } },
                       onToggleCompletion: { toggleCompletion(task) })
            .opacity(phase == .animating ? 0 : 1)
            .tag(ListSelection.task(task))
            .completionRowBackground(flashing: phase == .pending)
            .taskRowSwipes(tomorrow: {
                move(task, to: TaskRescheduling.QuickDate.tomorrow.date(now: now, calendar: calendar))
            }, pickDate: { pickingDateFor = task.id }, delete: {
                popouts.requestSwipeDelete(task) {
                    if popouts.selectedTask?.id == task.id { popouts.selectedTask = nil }
                    TaskActions.delete(task, in: context)
                }
            })
            // iPhone: a long press is the context menu, so rows don't drag there (swipe → Pick Date instead).
            #if os(macOS)
            .draggable(TaskRescheduling.dragPayload(for: task.id)) { DragPreview(title: task.title) }
            #endif
    }

    /// A shared task (brief 62): drawn as yours, its list's name where a Group's sits; the same swipes, menu and
    /// calendar, through the shared store; selecting it opens its editor.
    private func sharedRow(_ row: SharedRow) -> some View {
        let phase = completions.phase(of: row.id)
        return SharedTaskListRow(row: row, now: now, completionPhase: phase,
                                 pickingDate: pickingDate(row.id), onMove: { move(row, to: $0) },
                                 onToggleCompletion: { toggleCompletion(row) })
            .opacity(phase == .animating ? 0 : 1)
            .tag(ListSelection.shared(SharedTaskRef(row)))
            .completionRowBackground(flashing: phase == .pending)
            .taskRowSwipes(canWrite: row.canWrite, tomorrow: {
                move(row, to: TaskRescheduling.QuickDate.tomorrow.date(now: now, calendar: calendar))
            }, pickDate: { pickingDateFor = row.id }, delete: {
                popouts.requestSwipeDelete(title: row.filterTitle) { try? sharedRows.delete(row) }
            })
            // iPhone: a long press is the context menu, so rows don't drag there (swipe → Pick Date instead).
            #if os(macOS)
            .draggable(TaskRescheduling.dragPayload(for: row.id)) { DragPreview(title: row.filterTitle) }
            #endif
    }

    /// Whether the row with this id has its calendar open (the swipe's Pick Date, or its menu's Pick Date…).
    private func pickingDate(_ id: UUID) -> Binding<Bool> {
        Binding(get: { pickingDateFor == id },
                set: { open in
                    if open { pickingDateFor = id } else if pickingDateFor == id { pickingDateFor = nil }
                })
    }

    private func overdueHeader(_ overdue: [Entry]) -> some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { overdueExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(HITType.captionBold)
                        .rotationEffect(.degrees(overdueExpanded ? 90 : 0))
                    Text("Overdue")
                    Text("\(overdue.count)").foregroundStyle(Theme.secondaryText)
                }
                .foregroundStyle(HITColor.dueOverdue)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Overdue, \(overdue.count) tasks")
            .accessibilityValue(overdueExpanded ? "Expanded" : "Collapsed")
            Spacer()
            Button("Reschedule all to today") {
                let held = completions.heldIDs
                rescheduleAll(overdue.filter { !held.contains($0.id) }, to: today)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
        }
        .modifier(DayHeaderStyle())
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { headerMoved(.distantPast, to: $0) }
        .onDisappear { headerGone(.distantPast) }
        #if os(iOS)
        .id(HeaderID(day: .distantPast))
        #endif
    }

    private func dayHeader(_ day: UpcomingDay<Entry>) -> some View {
        let isToday = day.date == today
        return HStack(spacing: 6) {
            DayHeadingLine(full: AttributedString(UpcomingFormat.header(for: day.date, now: now, calendar: calendar)),
                           short: AttributedString(UpcomingFormat.header(for: day.date, now: now, shortWeekday: true,
                                                                         calendar: calendar))) {
                if !day.items.isEmpty {
                    Text("\(day.items.count)").foregroundStyle(Theme.secondaryText)
                }
            }
            .foregroundStyle(isToday ? Theme.accent : .primary)
            Spacer()
            if dropTarget == day.date {
                Label("Move here", systemImage: "arrow.down.to.line").labelStyle(.titleAndIcon).foregroundStyle(Theme.accent)
            }
        }
        .modifier(DayHeaderStyle(highlighted: dropTarget == day.date))
        .dropDestination(for: String.self) { items, _ in
            drop(items, on: day.date)
        } isTargeted: { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { dropHover(hovering, on: day.date) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { headerMoved(day.date, to: $0) }
        .onDisappear { headerGone(day.date) }
        #if os(iOS)
        .id(HeaderID(day: day.date))
        #endif
    }

    @ViewBuilder
    private func addRow(_ day: Date, isEmpty: Bool) -> some View {
        if isCompact {
            // iPhone: the "+" adds; an empty day just says so.
            if isEmpty {
                Text("Nothing due")
                    .font(HITType.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .id(AddRowID(day: day))
                    .selectionDisabled()
                    .listRowSeparator(.hidden)
                    .listRowInsetsOnMargin(compact: false)
                    .listRowBackground(Theme.background)
            }
        } else {
            InlineAddRow(context: .day(day), key: "day-\(day.timeIntervalSinceReferenceDate)", note: isEmpty ? "Nothing due" : nil)
                .id(AddRowID(day: day))
                .selectionDisabled()
                .slateRow()
        }
    }

    // MARK: - Week strip ↔ list

    private struct AddRowID: Hashable { let day: Date }
    /// A calendar event's row under its day (brief 77): on the Mac a jump lands on the day's first one.
    private struct EventRowID: Hashable { let day: Date; let event: String }
    /// A day header (`.distantPast` is Overdue's), the iPhone's jump target.
    private struct HeaderID: Hashable { let day: Date }

    /// Where a day's jump lands: iPhone, the day's header row; the Mac (pinned headers), the day's first
    /// calendar event, else its first task, or the add row of an empty day.
    private func scrollTarget(for day: Date, firstItem: UUID?) -> AnyHashable {
        #if os(iOS)
        AnyHashable(HeaderID(day: day))
        #else
        if let event = events(on: day).first { return AnyHashable(EventRowID(day: day, event: event.id)) }
        return firstItem.map { AnyHashable($0) } ?? AnyHashable(AddRowID(day: day))
        #endif
    }

    /// Scrolls the list to a day (see `scrollTarget`). Days before today go to the overdue section.
    private func jump(to day: Date, schedule: UpcomingSchedule<Entry>, proxy: ScrollViewProxy) {
        let animation: Animation? = reduceMotion ? nil : .snappy
        if day < today {
            guard !schedule.overdue.isEmpty else { return }
            overdueExpanded = true
            #if os(iOS)
            withAnimation(animation) { proxy.scrollTo(HeaderID(day: .distantPast), anchor: .top) }
            #else
            withAnimation(animation) { proxy.scrollTo(schedule.overdue[0].id, anchor: .top) }
            #endif
            return
        }
        let index = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        if index >= dayCount {
            // Not loaded yet: grow the list, then scroll once it has laid out.
            dayCount = min(max(dayCount, index + Self.pageDays), maxDays)
            Task { @MainActor in
                await Task.yield()
                withAnimation(animation) { proxy.scrollTo(scrollTarget(for: day, firstItem: nil), anchor: .top) }
            }
            return
        }
        let target = scrollTarget(for: day, firstItem: schedule.days[index].items.first?.id)
        withAnimation(animation) { proxy.scrollTo(target, anchor: .top) }
    }

    /// The pinned header is the topmost one on screen; when that changes, the strip follows.
    private func headerMoved(_ day: Date, to minY: CGFloat) {
        headers.minY[day] = minY
        updateFocusedDay()
    }

    private func headerGone(_ day: Date) {
        headers.minY[day] = nil
        updateFocusedDay()
    }

    private func updateFocusedDay() {
        guard let top = headers.minY.min(by: { $0.value < $1.value })?.key else { return }
        let day: Date? = top == .distantPast ? nil : top
        guard day != focusedDay else { return }
        focusedDay = day
        let week = strip.weekOffset(of: day ?? today, from: today)
        if week != visibleWeek, Self.weeks.contains(week) {
            withAnimation(reduceMotion ? nil : .snappy) { visibleWeek = week }
        }
    }

    // MARK: - Actions

    /// Reschedules dropped tasks onto `day`, keeping their times (`TaskRescheduling.drop`); a dropped shared task
    /// changes its date in the shared store, or stays put with a word when its list is view-only for you
    /// (`SharedRows.drop`, brief 62). Days before today don't take drops.
    private func drop(_ payload: [String], on day: Date) -> Bool {
        dropTarget = nil
        let moved = withAnimation(reduceMotion ? nil : .snappy) {
            TaskRescheduling.drop(payload, on: day, among: allTasks, now: now, calendar: calendar, in: context)
        }
        var shared: (moved: [SharedRow], refusal: String?) = ([], nil)
        let sharedMoves = popouts.sharedMoves(of: TaskRescheduling.taskIDs(in: payload)) {
            shared = withAnimation(reduceMotion ? nil : .snappy) {
                sharedRows.drop(payload, on: day, now: now, calendar: calendar)
            }
        }
        if let refused = shared.refusal { showRefusal(refused) }
        if !moved.isEmpty { rescheduleNotifications() }
        popouts.showMoves(moved, shared: sharedMoves, now: now, calendar: calendar) // its toast offers Undo (brief 213)
        return !moved.isEmpty || !shared.moved.isEmpty
    }

    private func open(_ entry: Entry) {
        switch entry.kind {
        case .own(let task): popouts.selectedTask = task
        case .shared(let row): popouts.openShared(SharedTaskRef(row))
        }
    }

    /// A shared task to `day` (nil: no date), keeping its time, with the move's toast (brief 213); a word if its list won't
    /// take the change.
    private func move(_ row: SharedRow, to day: Date?) {
        do {
            try withAnimation(reduceMotion ? nil : .snappy) {
                _ = try popouts.moveShared(row, to: day, calendar: calendar, now: now)
            }
        } catch let refusal as SharedRows.Refusal where refusal != .gone {
            showRefusal(refusal.localizedDescription)
        } catch {}
    }

    private func showRefusal(_ text: String) {
        withAnimation(HITMotion.enter(reduceMotion: reduceMotion)) { refusal = text }
        Task {
            try? await Task.sleep(for: .seconds(3))
            withAnimation(HITMotion.exit(reduceMotion: reduceMotion)) { if refusal == text { refusal = nil } }
        }
    }

    private func dropHover(_ hovering: Bool, on day: Date) {
        if hovering, day >= today { dropTarget = day } else if dropTarget == day { dropTarget = nil }
    }

    /// A task of yours to `day` (nil: no date) from its row (swipe, menu, calendar), animated; its save plans its
    /// reminders again (`NotificationScheduler.triggers`), as on every list (brief 183), and its toast offers Undo
    /// (brief 213).
    private func move(_ task: TaskItem, to day: Date?) {
        withAnimation(reduceMotion ? nil : .snappy) { _ = popouts.move(task, to: day, in: context, now: now) }
    }

    /// "Reschedule all to today" and the board's Overdue Reschedule: yours, and the shared ones you may change.
    private func rescheduleAll(_ entries: [Entry], to day: Date) {
        let own = entries.compactMap(\.ownTask)
        let shared = entries.compactMap(\.sharedTask).filter(\.canWrite)
        var moved: [TaskActions.Move] = []
        var sharedMoves: [PopoutController.SharedMove] = []
        withAnimation(reduceMotion ? nil : .snappy) {
            moved = TaskRescheduling.reschedule(own, to: day, calendar: calendar, in: context)
            sharedMoves = popouts.sharedMoves(of: shared.map(\.id)) {
                for row in shared { try? sharedRows.reschedule(row, to: day, calendar: calendar) }
            }
        }
        rescheduleNotifications()
        popouts.showMoves(moved, shared: sharedMoves, now: now, calendar: calendar) // one toast, one Undo (brief 213)
    }

    private func rescheduleNotifications() {
        Task { await NotificationScheduler.reschedule(context: context) }
    }

    // MARK: - Completion (the same behaviour as TaskListView)

    private func toggleCompletion(_ entry: Entry) {
        switch entry.kind {
        case .own(let task): toggleCompletion(task)
        case .shared(let row): toggleCompletion(row)
        }
    }

    /// A shared row: completed in the shared store (who and when, so the others see it), with the same check, toast
    /// and Undo as yours. It has no repeat, so it always leaves the list.
    private func toggleCompletion(_ row: SharedRow) {
        let record = toast.record(for: row.id)
        switch completions.tap(on: row.id, isCompleted: row.task.isCompleted, undoable: record != nil) {
        case .ignore:
            return
        case .undo:
            withAnimation(HITMotion.exit) { toast.remove(row.id) }
            revert(record.map { [$0] } ?? [])
            return
        case .uncheck:
            withAnimation(HITMotion.standard) { try? sharedRows.setCompleted(false, row) }
            return
        case .complete:
            break
        }
        do {
            try sharedRows.setCompleted(true, row)
        } catch let refusal as SharedRows.Refusal where refusal != .gone {
            showRefusal(refusal.localizedDescription)
            return
        } catch {
            return
        }
        let token = withAnimation(HITMotion.quick) { completions.begin(row.id, anchor: row.filterDueDate) }
        CompletionFeedback.shared.taskCompleted()
        Task { await collapse(row.id, token: token) }
        showToast(CompletedTask(id: row.id, title: row.filterTitle, revert: .uncomplete))
    }

    private func toggleCompletion(_ task: TaskItem) {
        let record = toast.record(for: task.id)
        switch completions.tap(on: task.id, isCompleted: task.isCompleted, undoable: record != nil) {
        case .ignore:
            return
        case .undo:
            withAnimation(HITMotion.exit) { toast.remove(task.id) }
            revert(record.map { [$0] } ?? [])
            return
        case .uncheck:
            withAnimation(HITMotion.standard) { TaskActions.toggleCompletion(task, in: context) }
            return
        case .complete:
            break
        }

        let revert: CompletedTask.Revert = if task.recurrenceRule != nil, let due = task.dueDate {
            .restoreDueDate(due)
        } else {
            .uncomplete
        }
        // Taken before the roll-over: Undo puts a repeating task's reminder and ticked sub-tasks back too, as in
        // every other list (round 32, brief 157).
        let rollOver: TaskActions.RollOver? = if case .restoreDueDate = revert { TaskActions.RollOver(task) } else { nil }
        let token = withAnimation(HITMotion.quick) { completions.begin(task.id, anchor: task.dueDate) }
        TaskActions.toggleCompletion(task, in: context)
        CompletionFeedback.shared.taskCompleted()
        Task { await finishCompletion(of: task, token: token) }
        showToast(CompletedTask(id: task.id, title: task.title, revert: revert, rollOver: rollOver))
    }

    private func showToast(_ completed: CompletedTask) {
        let generation = withAnimation(HITMotion.enter) { toast.add(completed) }
        AccessibilityNotification.Announcement(toast.message).post()
        Task {
            try? await Task.sleep(for: CompletionToastState.lifetime)
            withAnimation(HITMotion.exit) { _ = toast.expire(generation: generation) }
        }
    }

    private func undoToast() {
        let records = withAnimation(HITMotion.exit) { toast.takeAll() }
        revert(records)
    }

    private func revert(_ records: [CompletedTask]) {
        withAnimation(HITMotion.standard) {
            for record in records {
                completions.cancel(record.id)
                if let shared = sharedRows.row(record.id) {
                    // Reopened in the shared store: the others see it back too.
                    if shared.task.isCompleted { try? sharedRows.setCompleted(false, shared) }
                    continue
                }
                guard let task = context.storedTask(record.id) else { continue }
                if Flipboard.undo(record, on: task, in: context) { continue } // the whole roll-over goes back
                switch record.revert {
                case .uncomplete:
                    if task.isCompleted { TaskActions.toggleCompletion(task, in: context) }
                case .restoreDueDate(let due):
                    TaskActions.reschedule(task, to: due, keepTime: false, in: context)
                }
            }
        }
    }

    /// Check, strike and flash, then the row fades and the gap closes. A recurring task, which is still
    /// open on its next date, just moves to that day instead.
    private func finishCompletion(of task: TaskItem, token: Int) async {
        let id = task.id
        try? await Task.sleep(for: CompletionMotion.hold)
        if !task.isCompleted, task.dueDate != nil {
            withAnimation(reduceMotion ? nil : .snappy) { _ = completions.remove(id, token: token) }
            return
        }
        await collapse(id, token: token, waited: true)
    }

    /// The row fades and the gap closes (`waited`: the check and flash have already had their moment).
    private func collapse(_ id: UUID, token: Int, waited: Bool = false) async {
        if !waited { try? await Task.sleep(for: CompletionMotion.hold) }
        guard withAnimation(HITMotion.exit, { completions.collapse(id, token: token) }) else { return }
        try? await Task.sleep(for: CompletionMotion.collapseSettle)
        if reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { _ = completions.remove(id, token: token) }
        } else {
            withAnimation(HITMotion.standard) { _ = completions.remove(id, token: token) }
        }
    }
}

/// Where each visible section header sits, written on every scroll frame. A plain class so writing it
/// doesn't redraw the view; only a change of the top day does.
private final class HeaderPositions {
    var minY: [Date: CGFloat] = [:]
}

/// Slate background for pinned section headers, so rows don't show through them. Tinted while a
/// dragged task hovers over it.
private struct DayHeaderStyle: ViewModifier {
    var highlighted = false

    func body(content: Content) -> some View {
        // The same type and padding as every other list's headers (`taskSectionHeader`), plus the drop tint.
        content
            .font(HITType.listSectionHeader)
            .textCase(nil)
            .listMarginPadding()
            .padding(.top, ListMetrics.headerTop)
            .padding(.bottom, ListMetrics.headerBottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background)
            .background(Theme.accent.opacity(highlighted ? 0.18 : 0))
            // Only the drop target draws a line of its own (the list draws the header's separator).
            .overlay(alignment: .bottom) { Theme.accent.frame(height: highlighted ? 2 : 0) }
            .listRowInsets(EdgeInsets())
    }
}

#if os(iOS)
private extension View {
    /// A day header drawn as the first row of its section (iPhone): not selectable, no separator,
    /// on the slate background.
    func headerRow() -> some View {
        self
            .selectionDisabled()
            .listRowSeparator(.hidden)
            .listRowBackground(Theme.background)
            // Set here, outermost: set only inside `DayHeaderStyle` the zero insets were lost on the way
            // out through the header's drop and geometry modifiers, and the header text sat 17 pt to the
            // right of the checkboxes under it.
            .listRowInsets(EdgeInsets())
    }
}
#endif

extension QuickAddResult {
    /// The result due on `day` (all day) when the text named no date of its own.
    func dueDefaulting(to day: Date) -> QuickAddResult {
        guard dueDate == nil else { return self }
        var result = self
        result.dueDate = day
        result.hasDueTime = false
        return result
    }
}

/// What a dragged row (or board card) looks like under the finger or pointer.
struct DragPreview: View {
    let title: String

    var body: some View {
        Label(title, systemImage: "circle")
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.elevated, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.6)))
            .foregroundStyle(.primary)
            .preferredColorScheme(.dark)
    }
}

extension ListRow where Own == TaskItem, Shared == SharedRow {
    /// A task of yours under the date Upcoming shows it on (`UpcomingView.Entry`).
    init(task: TaskItem, filterDueDate: Date?, filterIsCompleted: Bool) {
        self.init(.own(task), listedAt: filterDueDate, isCompleted: filterIsCompleted)
    }
}

/// A word for a change a shared list refused (brief 62): a capsule at the foot of Upcoming for a moment.
private struct RefusalNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(HITType.footnote)
            .foregroundStyle(HITColor.text)
            .padding(.horizontal, HITSpacing.l)
            .padding(.vertical, HITSpacing.s + 2)
            .background(Theme.elevated, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.separator, lineWidth: 1))
            .padding(.bottom, HITSpacing.xl)
            .accessibilityAddTraits(.updatesFrequently)
            .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}
