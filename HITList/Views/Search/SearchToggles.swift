import SwiftUI
import SwiftData

/// A search result's checkbox (brief 212, item 7): completing a row, or reopening a completed one, shows the lists' toast
/// with Undo (`completionToast`), on the Mac and the iPhone. The results keep no row animating out: the row moves to
/// where it now belongs (an open task completed joins the Completed section when it is among the newest, a reopened one
/// the open matches), and the toast says what happened and puts it back.
///
/// Completing goes the way every list completes (`Flipboard.completion`, `completeRow`: a switch flips, a repeat rolls
/// over), and Undo the way every list undoes it. Reopening is `TaskActions.toggleCompletion` on a completed task, and its
/// Undo completes it again at the moment it had been completed, so Completed's order is as it was.
@MainActor
@Observable
final class SearchToggles {
    struct Record: Equatable {
        enum Change: Equatable {
            case completed(CompletedTask)
            /// Reopened; when it had been completed.
            case reopened(Date?)
        }

        let id: UUID
        let title: String
        let change: Change
    }

    private(set) var records: [Record] = []
    private var generation = 0

    /// The toast's words; nil while there is none.
    var message: String? { records.isEmpty ? nil : Self.message(for: records) }

    /// "Completed ‘Title’" (the lists' own words, `CompletionToastState`), "Reopened ‘Title’", or a count.
    static func message(for records: [Record]) -> String {
        let completed = records.compactMap { record -> CompletedTask? in
            if case .completed(let task) = record.change { return task }
            return nil
        }
        if completed.count == records.count { return CompletionToastState.message(for: completed) }
        if completed.isEmpty {
            return records.count == 1 ? "Reopened ‘\(records[0].title)’" : "\(records.count) reopened"
        }
        return "\(records.count) changed"
    }

    /// The row's checkbox. A row the toast still offers to undo is that undo (as in the lists).
    func toggle(_ task: TaskItem, in context: ModelContext) {
        if let record = records.first(where: { $0.id == task.id }) {
            withAnimation(HITMotion.exit) { records.removeAll { $0.id == task.id } }
            revert([record], in: context)
            return
        }
        let record: Record
        if task.isCompleted {
            record = Record(id: task.id, title: task.title, change: .reopened(task.completedAt))
            TaskActions.toggleCompletion(task, in: context)
        } else {
            record = Record(id: task.id, title: task.title, change: .completed(Flipboard.completion(for: task)))
            Flipboard.completeRow(task, in: context)
            CompletionFeedback.shared.taskCompleted()
        }
        Task { await NotificationScheduler.reschedule(context: context) }
        withAnimation(HITMotion.enter) { add(record) }
        if let message { AccessibilityNotification.Announcement(message).post() }
        let shown = generation
        Task {
            try? await Task.sleep(for: CompletionToastState.lifetime)
            guard shown == generation else { return }
            withAnimation(HITMotion.exit) { records.removeAll() }
        }
    }

    /// Undo: every change the toast holds, newest first.
    func undo(in context: ModelContext) {
        let taken = records.reversed()
        withAnimation(HITMotion.exit) { records.removeAll() }
        revert(Array(taken), in: context)
    }

    /// Swiped away: nothing is undone.
    func dismiss() {
        withAnimation(HITMotion.exit) { records.removeAll() }
    }

    private func add(_ record: Record) {
        records.removeAll { $0.id == record.id }
        records.append(record)
        generation += 1
    }

    private func revert(_ taken: [Record], in context: ModelContext) {
        for record in taken {
            guard let task = context.storedTask(record.id) else { continue }
            switch record.change {
            case .completed(let completed):
                if Flipboard.undo(completed, on: task, in: context) { continue }
                switch completed.revert {
                case .uncomplete:
                    if task.isCompleted { TaskActions.toggleCompletion(task, in: context) }
                case .restoreDueDate(let due):
                    TaskActions.reschedule(task, to: due, keepTime: false, in: context)
                }
            case .reopened(let at):
                guard !task.isCompleted else { continue }
                if task.recurrenceRule == nil {
                    TaskActions.toggleCompletion(task, in: context, now: at ?? Date())
                } else {
                    // Completing a repeat rolls it over; this one had been completed for good, and goes back so.
                    task.isCompleted = true
                    task.completedAt = at ?? Date()
                    task.touch()
                    try? context.save()
                }
            }
        }
        Task { await NotificationScheduler.reschedule(context: context) }
    }
}
