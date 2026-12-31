import SwiftUI
import SwiftData
import HITListCore

struct TaskListView: View {
    let selection: SidebarItem
    /// The saved filters, for the query of the one on show (its fetch follows it: `tasks(for:…, filterQuery:)`).
    @Query private var savedFilters: [SavedFilter]
    /// The Groups, for whether the store can name a Group's completed tasks by its id (brief 211, `ShowCompletedWindow`).
    @Query private var groups: [Project]
    /// Here, not in the list, so the list's query can follow it (review 154, finding 2(a)); kept from list to list, as
    /// it always was.
    @State private var showCompleted = false
    /// The day Today's query reaches from (`tasks(for:showCompleted:today:)`): a new day, zone or clock builds it again.
    @State private var day = Date()
    /// How many of the newest completed tasks Completed fetches (brief 193, `CompletedPaging`): twice as many each time
    /// its last row comes on screen; back to one page when another list is chosen.
    @State private var completedLimit = CompletedPaging.page
    /// Completed's own field (brief 212, `CompletedSearchField`): what it holds, and what Completed is narrowed by (the
    /// text once it has rested `SearchScreen.feedDelay`, at once when emptied). The screen's own: another list forgets it.
    @State private var completedSearch = ""
    @State private var completedFed = ""
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        // One structure for every list (the Mac's and the iPad's detail column keeps this one view from list to list, and
        // the list's own state with it: its toast and Undo, its animations, its cache, its scroll). Brief 212: Completed's
        // field is the content of an inset that is always there and holds nothing on any other list; the reader lets
        // Completed go back to its top when its words change (second review of 212, C1), and reads nothing elsewhere.
        ScrollViewReader { proxy in
            list
                .safeAreaInset(edge: .top, spacing: 0) {
                    if selection == .completed { completedField(proxy) }
                }
        }
    }

    private var list: some View {
        TaskListContent(selection: selection, showCompleted: $showCompleted, day: day, filterQuery: filterQuery,
                        groupID: ShowCompletedWindow.groupID(for: selection, in: groups),
                        completedLimit: completedLimit, completedSearch: selection == .completed ? completedFed : "",
                        showMoreCompleted: { completedLimit = CompletedPaging.next(after: completedLimit) })
            #if os(iOS)
            // Completed's list puts the keyboard away on a scroll, as Browse's results do; every other list keeps the
            // system's own behaviour (`.automatic`, what it always had).
            .scrollDismissesKeyboard(selection == .completed ? .immediately : .automatic)
            #endif
            .onReceive(CalendarChange.moments) { day = $0 }
            .onChange(of: selection) { _, _ in completedLimit = CompletedPaging.page }
            #if DEBUG || RESPONSE_PROBE
            // Brief 193: the autopilot's Show completed, as the view options' switch sets it.
            .onChange(of: ProbeDriver.shared.order) { _, order in
                if case .showCompleted(let on)? = order?.command { showCompleted = on }
            }
            #endif
    }

    /// Completed's field (brief 212), with its own hooks: opened from search's "All N completed matches" it takes the
    /// words handed over (and, on the Mac and the iPad, the keyboard); opened any other way it is empty; left, it forgets
    /// its words. On the screen's ground, so no row shows through it as the list scrolls under it.
    private func completedField(_ proxy: ScrollViewProxy) -> some View {
        CompletedSearchField(text: $completedSearch)
            // Its own frame only: a background reaches into the safe area by default, and there it covered the large
            // title on the iPhone.
            .background(Theme.background, ignoresSafeAreaEdges: [])
            .followsSystemListMargin()
            .onAppear {
                if let handed = CompletedSearchHandoff.take() { setCompletedSearch(handed) }
            }
            .onDisappear { setCompletedSearch("") }
            .task(id: completedSearch) {
                if completedSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    completedFed = completedSearch
                    return
                }
                try? await Task.sleep(for: SearchScreen.feedDelay)
                guard !Task.isCancelled else { return }
                completedFed = completedSearch
            }
            .onChange(of: completedFed) { _, words in
                completedLimit = CompletedPaging.page
                scrollToNewest(matching: words, proxy)
            }
    }

    /// Completed's words changed (typed, emptied, or handed over): back to its top, where the newest of what it now lists
    /// is (second review of 212, C1: the list kept its place, and the newest matches were above the rows on show). The
    /// newest is asked of the store as Completed orders it (newest completion first); the scroll waits a moment for the list
    /// to take its new rows.
    private func scrollToNewest(matching words: String, _ proxy: ScrollViewProxy) {
        let descriptor = CompletedSearch.newest(TaskOrdering.searchWords(words), limit: 1)
        guard let newest = (try? modelContext.fetch(descriptor))?.first?.id else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            proxy.scrollTo(newest, anchor: .top)
        }
    }

    /// Completed's field and what it narrows by, at once (no rest for words handed over, nor for a field emptied).
    private func setCompletedSearch(_ text: String) {
        completedSearch = text
        completedFed = text
    }

    /// The query of the saved filter on show; nil for any other list.
    private var filterQuery: String? {
        guard case .filter(let id) = selection else { return nil }
        return savedFilters.first { $0.id == id }?.query
    }

    private static let topLevel = #Predicate<TaskItem> { task in task.parent == nil }
    private static let openTopLevel = #Predicate<TaskItem> { task in !task.isCompleted && task.parent == nil }

    /// Due before `bound`, or repeating (where the switches are).
    private static func todaysTasks(before bound: Date) -> Predicate<TaskItem> {
        let soon = dueBefore(bound)
        return #Predicate<TaskItem> { task in task.parent == nil && (task.recurrence != nil || soon.evaluate(task)) }
    }

    private static func openTodaysTasks(before bound: Date) -> Predicate<TaskItem> {
        let soon = dueBefore(bound)
        return #Predicate<TaskItem> { task in
            !task.isCompleted && task.parent == nil && (task.recurrence != nil || soon.evaluate(task))
        }
    }

    /// Dated before `bound` (its own predicate, so the longer ones stay quick to compile).
    private static func dueBefore(_ bound: Date) -> Predicate<TaskItem> {
        let never = Date.distantFuture
        return #Predicate<TaskItem> { task in (task.dueDate ?? never) < bound }
    }

    /// In no Group, and dated or repeating: each its own predicate, since inside a longer one they took the compiler too long
    /// (GitHub's, a year behind this one, gave up on such a one in 0.9.21).
    private static let ungrouped = #Predicate<TaskItem> { task in task.project == nil }
    private static let datedOrRepeating = #Predicate<TaskItem> { task in task.dueDate != nil || task.recurrence != nil }

    /// Dated, or repeating, or in no Group: what is left out is an undated task in a Group that doesn't repeat (a note).
    private static let inboxTasks = #Predicate<TaskItem> { task in
        task.parent == nil && (datedOrRepeating.evaluate(task) || ungrouped.evaluate(task))
    }

    private static let openInboxTasks = #Predicate<TaskItem> { task in
        !task.isCompleted && task.parent == nil && (datedOrRepeating.evaluate(task) || ungrouped.evaluate(task))
    }

    /// The tasks a list can show, fetched rather than filtered from every task (review 154, finding 2(a)), in the order
    /// every list started from (oldest first). Each list's rules then run over these as they ran over every task, so
    /// what a list shows is decided as before: sub-tasks are never rows of their own (`TaskOrdering`, `FilterQuery`), and
    /// completed tasks are rows only in Completed, with Show completed on, or in a saved filter whose query names
    /// completion (`FilterQuery.mentionsCompleted`), which therefore fetches them too.
    /// Today and the Inbox fetch no more than their rules can take (`TaskOrdering.isInToday`, `isInInbox`): a task
    /// that isn't a switch is in Today only when due by the end of `today` (the bound leaves a day to spare, for a list
    /// whose moment moves before its query is built again), in the Inbox only when it has a date or no Group; a switch
    /// repeats, and an opted-in one is today's whatever its date, so every repeating task is fetched.
    /// A saved filter fetches completed tasks only when its query names completion or Show completed is on (brief 193:
    /// every filter fetched all of them, 4,400 after an import of completed tasks, for a query that drops them all).
    /// `filterQuery` is the filter's query; nil (not known) fetches them, as before.
    /// Completed with `completedLimit` fetches only the newest that many (`CompletedPaging`); nil fetches every one.
    /// Completed with `completedWords` (its own field, brief 212) fetches only the completed tasks that hold every word,
    /// in the title or the notes (`CompletedSearch.predicate`): the store narrows, over every completed task.
    static func tasks(for selection: SidebarItem, showCompleted: Bool, today: Date = Date(),
                      calendar: Calendar = .current, filterQuery: String? = nil,
                      completedLimit: Int? = nil, completedWords: [String] = []) -> FetchDescriptor<TaskItem> {
        let predicate: Predicate<TaskItem>
        switch selection {
        case .today:
            let bound = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: today)) ?? .distantFuture
            predicate = showCompleted ? todaysTasks(before: bound) : openTodaysTasks(before: bound)
        case .inbox:
            predicate = showCompleted ? inboxTasks : openInboxTasks
        case .completed:
            predicate = CompletedSearch.predicate(completedWords)
        case .filter:
            predicate = showCompleted || namesCompletion(filterQuery) ? topLevel : openTopLevel
        default:
            predicate = showCompleted ? topLevel : openTopLevel
        }
        var descriptor = FetchDescriptor<TaskItem>(predicate: predicate)
        descriptor.sortBy = [SortDescriptor(\.createdAt)]
        if selection == .completed, let completedLimit {
            descriptor.sortBy = [SortDescriptor(\.completedAt, order: .reverse), SortDescriptor(\.createdAt)]
            descriptor.fetchLimit = completedLimit
        }
        // Every rule asks whether a task is a switch, which reads its labels: in the fetch, not one fault per task.
        // Its checklist too (brief 193): SwiftData read each row's sub-tasks with a query of its own, one per row.
        descriptor.relationshipKeyPathsForPrefetching = [\.labels, \.subtasks]
        return descriptor
    }

    /// Whether a filter's query can list a completed task: it names completion, or it is not known or not valid (then
    /// everything is fetched, as before, and the list says what is wrong with it).
    static func namesCompletion(_ query: String?) -> Bool {
        guard let query, let parsed = try? FilterQuery(query) else { return true }
        return parsed.mentionsCompleted
    }
}

extension TaskListView {
    /// A Group's, a label's or a filter's section: its title, the date of its first row (which colours and shortens the
    /// header) and its rows in the order given.
    struct DaySection {
        let title: String
        let firstDue: Date?
        var rows: [TaskListRow]
    }

    /// `rows` by the day each is listed under (a red switch under today whatever its date, brief 59), each section where
    /// its first row is, its rows in the order given. Each section's place is kept by its title (review 154, finding
    /// 2(c)): a row joins its section in place, where the section was searched for and copied with every row.
    static func daySections(_ rows: [TaskListRow], now: Date) -> [DaySection] {
        var sections: [DaySection] = []
        var index: [String: Int] = [:]
        for row in rows {
            let due = FlipboardSwitch.listedDueDate(for: row, now: now)
            let title = DueFormatter.sectionTitle(for: due, now: now, style: .dated)
            if let i = index[title] {
                sections[i].rows.append(row)
            } else {
                index[title] = sections.count
                sections.append(DaySection(title: title, firstDue: due, rows: [row]))
            }
        }
        return sections
    }
}

/// A list's screen (`TaskListView`): its rows held between bodies (`ListCache`) and worked out from its own query.
private struct TaskListContent: View {
    let selection: SidebarItem
    @Binding var showCompleted: Bool

    @Environment(\.modelContext) private var context
    @Environment(PopoutController.self) private var popouts
    @Query private var allTasks: [TaskItem]
    /// With Show completed on, where the store can say which completed tasks the list holds: its newest ones, beside
    /// `allTasks`, which then holds its open tasks alone (brief 211, `ShowCompletedWindow`). Nothing otherwise.
    @Query private var recentCompleted: [TaskItem]
    @Query(sort: \Project.sortOrder) private var projects: [Project]
    @Query private var labels: [TaskLabel]
    /// Today's view options → Sort by (brief 61): Priority or Group, remembered for Today alone.
    @AppStorage(Preferences.todaySort, store: AppGroup.defaults) private var storedTodaySort = ""
    /// The Groups that are sorted by hand (round 44).
    @AppStorage(Preferences.groupsByHand, store: AppGroup.defaults) private var storedGroupsByHand = ""
    @Query private var filters: [SavedFilter]
    /// The rows, held between bodies (review 154, finding 2(b)).
    @State private var listing = ListCache<ListingKey, Listing>()
    @State private var editingProject: Project?
    @State private var editingLabel: TaskLabel?
    @State private var editingFilter: SavedFilter?
    @State private var now = Date()
    /// Rows animating out after a completion, each anchored at the due date it had when tapped.
    @State private var completions = CompletionAnimator<Date?>()
    @State private var toast = CompletionToastState()
    /// The shared tasks Today shows among yours (brief 62), and the Shared Tasks Group's (brief 64); nothing while
    /// Shared Tasks is off.
    private var sharedRows: SharedRows { SharedRows.shared }
    /// The Shared Tasks Group's "Sharing…" (brief 64).
    @State private var showSharing = false
    /// Today's calendar events above its tasks (brief 77): none while Settings → General → Calendar events is off.
    private var calendarEvents: CalendarEvents { CalendarEvents.shared }
    /// The events rows are as tall as task rows, Compact rows included.
    @AppStorage(Preferences.compactRows, store: AppGroup.defaults) private var compactRows = Preferences.compactRowsDefault
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// iPhone: the island's "+" is the only way to add; lists show no "Add task" row.
    private var isCompact: Bool { sizeClass == .compact }
    #else
    private let isCompact = false
    #endif

    /// How many completed tasks Completed fetched at most, and the way to fetch a page more (`CompletedPaging`).
    let completedLimit: Int
    let showMoreCompleted: () -> Void
    /// What Completed's own field narrows it by (brief 212), and its words.
    private let completedSearch: String
    private let completedWords: [String]

    /// Whether Show completed's rows are cut to the newest (`ShowCompletedWindow`), and the store's predicate for the
    /// list's completed tasks when it has one.
    private let windowed: Bool
    private let completedPredicate: Predicate<TaskItem>?

    init(selection: SidebarItem, showCompleted: Binding<Bool>, day: Date, filterQuery: String?, groupID: UUID?,
         completedLimit: Int, completedSearch: String = "", showMoreCompleted: @escaping () -> Void) {
        self.selection = selection
        _showCompleted = showCompleted
        self.completedLimit = completedLimit
        self.showMoreCompleted = showMoreCompleted
        let completedWords = selection == .completed ? TaskOrdering.searchWords(completedSearch) : []
        self.completedSearch = completedSearch
        self.completedWords = completedWords
        let windowed = showCompleted.wrappedValue && ShowCompletedWindow.isOn
            && ShowCompletedWindow.cuts(selection, filterQuery: filterQuery)
        let predicate = windowed ? ShowCompletedWindow.completedPredicate(for: selection, day: day, groupID: groupID) : nil
        self.windowed = windowed
        completedPredicate = predicate
        _allTasks = Query(TaskListView.tasks(for: selection, showCompleted: showCompleted.wrappedValue && predicate == nil,
                                             today: day, filterQuery: filterQuery,
                                             completedLimit: CompletedPaging.limit(completedLimit),
                                             completedWords: completedWords))
        _recentCompleted = Query(ShowCompletedWindow.completedPage(predicate))
    }

    private var currentProject: Project? {
        if case .project(let id) = selection { return projects.first { $0.id == id } }
        return nil
    }
    private var currentLabel: TaskLabel? {
        if case .label(let id) = selection { return labels.first { $0.id == id } }
        return nil
    }
    private var currentFilter: SavedFilter? {
        if case .filter(let id) = selection { return filters.first { $0.id == id } }
        return nil
    }

    /// The Shared Tasks Group (brief 64): a Group's screen whose tasks are every shared task, dated or not.
    private var isSharedTasks: Bool { selection == .sharedTasks }

    private var title: String {
        switch selection {
        case .inbox: return "Inbox"
        case .today: return "Today"
        case .upcoming: return "Upcoming"
        case .completed: return "Completed"
        case .filter: return currentFilter?.name ?? "Filter"
        case .project: return isSharedTasks ? SharedTasksGroup.name : currentProject?.name ?? "Group"
        case .label: return currentLabel.map { "@" + $0.name } ?? "Label"
        }
    }

    /// The filter-language query behind each sidebar item. Smart views are just saved queries.
    private var queryString: String {
        switch selection {
        case .inbox: return "no project"
        case .today: return "overdue | today"
        case .upcoming: return "due after: today"
        case .completed: return "completed"
        case .filter: return currentFilter?.query ?? "all"
        case .project: return currentProject.map { "#\"\($0.name)\"" } ?? "all"
        case .label: return currentLabel.map { "@\"\($0.name)\"" } ?? "all"
        }
    }

    struct Group: Identifiable {
        let id: String
        let title: String
        var rows: [TaskListRow]
        /// A day's header with the weekday in three letters, drawn when `title` does not fit (`DayHeadingLine`).
        var shortTitle: String?
        /// The header's colour: "Overdue" red, today green, other days grey.
        var color: Color = Theme.secondaryText
        /// Rows under a header that names their day show only their time.
        var hidesDay = false
        /// A Group's or Shared Tasks' section of a Today sorted by Group (briefs 57, 62, 64): drawn by
        /// `GroupSectionHeader` instead of `title`.
        var heading: GroupSectionHeading?
        /// Today by Group: "Overdue" or the day, above the first section of its half (in its header, not a
        /// section of its own, which left an empty gap on the Mac).
        var banner: String?
        var shortBanner: String?
        /// A set of people's section in the Shared Tasks Group (brief 64): their faces and first names.
        var people: SharedSetHeading?
        /// Today's calendar events, a section of their own (`withEvents`).
        var events: [DayEvent]?
        /// Today: how many tasks are overdue, on the day's own header (`OverdueAbove`).
        var overdueAbove = 0

        /// Today: one of the day's own sections, as opposed to an overdue one.
        var isOfTheDay: Bool { id == "today" || id.hasPrefix("today-") }

        /// What its header is made of, which says how tall it is; nil: it has none.
        var headerKind: String? {
            if events != nil { return "events" }
            if people != nil { return "people" }
            if heading != nil { return banner == nil ? "group" : "day and group" }
            return title.isEmpty ? nil : "day"
        }
    }

    /// Tasks completed here in the last moment, which the list keeps showing until their animation ends.
    private var recentlyCompleted: Set<UUID> { completions.heldIDs }

    /// The shared tasks this list shows (brief 62): Today's, by the same rule as yours; the Shared Tasks Group's, all of
    /// them, dated or not (brief 64). The other lists (a Group, a label, a filter, Completed) are yours alone.
    private func matchedShared() -> [SharedRow] {
        if isSharedTasks { return sharedRows.rows.filter { showCompleted || !$0.filterIsCompleted } }
        guard selection == .today else { return [] }
        return sharedRows.rows.filter { TaskOrdering.isInToday($0, now: now, includeCompleted: showCompleted) }
    }

    /// Lists whose shared rows animate out here after a completion.
    private var showsSharedRows: Bool { selection == .today || isSharedTasks }

    /// Whether a row is still in this list, so a completion settles in place rather than collapsing.
    private func isListed(_ id: UUID) -> Bool {
        currentListing.matched.contains(id)
    }

    /// What the rows are worked out from besides the models they read: which list, its options, the moment and the rows
    /// a completion holds.
    struct ListingKey: Equatable {
        let selection: SidebarItem
        let showCompleted: Bool
        let now: Date
        let sort: ListSort
        let anchors: [UUID: Date?]
        /// The shared tasks this list can show, as they are now. They live in the shared store, not in a query, so
        /// they are compared here: a shared task reopened by Undo once its row had gone changed nothing else the
        /// cache watched, and the row did not come back (round 32, the UI suite's `testSharedTasksAreOneGroup`).
        let shared: [SharedRow]
    }

    /// The list's sections and the ids it matched (its rows before a completion's held ones are added).
    struct Listing {
        let result: Result<[Group], FilterQueryError>
        let matched: Set<UUID>
        /// The next moment one of the query's tasks changes by itself (`ListClock`).
        let moment: Date?
        /// Show completed's rows were cut to the newest: the foot row says so (brief 211).
        var leftOutCompleted = false
    }

    /// The rows: held while nothing they were worked out from has changed (`ListCache`), else worked out again.
    private var currentListing: Listing {
        listing.watch(context)
        let key = ListingKey(selection: selection, showCompleted: showCompleted, now: now, sort: order,
                             anchors: completions.anchors, shared: showsSharedRows ? sharedRows.rows : [])
        let sources = [ListSources.of(allTasks), ListSources.of(projects), ListSources.of(labels), ListSources.of(filters),
                       ListSources.of(recentCompleted)]
        return listing.value(key: key, sources: sources) {
            let windowedMatch = Result { try matchedTasks() }
            let matching = windowedMatch.map(\.items)
            let shared = matchedShared()
            let matched = Set(((try? matching.get()) ?? []).map(\.id)).union(shared.map(\.id))
            return Listing(result: result(from: matching), matched: matched,
                           moment: ListClock.next(after: now, tasks: allTasks, shared: showsSharedRows ? sharedRows.rows : []),
                           leftOutCompleted: (try? windowedMatch.get().leftOut) ?? false)
        }
    }


    /// The list's own tasks by its rules, then, with Show completed on, only its newest completed ones among them
    /// (brief 211): the window, and whether it left any out.
    private func matchedTasks() throws -> (items: [TaskItem], leftOut: Bool) {
        let matched = try listedTasks()
        return windowed ? ShowCompletedWindow.window(matched) : (matched, false)
    }

    private func listedTasks() throws -> [TaskItem] {
        // The Shared Tasks Group holds no task of yours.
        if isSharedTasks { return [] }
        // With Show completed on and a store that can say which completed tasks the list holds: its open tasks and its
        // newest completed ones (brief 211); otherwise the one fetch, as before.
        let fetched = completedPredicate.map {
            ShowCompletedWindow.candidates(open: allTasks, page: recentCompleted, predicate: $0, in: context)
        } ?? allTasks
        // Today and the Inbox follow `TaskOrdering`'s rules rather than a query (an undated task in a
        // Group is a note: never in Today or the Inbox, only in its Group).
        switch selection {
        case .today:
            return fetched.filter { TaskOrdering.isInToday($0, now: now, includeCompleted: showCompleted) }
        case .inbox:
            return TaskOrdering.inbox(fetched, includeCompleted: showCompleted, now: now)
        default: break
        }
        var source = queryString
        if showCompleted, selection != .completed { source = "(\(source)) & (completed | !completed)" }
        let paged = selection == .completed && CompletedPaging.limit(completedLimit) != nil
        let tasks = paged ? CompletedPaging.tasks(fetched: allTasks, limit: completedLimit, words: completedWords,
                                                  in: context) : fetched
        return try FilterQuery(source, now: now).apply(to: tasks, now: now)
    }

    /// Completed's last row came on screen: more of them (`CompletedPaging.next`), when the last fetch was full.
    private func completedRowAppeared(_ id: UUID, in group: Group) {
        guard selection == .completed, CompletedPaging.limit(completedLimit) != nil, id == group.rows.last?.id,
              allTasks.count >= completedLimit else { return }
        showMoreCompleted()
    }

    /// The matched tasks (yours and shared ones) plus the recently completed ones, each under the due date it is
    /// listed at: its own, or while its completion animates the one it had when tapped (a completed recurring task
    /// has already moved to its next date).
    private func placed(_ matched: [TaskItem], shared: [SharedRow]) -> [TaskListRow] {
        let rows = ListRows.rows(own: matched, shared: shared)
        guard !completions.isEmpty else { return rows }
        let held = recentlyCompleted
        let anchors = completions.anchors
        let shown = rows.filter { !held.contains($0.id) }
        let animating = context.heldTasks(anchors.keys).compactMap { task in
            anchors[task.id].map { TaskListRow(.own(task), listedAt: $0, isCompleted: task.isCompleted) }
        } + (showsSharedRows ? sharedRows.rows : []).compactMap { row in
            anchors[row.id].map { TaskListRow(.shared(row), listedAt: $0, isCompleted: row.filterIsCompleted) }
        }
        return FilterQuery.defaultSort(shown + animating)
    }

    private func result(from matching: Result<[TaskItem], Error>) -> Result<[Group], FilterQueryError> {
        do {
            let matched = try matching.get()
            if selection == .completed {
                let sorted = CompletedPaging.ordered(matched)
                // None yet: no section, so the empty state shows (an empty section drew a blank page).
                return .success(sorted.isEmpty ? [] : [Group(id: "completed", title: "", rows: sorted.map { .own($0) })])
            }
            let rows = placed(matched, shared: matchedShared())
            if isSharedTasks { return .success(sharedTasksGroups(rows)) }
            switch selection {
            case .today: return .success(todayGroups(rows))
            case .inbox:
                let sorted = TaskOrdering.sorted(rows, now: now)
                return .success(sorted.isEmpty ? [] : [Group(id: "inbox", title: "", rows: sorted)])
            default: break
            }
            let sections = TaskListView.daySections(rows, now: now)
            if order == .manual {
                // The days' order, for the tasks that nobody has moved.
                let sorted = ManualOrder.ordered(sections.flatMap(\.rows))
                return .success(sorted.isEmpty ? [] : [Group(id: "byHand", title: "", rows: sorted)])
            }
            return .success(sections.map { section in
                // A header that names one day ("Nov 12 · Tomorrow · Thursday", "Nov 13 · Friday") says it for its rows;
                // "Overdue" and "No date" do not.
                let due = section.firstDue
                let singleDay = due != nil && section.title != "Overdue"
                let short = singleDay ? due.map { DueFormatter.dayHeading(for: $0, now: now, shortWeekday: true) } : nil
                return Group(id: section.title, title: section.title, rows: section.rows, shortTitle: short,
                             color: DueFormatter.sectionColor(for: due, now: now), hidesDay: singleDay)
            })
        } catch let error as FilterQueryError {
            return .failure(error)
        } catch {
            return .failure(FilterQueryError(message: error.localizedDescription, position: 0))
        }
    }

    /// Today: "Overdue" (red), then the day, "Oct 31 · Today · Saturday" (green), each by priority then due time.
    /// The day header shows whenever the list isn't empty, so its "Add task" row sits under it.
    /// Sorted by Group (briefs 57, 61), the Overdue block stays on top: its header, then its tasks in Group
    /// sections, then the day's header and the day's tasks in Group sections the same way.
    private func todayGroups(_ rows: [TaskListRow]) -> [Group] {
        if todaySort == .group { return groupedTodayGroups(rows) }
        var overdue: [TaskListRow] = [], today: [TaskListRow] = []
        for row in rows {
            switch TaskOrdering.todaySection(of: row, now: now) {
            case .overdue?: overdue.append(row)
            case .today?: today.append(row)
            case nil: break
            }
        }
        guard !(overdue.isEmpty && today.isEmpty) else { return [] }
        var groups: [Group] = []
        if !overdue.isEmpty {
            groups.append(Group(id: "Overdue", title: "Overdue", rows: TaskOrdering.sorted(overdue, now: now),
                                color: HITColor.dueOverdue))
        }
        groups.append(Group(id: "today", title: DueFormatter.sectionTitle(for: now, now: now, style: .dated),
                            rows: TaskOrdering.sorted(today, now: now), shortTitle: todayShortTitle,
                            color: HITColor.dueToday, hidesDay: true))
        return groups
    }

    /// Today's calendar events (brief 77), all-day first then by time; none in every other list, and none while the
    /// setting is off. They are not tasks: no count, filter or sort takes them.
    private var todayEvents: [DayEvent] {
        selection == .today ? calendarEvents.events(on: now) : []
    }

    /// The card in the "Add task" row is open: the list stays round it when its last task is completed, or the typing would go
    /// with the list (round 44).
    private var cardIsOpen: Bool { popouts.state.isInlineOpen(Self.addRowKey) }
    private static let addRowKey = "list"

    /// Today with events but no tasks, or with its card open: the day's header (and its "Add task" row) still show under the events,
    /// so the list reads as the day's; the iPhone, which has no "Add task" row, shows the events alone.
    private func withDayHeader(_ groups: [Group], events: [DayEvent]) -> [Group] {
        guard groups.isEmpty, selection == .today, !isCompact, !events.isEmpty || cardIsOpen else { return groups }
        return [Group(id: "today", title: DueFormatter.sectionTitle(for: now, now: now, style: .dated), rows: [],
                      shortTitle: todayShortTitle, color: HITColor.dueToday, hidesDay: true)]
    }

    /// Today as it is read from where it opens (`opening`): the calendar's events right above the day's header, under any overdue
    /// tasks, and how many of those there are in that header.
    private func withEvents(_ events: [DayEvent], _ groups: [Group]) -> [Group] {
        guard selection == .today else { return groups }
        var groups = groups
        let day = groups.firstIndex(where: \.isOfTheDay) ?? groups.endIndex
        if day < groups.endIndex {
            groups[day].overdueAbove = groups[..<day].reduce(0) { $0 + $1.rows.count { !$0.filterIsCompleted } }
        }
        if !events.isEmpty { groups.insert(Group(id: "events", title: CalendarEventsHeader.title, rows: [], events: events), at: day) }
        return groups
    }

    /// Today opens at the day, not at what is overdue (George, 2026-12-28: "to the bottom of the page, where your Today tasks actually
    /// reside"); every other list at its top.
    private func opening(of groups: [Group]) -> PageOpening {
        guard selection == .today, let day = groups.firstIndex(where: { $0.events != nil || $0.isOfTheDay }), day > 0 else { return .top }
        return .section(groups[day].id)
    }

    /// The list's sections and rows as it draws them, for `keepsPlace`.
    private func placeSections(_ groups: [Group]) -> [PlaceSection] {
        var sections = groups.map { group in
            PlaceSection(id: group.id, hasHeader: group.headerKind != nil, rows: group.events?.map { "event-\($0.id)" } ?? group.rows.map(\.id.uuidString))
        }
        if selection != .completed, !isCompact { sections.append(PlaceSection(id: "add", hasHeader: false, rows: ["add"])) }
        if currentListing.leftOutCompleted { sections.append(PlaceSection(id: "foot", hasHeader: false, rows: ["foot"])) }
        return sections
    }

    /// Today's header with the weekday in three letters, for when the full one does not fit.
    private var todayShortTitle: String { DueFormatter.dayHeading(for: now, now: now, shortWeekday: true) }

    /// Today's sort: Priority (the flat Overdue and day sections) or Group.
    private var todaySort: ListSort { Preferences.sort(storedTodaySort, offered: ListSort.today) }

    /// What the list is sorted by: Today's choice; a Group's, by date or by hand; Shared Tasks by priority; a label and a filter by date.
    private var order: ListSort {
        if selection == .today { return todaySort }
        if isSharedTasks { return .priority }
        guard case .project(let id) = selection, Preferences.isByHand(id, in: storedGroupsByHand) else { return .date }
        return .manual
    }

    private var groupSortBinding: Binding<ListSort> {
        Binding(get: { order }, set: { sort in
            guard let group = currentProject?.id else { return }
            storedGroupsByHand = Preferences.groupsByHand(storedGroupsByHand, setting: group, byHand: sort == .manual, among: projects.map(\.id))
        })
    }

    private var todaySortBinding: Binding<ListSort> {
        Binding(get: { todaySort }, set: { storedTodaySort = $0.rawValue })
    }

    /// Rows name their Group, except in that Group's own list (Shared Tasks' too) and under its header in a Today
    /// sorted by Group.
    private var showsProjectOnRows: Bool {
        currentProject == nil && !isSharedTasks && !(selection == .today && todaySort == .group)
    }

    /// The Shared Tasks Group's rows (brief 64), priority then date, dated or not. With more than one set of people
    /// (shared lists underneath), a section per set headed by their faces and first names; with one, no sections.
    private func sharedTasksGroups(_ rows: [TaskListRow]) -> [Group] {
        guard !rows.isEmpty else { return [] }
        let me = sharedRows.me
        let lists = SharedSets.ordered(sharedRows.lists, me: me)
        guard lists.count > 1 else { return [Group(id: "shared", title: "", rows: TaskOrdering.sorted(rows, now: now))] }
        let sections = GroupedOrdering.sections(rows, by: .group, groupOrder: lists.map(\.id), now: now) { $0.sharedTask?.listID }
        return sections.map { section in
            let list: SharedList? = if case .group(let id) = section.key { lists.first { $0.id == id } } else { nil }
            return Group(id: "set-\(section.key)", title: "", rows: section.tasks,
                         people: SharedSetHeading(people: list.map { SharedPeople.others(in: $0, me: me) } ?? [],
                                                  count: section.openCount))
        }
    }

    private func groupedTodayGroups(_ rows: [TaskListRow]) -> [Group] {
        // The same section rule as Today by priority (`todayGroups`), so the two never disagree. Shared Tasks after
        // the Groups, "Ungrouped" last (briefs 62, 64).
        let order = ListRows.groupOrder(groups: projects.map(\.id))
        let split = GroupedOrdering.today(rows, by: .group, groupOrder: order, now: now,
                                          sectionOf: { TaskOrdering.todaySection(of: $0, now: now) }) { $0.group }
        guard !split.isEmpty else { return [] }
        func sections(_ sections: [ListSection<ListRowGroup, TaskListRow>], half: String, banner: String,
                      shortBanner: String? = nil, color: Color, hidesDay: Bool) -> [Group] {
            sections.enumerated().map { index, section in
                Group(id: "\(half)-\(section.key)", title: "", rows: section.tasks, color: color, hidesDay: hidesDay,
                      heading: .make(row: section.key, count: section.openCount, projects: projects, now: now),
                      banner: index == 0 ? banner : nil, shortBanner: index == 0 ? shortBanner : nil)
            }
        }
        let day = DueFormatter.sectionTitle(for: now, now: now, style: .dated)
        var groups = sections(split.overdue, half: "overdue", banner: "Overdue", color: HITColor.dueOverdue, hidesDay: false)
        if split.today.isEmpty {
            // The day's header still shows, so its "Add task" row sits under it (as by priority).
            groups.append(Group(id: "today", title: day, rows: [], shortTitle: todayShortTitle, color: HITColor.dueToday,
                                hidesDay: true))
        } else {
            groups += sections(split.today, half: "today", banner: day, shortBanner: todayShortTitle,
                               color: HITColor.dueToday, hidesDay: true)
        }
        return groups
    }

    var body: some View {
        VStack(spacing: 0) {
            SwiftUI.Group {
                switch currentListing.result {
                case .success(let taskGroups):
                    let events = todayEvents
                    let groups = withEvents(events, withDayHeader(taskGroups, events: events))
                    let mixes = showsSharedRows && !sharedRows.rows.isEmpty
                    let hand = order != .manual ? nil
                        : HandSort(rows: taskGroups.first?.rows ?? [], popouts: popouts, context: context, reduceMotion: reduceMotion)
                    if isSharedTasks, !SharedTasksCenter.shared.isOn {
                        // Off: what sharing is, and one button to switch it on and invite (brief 64).
                        SharedTasksOff {
                            SharedTasksCenter.shared.setOn(true)
                            showSharing = true
                        }
                    } else if groups.isEmpty, events.isEmpty, isCompact {
                        // iPhone: one quiet grey line (two while the store is empty); the "+" is right there. It
                        // starts where the rows and headers do, under the title. Brief 209: `EmptyListWords`.
                        StoreEmptiness { storeIsEmpty in
                            let bringing = FirstImportWait.isBringing(storeIsEmpty: storeIsEmpty)
                            EmptyListText(words: completedWords.isEmpty
                                ? EmptyListWords.phone(emptyList, storeIsEmpty: storeIsEmpty, bringing: bringing)
                                : EmptyListWords.completedSearch(completedSearch, card: false)) // brief 212
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listMarginPadding()
                        .padding(.top, HITSpacing.l)
                        .frame(maxHeight: .infinity, alignment: .top)
                    } else if groups.isEmpty, events.isEmpty, !cardIsOpen {
                        StoreEmptiness { storeIsEmpty in
                            let bringing = FirstImportWait.isBringing(storeIsEmpty: storeIsEmpty)
                            let words = completedWords.isEmpty
                                ? EmptyListWords.card(emptyList, storeIsEmpty: storeIsEmpty, bringing: bringing)
                                : EmptyListWords.completedSearch(completedSearch, card: true) // brief 212
                            ContentUnavailableView {
                                Label(words.title, systemImage: words.symbol)
                            } description: {
                                Text(words.detail ?? "")
                            } actions: {
                                if selection != .completed {
                                    Button("Add Task") { popouts.openQuickAdd(addContext) }
                                        .buttonStyle(.hitPrimary)
                                }
                            }
                        }
                        .frame(maxHeight: .infinity)
                    } else {
                        list(groups, mixes: mixes, byHand: hand)
                            .taskRowTools(sortedBy: order, byHand: hand,
                                          sortByHand: currentProject == nil ? nil : { groupSortBinding.wrappedValue = .manual })
                            .keepsPlace(.list(selection, isPushed: isCompact), now: now, opening: opening(of: groups)) { placeSections(groups) }
                    }
                case .failure(let error):
                    ContentUnavailableView {
                        Label("Filter Error", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(error.message)
                        Text(queryString).font(HITType.mono).foregroundStyle(.secondary)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            // An event's read-only card, over Today's list, and Today's one calendar tip (brief 136).
            .calendarEventCards()
            .calendarInTodayTip(isToday: selection == .today)
            // iPhone: drawn by PopoutHost above the island and the "+".
            .completionToast(toast.isVisible ? toast.message : nil, onUndo: undoToast,
                             onDismiss: { withAnimation(HITMotion.exit) { _ = toast.takeAll() } })
        }
        .quickAddEntry(addContext, showsButton: selection != .completed && (!isSharedTasks || SharedTasksCenter.shared.isOn))
        .background(Theme.background)
        // Rows, headers and the empty line on the large title's edge (brief 99).
        .followsSystemListMargin()
        .navigationTitle(title)
        #if os(iOS)
        // Every list's name once, as the system large title (brief 61): a Group's too, with no header under it.
        .navigationBarTitleDisplayMode(.large)
        #endif
        // The filter-lines icon holds the view options and, under a divider, this screen's actions; Settings is
        // the control beside it (`screenChrome`).
        .screenChrome {
            ViewOptionsMenu {
                if selection != .completed {
                    Toggle(isOn: $showCompleted) { Label("Show completed", systemImage: "checkmark.circle") }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                }
                if selection == .today {
                    SortPicker(selection: todaySortBinding, choices: ListSort.today)
                }
                if currentProject != nil {
                    SortPicker(selection: groupSortBinding, choices: ListSort.ownGroup)
                }
                if isSharedTasks {
                    // Who shares these tasks: invite, who is in, leave, the switch (brief 64).
                    Button { showSharing = true } label: { Label("Sharing…", systemImage: "person.2") }
                        .accessibilityIdentifier("sharingButton")
                }
            }
        } menu: {
            if let project = currentProject {
                Button { editingProject = project } label: { Label("Edit Group…", systemImage: "pencil") }
            }
            if let label = currentLabel {
                Button { editingLabel = label } label: { Label("Edit Label…", systemImage: "pencil") }
            }
            if let filter = currentFilter {
                Button { editingFilter = filter } label: { Label("Edit Filter…", systemImage: "pencil") }
            }
        }
        #if os(macOS)
        .toolbar {
            if let filter = currentFilter {
                ToolbarItem(placement: .automatic) {
                    FilterQueryBadge(query: filter.query)
                }
            }
        }
        #endif
        .sheet(item: $editingProject) { ProjectEditorView(project: $0).slateSheet() }
        .sheet(item: $editingLabel) { LabelEditorView(label: $0).slateSheet() }
        .sheet(item: $editingFilter) { FilterEditorView(filter: $0).slateSheet() }
        .sharingSheet(isPresented: $showSharing)
        // No clock at rest (review 154, finding 3): drawn again at the next moment a row changes by itself.
        .listClock(ListClock.soonest(currentListing.moment, ListClock.next(after: now, tasks: [], events: todayEvents)),
                   now: $now)
        .onReceive(CalendarChange.moments) { now = $0 } // brief 82: a new zone or day regroups Today and Overdue at once
        .onAppear {
            CompletionFeedback.shared.prepareSoon()
            sharedRows.start()
            calendarEvents.start()
        }
        // Held rows belong to the list they were completed in.
        .onChange(of: selection) { _, _ in completions.cancelAll() }
    }

    // MARK: - The list

    #if os(macOS)
    /// The Mac's own table (`TaskTable`).
    @ViewBuilder
    private func list(_ groups: [Group], mixes: Bool, byHand hand: HandSort?) -> some View {
        #if DEBUG
        if TaskTableRecord.usesTheSystemsList {
            systemList(groups, mixes: mixes, byHand: hand)
        } else {
            table(groups, byHand: hand)
        }
        #else
        table(groups, byHand: hand)
        #endif
    }

    private func table(_ groups: [Group], byHand hand: HandSort?) -> some View {
        let leftOut = currentListing.leftOutCompleted
        var lines: [TaskTableLine] = []
        for (index, group) in groups.enumerated() {
            if let kind = group.headerKind { lines.append(.header(group.id, section: index, kind: kind)) }
            lines += (group.events ?? []).map(TaskTableLine.event)
            lines += group.rows.map { .row($0, section: index) }
        }
        if selection != .completed { lines.append(.add(InlineAddRow.closedHeight(room: leftOut ? 0 : ListMetrics.addRowRoom))) }
        if leftOut { lines.append(.foot) }
        let rows = TaskTableRows(
            style: { TaskRowStyle(showsProject: showsProjectOnRows, hidesDay: groups[$0].hidesDay, compact: compactRows, now: now) },
            isFlashing: { completions.phase(of: $0) == .pending }, isBusy: { completions.phase(of: $0) != nil }, tomorrow: moveToTomorrow, delete: delete, isByHand: hand != nil,
            cardIsOpen: { popouts.state.isInlineOpen(Self.addRowKey) },
            comes: { line in if case .row(let row, let section) = line { completedRowAppeared(row.id, in: groups[section]) } })
        // A table for each list: no scroll goes on from one to the next. In a stack of its own, or all that is said of it below would be new too.
        return ZStack {
            TaskTable(lines: lines, selection: popouts.listSelection, rows: rows, topOf: completedSearch) { line in
                switch line {
                case .header(_, let section, _): header(of: groups[section])
                case .row(let row, let section):
                    switch row.kind {
                    case .own(let task): self.row(task, in: groups[section], byHand: hand)
                    case .shared(let shared): self.row(shared, in: groups[section])
                    }
                case .event(let event): CalendarEventRow(event: event, now: now)
                case .add: addRow(room: leftOut ? 0 : ListMetrics.addRowRoom)
                case .foot: ShowCompletedFoot().padding(.bottom, ListMetrics.addRowRoom)
                }
            }
            .id(selection)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Theme.background)
    }
    #else
    private func list(_ groups: [Group], mixes: Bool, byHand hand: HandSort?) -> some View { systemList(groups, mixes: mixes, byHand: hand) }
    #endif

    private func addRow(room: CGFloat) -> some View { InlineAddRow(context: addContext, key: Self.addRowKey, room: room) }

    #if os(iOS) || DEBUG
    /// The system's list: the iPhone's and the iPad's. (On the Mac the tests lay it over the table.)
    private func systemList(_ groups: [Group], mixes: Bool, byHand hand: HandSort?) -> some View {
        List(selection: popouts.listSelection) {
            ForEach(groups) { group in
                Section {
                    if let events = group.events {
                        ForEach(events) { event in
                            CalendarEventRow(event: event, now: now)
                                .calendarEventListRow(compact: compactRows)
                        }
                    }
                    ListRowsForEach(rows: group.rows, mixes: mixes, byHand: hand) { task in
                        row(task, in: group, byHand: hand)
                            .tag(ListSelection.task(task))
                            .dragsTask(task, byHand: hand != nil)
                            .completionRowBackground(flashing: completions.phase(of: task.id) == .pending)
                            .taskRowSwipes(tomorrow: { moveToTomorrow(.own(task)) }, delete: { delete(.own(task)) })
                            .onAppear { completedRowAppeared(task.id, in: group) }
                    } shared: { shared in
                        row(shared, in: group)
                            .tag(ListSelection.shared(SharedTaskRef(shared)))
                            .dragsTask(shared)
                            .completionRowBackground(flashing: completions.phase(of: shared.id) == .pending)
                            .taskRowSwipes(canWrite: shared.canWrite, tomorrow: { moveToTomorrow(.shared(shared)) }, delete: { delete(.shared(shared)) })
                    }
                } header: {
                    header(of: group)
                }
                // No hairline between the large title and the first row (brief 99: Completed and a
                // one-set Shared Tasks drew one; a section with a header has none).
                .hidesTopSeparatorWithoutHeader(group.headerKind == nil)
            }
            if selection != .completed, !isCompact {
                Section { addRow(room: currentListing.leftOutCompleted ? 0 : ListMetrics.addRowRoom) }
            }
            if currentListing.leftOutCompleted {
                // Brief 211: the newest completed tasks only, and the way to the rest.
                Section { ShowCompletedFoot().padding(.bottom, ListMetrics.addRowRoom) }
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        #else
        // Flat rows on the background with hairline separators, like the Mac (George, build
        // 11: the inset-grouped cards were "a different and worse design").
        .listStyle(.plain)
        .listSectionSpacing(0)
        #endif
        .environment(\.defaultMinListHeaderHeight, 0)
        .slateList()
    }
    #endif

    @ViewBuilder
    private func header(of group: Group) -> some View {
        if group.events != nil {
            CalendarEventsHeader() // a quiet header of their own (brief 77)
        } else if let people = group.people {
            SharedSetHeader(heading: people)
                .listRowInsets(EdgeInsets())
        } else if let heading = group.heading {
            VStack(spacing: 0) {
                if let banner = group.banner {
                    headingLine(banner, short: group.shortBanner, in: group)
                        .zIndex(1) // its button reaches to its foot, which the Group's name lies over
                }
                GroupSectionHeader(heading: heading, belowBanner: group.banner != nil)
            }
            .listRowInsets(EdgeInsets())
        } else if !group.title.isEmpty {
            headingLine(group.title, short: group.shortTitle, in: group)
        }
    }

    // MARK: - Rows

    private func headingLine(_ title: String, short: String?, in group: Group) -> some View {
        DayHeadingLine(full: AttributedString(title), short: short.map { AttributedString($0) }) {
            if group.overdueAbove > 0 {
                Spacer(minLength: HITSpacing.s)
                OverdueAbove(count: group.overdueAbove)
            }
        }
        .taskSectionHeader(color: group.color)
    }

    /// A task's row, in whichever list.
    private func row(_ task: TaskItem, in group: Group, byHand hand: HandSort?) -> some View {
        let phase = completions.phase(of: task.id)
        return TaskRow(task: task, now: now, showProject: showsProjectOnRows,
                       hidesDay: group.hidesDay, completionPhase: phase,
                       byHand: hand, onToggleCompletion: { toggleCompletion(task) })
            .opacity(phase == .animating ? 0 : 1)
    }

    /// A shared task (briefs 62, 64): drawn as yours, the people where labels go and Shared Tasks where a Group sits;
    /// completing goes through the shared store; selecting it opens its editor.
    private func row(_ row: SharedRow, in group: Group) -> some View {
        let phase = completions.phase(of: row.id)
        return SharedTaskListRow(row: row, now: now, showGroup: showsProjectOnRows, hidesDay: group.hidesDay,
                                 completionPhase: phase, onToggleCompletion: { toggleCompletion(row) })
            .opacity(phase == .animating ? 0 : 1)
    }

    /// Carried through, a swipe runs its side's first button: Tomorrow moves the task (brief 183). A move's save plans its reminders again,
    /// and its toast offers Undo (brief 213).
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
                if popouts.task?.id == task.id { popouts.closeTask() }
                TaskActions.delete(task, in: context)
            }
        case .shared(let shared):
            popouts.requestSwipeDelete(title: shared.filterTitle) { try? sharedRows.delete(shared) }
        }
    }

    // MARK: - Completion

    /// Completing saves at once (sync isn't held back by the animation) and keeps the row on screen
    /// while it celebrates, then collapses it. Completing is final until Undo: a tap on a row still in
    /// its animation does nothing (`CompletionAnimator.tap`); only a task showing as completed unchecks,
    /// fading back to normal.
    private func toggleCompletion(_ task: TaskItem) {
        let record = toast.record(for: task.id)
        switch completions.tap(on: task.id, isCompleted: task.isCompleted, undoable: record != nil) {
        case .ignore:
            return
        case .undo:
            // Un-checking a row the toast still offers to undo is that undo (it knows how to put a
            // recurring task's date back).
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

    /// A shared row: completed in the shared store (stamped with who and when, so the others see it), with the same
    /// check, toast and Undo as yours (brief 62). A shared task has no repeat and no switch.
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

    /// Puts tasks back the way they were before they were completed; their rows reappear (or stop
    /// animating out) because they match the list again.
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
                    // Not toggleCompletion: on a recurring task that would advance the date again.
                    TaskActions.reschedule(task, to: due, keepTime: false, in: context)
                }
            }
        }
    }

    /// What the row does once its check has been seen (`Binding.finish`): with Show completed on it stays, else the list closes over it.
    private func finishCompletion(of id: UUID, token: Int) async {
        await $completions.finish(id, token: token, reduceMotion: reduceMotion) { isListed($0) ? .settles : .leaves }
    }

    /// Which list's words an empty screen shows (`EmptyListWords`, brief 209).
    private var emptyList: EmptyListWords.List {
        switch selection {
        case .today: return .today
        case .inbox: return .inbox
        case .upcoming: return .upcoming
        case .completed: return .completed
        case .filter: return .filter
        case .project where isSharedTasks: return .sharedTasks
        case .project, .label: return .other
        }
    }

    /// What a task added here defaults to: Today's date in Today, this project in a project, and so on.
    private var addContext: QuickAddContext {
        switch selection {
        case .inbox: return .inbox
        case .today: return .today
        case .upcoming: return .upcoming
        case .project:
            if isSharedTasks { return .sharedTasks } // into Shared Tasks (brief 64)
            return currentProject.map { .project(name: $0.name, id: $0.id) } ?? .plain
        case .label: return currentLabel.map { .label(name: $0.name) } ?? .plain
        case .filter, .completed: return .plain
        }
    }
}
