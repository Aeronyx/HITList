import SwiftUI
import SwiftData
import HITListCore

/// The inbox: every dated task (in any Group) plus undated tasks with no Group, sorted by Priority (one flat
/// list, priority then due date: `TaskOrdering`), by Group, by Date or by hand (view options → Sort by, brief 61;
/// `GroupedOrdering`, `ManualOrder`), under the large title "Inbox" and nothing else (the name once), with an
/// "Inbox zero" state when it's empty and Review Inbox in the view options. Undated tasks in a Group are
/// notes and stay in their Group. Rows, completion, and the undo toast behave as in every other list.
/// Shared tasks with a date are rows here too, among yours (brief 62); sorted by Group they are one section, Shared
/// Tasks, after your Groups and before "Ungrouped" (brief 64).
struct InboxView: View {
    /// Here, not in the list, so the list's query can follow it (review 154, finding 2(a)).
    @State private var showCompleted = false

    var body: some View {
        InboxContent(showCompleted: $showCompleted)
            #if DEBUG || RESPONSE_PROBE
            // Brief 193: the autopilot's Show completed, as the view options' switch sets it.
            .onChange(of: ProbeDriver.shared.order) { _, order in
                if case .showCompleted(let on)? = order?.command { showCompleted = on }
            }
            #endif
    }
}

/// The Inbox's screen (`InboxView`): its rows held between bodies (`ListCache`) and worked out from its own query, the
/// Inbox's tasks as `TaskListView.tasks(for: .inbox, …)` fetches them (top level; open ones unless Show completed).
private struct InboxContent: View {
    @Binding var showCompleted: Bool

    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PopoutController.self) private var popouts
    @Query private var allTasks: [TaskItem]
    /// With Show completed on: the Inbox's newest completed tasks, beside `allTasks`, which then holds its open tasks
    /// alone (brief 211, `ShowCompletedWindow`). Nothing otherwise.
    @Query private var recentCompleted: [TaskItem]
    @Query(sort: \Project.sortOrder) private var projects: [Project]
    /// View options → Sort by, remembered for the Inbox (brief 61), read through `Preferences.sort`.
    @AppStorage(Preferences.inboxSort, store: AppGroup.defaults) private var storedSort = ""
    @AppStorage(Preferences.inboxSortBeforeHand, store: AppGroup.defaults) private var storedSortBeforeHand = ""
    #if os(macOS)
    /// The table knows how tall its rows are before it draws one.
    @AppStorage(Preferences.compactRows, store: AppGroup.defaults) private var compactRows = Preferences.compactRowsDefault
    #endif
    /// The rows, held between bodies (review 154, finding 2(b)).
    @State private var listing = ListCache<ListingKey, Listing>()
    @State private var now = Date()
    /// Rows animating out after a completion, each anchored at the due date it had when tapped.
    @State private var completions = CompletionAnimator<Date?>()
    @State private var toast = CompletionToastState()
    @State private var processing = false
    private var sharedRows: SharedRows { SharedRows.shared }
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPhone: the island's "+" is the only way to add; lists show no "Add task" row.
    private var isCompact: Bool { sizeClass == .compact }
    #else
    private let isCompact = false
    #endif

    /// The store's predicate for the Inbox's completed tasks while Show completed's rows are cut (brief 211).
    private let completedPredicate: Predicate<TaskItem>?

    init(showCompleted: Binding<Bool>) {
        _showCompleted = showCompleted
        let windowed = showCompleted.wrappedValue && ShowCompletedWindow.isOn
        let predicate = windowed ? ShowCompletedWindow.completedPredicate(for: .inbox, day: Date(), groupID: nil) : nil
        completedPredicate = predicate
        _allTasks = Query(TaskListView.tasks(for: .inbox, showCompleted: showCompleted.wrappedValue && predicate == nil))
        _recentCompleted = Query(ShowCompletedWindow.completedPage(predicate))
    }

    /// What the rows are worked out from besides the models they read.
    struct ListingKey: Equatable {
        let showCompleted: Bool
        let now: Date
        let sort: ListSort
        let sortBeforeHand: ListSort
        let anchors: [UUID: Date?]
        /// The shared tasks this list can show, as they are now. They live in the shared store, not in a query, so
        /// they are compared here: a shared task reopened by Undo once its row had gone changed nothing else the
        /// cache watched, and the row did not come back (round 32, the UI suite's `testSharedTasksAreOneGroup`).
        let shared: [SharedRow]
    }

    /// The rows in their sections, the ids the Inbox matched (before a completion's held rows), how many need review,
    /// and the next moment one of them changes by itself (`ListClock`).
    struct Listing {
        let rows: [TaskListRow]
        let sections: [ListSection<ListRowGroup, TaskListRow>]
        let matched: Set<UUID>
        let reviewCount: Int
        let moment: Date?
        /// Show completed's rows were cut to the newest: the foot row says so (brief 211).
        var leftOutCompleted = false
    }

    /// The rows: held while nothing they were worked out from has changed (`ListCache`), else worked out again.
    private var currentListing: Listing {
        listing.watch(context)
        let key = ListingKey(showCompleted: showCompleted, now: now, sort: sort, sortBeforeHand: sortBeforeHand, anchors: completions.anchors,
                             shared: sharedRows.rows)
        return listing.value(key: key, sources: [ListSources.of(allTasks), ListSources.of(projects),
                                                 ListSources.of(recentCompleted)]) {
            let windowed = matchedTasks(), shared = matchedShared()
            let own = windowed.items
            let placed = rows(own: own, shared: shared)
            return Listing(rows: placed, sections: sections(placed),
                           matched: Set(own.map(\.id)).union(shared.map(\.id)),
                           reviewCount: InboxReview.count(allTasks),
                           moment: ListClock.next(after: now, tasks: allTasks, shared: sharedRows.rows),
                           leftOutCompleted: windowed.leftOut)
        }
    }

    /// The Inbox's tasks by its rule; with Show completed on, its open tasks and only its newest completed ones among
    /// them (brief 211), and whether any were left out.
    private func matchedTasks() -> (items: [TaskItem], leftOut: Bool) {
        let fetched = completedPredicate.map {
            ShowCompletedWindow.candidates(open: allTasks, page: recentCompleted, predicate: $0, in: context)
        } ?? allTasks
        let matched = TaskOrdering.inbox(fetched, includeCompleted: showCompleted, now: now)
        return showCompleted && ShowCompletedWindow.isOn ? ShowCompletedWindow.window(matched) : (matched, false)
    }

    /// The shared tasks in the Inbox, by the same rule as yours: dated ones (an undated one stays in its list).
    private func matchedShared() -> [SharedRow] {
        TaskOrdering.inbox(sharedRows.rows, includeCompleted: showCompleted, now: now)
    }

    /// The matched tasks, yours and shared ones, plus the recently completed ones, by priority then due date. Each
    /// is listed at its own date, or while its completion animates the one it had when tapped (a completed
    /// recurring task has already moved to its next date).
    private func rows(own: [TaskItem], shared: [SharedRow]) -> [TaskListRow] {
        let matched = ListRows.rows(own: own, shared: shared)
        guard !completions.isEmpty else { return TaskOrdering.sorted(matched, now: now) }
        let held = completions.heldIDs
        let anchors = completions.anchors
        let shown = matched.filter { !held.contains($0.id) }
        let animating = context.heldTasks(anchors.keys).compactMap { task in
            anchors[task.id].map { TaskListRow(.own(task), listedAt: $0, isCompleted: task.isCompleted) }
        } + sharedRows.rows.compactMap { row in
            anchors[row.id].map { TaskListRow(.shared(row), listedAt: $0, isCompleted: row.filterIsCompleted) }
        }
        return TaskOrdering.sorted(shown + animating, now: now)
    }

    private var sort: ListSort { Preferences.sort(storedSort, offered: ListSort.inbox) }

    private var sortBinding: Binding<ListSort> {
        Binding(get: { sort }, set: { new in
            if new == .manual, sort != .manual { storedSortBeforeHand = sort.rawValue }
            storedSort = new.rawValue
        })
    }

    /// Sorted by hand, the order of the tasks that nobody has moved: what the list was sorted by before.
    private var sortBeforeHand: ListSort { Preferences.sortBeforeHand(storedSortBeforeHand) }

    /// The rows in the chosen sort's sections (`GroupedOrdering`), each in `TaskOrdering`'s order. By Group: your
    /// Groups, then Shared Tasks, then "Ungrouped".
    private func sections(_ rows: [TaskListRow]) -> [ListSection<ListRowGroup, TaskListRow>] {
        let order = ListRows.groupOrder(groups: projects.map(\.id))
        func sections(by sort: ListSort, order inside: (([TaskListRow]) -> [TaskListRow])? = nil) -> [ListSection<ListRowGroup, TaskListRow>] {
            GroupedOrdering.sections(rows, by: sort, groupOrder: order, now: now, order: inside) { $0.group }
        }
        guard sort == .manual else { return sections(by: sort) }
        let before = sections(by: sortBeforeHand).flatMap(\.tasks)
        return sections(by: .manual) { _ in before }
    }

    var body: some View {
        let listed = currentListing
        VStack(spacing: 0) {
            SwiftUI.Group {
                // With the card in the "Add task" row open the list stays round it: the typing would go with the list (round 44).
                if listed.rows.isEmpty, !popouts.state.isInlineOpen(Self.addRowKey) {
                    InboxZeroView()
                        .transition(.opacity)
                } else {
                    list(listed.sections, leftOutCompleted: listed.leftOutCompleted)
                }
            }
            .frame(maxHeight: .infinity)
            // iPhone: drawn by PopoutHost above the island and the "+".
            .completionToast(toast.isVisible ? toast.message : nil, onUndo: undoToast,
                             onDismiss: { withAnimation(HITMotion.exit) { _ = toast.takeAll() } })
        }
        .quickAddEntry(.inbox)
        .background(Theme.background)
        // Rows and headers on the large title's edge (brief 99).
        .followsSystemListMargin()
        .navigationTitle("Inbox")
        #if os(iOS)
        // The name once, as the system large title (brief 61); the count is on Browse's Inbox row and the
        // Mac sidebar.
        .navigationBarTitleDisplayMode(.large)
        #endif
        // Show completed and Sort by behind the filter-lines icon, the only control beside the magnifying glass;
        // reviewing the inbox one task at a time under their divider.
        .screenChrome {
            ViewOptionsMenu {
                Toggle(isOn: $showCompleted) { Label("Show completed", systemImage: "checkmark.circle") }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                SortPicker(selection: sortBinding, choices: ListSort.inbox)
            }
        } menu: {
            if let title = InboxText.reviewMenuItem(count: listed.reviewCount) { Button { processing = true } label: { Label(title, systemImage: "tray.and.arrow.down") } }
        }
        .sheet(isPresented: $processing) {
            InboxProcessView(selectedTask: popouts.selection)
        }
        // No clock at rest (review 154, finding 3): drawn again at the next moment a row changes by itself.
        .listClock(listed.moment, now: $now)
        .onReceive(CalendarChange.moments) { now = $0 } // brief 82's follow-up: a new zone or day shows at once, not at the next minute
        .onAppear {
            CompletionFeedback.shared.prepareSoon()
            sharedRows.start()
        }
    }

    private static let addRowKey = "inbox"

    private func list(_ sections: [ListSection<ListRowGroup, TaskListRow>], leftOutCompleted: Bool) -> some View {
        let hand = sort != .manual ? nil : HandSort(rows: sections.first?.tasks ?? [], popouts: popouts, context: context, reduceMotion: reduceMotion)
        return rows(of: sections, leftOutCompleted: leftOutCompleted, byHand: hand)
            .taskRowTools(sortedBy: sort, byHand: hand, sortByHand: { sortBinding.wrappedValue = .manual })
            .keepsPlace(.inbox, now: now) {
                sections.map { PlaceSection(id: "\($0.key)", hasHeader: $0.key != .all, rows: $0.tasks.map(\.id.uuidString)) }
                    + (isCompact ? [] : [PlaceSection(id: "add", hasHeader: false, rows: ["add"])])
                    + (leftOutCompleted ? [PlaceSection(id: "foot", hasHeader: false, rows: ["foot"])] : [])
            }
    }

    #if os(macOS)
    /// The Mac's own table (`TaskTable`).
    @ViewBuilder
    private func rows(of sections: [ListSection<ListRowGroup, TaskListRow>], leftOutCompleted: Bool, byHand hand: HandSort?) -> some View {
        #if DEBUG
        if TaskTableRecord.usesTheSystemsList {
            systemList(sections, leftOutCompleted: leftOutCompleted, byHand: hand)
        } else {
            table(sections, leftOutCompleted: leftOutCompleted, byHand: hand)
        }
        #else
        table(sections, leftOutCompleted: leftOutCompleted, byHand: hand)
        #endif
    }

    private func table(_ sections: [ListSection<ListRowGroup, TaskListRow>], leftOutCompleted: Bool, byHand hand: HandSort?) -> some View {
        let room = leftOutCompleted ? 0 : ListMetrics.addRowRoom
        var lines: [TaskTableLine] = []
        for (index, section) in sections.enumerated() {
            if section.key != .all { lines.append(.header("\(section.key)", section: index, kind: "group")) }
            lines += section.tasks.map { .row($0, section: index) }
        }
        lines.append(.add(InlineAddRow.closedHeight(room: room)))
        if leftOutCompleted { lines.append(.foot) }
        let rows = TaskTableRows(
            style: { TaskRowStyle(showsProject: sort != .group, hidesDay: sections.indices.contains($0) && Self.namesDay(sections[$0].key), compact: compactRows, now: now) },
            isFlashing: { completions.phase(of: $0) == .pending }, isBusy: { completions.phase(of: $0) != nil }, tomorrow: moveToTomorrow, delete: delete, isByHand: hand != nil,
            cardIsOpen: { popouts.state.isInlineOpen(Self.addRowKey) })
        return TaskTable(lines: lines, selection: popouts.listSelection, rows: rows) { line in
            switch line {
            case .header(_, let section, _): header(of: sections[section])
            case .row(let row, let section):
                switch row.kind {
                case .own(let task): self.row(task, hidesDay: Self.namesDay(sections[section].key), byHand: hand)
                case .shared(let shared): self.row(shared, hidesDay: Self.namesDay(sections[section].key), byHand: hand)
                }
            case .add: InlineAddRow(context: .inbox, key: Self.addRowKey, room: room)
            case .foot: ShowCompletedFoot().padding(.bottom, ListMetrics.addRowRoom)
            case .event: EmptyView()
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Theme.background)
    }
    #else
    private func rows(of sections: [ListSection<ListRowGroup, TaskListRow>], leftOutCompleted: Bool, byHand hand: HandSort?) -> some View {
        systemList(sections, leftOutCompleted: leftOutCompleted, byHand: hand)
    }
    #endif

    #if os(iOS) || DEBUG
    /// The system's list: the iPhone's and the iPad's. (On the Mac the tests lay it over the table.)
    private func systemList(_ sections: [ListSection<ListRowGroup, TaskListRow>], leftOutCompleted: Bool, byHand hand: HandSort?) -> some View {
        let mixes = !sharedRows.rows.isEmpty
        return List(selection: popouts.listSelection) {
            ForEach(sections, id: \.key) { section in
                Section {
                    ListRowsForEach(rows: section.tasks, mixes: mixes, byHand: hand) { task in
                        row(task, hidesDay: Self.namesDay(section.key), byHand: hand)
                            .tag(ListSelection.task(task))
                            .dragsTask(task, byHand: hand != nil)
                            .completionRowBackground(flashing: completions.phase(of: task.id) == .pending)
                            .taskRowSwipes(tomorrow: { moveToTomorrow(.own(task)) }, delete: { delete(.own(task)) })
                    } shared: { shared in
                        row(shared, hidesDay: Self.namesDay(section.key), byHand: hand)
                            .tag(ListSelection.shared(SharedTaskRef(shared)))
                            .dragsTask(shared)
                            .completionRowBackground(flashing: completions.phase(of: shared.id) == .pending)
                            .taskRowSwipes(canWrite: shared.canWrite, tomorrow: { moveToTomorrow(.shared(shared)) }, delete: { delete(.shared(shared)) })
                    }
                } header: {
                    if section.key != .all { header(of: section) }
                }
                // No hairline between the large title and the first row (brief 99): a section with no header drew one.
                .hidesTopSeparatorWithoutHeader(section.key == .all)
            }
            if !isCompact {
                Section { InlineAddRow(context: .inbox, key: Self.addRowKey, room: leftOutCompleted ? 0 : ListMetrics.addRowRoom) }
            }
            if leftOutCompleted {
                // Brief 211: the newest completed tasks only, and the way to the rest.
                Section { ShowCompletedFoot().padding(.bottom, ListMetrics.addRowRoom) }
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
    }
    #endif

    private func header(of section: ListSection<ListRowGroup, TaskListRow>) -> some View {
        GroupSectionHeader(heading: .make(row: section.key, count: section.openCount, projects: projects, now: now))
    }

    /// Rows under a header that names their one day ("Today", "Tomorrow", "Friday, Nov 13") show only their time.
    private static func namesDay(_ key: ListSectionKey<ListRowGroup>) -> Bool {
        switch key {
        case .due(.today), .due(.tomorrow), .due(.day): true
        default: false
        }
    }

    /// A task's row, in whichever list. Rows name their Group except under that Group's own header.
    private func row(_ task: TaskItem, hidesDay: Bool, byHand hand: HandSort?) -> some View {
        let phase = completions.phase(of: task.id)
        return TaskRow(task: task, now: now, showProject: sort != .group, hidesDay: hidesDay, completionPhase: phase,
                       byHand: hand, onToggleCompletion: { toggleCompletion(task) })
            .opacity(phase == .animating ? 0 : 1)
    }

    /// A shared task (briefs 62, 64): drawn as yours, the people where labels go and Shared Tasks where a Group sits
    /// (except under its own header); completing goes through the shared store; selecting it opens its editor.
    private func row(_ row: SharedRow, hidesDay: Bool, byHand hand: HandSort?) -> some View {
        let phase = completions.phase(of: row.id)
        return SharedTaskListRow(row: row, now: now, showGroup: sort != .group, hidesDay: hidesDay, completionPhase: phase,
                                 byHand: hand, onToggleCompletion: { toggleCompletion(row) })
            .opacity(phase == .animating ? 0 : 1)
    }

    /// Carried through, a swipe runs its side's first button: Tomorrow moves the task (brief 183). A move's save plans its reminders again
    /// (`NotificationScheduler.triggers`), as on every list, and its toast offers Undo (brief 213).
    private func moveToTomorrow(_ row: TaskListRow) {
        let tomorrow = TaskRescheduling.QuickDate.tomorrow.date(now: now)
        switch row.kind {
        case .own(let task): popouts.move(task, to: tomorrow, in: context)
        case .shared(let shared): try? popouts.moveShared(shared, to: tomorrow)
        }
    }

    /// And Delete asks.
    private func delete(_ row: TaskListRow) {
        switch row.kind {
        case .own(let task):
            popouts.requestSwipeDelete(task) {
                if popouts.selectedTask?.id == task.id { popouts.selectedTask = nil }
                TaskActions.delete(task, in: context)
            }
        case .shared(let shared):
            popouts.requestSwipeDelete(title: shared.filterTitle) { try? sharedRows.delete(shared) }
        }
    }

    // MARK: - Completion (the same behaviour as TaskListView)

    /// A shared row: completed in the shared store (who and when, so the others see it), with the same check, toast
    /// and Undo as yours.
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
        guard (try? sharedRows.setCompleted(true, row)) != nil else { return }
        let token = withAnimation(HITMotion.quick) { completions.begin(row.id, anchor: row.filterDueDate) }
        CompletionFeedback.shared.taskCompleted()
        Task { await finishCompletion(of: row.id, token: token) }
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

        // A Flipboard switch's row flips instead of completing (brief 59); its toast says "Flipped".
        let completed = Flipboard.completion(for: task)
        let token = withAnimation(HITMotion.quick) { completions.begin(task.id, anchor: task.dueDate) }
        Flipboard.completeRow(task, in: context)
        CompletionFeedback.shared.taskCompleted()
        Task { await finishCompletion(of: task.id, token: token) }
        showToast(completed)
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
                if Flipboard.undo(record, on: task, in: context) { continue } // a flipped switch goes back as it was
                switch record.revert {
                case .uncomplete:
                    if task.isCompleted { TaskActions.toggleCompletion(task, in: context) }
                case .restoreDueDate(let due):
                    TaskActions.reschedule(task, to: due, keepTime: false, in: context)
                }
            }
        }
    }

    /// Once its check has been seen (`Binding.finish`) the row leaves; with Show Completed on it just settles. When it was the last
    /// task, the list gives way to "Inbox zero" once the row is gone.
    private func finishCompletion(of id: UUID, token: Int) async {
        await $completions.finish(id, token: token, reduceMotion: reduceMotion) { currentListing.matched.contains($0) ? .settles : .leaves }
    }
}
