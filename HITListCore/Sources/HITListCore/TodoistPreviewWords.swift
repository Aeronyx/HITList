import Foundation

/// Brief 187, item 15: what the preview says of an account in one line each, and the list a person can copy of what
/// could not be carried (to paste to the supervisor). Both are made from the plan alone: the token is never in it.
extension TodoistPlan {
    /// The preview's one-line notes for an account (empty for the files).
    public var accountNotes: [String] {
        guard let report = account else { return [] }
        var lines: [String] = []
        if report.caughtUp == false {
            lines.append("Todoist did not answer a second read to catch up: what changed there in the last minutes may be missing. Read again before importing.")
        }
        // Brief 218: what stays in Todoist though its task is here.
        if let left = linesLeftLine {
            lines.append(left + " “Copy what can’t come across” lists \(linesLeftCount == 1 ? "it" : "them").")
        }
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
            lines.append("\(TodoistMapping.count(report.timedWithoutReminder, "task")) with a time \(report.timedWithoutReminder == 1 ? "has" : "have") no reminder at \(report.timedWithoutReminder == 1 ? "its" : "their") time in Todoist; HITList reminds at a task’s time only while Settings → Reminders → Tasks with a time is on.")
        }
        if let auto = report.autoReminderMinutes, auto > 0 {
            lines.append("Todoist gives each new timed task a reminder \(TodoistAccountMapping.offsetWords(auto)); HITList’s own default reminder comes with Settings → Reminders → Tasks with a time.")
        }
        if let flip = report.flipboardTasks, flip > 0 {
            lines.append("Todoist’s label “flipboard” is HITList’s Flipboard label: \(flip == 1 ? "its 1 task becomes a switch" : "its \(flip) tasks become switches") on the Flipboard.")
        }
        if report.repeatsFromCompletion > 0 {
            let n = report.repeatsFromCompletion
            lines.append("\(TodoistMapping.count(n, "repeat")) Todoist counted from completion (“every!”) \(n == 1 ? "repeats" : "repeat") on a fixed schedule here; \(n == 1 ? "its" : "their") notes say so.")
        }
        if report.repeatsWithEnd > 0 {
            let n = report.repeatsWithEnd
            lines.append("\(TodoistMapping.count(n, "repeat")) with an end (“until”) \(n == 1 ? "does" : "do") not stop here; \(n == 1 ? "its" : "their") notes say when Todoist stopped \(n == 1 ? "it" : "them").")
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
        if report.assignedToOthers > 0 {
            let n = report.assignedToOthers
            lines.append("\(TodoistMapping.count(n, "task")) assigned to someone else in Todoist \(n == 1 ? "comes" : "come") in as yours, with a note saying who.")
        }
        if report.inArchivedSections > 0 {
            let n = report.inArchivedSections
            lines.append("\(TodoistMapping.count(n, "task")) in archived sections \(n == 1 ? "stays" : "stay") in Todoist.")
        }
        if report.goneWithParentOrSection > 0 {
            let n = report.goneWithParentOrSection
            lines.append("\(TodoistMapping.count(n, "task")) whose parent task was completed or deleted, or whose section was deleted, in Todoist \(n == 1 ? "stays" : "stay") there with \(n == 1 ? "it" : "them").")
        }
        if report.dayOrdered > 0 {
            lines.append("Todoist’s own order for Today does not come across.")
        }
        if report.descriptionsLeft > 0 {
            let n = report.descriptionsLeft
            lines.append("\(n) \(n == 1 ? "description" : "descriptions") of projects, sections, labels or filters \(n == 1 ? "stays" : "stay") in Todoist.")
        }
        if report.favouritesLeft > 0 {
            let n = report.favouritesLeft
            lines.append("\(n) \(n == 1 ? "favourite stays" : "favourites stay") in Todoist: HITList has none.")
        }
        if report.subtaskDurations > 0 {
            let n = report.subtaskDurations
            lines.append(n == 1 ? "1 sub-task’s duration is kept in its parent’s notes." : "\(n) sub-tasks’ durations are kept in their parents’ notes.")
        }
        // Brief 188: with completed tasks asked for, `completedNotes` says what of them comes instead.
        if completedReport == nil {
            if let done = report.completedLeft {
                lines.append(done == 1 ? "1 completed task stays in Todoist." : "\(done) completed tasks stay in Todoist.")
            } else {
                lines.append("Completed tasks stay in Todoist.")
            }
        }
        if report.projectComments > 0 {
            lines.append(report.projectComments == 1 ? "1 comment on a project stays in Todoist." : "\(report.projectComments) comments on projects stay in Todoist.")
        }
        if !report.archivedCounted { lines.append("Todoist’s archived projects could not be counted; they stay in Todoist.") }
        if report.archivedTruncated { lines.append("Todoist listed more archived projects than HITList reads; only the first were counted.") }
        if report.filtersDeletedHereSince > 0 {
            let n = report.filtersDeletedHereSince
            lines.append("\(TodoistMapping.count(n, "filter")) brought before and deleted here since \(n == 1 ? "is" : "are") not brought again.")
        }
        lines += Self.deletedHereLines(report)
        // Data review, second reading (with completed tasks only, `completedNotes` says it instead).
        if report.alreadyThereThen > 0, completedReport?.completedOnly != true {
            let n = report.alreadyThereThen
            lines.append("\(TodoistMapping.count(n, "open task")) \(n == 1 ? "was" : "were") already in Todoist when you last imported with an earlier version of HITList and \(n == 1 ? "is" : "are") not brought now: that version may have taken \(n == 1 ? "it" : "them") for tasks of yours of the same title. “Copy what can’t come across” lists \(n == 1 ? "it" : "them"), to add by hand.")
        }
        lines += report.unreadLines.map { $0 + "." }
        return lines
    }

    /// Brief 188 (data review 2): Groups and labels an earlier connection made that he deleted here since, not made again.
    static func deletedHereLines(_ report: AccountReport) -> [String] {
        var lines: [String] = []
        let groups = report.groupsDeletedHere, labels = report.labelsDeletedHere
        if !groups.isEmpty {
            let n = groups.count, t = report.tasksInGroupsDeletedHere
            var line = "\(n == 1 ? "A Group" : "\(n) Groups") you deleted here since (\(groups.joined(separator: ", "))) \(n == 1 ? "is" : "are") not made again"
            line += t == 0 ? "." : ": \(TodoistMapping.count(t, "new task")) \(t == 1 ? "comes" : "come") into your Inbox, with “Was in:” in \(t == 1 ? "its" : "their") notes."
            lines.append(line)
        }
        if !labels.isEmpty {
            let n = labels.count, t = report.tasksWithLabelsDeletedHere
            var line = "\(n == 1 ? "A label" : "\(n) labels") you deleted here since (\(labels.joined(separator: ", "))) \(n == 1 ? "is" : "are") not made again"
            line += t == 0 ? "." : ": \(TodoistMapping.count(t, "task")) that \(t == 1 ? "wears" : "wear") \(n == 1 ? "it" : "one") in Todoist \(t == 1 ? "says" : "say") so in \(t == 1 ? "its" : "their") notes."
            lines.append(line)
        }
        return lines
    }

    /// Brief 218: "12 sub-tasks of 1 task already here stay in Todoist."
    public var linesLeftLine: String? {
        guard !linesLeft.isEmpty else { return nil }
        return "\(TodoistMapping.count(linesLeftCount, "sub-task")) of \(TodoistMapping.count(linesLeft.count, "task")) already here \(linesLeftCount == 1 ? "stays" : "stay") in Todoist."
    }
    public var linesLeftCount: Int { linesLeft.reduce(0) { $0 + $1.lines.count } }

    /// Tasks and checklist lines already here: brought by an earlier connection and still here, or an open task of the
    /// same title in the same Group. Ones deleted here since are counted apart (`deletedHereCount`).
    public var alreadyHereCount: Int { skipped.count + (account?.alreadyBrought ?? 0) }

    /// Brought by an earlier connection and deleted here since: not brought again (round 2, data review B2).
    public var deletedHereCount: Int { account?.deletedHereSince ?? 0 }

    /// Round 3 (data review N3): what is known, plainly: tasks already here under the same title and Group are skipped.
    /// Their titles are `skipped`; the preview shows them on a tap.
    /// Round 4 (data review T1): with no record on this device it ends by saying where to connect instead.
    public var skippedByTitleLine: String? {
        guard !skipped.isEmpty else { return nil }
        let n = skipped.count
        let line = "\(TodoistMapping.count(n, "task")) already here under the same title and Group \(n == 1 ? "is" : "are") skipped."
        guard account?.secondDevice == true else { return line }
        return line + " If another of your devices already imported, connect there instead."
    }

    /// The warning about another device, where it is likely (round 3, ruling 8; round 4, data review T1): this device has
    /// no record of an import, and at least `secondDeviceAtLeast` tasks are already here by title, or at least
    /// `secondDeviceSmallAtLeast` are and they are at least half of the tasks the account holds. It never asks that they
    /// outnumber what would come: the device whose first device moved on most would double the most. One or two tasks of
    /// his that match Todoist's raise only the plain line.
    public static let secondDeviceAtLeast = 10
    public static let secondDeviceSmallAtLeast = 3

    public var secondDeviceWarning: String? {
        guard let report = account, report.secondDevice else { return nil }
        // Brief 188 (data review 5): completed tasks here of the same title and second count as tasks already here, and
        // the completed tasks it would bring as tasks it would bring.
        let completedHere = completedReport?.sameTitleAndMoment ?? 0
        let here = skipped.count + completedHere, all = here + taskCount + completed.count
        guard here >= Self.secondDeviceAtLeast || (here >= Self.secondDeviceSmallAtLeast && here * 2 >= all) else { return nil }
        if completedHere > 0 {
            return "No import from Todoist is on this device, yet \(TodoistCompleted.number(here)) of the \(TodoistCompleted.number(all)) tasks it would bring, completed ones among them, are already here. If another of your devices imported, importing here adds again whatever was renamed, moved, completed or reopened there since: import on one device."
        }
        return "No import from Todoist is on this device, yet \(here) of the \(all) tasks it would bring are already here. If another of your devices imported, importing here adds again whatever was renamed, moved or completed there since: import on one device."
    }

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
        let fromCompletion = tasks.filter(\.repeatFromCompletion)
        if !fromCompletion.isEmpty {
            lines.append("")
            lines.append("Repeats Todoist counted from completion (“every!”), on a fixed schedule here:")
            lines += fromCompletion.map { "- \($0.title)" }
        }
        let withEnd = tasks.filter(\.repeatHasEnd)
        if !withEnd.isEmpty {
            lines.append("")
            lines.append("Repeats with an end (“until”), which do not stop here:")
            lines += withEnd.map { "- \($0.title)" }
        }
        let dates = unreadDates
        if !dates.isEmpty {
            lines.append("")
            lines.append("Dates HITList could not read (they come in without a date):")
            lines += dates.map { "- \($0.title): “\($0.unreadDate ?? "")”" }
        }
        // Brief 218: what is here already and is not made as Todoist has it.
        if let report = account, !report.keptTitles.isEmpty {
            lines.append("")
            lines.append("Tasks that stay as they are here (Todoist may have changed them since):")
            lines += report.keptTitles.map { "- \($0)" }
        }
        if !linesLeft.isEmpty {
            lines.append("")
            lines.append("Sub-tasks left in Todoist (their task is already here):")
            lines += linesLeft.map { "- \($0.title): \($0.lines.joined(separator: "; "))" }
        }
        if let report = account, !report.alreadyThereThenTitles.isEmpty {
            lines.append("")
            lines.append("Open tasks already in Todoist when you last imported with an earlier version of HITList, not brought (add one by hand if you want it):")
            lines += report.alreadyThereThenTitles.map { "- \($0)" }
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
            if completedReport == nil, let done = report.completedLeft { counts.append("Completed tasks, left in Todoist: \(done)") }
            if report.projectComments > 0 { counts.append("Comments on projects, left in Todoist: \(report.projectComments)") }
            if report.remindersPast > 0 { counts.append("Reminders already past, left out: \(report.remindersPast)") }
            if report.remindersInNotes > 0 { counts.append("Reminders kept as lines in the notes: \(report.remindersInNotes)") }
            if report.repeatsInAnotherZone > 0 { counts.append("Repeats fixed to another time zone: \(report.repeatsInAnotherZone)") }
            if report.clampedTitles > 0 { counts.append("Titles shortened: \(report.clampedTitles)") }
            if report.clampedNotes > 0 { counts.append("Descriptions shortened: \(report.clampedNotes)") }
            if report.tasksWithoutProject > 0 { counts.append("Tasks whose project Todoist did not send: \(report.tasksWithoutProject)") }
            if report.inArchivedSections > 0 { counts.append("Tasks in archived sections, left in Todoist: \(report.inArchivedSections)") }
            if report.assignedToOthers > 0 { counts.append("Tasks assigned to someone else, brought as yours: \(report.assignedToOthers)") }
            if report.deletedHereSince > 0 { counts.append("Brought before and deleted here since, not brought again: \(report.deletedHereSince)") }
            if !report.groupsDeletedHere.isEmpty { counts.append("Groups deleted here since, not made again: " + report.groupsDeletedHere.joined(separator: ", ")) }
            if !report.labelsDeletedHere.isEmpty { counts.append("Labels deleted here since, not made again: " + report.labelsDeletedHere.joined(separator: ", ")) }
            if report.goneWithParentOrSection > 0 {
                counts.append("Tasks whose parent or section went in Todoist, left there: \(report.goneWithParentOrSection)")
            }
            if report.dayOrdered > 0 { counts.append("Todoist’s order for Today, not carried: \(report.dayOrdered) tasks") }
            if report.descriptionsLeft > 0 { counts.append("Descriptions of projects, sections, labels and filters, left in Todoist: \(report.descriptionsLeft)") }
            if report.favouritesLeft > 0 { counts.append("Favourites, left in Todoist: \(report.favouritesLeft)") }
            if report.subtaskDurations > 0 { counts.append("Sub-tasks’ durations, kept in their parent’s notes: \(report.subtaskDurations)") }
            counts += report.unreadLines
            if !counts.isEmpty {
                lines.append("")
                lines += counts
            }
        }
        if let done = completedReport {
            lines.append("")
            lines += completedLeftBehind(done)
        }
        if lines.count == 1 { lines.append("Nothing: everything read comes across.") }
        return lines.joined(separator: "\n")
    }
}

/// Brief 218: what earlier imports leave as it is, for the first line of a preview. An import brings only ids it has not
/// brought before, so what came before stays as it is here whatever became of it in Todoist, and what was ticked or
/// deleted here since stays away though it is open there; the line says how many of each, and the way to have everything
/// as Todoist has it. With every import undone, it says how many tasks stayed. Not part of the plan: a task ticked on
/// another device while the preview is open changes this line, never the plan.
public struct TodoistEarlierImport: Equatable, Sendable {
    /// Tasks made by the imports here that are open here now (checklist lines not counted).
    public var open: Int
    /// Of those, the ones no longer open in Todoist (completed, deleted or archived there). Zero also when that cannot be
    /// said: nothing is claimed then.
    public var goneThere: Int
    /// Of `open`, the ones no record ties to a task of Todoist's (they came from its files, or the record is lost): Import
    /// knows them by their title and Group only.
    public var byTitleOnly: Int
    /// Open in Todoist and not open here, and an import here keeps them from coming: ticked or deleted here since, taken by
    /// an Undo that was cut short, or taken by 0.9.21 for tasks of his.
    public var heldBack: Int
    /// The day of the import, in words ("Dec 2"); nil when there was more than one.
    public var day: String?
    /// How many times Undo last import is pressed until no import from Todoist is left. Zero: none is.
    public var undos: Int
    /// Completed tasks are asked for while an import is here: Import adds only those (brief 188, data review 1).
    public var completedOnly = false
    /// With no import left: tasks that stay as they are, the ones of an import the person had added to and `keptOwn` of his
    /// own that one had matched.
    public var kept = 0
    public var keptOwn = 0

    public init(open: Int, goneThere: Int = 0, byTitleOnly: Int = 0, heldBack: Int = 0, day: String? = nil, undos: Int = 1) {
        self.open = open
        self.goneThere = goneThere
        self.byTitleOnly = byTitleOnly
        self.heldBack = heldBack
        self.day = day
        self.undos = undos
    }

    /// The line after Undo: `kept` tasks stay, `own` of them his own.
    public init(kept: Int, own: Int = 0) {
        self.init(open: 0, undos: 0)
        self.kept = kept
        self.keptOwn = own
    }

    /// "386 open tasks from your import on Dec 2 stay as they are here, though 43 are no longer open in Todoist. Import skips
    /// 25 more that are open there but not here. To take over every change made there, first press “Undo last import” above,
    /// twice." Nil when there is nothing to say.
    public var line: String? {
        let number = TodoistCompleted.number
        if undos == 0 { return keptLine }
        guard open > 0 || heldBack > 0 else { return nil }
        let whence = day.map { "your import on \($0)" } ?? (undos == 1 ? "your earlier import" : "your earlier imports")
        let press = "first press “Undo last import” above" + times + "."
        guard open > 0 else {
            let one = heldBack == 1
            return "\(number(heldBack)) \(one ? "task" : "tasks") open in Todoist \(one ? "is" : "are") not open here, and Import skips \(one ? "it" : "them") because of \(whence). To bring \(one ? "it" : "them"), \(press)"
        }
        let one = open == 1
        var says = "\(number(open)) open \(one ? "task" : "tasks") from \(whence) \(one ? "stays as it is" : "stay as they are") here"
        var namedTodoist = false
        if goneThere > 0 {
            says += one ? ", though it is" : ", though \(number(goneThere)) \(goneThere == 1 ? "is" : "are")"
            says += " no longer open in Todoist"
            namedTodoist = true
        }
        says += "."
        func there() -> String { defer { namedTodoist = true }; return namedTodoist ? "there" : "in Todoist" }
        if completedOnly {
            says += " With completed tasks on, Import adds only those."
            if heldBack > 0 { says += " \(number(heldBack)) more \(heldBack == 1 ? "is" : "are") open \(there()) but not here." }
        } else {
            if heldBack > 0 { says += " Import skips \(number(heldBack)) more that \(heldBack == 1 ? "is" : "are") open \(there()) but not here." }
            if byTitleOnly == open {
                says += one ? " Renamed or moved since, it comes again." : " Any renamed or moved since comes again."
            } else if byTitleOnly == 0, heldBack == 0 {
                says += namedTodoist ? " Import only adds what’s new." : " Import only adds what’s new \(there())."
            }
        }
        return says + " To take over every change made \(there()), \(press)"
    }

    private var keptLine: String? {
        guard kept > 0 else { return nil }
        // The record does not say which were made and which matched one of his by its title: the reason is given as both.
        let one = kept == 1, areHis = keptOwn == kept
        let why = areHis ? "" : one ? ": your own, or one you had added to" : ": your own, or ones you had added to"
        return "\(TodoistCompleted.number(kept)) \(one ? "task" : "tasks")\(areHis ? " of your own" : "") \(one ? "stays as it is" : "stay as they are") here, whatever Todoist has now\(why). “Copy what can’t come across” lists \(one ? "it" : "them")."
    }

    /// How often it is pressed: nothing for once, ", twice", ", 3 times".
    private var times: String {
        switch undos {
        case ...1: ""
        case 2: ", twice"
        default: ", \(undos) times"
        }
    }
}
