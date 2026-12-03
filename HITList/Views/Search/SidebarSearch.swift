import SwiftUI
import SwiftData
import HITListCore

extension SidebarItem {
    /// The Mac's search results (brief 66), chosen by typing in the sidebar's search field. A reserved id, as
    /// `.settings` and `.flipboard` are, so the task list's exhaustive switches stay as they are; `ListScreen`
    /// routes it to `SearchScreen` before `TaskListView` ever sees it. No saved filter can have this id.
    static let search = SidebarItem.filter(SeedIdentity.uuid(for: "SidebarItem/search"))
}

/// The Mac sidebar's search (brief 66): what is typed in the field at the top of the sidebar, and where the window
/// goes because of it. Typing shows the results in the detail column (`SidebarItem.search`); emptying the field
/// (Escape, ×, or deleting the last letter) goes back to the screen you were on; choosing anything in the sidebar
/// while a search shows ends the search. One per window (`SplitContent`).
@MainActor
@Observable
final class SidebarSearch {
    /// What the field holds.
    var text = ""
    /// The screen to go back to when the search ends.
    private(set) var returnTo: SidebarItem?
    /// Bumped by ⌘F and by a filter's "Search: …" badge; the field takes the keyboard on each change.
    private(set) var focusRequests = 0

    /// What the field holds, read the way Browse reads it (`SearchIntent`).
    func intent(now: Date = Date()) -> SearchIntent { SearchIntent(text, now: now) }

    /// The field changed: the selection that goes with it. Something typed shows the results, remembering the
    /// screen it came from; nothing typed goes back there (Today when there is nowhere to go back to).
    func selection(afterTextChangeFrom current: SidebarItem?) -> SidebarItem? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard current == .search else { return current }
            defer { returnTo = nil }
            return returnTo ?? .today
        }
        if current != .search { returnTo = current }
        return .search
    }

    /// The sidebar's selection changed: anything but the results ends the search, and the field empties.
    func selectionChanged(to new: SidebarItem?) {
        guard new != .search else { return }
        returnTo = nil
        if !text.isEmpty { text = "" }
    }

    /// Escape in the field: it empties, and `selection(afterTextChangeFrom:)` goes back.
    func clear() { text = "" }

    /// ⌘F.
    func focus() { focusRequests += 1 }

    /// Bumped when Escape in an empty field lets go of the keyboard; the sidebar's rows take it (brief 70).
    private(set) var letGoRequests = 0

    /// Escape in the empty field.
    func letGo() { letGoRequests += 1 }

    /// A saved filter's "Search: …" badge: its query in the field, so the person sees that a filter is a search.
    func show(_ query: String) {
        text = query
        focus()
    }
}

#if DEBUG
extension SidebarSearch {
    /// Debug `-focusSearchAtLaunch YES` (brief 70): the field takes the keyboard as the window opens, as it did on
    /// macOS 27.2, and the window's focus guard stands aside, so a screenshot shows the sidebar unchanged by it.
    static var focusesAtLaunch: Bool { UserDefaults.standard.bool(forKey: "focusSearchAtLaunch") }
}
#endif

extension EnvironmentValues {
    /// The window's sidebar search; nil on iPhone and iPad, which search in Browse, and in offscreen renders.
    @Entry var sidebarSearch: SidebarSearch?
}

/// What the results show for the field's text: Browse's rule (brief 61), on the Mac and the iPhone. Plain text looks
/// through titles and descriptions: its open matches under their count, then a few completed ones (brief 212: at most
/// `TaskOrdering.searchCompletedShown`, found by the store, `CompletedSearch`) and how many completed tasks match in all;
/// a filter query lists what its saved filter would (`FilterQuery.apply`), with "Save as filter…" offered, and no
/// Completed section of this kind (it lists completed tasks only when its words name them, as a saved filter does).
struct SearchResultsModel: Equatable {
    enum Kind: Equatable {
        case empty
        case text(unfinishedQuery: String?)
        case query(String)
    }

    let kind: Kind
    /// Plain text's open matches, or a query's tasks.
    let tasks: [TaskItem]
    /// Plain text's completed matches as shown (at most `TaskOrdering.searchCompletedShown`), and how many there are.
    let completed: [TaskItem]
    let completedCount: Int
    /// The words searched for, which the "All N completed matches" row carries to Completed.
    let text: String

    /// From tasks in memory (tests): every task given, completed ones too, by core's rule.
    init(text: String, tasks all: [TaskItem], now: Date = Date(), calendar: Calendar = .current) {
        switch SearchIntent(text, calendar: calendar, now: now) {
        case .empty:
            self.init(kind: .empty, tasks: [], completed: [], completedCount: 0, text: "")
        case .text(let words, let unfinished):
            let found = TaskOrdering.searchMatches(all, text: words, now: now, calendar: calendar) { $0.completedAt }
            self.init(kind: .text(unfinishedQuery: unfinished), tasks: found.open, completed: found.completed,
                      completedCount: found.completedCount, text: words)
        case .query(let query):
            let tasks = (try? FilterQuery(query, calendar: calendar, now: now).apply(to: all, now: now)) ?? []
            self.init(kind: .query(query), tasks: tasks, completed: [], completedCount: 0, text: query)
        }
    }

    /// Plain text from the store: `open`, the open top-level tasks, searched in memory as before; the completed matches
    /// as the store found them (`TextSearchReader`).
    init(text words: String, unfinishedQuery: String?, open: [TaskItem], completed: [TaskItem], completedCount: Int,
         now: Date = Date(), calendar: Calendar = .current) {
        self.init(kind: .text(unfinishedQuery: unfinishedQuery),
                  tasks: TaskOrdering.search(open.filter { !$0.isCompleted }, text: words, now: now, calendar: calendar),
                  completed: completed, completedCount: completedCount, text: words)
    }

    private init(kind: Kind, tasks: [TaskItem], completed: [TaskItem], completedCount: Int, text: String) {
        self.kind = kind
        self.tasks = tasks
        self.completed = completed
        self.completedCount = completedCount
        self.text = text
    }

    /// The query to save as a filter, when the text is one.
    var query: String? {
        if case .query(let query) = kind { return query }
        return nil
    }

    /// Nothing to list: "No matching tasks".
    var isEmpty: Bool { tasks.isEmpty && completed.isEmpty }

    /// More completed tasks match than are shown: the row that leads to them all in Completed (brief 212, item 3).
    var leadsToCompleted: Bool { completedCount > TaskOrdering.searchCompletedShown }

    /// The completed section's heading.
    static let completedHeading = "Completed"

    /// Under "No matching tasks".
    var emptyMessage: String {
        switch kind {
        case .empty: "Type to search task names and descriptions, or a filter such as #Work or p1."
        case .text(let unfinished?): "Not a filter yet: \(unfinished)"
        case .text(nil): "Search looks through task names and descriptions, completed tasks too."
        case .query: "No task matches this filter."
        }
    }

    /// The count above the open rows (above a query's rows).
    var countLine: String { tasks.count == 1 ? "1 task" : "\(tasks.count) tasks" }
}
