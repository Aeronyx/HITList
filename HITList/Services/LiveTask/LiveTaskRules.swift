#if os(iOS)
import Foundation
import HITListCore

/// What may be on the Lock Screen, what it says, and what becomes of it when its task changes (brief 236). Pure:
/// `LiveTaskCenter` asks these of the store and does what they answer.
@MainActor
enum LiveTaskRules {
    /// An open task of your own. Not a Flipboard switch, whose place is the board, nor a sub-task. (Shared tasks live in
    /// another store, which the card's button does not reach; they have rows of their own, without this.)
    static func canShow(_ task: TaskItem) -> Bool {
        !task.isCompleted && !task.isSubtask && !Flipboard.isMember(task)
    }

    static func state(of task: TaskItem, themeID: String, now: Date, calendar: Calendar = .current) -> LiveTaskAttributes.ContentState {
        .init(title: task.title, priority: task.priority, due: task.dueDate, hasTime: task.hasDueTime,
              isRecurring: task.recurrence != nil, groupName: task.project?.name, groupColorHex: task.project?.colorHex,
              themeID: themeID, now: now, calendar: calendar)
    }

    enum Change: Equatable {
        case keep
        case update(LiveTaskAttributes.ContentState)
        /// Checked off, wherever that was: it shows so for a moment, then goes.
        case done(LiveTaskAttributes.ContentState)
        /// Deleted, made a switch or a sub-task, or (one still to appear) no longer what it was planned for.
        case gone
    }

    /// `now`: the moment `entry` is brought up to date, or, for one still to appear, the moment it will.
    static func change(of entry: LiveTaskEntry, task: TaskItem?, themeID: String, now: Date, calendar: Calendar = .current) -> Change {
        guard let task else { return .gone }
        let isPlanned = entry.phase == .planned
        if task.isCompleted || hasRolledOn(task, from: entry.state, now: now, calendar: calendar) {
            if isPlanned { return .gone }
            var last = entry.state
            last.isDone = true
            last.changesAt = nil
            return .done(last)
        }
        guard canShow(task) else { return .gone }
        if isPlanned {
            guard appearsByItself(task), task.dueDate == entry.attributes.plannedFor else { return .gone }
        }
        let drawnAt = isPlanned ? max(now, entry.attributes.plannedFor.map(appearance) ?? now) : now
        let state = state(of: task, themeID: themeID, now: drawnAt, calendar: calendar)
        return state == entry.state ? .keep : .update(state)
    }

    /// A repeating task is never completed: its date moves on. It has rolled on when its date is the one that completing it
    /// gives (asked of now and of its last change, since an overdue one skips to the first date still ahead). Any other date
    /// is an edit, which the card follows.
    static func hasRolledOn(_ task: TaskItem, from shown: LiveTaskAttributes.ContentState, now: Date, calendar: Calendar = .current) -> Bool {
        guard let before = shown.due, let due = task.dueDate, due != before, let rule = task.recurrenceRule else { return false }
        return [task.updatedAt, now].contains { moment in
            rule.rolledOver(from: before, hasTime: shown.hasTime, now: moment, calendar: calendar).due == due
        }
    }

    // MARK: By itself, an hour before (Settings → Reminders → "Show on the Lock Screen first")

    static let lead: TimeInterval = 3600
    /// How far ahead, and how many: each counts towards the few iOS allows, and the plan is made again each time HITList is
    /// in front.
    static let horizon: TimeInterval = 24 * 3600
    static let mostPlanned = 3

    static func appearance(before due: Date) -> Date { due.addingTimeInterval(-lead) }

    /// Only a task with a time and a "!" reminder of its own (George, round 40: a task without one never makes itself heard).
    static func appearsByItself(_ task: TaskItem) -> Bool {
        canShow(task) && task.dueDate != nil && task.hasDueTime && (task.reminderOffsetMinutes != nil || task.reminderDate != nil)
    }

    /// The next few still ahead, soonest first.
    static func next(_ tasks: [TaskItem], now: Date) -> [TaskItem] {
        let ahead = tasks.filter { task in
            guard appearsByItself(task), let due = task.dueDate else { return false }
            return due > now && appearance(before: due) <= now.addingTimeInterval(horizon)
        }
        return Array(ahead.sorted { ($0.dueDate ?? .distantFuture, $0.id.uuidString) < ($1.dueDate ?? .distantFuture, $1.id.uuidString) }
            .prefix(mostPlanned))
    }
}
#endif
