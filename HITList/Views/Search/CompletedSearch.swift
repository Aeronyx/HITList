import Foundation
import SwiftData
import HITListCore

/// Completed tasks found by the store (brief 212): search's few rows and its count, and Completed's own field. A
/// keystroke never walks the completed tasks in memory: George's store holds about five thousand of them after his
/// Todoist import. Each word is asked of the store (`localizedStandardContains`, which SQLite answers case and accent
/// insensitively, as `TaskOrdering.searchFinds` does in memory); the count is a `fetchCount`, the rows are fetches with a
/// limit, newest completion first.
///
/// The rule is search's (`TaskOrdering.matchesSearch`): every word, in the title or the notes. A completed task is never
/// a Flipboard switch (`FlipboardSwitch.isMember` asks for an open one), so no switch is hidden here; sub-tasks stay out.
enum CompletedSearch {
    /// Completed, top-level, and every word in the title or the notes; with `titleOnly`, every word in the title.
    /// The words are search's (`TaskOrdering.searchWords`: each once, at most `searchWordLimit`), whatever is passed.
    static func predicate(_ words: [String], titleOnly: Bool = false) -> Predicate<TaskItem> {
        var predicate = #Predicate<TaskItem> { task in task.isCompleted && task.parent == nil }
        for word in TaskOrdering.searchWords(words.joined(separator: " ")) {
            let before = predicate
            predicate = titleOnly
                ? #Predicate<TaskItem> { task in before.evaluate(task) && task.title.localizedStandardContains(word) }
                : #Predicate<TaskItem> { task in
                    before.evaluate(task)
                        && (task.title.localizedStandardContains(word) || task.notes.localizedStandardContains(word))
                }
        }
        return predicate
    }

    /// The newest `limit` completed tasks that hold every word (in the title alone with `titleOnly`), newest first.
    static func newest(_ words: [String], titleOnly: Bool = false, limit: Int) -> FetchDescriptor<TaskItem> {
        var descriptor = FetchDescriptor<TaskItem>(predicate: predicate(words, titleOnly: titleOnly),
                                                   sortBy: [SortDescriptor(\.completedAt, order: .reverse),
                                                            SortDescriptor(\.createdAt)])
        descriptor.fetchLimit = limit
        descriptor.relationshipKeyPathsForPrefetching = [\.labels, \.subtasks]
        return descriptor
    }

    /// How many completed tasks hold every word.
    static func count(_ words: [String], in context: ModelContext) -> Int {
        guard !words.isEmpty else { return 0 }
        // A query the store could not answer counts nothing (review of 212, C2: it came back as `NSNotFound`).
        let count = (try? context.fetchCount(FetchDescriptor<TaskItem>(predicate: predicate(words)))) ?? 0
        return count == NSNotFound || count < 0 ? 0 : count
    }

    /// The completed tasks search shows (`TaskOrdering.searchCompletedShown`), from two fetches of that many: the
    /// newest title matches, and the newest matches of either kind. When fewer title matches than the cap exist, the
    /// first fetch holds all of them, so the second's newest that are not title matches are the newest notes matches.
    /// Put in order by core's rule (`TaskOrdering.searchCompletedOrder`), which also asks each word again in memory, of
    /// these few rows only.
    static func shown(inTitle: [TaskItem], any: [TaskItem], words given: [String]) -> [TaskItem] {
        let words = TaskOrdering.searchWords(given.joined(separator: " "))
        let seen = Set(inTitle.map(\.id))
        let candidates = (inTitle + any.filter { !seen.contains($0.id) })
            .filter { TaskOrdering.matchesSearch($0, words: words) }
        return Array(TaskOrdering.searchCompletedOrder(candidates, words: words) { $0.completedAt }
            .prefix(TaskOrdering.searchCompletedShown))
    }

    /// The same, fetched now (tests, and a view without its own queries).
    static func shown(_ words: [String], in context: ModelContext) -> [TaskItem] {
        guard !words.isEmpty else { return [] }
        let cap = TaskOrdering.searchCompletedShown
        let inTitle = (try? context.fetch(newest(words, titleOnly: true, limit: cap))) ?? []
        let any = inTitle.count < cap ? (try? context.fetch(newest(words, limit: cap))) ?? [] : []
        return shown(inTitle: inTitle, any: any, words: words)
    }
}

/// The words search carried to Completed (brief 212, item 3): the "All N completed matches" row hands them over, and
/// Completed takes them into its own field as it opens. One at a time, taken once.
///
/// On the Mac (and the iPad) the row hands them over as it is pressed and opens Completed in the sidebar (`openList`);
/// Completed's field then takes the keyboard too (`focuses`), which the sidebar's field had (review of 212, C4). On the
/// iPhone the row is a link on the tab's stack, which runs no code of ours when tapped, so the row offers the words it
/// shows while it is on screen, offers them again whenever they change (review B1), and takes them back when it leaves
/// (review B2); the pushed Completed appears before the row it was pushed from has gone, and takes them first.
@MainActor
enum CompletedSearchHandoff {
    private(set) static var pending: String?
    /// Who offered `pending`: a row withdraws only its own offer, whatever its words have become since.
    private(set) static var owner: UUID?
    /// Completed's field takes the keyboard as it takes the words (the Mac's and the iPad's row).
    private(set) static var focuses = false

    /// The row's words, ready for the next Completed to open. Empty words are no offer.
    static func offer(_ text: String, by owner: UUID? = nil, focus: Bool = false) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if let owner { withdraw(by: owner) }
            return
        }
        pending = text
        self.owner = owner
        focuses = focus
    }

    /// The row left the screen: its offer goes too, unless Completed took it already or another row offered its own.
    static func withdraw(by owner: UUID) {
        guard self.owner == owner else { return }
        pending = nil
        self.owner = nil
        focuses = false
    }

    /// Completed opens: the words handed to it, once.
    static func take() -> String? {
        defer {
            pending = nil
            owner = nil
            focuses = false
        }
        return pending
    }
}
