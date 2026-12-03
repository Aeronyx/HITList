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
/// The iPhone's row had been a `NavigationLink(value:)` inside the results' selectable list, which pushed Completed twice
/// for one tap, and ran nothing of ours, so its words had to be offered while it was on screen.
///
/// The row is a button everywhere (second review of 212): pressed, it hands over the words it shows and opens Completed,
/// in the sidebar on the Mac and the iPad (`openList`, where Completed's field also takes the keyboard the sidebar's field
/// had, `focuses`) and on the tab's stack on the iPhone (`pushList`). The words travel with the press: nothing is offered
/// before it and nothing is left behind, so Completed opened any other way starts empty.
@MainActor
enum CompletedSearchHandoff {
    private(set) static var pending: String?
    /// Completed's field takes the keyboard as it takes the words (the Mac's and the iPad's row).
    private(set) static var focuses = false
    /// When the words were handed over: a second press while Completed is still opening opens nothing more.
    private static var handedAt: Date?
    /// How long a hand-over not yet taken holds back another press (two quick taps open Completed once).
    static let opening: TimeInterval = 1

    /// The row was pressed: its words for the Completed it opens. False while an earlier press's Completed is still
    /// opening (its words not yet taken): the caller opens nothing.
    @discardableResult
    static func hand(_ text: String, focus: Bool = false, now: Date = Date()) -> Bool {
        if pending != nil, let handedAt, now.timeIntervalSince(handedAt) < opening { return false }
        pending = text
        focuses = focus
        handedAt = now
        return true
    }

    /// Completed opens: the words handed to it, once.
    static func take() -> String? {
        defer {
            pending = nil
            focuses = false
            handedAt = nil
        }
        return pending
    }
}
