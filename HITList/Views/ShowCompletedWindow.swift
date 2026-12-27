import SwiftUI
import SwiftData
import HITListCore

/// Brief 211: Show completed stays small when thousands are done. With the switch on, a list shows its open tasks as
/// it always did and, among them exactly where they always were, its `limit` most recently completed tasks (by the
/// moment of completion, newest first; ties by id; a task with no moment counts as the oldest). A list that holds no
/// more than that shows every one, row for row as 0.9.21 did. When it holds more, its last row says that these are the
/// most recently completed and that older ones are in Completed, and opens Completed (`ShowCompletedFoot`).
///
/// Before (0.9.21), a list showed every completed task it ever held: after an import of 4,400 completed tasks the Inbox
/// opened on struck-through tasks from 2018, switching on took 1.5 s and switching off after scrolling through them
/// held the Mac for half a minute (brief 193's numbers).
///
/// Where the store can say which completed tasks a list holds (Today, the Inbox, a Group whose name names it alone),
/// the list fetches its open tasks as with the switch off and, beside them, only its newest completed ones
/// (`completedPage`, `candidates`): nothing proportional to the store is fetched. A label or a saved filter is read in
/// memory from every task, as before, and cut here (`window`). A saved filter whose own words ask for completed tasks
/// is the person's query and is not cut (`cuts`), nor is Completed itself, which pages (`CompletedPaging`).
enum ShowCompletedWindow {
    /// How many completed tasks a list shows with Show completed on.
    static let limit = 100

    /// On, except in a measuring build launched with `-completedWindowOff YES`, which shows every completed task as
    /// 0.9.21 did, so the old and the new can be timed in one build under the same load (brief 193's way).
    static var isOn: Bool {
        #if DEBUG || RESPONSE_PROBE
        if UserDefaults.standard.bool(forKey: "completedWindowOff") { return false }
        #endif
        return true
    }

    /// Whether the switch's completed rows are cut in this list: not in Completed, and not in a saved filter whose
    /// query names completion (its completed tasks are its own, not the switch's).
    static func cuts(_ selection: SidebarItem, filterQuery: String?) -> Bool {
        switch selection {
        case .completed: return false
        case .filter: return !TaskListView.namesCompletion(filterQuery)
        default: return true
        }
    }

    // MARK: - The rule

    /// Newest completion first, a task with no moment last, ties by id.
    static func newerFirst(_ a: (moment: Date?, id: UUID), _ b: (moment: Date?, id: UUID)) -> Bool {
        switch (a.moment, b.moment) {
        case let (x?, y?) where x != y: return x > y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.id.uuidString < b.id.uuidString
        }
    }

    /// `items` in their order, with only the `keep` most recently completed of the completed ones; and whether any
    /// completed one was left out.
    static func window<Item>(_ items: [Item], keep: Int = limit, isCompleted: (Item) -> Bool, moment: (Item) -> Date?,
                             id: (Item) -> UUID) -> (items: [Item], leftOut: Bool) {
        let completed = items.indices.filter { isCompleted(items[$0]) }
        guard completed.count > keep else { return (items, false) }
        let newest = completed.map { (index: $0, moment: moment(items[$0]), id: id(items[$0])) }
            .sorted { newerFirst(($0.moment, $0.id), ($1.moment, $1.id)) }
            .prefix(keep)
        let kept = Set(newest.map(\.index))
        let items = items.indices.compactMap { index -> Item? in
            isCompleted(items[index]) && !kept.contains(index) ? nil : items[index]
        }
        return (items, true)
    }

    /// The window over a list's own matched tasks.
    static func window(_ tasks: [TaskItem], keep: Int = limit) -> (items: [TaskItem], leftOut: Bool) {
        window(tasks, keep: keep, isCompleted: \.isCompleted, moment: \.completedAt, id: \.id)
    }

    // MARK: - The fetch

    /// The completed tasks a list holds, where the store can say so exactly (each predicate is the list's own rule
    /// for a completed top-level task): Today's due on `day`, the Inbox's dated or in no Group, a Group's by its id.
    /// Nil for every other list (and with the switch off), which then fetches as before.
    static func completedPredicate(for selection: SidebarItem, day: Date, groupID: UUID?,
                                   calendar: Calendar = .current) -> Predicate<TaskItem>? {
        switch selection {
        case .today:
            // A completed task is in Today only on its own day (`TaskOrdering.isInToday`); the query is built again
            // when the day changes (`TaskListView.day`).
            let start = calendar.startOfDay(for: day)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
            let never = Date.distantFuture, ever = Date.distantPast
            let from = #Predicate<TaskItem> { task in (task.dueDate ?? ever) >= start }
            let to = #Predicate<TaskItem> { task in (task.dueDate ?? never) < end }
            return #Predicate<TaskItem> { task in
                task.isCompleted && task.parent == nil && from.evaluate(task) && to.evaluate(task)
            }
        case .inbox:
            // A completed task is never a switch (`FlipboardSwitch.isMember`), so `isInInbox` is: dated, or no Group.
            // In two parts, as Today's is: as one expression it is more than GitHub's compiler (Swift 6.3) will check.
            let inInbox = #Predicate<TaskItem> { task in task.dueDate != nil || task.project == nil }
            return #Predicate<TaskItem> { task in
                task.isCompleted && task.parent == nil && inInbox.evaluate(task)
            }
        case .project:
            guard let groupID else { return nil }
            return #Predicate<TaskItem> { task in task.isCompleted && task.parent == nil && task.project?.id == groupID }
        default:
            return nil
        }
    }

    /// The list's newest completed tasks: one more than it shows, so a page that is full says there are more.
    static func completedPage(_ predicate: Predicate<TaskItem>?) -> FetchDescriptor<TaskItem> {
        var descriptor = FetchDescriptor<TaskItem>(predicate: predicate ?? #Predicate<TaskItem> { _ in false },
                                                   sortBy: [SortDescriptor(\.completedAt, order: .reverse)])
        descriptor.fetchLimit = predicate == nil ? 1 : limit + 1
        descriptor.relationshipKeyPathsForPrefetching = [\.labels, \.subtasks]
        return descriptor
    }

    /// The Group whose completed tasks the store can name by its id: the list's Group when no other Group answers to
    /// its name (a Group's list is `#"name"`, matched without case, `*` a wildcard, "Inbox" also every task in no
    /// Group). Nil when another does, and the Group's list is then read in memory as before.
    static func groupID(for selection: SidebarItem, in projects: [Project]) -> UUID? {
        guard case .project(let id) = selection, let group = projects.first(where: { $0.id == id }) else { return nil }
        let name = group.name
        guard !name.contains("*"), name.caseInsensitiveCompare("inbox") != .orderedSame else { return nil }
        let namesakes = projects.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return namesakes.count == 1 ? id : nil
    }

    /// What the list's rules run over with the switch on: its open tasks and the completed page, with every task
    /// completed at the same moment as the page's edge (so the cut by id sees them all), oldest first as one fetch of
    /// both gave them.
    @MainActor
    static func candidates(open: [TaskItem], page: [TaskItem], predicate: Predicate<TaskItem>,
                           in context: ModelContext) -> [TaskItem] {
        var completed = page
        if page.count > limit {
            let edge = page[limit - 1].completedAt
            let seen = Set(page.map(\.id))
            let ties: FetchDescriptor<TaskItem>
            if let edge {
                ties = FetchDescriptor(predicate: #Predicate { predicate.evaluate($0) && $0.completedAt == edge })
            } else {
                ties = FetchDescriptor(predicate: #Predicate { predicate.evaluate($0) && $0.completedAt == nil })
            }
            completed += ((try? context.fetch(ties)) ?? []).filter { !seen.contains($0.id) }
        }
        return (open + completed).map { ($0.createdAt, $0) }.enumerated()
            .sorted { $0.element.0 != $1.element.0 ? $0.element.0 < $1.element.0 : $0.offset < $1.offset }
            .map(\.element.1)
    }
}

extension EnvironmentValues {
    /// Opens a list in this window's sidebar (the Mac and the iPad; set by `SplitContent`). Nil on the iPhone's tabs,
    /// where a list is pushed on the tab's stack instead.
    @Entry var openList: ((SidebarItem) -> Void)?
}

/// The foot of a list whose completed tasks were cut (`ShowCompletedWindow`): not a task row (no checkbox, swipe,
/// menu, selection or drag), the list's own type in the quiet colour, on the rows' margins. It opens Completed: in the
/// sidebar where there is one, pushed on the tab's stack on the iPhone.
struct ShowCompletedFoot: View {
    @Environment(\.openList) private var openList
    @AppStorage(Preferences.compactRows, store: AppGroup.defaults) private var compactRows = Preferences.compactRowsDefault

    static let words = "These are the 100 most recently completed tasks. Older ones are in Completed."

    var body: some View {
        SwiftUI.Group {
            if let openList {
                Button { openList(.completed) } label: { label(chevron: true) }
                    .buttonStyle(.plain)
            } else {
                // The link draws its own chevron.
                NavigationLink(value: SidebarItem.completed) { label(chevron: false) }
            }
        }
        .listRowInsetsOnMargin(compact: compactRows)
        .listRowSeparator(.hidden, edges: .bottom)
        // The task rows' own ground, not a band of its own.
        .completionRowBackground(flashing: false)
        .selectionDisabled()
        .moveDisabled(true)
        .deleteDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.words)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("showCompletedFoot")
    }

    private func label(chevron: Bool) -> some View {
        HStack(spacing: HITSpacing.s) {
            Text(Self.words)
                .font(HITType.body)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(HITType.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, HITSpacing.s)
        .contentShape(Rectangle())
    }
}
