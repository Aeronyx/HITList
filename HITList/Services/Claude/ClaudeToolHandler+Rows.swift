import Foundation
import SwiftData
import HITListCore

/// A task as the eleven tools say it (brief 222): the title and the dates first, and nothing that is usual (priority 4, no
/// labels, the Inbox, not completed). What a hidden task under it or above it is called is never in it.
extension ClaudeToolHandler {
    /// The most of a description a row has.
    static let previewCharacters = 200

    // MARK: Rows

    /// One of a list: its description cut short, its sub-tasks counted. `sayingNext`: with the date a repeating one gets when it is
    /// done, `next`.
    func row(_ task: TaskItem, sayingNext: Bool = false) -> ClaudeAnswer.Fields { fields(of: task, whole: false, sayingNext: sayingNext) }

    /// Everything about it.
    func whole(_ task: TaskItem) -> ClaudeAnswer.Fields { fields(of: task, whole: true) }

    private func fields(of task: TaskItem, whole: Bool, sayingNext: Bool = false) -> ClaudeAnswer.Fields {
        var row: ClaudeAnswer.Fields = ["title": .string(task.title)]
        // A switch that has become a task is due today, as the app has it (round 45).
        if let due = FlipboardSwitch.shownDueDate(for: task, now: now, calendar: calendar) {
            row["due"] = .string(dateText(due, hasTime: task.hasDueTime))
        }
        if isOverdue(task) { row["overdue"] = true }
        if let rule = task.recurrenceRule {
            row["repeats"] = .string(ClaudeDates.words(of: rule))
            if sayingNext, let due = task.dueDate {
                // As completing it has it (`TaskActions.toggleCompletion`; a switch flips).
                let next = Flipboard.isMember(task) ? Flipboard.Clock(task).dueAfterFlip(due, now: now, calendar: calendar)
                    : rule.rolledOver(from: due, hasTime: task.hasDueTime, now: now, calendar: calendar).due
                row["next"] = .string(dateText(next, hasTime: task.hasDueTime))
            }
        }
        if let deadline = task.deadline { row["deadline"] = .string(ClaudeDates.day(deadline, calendar: calendar)) }
        addCompletion(of: task, to: &row)
        if let parent = task.parent {
            row["parent"] = ["title": .string(parent.title), "id": .string(parent.id.uuidString)]
        } else {
            if task.priority != Priority.p4.rawValue { row["priority"] = .int(task.priority) }
            if let group = task.project { row["group"] = .string(group.name) }
            let labels = task.labelList.map { ClaudeAnswer.string($0.name) }
            if !labels.isEmpty { row["labels"] = .array(labels) }
        }
        addSwitch(task, to: &row)
        if let minutes = task.reminderOffsetMinutes, task.hasDueTime { row["reminder_minutes_before"] = .int(minutes) }
        if let at = task.reminderDate, !task.isCompleted, at > now { row["reminder_at"] = .string(dateText(at, hasTime: true)) }
        if let place = task.locationName { row["location"] = .string(place) }
        Self.describe(task.notes, whole: whole, in: &row)
        addSubtasks(of: task, whole: whole, to: &row)
        if whole { row["added"] = .string(ClaudeDates.moment(task.createdAt, calendar: calendar)) }
        row["id"] = .string(task.id.uuidString)
        return row
    }

    private func addCompletion(of task: TaskItem, to row: inout ClaudeAnswer.Fields) {
        guard task.isCompleted else { return }
        if let at = task.completedAt { row["completed_at"] = .string(dateText(at, hasTime: true)) } else { row["completed"] = true }
    }

    /// A Flipboard switch: whether it is due or done for now, its Switchboard, and the flips it takes when it takes several.
    private func addSwitch(_ task: TaskItem, to row: inout ClaudeAnswer.Fields) {
        guard let side = Flipboard.side(of: task, now: now, calendar: calendar) else { return }
        row["switch"] = side == .green ? "done for now" : "due"
        if let board = task.switchboard { row["switchboard"] = .string(board.name) }
        let target = Flipboard.clampedTarget(task.flipTarget)
        if target > 1 { row["flips"] = .string("\(Flipboard.effectiveCount(task, now: now)) of \(target)") }
        // It is on the Flipboard only, unless the person has it listed among today's tasks once it is due (brief 72).
        if task.filterSwitchOptedIn { row["listed_in_today_when_due"] = true }
    }

    /// Those Claude may see: one that is @private under a task Claude sees is not counted (brief 216).
    private func addSubtasks(of task: TaskItem, whole: Bool, to row: inout ClaudeAnswer.Fields) {
        let subtasks = task.orderedSubtasks.filter(isVisible)
        guard !subtasks.isEmpty else { return }
        guard whole else {
            row["subtasks"] = .string("\(subtasks.filter(\.isCompleted).count) of \(subtasks.count) done")
            return
        }
        row["subtasks"] = .array(subtasks.map { subtask in
            var line: ClaudeAnswer.Fields = ["title": .string(subtask.title)]
            addCompletion(of: subtask, to: &line)
            Self.describe(subtask.notes, whole: false, in: &line)
            line["id"] = .string(subtask.id.uuidString)
            return .object(line)
        })
    }

    // MARK: Words

    /// "2026-12-28", or "2026-12-28T15:00-05:00" with a time.
    func dateText(_ date: Date, hasTime: Bool) -> String {
        hasTime ? ClaudeDates.moment(date, calendar: calendar) : ClaudeDates.day(date, calendar: calendar)
    }

    /// As the filter language's "overdue" has it. A switch is due, never late.
    private func isOverdue(_ task: TaskItem) -> Bool {
        guard let due = task.dueDate, !task.isCompleted, !Flipboard.isMember(task) else { return false }
        return due < (task.hasDueTime ? now : calendar.startOfDay(for: now))
    }

    static func preview(_ notes: String) -> String {
        notes.count > previewCharacters ? String(notes.prefix(previewCharacters)) + "…" : notes
    }

    /// A description, or its beginning and how much of it that is: "…" alone was taken for the end of it, and written back so.
    private static func describe(_ notes: String, whole: Bool, in row: inout ClaudeAnswer.Fields) {
        guard !notes.isEmpty else { return }
        row["description"] = .string(whole ? notes : preview(notes))
        guard !whole, notes.count > previewCharacters else { return }
        row["description_cut"] = .string("the first \(previewCharacters) of \(notes.count) characters: get_tasks has it whole")
    }

    // MARK: Fitting

    /// What is said round the rows of an answer.
    static let roomAround = 2_000
    /// The most of a row that is cut to its bones, less what it gives back in `previous`.
    static let bones = 700
    /// What an answer has for its rows.
    static let room = ClaudeAnswer.limit - roomAround

    static func size(_ text: String) -> Int { ClaudeAnswer.length(ClaudeAnswer.string(text).text) }

    static func size(_ rows: [ClaudeAnswer.Fields]) -> Int {
        rows.reduce(0) { $0 + ClaudeAnswer.length(ClaudeAnswer.object($1).text) + 1 }
    }

    /// `rows` under the limit of an answer: the longest descriptions cut to one length; should that not do, the sub-tasks
    /// counted instead of told; and at the last every row cut to its bones. A row that lost something says so. What a change
    /// replaced (`previous`) is never cut: the call made sure of its room before it replaced it.
    static func fitted(_ rows: [ClaudeAnswer.Fields], in room: Int = room) -> [ClaudeAnswer.Fields] {
        let cut = descriptionsCut(rows, in: room)
        guard size(cut) > room else { return cut }
        let counted = descriptionsCut(rows.map { row in
            var row = row
            for name in ["subtasks", "added_subtasks"] {
                guard case .array(let subtasks)? = row[name] else { continue }
                row[name] = .string("\(subtasks.count), too many to list here: ask for this task alone, or search for them")
            }
            return row
        }, in: room)
        guard size(counted) > room else { return counted }
        return rows.map { row in
            var bones: ClaudeAnswer.Fields = [:]
            for name in ["item", "result", "error", "title", "was_due", "due", "note", "previous", "id"] { bones[name] = row[name] }
            if let title = row["title"]?.stringValue { bones["title"] = .string(ClaudeArguments.shown(title)) }
            if row.all.count > bones.all.count { bones["more"] = "get_tasks has the rest" }
            return bones
        }
    }

    private static func descriptionsCut(_ rows: [ClaudeAnswer.Fields], in room: Int) -> [ClaudeAnswer.Fields] {
        let descriptions = rows.map { $0["description"]?.stringValue ?? "" }
        let sizes = descriptions.map { size($0) }
        // What stays, and what is said of a cut.
        let whole = size(rows), rest = whole - sizes.reduce(0, +) + rows.count * 90
        guard whole > room else { return rows }
        let longest = ClaudeAnswer.longest(sizes, in: room - rest)
        return rows.indices.map { index in
            guard sizes[index] > longest else { return rows[index] }
            let words = descriptions[index]
            var kept = words.prefix(max(0, Int(Double(words.count) * Double(longest) / Double(sizes[index]))))
            while !kept.isEmpty, size(String(kept)) > longest { kept = kept.dropLast(max(1, kept.count / 20)) }
            var row = rows[index]
            row["description"] = .string(String(kept) + "…")
            if row["description_cut"] != nil {
                row["description_cut"] = .string("the first \(kept.count) characters: get_tasks has it whole")
            } else {
                let how = rows.count > 1 ? ": ask for this task alone" : ""
                row["description_cut"] = .string("the first \(kept.count) of \(words.count) characters" + how)
            }
            return row
        }
    }
}
