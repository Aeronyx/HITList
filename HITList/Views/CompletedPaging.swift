import Foundation
import SwiftData

/// Completed, a page at a time (brief 193). After an import of a whole account's completed tasks Completed fetched and
/// built every one of them to show its first screenful: 4,400 rows, 2.4 s to open on the Mac and as long again to
/// leave, 8,800 rows twice that. It now fetches the newest `page` (by completion, `TaskListView.tasks(for: .completed,
/// …, completedLimit:)`) and a page more each time its last row comes on screen, so scrolling down shows the same rows
/// in the same order as before, only built as they are reached.
///
/// The rows are the same: a page is the newest tasks by completion, with every task completed at the same moment as
/// the page's last one added (`tasks`), so no group of equal moments is cut in two; the page is then put back in the
/// order every list's query lists tasks (oldest first) and goes through the list's own rules and sort as every task did
/// (`FilterQuery("completed")`, then `ordered`). The newest `n` of the old list are therefore the page's rows, in the
/// same order (`GrownStoreListTests` compares them on random stores).
enum CompletedPaging {
    /// How many completed tasks a page holds: many screenfuls, so a page more is fetched seldom.
    static let page = 150

    /// The page `fetched` (newest first, at most `limit`), with the tasks completed at the same moment as its last one,
    /// oldest first by creation, as Completed's query listed every task before.
    @MainActor
    static func tasks(fetched: [TaskItem], limit: Int, in context: ModelContext) -> [TaskItem] {
        var tasks = fetched
        if fetched.count >= limit, let last = fetched.last {
            let seen = Set(fetched.map(\.id))
            let descriptor: FetchDescriptor<TaskItem>
            if let edge = last.completedAt {
                descriptor = FetchDescriptor(predicate: #Predicate { $0.isCompleted && $0.parent == nil && $0.completedAt == edge })
            } else {
                descriptor = FetchDescriptor(predicate: #Predicate { $0.isCompleted && $0.parent == nil && $0.completedAt == nil })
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
