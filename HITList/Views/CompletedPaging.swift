import Foundation
import SwiftData

/// Completed, a page at a time (brief 193). After an import of a whole account's completed tasks Completed fetched and
/// built every one of them to show its first screenful: 4,400 rows, 2.4 s to open on the Mac and as long again to
/// leave, 8,800 rows twice that. It now fetches the newest `page` (by completion, `TaskListView.tasks(for: .completed,
/// …, completedLimit:)`) and twice as many each time its last row comes on screen (`next`), so scrolling down shows the
/// same rows in the same order as before, only built as they are reached. Twice as many, not a page more: each growth
/// fetches and lays out the whole list again, and a page at a time made the 30th growth of 4,400 as dear as the old
/// opening and the whole scroll dearer than it (the round's numbers), where doubling makes five, each the size of the
/// rows already scrolled through.
///
/// The rows are the same: a page is the newest tasks by completion, with every task completed at the same moment as
/// the page's last one added (`tasks`), so no group of equal moments is cut in two; the page is then put back in the
/// order every list's query lists tasks (oldest first) and goes through the list's own rules and sort as every task did
/// (`FilterQuery("completed")`, then `ordered`). The newest `n` of the old list are therefore the page's rows, in the
/// same order (`GrownStoreListTests` compares them on random stores).
enum CompletedPaging {
    /// How many completed tasks the first page holds: many screenfuls.
    static let page = 150

    /// How many to fetch once the last of `limit` has come on screen.
    static func next(after limit: Int) -> Int { limit * 2 }

    /// The limit Completed fetches with: none (every completed task, as before) only in a measuring build launched with
    /// `-completedPagingOff YES`, so the old list and the new can be timed in one build under the same load.
    static func limit(_ limit: Int) -> Int? {
        #if DEBUG || RESPONSE_PROBE
        if UserDefaults.standard.bool(forKey: "completedPagingOff") { return nil }
        #endif
        return limit
    }

    /// The page `fetched` (newest first, at most `limit`), with the tasks completed at the same moment as its last one,
    /// oldest first by creation, as Completed's query listed every task before. `words`: Completed narrowed by its field
    /// (brief 212); the tied tasks are those that hold the words too.
    @MainActor
    static func tasks(fetched: [TaskItem], limit: Int, words: [String] = [], in context: ModelContext) -> [TaskItem] {
        var tasks = fetched
        if fetched.count >= limit, let last = fetched.last {
            let seen = Set(fetched.map(\.id))
            let matching = CompletedSearch.predicate(words)
            let descriptor: FetchDescriptor<TaskItem>
            if let edge = last.completedAt {
                descriptor = FetchDescriptor(predicate: #Predicate { matching.evaluate($0) && $0.completedAt == edge })
            } else {
                descriptor = FetchDescriptor(predicate: #Predicate { matching.evaluate($0) && $0.completedAt == nil })
            }
            tasks += ((try? context.fetch(descriptor)) ?? []).filter { !seen.contains($0.id) }
        }
        // Oldest first, the order every list's query gives (each task's moment read once).
        return tasks.map { ($0.createdAt, $0) }.enumerated()
            .sorted { $0.element.0 != $1.element.0 ? $0.element.0 < $1.element.0 : $0.offset < $1.offset }
            .map(\.element.1)
    }

    /// Completed's order: the newest completion first (as it always was, in `TaskListView`).
    static func ordered(_ matched: [TaskItem]) -> [TaskItem] {
        matched.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }
}
