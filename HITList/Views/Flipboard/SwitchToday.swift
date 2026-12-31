import Foundation
import HITListCore

/// A switch that has become a task, where the app writes its date itself (round 45): due today, however long ago it was due, and never
/// late. The lists ask `FlipboardSwitch.listing`, and the date everywhere else is `FlipboardSwitch.shownDueDate`. The Flipboard's own
/// tiles go on counting the days a switch has waited ("3 days overdue"): the board is unchanged.
@MainActor
enum SwitchToday {
    /// The day on the editor's date row, and whether its time may turn it red. A date being typed in the title is itself.
    static func editorDue(_ fields: EditorFields, of task: TaskItem, now: Date,
                          calendar: Calendar = .current) -> (date: Date?, colorsByTime: Bool) {
        guard fields.dueDate == task.dueDate, FlipboardSwitch.listing(for: task, now: now, calendar: calendar) == .today else {
            return (fields.dueDate, fields.hasDueTime)
        }
        return (FlipboardSwitch.shownDueDate(for: task, now: now, calendar: calendar), false)
    }
}
