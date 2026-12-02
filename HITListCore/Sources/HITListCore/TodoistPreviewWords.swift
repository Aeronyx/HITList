import Foundation

/// Brief 187, item 15: what the preview says of an account in one line each, and the list a person can copy of what
/// could not be carried (to paste to the supervisor). Both are made from the plan alone: the token is never in it.
extension TodoistPlan {
    /// The preview's one-line notes for an account (empty for the files).
    public var accountNotes: [String] {
        guard let report = account else { return [] }
        var lines: [String] = []
        var parts: [String] = []
        if report.remindersAsOffset > 0 { parts.append("\(report.remindersAsOffset) before a task’s time") }
        if report.remindersAsMoment > 0 { parts.append("\(report.remindersAsMoment) at a moment of \(report.remindersAsMoment == 1 ? "its" : "their") own") }
        if report.remindersAsPlace > 0 { parts.append("\(report.remindersAsPlace) as the task’s place") }
        if report.remindersInNotes > 0 { parts.append("\(report.remindersInNotes) in the notes") }
        if !parts.isEmpty { lines.append("Reminders: " + parts.joined(separator: ", ") + ".") }
        if report.remindersAsPlace > 0 { lines.append("A place becomes the task’s location; HITList does not remind by place.") }
        if report.remindersPast > 0 {
            lines.append(report.remindersPast == 1 ? "1 reminder already past is left out." : "\(report.remindersPast) reminders already past are left out.")
        }
        if report.timedWithoutReminder > 0 {
            lines.append("\(TodoistMapping.count(report.timedWithoutReminder, "task")) with a time \(report.timedWithoutReminder == 1 ? "has" : "have") no reminder in Todoist; HITList reminds at a task’s time (Settings → Reminders).")
        }
        if let auto = report.autoReminderMinutes, auto > 0 {
            lines.append("Todoist gives each new timed task a reminder \(TodoistAccountMapping.offsetWords(auto)); HITList’s own default reminder is in Settings → Reminders.")
        }
        if let flip = report.flipboardTasks, flip > 0 {
            lines.append("Todoist’s label “flipboard” is HITList’s Flipboard label: \(flip == 1 ? "its 1 task becomes a switch" : "its \(flip) tasks become switches") on the Flipboard.")
        }
        if report.repeatsInAnotherZone > 0 {
            lines.append("\(TodoistMapping.count(report.repeatsInAnotherZone, "repeat")) fixed to another time zone repeat\(report.repeatsInAnotherZone == 1 ? "s" : "") at this device’s clock; the notes say Todoist’s time.")
        }
        if report.clampedTitles > 0 || report.clampedNotes > 0 {
            var cut: [String] = []
            if report.clampedTitles > 0 { cut.append(TodoistMapping.count(report.clampedTitles, "title")) }
            if report.clampedNotes > 0 { cut.append("\(report.clampedNotes) \(report.clampedNotes == 1 ? "description" : "descriptions")") }
            lines.append(cut.joined(separator: " and ") + " longer than HITList keeps " + (report.clampedTitles + report.clampedNotes == 1 ? "is" : "are") + " shortened.")
        }
        if report.tasksWithoutProject > 0 {
            lines.append("\(TodoistMapping.count(report.tasksWithoutProject, "task")) in a project Todoist did not send come\(report.tasksWithoutProject == 1 ? "s" : "") into your Inbox.")
        }
        if let done = report.completedLeft {
            lines.append(done == 1 ? "1 completed task stays in Todoist." : "\(done) completed tasks stay in Todoist.")
        } else {
            lines.append("Completed tasks stay in Todoist.")
        }
        if report.projectComments > 0 {
            lines.append(report.projectComments == 1 ? "1 comment on a project stays in Todoist." : "\(report.projectComments) comments on projects stay in Todoist.")
        }
        if !report.archivedCounted { lines.append("Todoist’s archived projects could not be counted; they stay in Todoist.") }
        lines += report.unreadLines.map { $0 + "." }
        return lines
    }

    /// Tasks and checklist lines already here: brought by an earlier connection, or an open task of the same title in
    /// the same Group.
    public var alreadyHereCount: Int { skipped.count + (account?.alreadyBrought ?? 0) }

    /// What HITList could not carry, as plain text to copy: the repeats' and dates' words, the filters' names, queries
    /// and why, the archived projects' names, and the counts.
    public var leftBehindText: String {
        var lines = ["What HITList could not carry from Todoist"]
        let repeats = unreadRepeats
        if !repeats.isEmpty {
            lines.append("")
            lines.append("Repeats HITList could not read (they come in on their dates, not repeating):")
            lines += repeats.map { "- \($0.title): “\($0.unreadRepeat ?? "")”" }
        }
        let dates = unreadDates
        if !dates.isEmpty {
            lines.append("")
            lines.append("Dates HITList could not read (they come in without a date):")
            lines += dates.map { "- \($0.title): “\($0.unreadDate ?? "")”" }
        }
        if !filtersLeft.isEmpty {
            lines.append("")
            lines.append("Filters not brought:")
            lines += filtersLeft.map { "- \($0.name): \($0.query) (\($0.reason))" }
        }
        if let report = account {
            var counts: [String] = []
            if !report.archivedProjects.isEmpty {
                counts.append("Archived projects, left in Todoist: " + report.archivedProjects.joined(separator: ", "))
            }
            if let done = report.completedLeft { counts.append("Completed tasks, left in Todoist: \(done)") }
            if report.projectComments > 0 { counts.append("Comments on projects, left in Todoist: \(report.projectComments)") }
            if report.remindersPast > 0 { counts.append("Reminders already past, left out: \(report.remindersPast)") }
            if report.remindersInNotes > 0 { counts.append("Reminders kept as lines in the notes: \(report.remindersInNotes)") }
            if report.repeatsInAnotherZone > 0 { counts.append("Repeats fixed to another time zone: \(report.repeatsInAnotherZone)") }
            if report.clampedTitles > 0 { counts.append("Titles shortened: \(report.clampedTitles)") }
            if report.clampedNotes > 0 { counts.append("Descriptions shortened: \(report.clampedNotes)") }
            if report.tasksWithoutProject > 0 { counts.append("Tasks whose project Todoist did not send: \(report.tasksWithoutProject)") }
            counts += report.unreadLines
            if !counts.isEmpty {
                lines.append("")
                lines += counts
            }
        }
        if lines.count == 1 { lines.append("Nothing: everything read comes across.") }
        return lines.joined(separator: "\n")
    }
}
