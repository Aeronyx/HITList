import Foundation
import SwiftData
import HITListCore

/// Mutations that touch several models or carry business rules live here so views stay thin.
@MainActor
enum TaskActions {
    /// Creates a task from a parsed quick-add result, creating any project/labels that don't exist yet.
    @discardableResult
    static func create(from parsed: QuickAddResult, defaultProject: Project?, defaultLabel: TaskLabel?, in context: ModelContext) throws -> TaskItem {
        let title = TaskLimits.clampedTitle(parsed.title)
        guard !title.isEmpty else { throw ActionError.emptyTitle }
        // Under a held save nothing is saved here, and nothing can fail: a thousand pasted lines never ask this a thousand times.
        let waiting: Set<PersistentIdentifier> = holdsSaves ? [] : Set(context.insertedModelsArray.map(\.persistentModelID))

        var project = defaultProject
        if let name = parsed.projectName { project = try group(typed: name, in: context) }

        var labels: [TaskLabel] = []
        for name in parsed.labelNames { labels.append(try findOrCreateLabel(named: name, in: context)) }
        if let defaultLabel, !labels.contains(where: { $0.id == defaultLabel.id }) { labels.append(defaultLabel) }

        let task = TaskItem(title: title, priority: parsed.priority.rawValue, dueDate: parsed.dueDate, hasDueTime: parsed.hasDueTime,
                            project: project, labels: labels, recurrence: parsed.recurrence)
        // Zero ("!at", "!At time of task") is kept: a reminder at the due time of the task's own, which Settings' default
        // reminder does not replace (nil takes the default; the review of brief 175).
        // "!15m": a reminder at a moment of its own, dated or not (brief 48); a clock on a timed repeat, the offset it is
        // (brief 214: `RepeatClockReminder`).
        let reminder = RepeatClockReminder.stored(offset: parsed.reminderOffsetMinutes.map { max(0, $0) },
                                                  moment: parsed.reminderDate, clock: parsed.reminderClock,
                                                  due: parsed.dueDate, hasDueTime: parsed.hasDueTime,
                                                  repeats: parsed.recurrence != nil)
        if let offset = reminder.offset { task.reminderOffsetMinutes = offset }
        task.reminderDate = reminder.moment
        if let deadline = parsed.deadline { task.deadline = Calendar.current.startOfDay(for: deadline) }
        if let location = parsed.locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
            task.locationName = location
        }
        context.insert(task)
        do { try context.saveUnlessHeld() } catch {
            // Whoever asked is told that it was not added, and asks again: left here, the next save would add this one as well.
            context.takeBackNew(since: waiting)
            throw error
        }
        return task
    }

    // MARK: One save for many

    /// Inside `savingOnce`: the actions here and the Flipboard's leave the save to whoever began it.
    fileprivate static var holdsSaves = false

    /// Work on many tasks by the actions made for one, saved once by the caller when it is done. Each save draws the lists on screen
    /// anew before it returns: fifty tasks completed one after another held the main thread for five seconds with a store grown for
    /// years, and one save for all of them holds it for a fifth of one (the review of round 42).
    static func savingOnce<T>(_ work: () throws -> T) rethrows -> T {
        let held = holdsSaves
        holdsSaves = true
        defer { holdsSaves = held }
        return try work()
    }

    // MARK: Shared Tasks (brief 64)

    /// Quick add's task for the Shared Tasks Group (`#Shared`, its chip, its screen's "+"): a shared task with the
    /// title, description, priority and day; with one set of people it goes there, with several to the one used last
    /// (`SharedRows.listForNewTask`). Labels, reminders, repeats, deadlines and places are yours alone.
    @MainActor
    @discardableResult
    static func createShared(from parsed: QuickAddResult, notes: String, subtasks: [String], in rows: SharedRows = .shared) throws -> SharedRow {
        let title = TaskLimits.clampedTitle(parsed.title)
        guard !title.isEmpty else { throw ActionError.emptyTitle }
        return try rows.add(title: title, notes: notes, priority: parsed.priority.rawValue,
                            due: parsed.dueDate.map { SharedDue(date: $0, hasTime: parsed.hasDueTime) }, subtasks: subtasks)
    }

    /// A task of yours moved into Shared Tasks from its Group card: the shared task gets its title, description,
    /// priority and date (its open sub-tasks as a list in the description), and yours goes.
    @MainActor
    @discardableResult
    static func moveToSharedTasks(_ task: TaskItem, in context: ModelContext, rows: SharedRows = .shared) throws -> SharedRow {
        let row = try sharedCopy(of: task, rows: rows)
        delete(task, in: context)
        return row
    }

    /// The shared half of `moveToSharedTasks`, for an editor that deletes yours once it has stopped drawing it.
    @MainActor
    static func sharedCopy(of task: TaskItem, rows: SharedRows = .shared) throws -> SharedRow {
        let subtasks = task.orderedSubtasks.filter { !$0.isCompleted }.map(\.title)
        return try rows.add(title: task.title, notes: task.notes, priority: task.priority,
                            due: task.dueDate.map { SharedDue(date: $0, hasTime: task.hasDueTime) }, subtasks: subtasks)
    }

    /// What a shared task cannot hold and a move to Shared Tasks leaves behind, in words for the question the editor
    /// asks first (round 32, brief 157; the data review's B7): "label(s)", "repeat", "reminder", "deadline", "location",
    /// "ticked sub-task" / "2 ticked sub-tasks". Empty when the task has none of it: then the move asks nothing.
    static func sharedMoveLosses(of task: TaskItem) -> [String] {
        var lost: [String] = []
        let labels = task.labels?.count ?? 0
        if labels > 0 { lost.append(labels == 1 ? "label" : "labels") }
        if task.recurrence != nil { lost.append("repeat") }
        if task.reminderDate != nil || task.reminderOffsetMinutes != nil { lost.append("reminder") }
        if task.deadline != nil { lost.append("deadline") }
        if task.locationName != nil { lost.append("location") }
        let ticked = (task.subtasks ?? []).filter(\.isCompleted).count
        if ticked > 0 { lost.append(ticked == 1 ? "completed sub-task" : "\(ticked) completed sub-tasks") }
        return lost
    }

    /// The question's words under its title: "Shared tasks can’t keep its labels, repeat and deadline. They’ll be
    /// dropped." ("… its deadline. It’ll be dropped." for one thing).
    static func sharedMoveMessage(_ losses: [String]) -> String {
        guard let last = losses.last else { return "" }
        let list = losses.count == 1 ? last : losses.dropLast().joined(separator: ", ") + " and " + last
        let one = losses.count == 1 && !last.hasSuffix("s")
        return "Shared tasks can’t keep its \(list). \(one ? "It’ll" : "They’ll") be dropped."
    }

    /// Where a typed `#name` files a task: your Group by that name, no Group for the Inbox's (`InboxGroup`), else a new Group.
    static func group(typed name: String, in context: ModelContext) throws -> Project? {
        let groups = try context.fetch(FetchDescriptor<Project>()).map(\.name)
        return InboxGroup.isNamed(name, groups: groups) ? nil : try findOrCreateProject(named: name, in: context)
    }

    static func findOrCreateProject(named name: String, in context: ModelContext) throws -> Project {
        let all = try context.fetch(FetchDescriptor<Project>())
        if let existing = all.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return existing }
        let project = Project(name: name, colorHex: Color.palette[all.count % Color.palette.count].hex, sortOrder: all.count)
        context.insert(project)
        return project
    }

    static func findOrCreateLabel(named name: String, in context: ModelContext) throws -> TaskLabel {
        let all = try context.fetch(FetchDescriptor<TaskLabel>())
        if let existing = all.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return existing }
        let label = TaskLabel(name: name)
        context.insert(label)
        return label
    }

    /// Completes a task. Recurring tasks are not marked done; their due date advances instead.
    ///
    /// Monthly and yearly rules advance from their anchor day, which is stored in the rule string on the
    /// first roll if the rule came without one (the Repeat menu, older builds): Jan 31 → Feb 28 → Mar 31.
    /// A timed task's rule likewise takes the task's time on its first roll, and every roll rebuilds the
    /// next due time from the rule's hour and minute (a 2:30 repeat the spring change pushed to 3:00 is back
    /// at 2:30 the next day); an all-day task's rule has no time.
    ///
    /// The Reminder card's offset for a task (the editor's card): minutes before its time; 0 at the time, the task's own,
    /// which Settings' default reminder does not replace (the card's "At time", the supervisor after the review of brief
    /// 175); nil takes the task's own away. True if it changed; the caller saves.
    @discardableResult
    static func setReminderOffset(_ minutes: Int?, of task: TaskItem) -> Bool {
        let value = minutes.map { max(0, $0) }
        guard task.reminderOffsetMinutes != value else { return false }
        task.reminderOffsetMinutes = value
        return true
    }

    /// Subtasks (brief 32) follow: completing a task completes its open subtasks at the same moment, and
    /// un-completing it (the toast's Undo, the Completed list) reopens exactly those, by that shared
    /// `completedAt`; ones ticked by hand earlier stay ticked. A repeating task's next occurrence starts
    /// with its checklist open. Completing the last subtask leaves the parent alone (Todoist's rule).
    ///
    /// `now` is the moment of the tap; callers with their own clock (the Claude tools, tests) pass it.
    ///
    /// The next date is the first occurrence still in the future (brief 208; George, 2026-12-02, Todoist's way): after
    /// today for a task with no time, after `now` for a timed one. Completed on or before its own day or time, a task
    /// steps once from its own date, exactly as before; an overdue one skips every occurrence up to today (up to now)
    /// along its own series. Every road that completes a task comes here (`RecurrenceRule.rolledOver`).
    ///
    /// A day rolls on from its start here, never from the instant it is stored at (brief 92): an anchor is 06:00 in New
    /// York in summer time, and the rule keeps a date's time of day, so a roll past the autumn change landed at 06:00 EST,
    /// 11:00 UTC, a value the one place can't vouch for, left unanchored. A time rolls from its moment, as before.
    ///
    /// `settlingReminder` false leaves the task's own reminder moment for the caller to settle (`settleReminder`) once it
    /// has moved the date on: a Flipboard flip (round 37, brief 181).
    static func toggleCompletion(_ task: TaskItem, in context: ModelContext, now: Date = Date(), calendar: Calendar = .current,
                                 settlingReminder: Bool = true) {
        let wasCompleted = task.isCompleted
        let closedAt = task.completedAt
        if task.isCompleted {
            task.isCompleted = false
            task.completedAt = nil
        } else if let rule = task.recurrenceRule, let stored = task.dueDate {
            let roll = rule.rolledOver(from: stored, hasTime: task.hasDueTime, now: now, calendar: calendar)
            task.dueDate = roll.due
            if roll.rule.anchorDay != rule.anchorDay || roll.rule.time != rule.time { task.recurrence = roll.rule.encoded }
            if settlingReminder { settleReminder(of: task, now: now, calendar: calendar) }
        } else {
            task.isCompleted = true
            task.completedAt = now
        }
        task.touch()
        followParent(task, wasCompleted: wasCompleted, closedAt: closedAt)
        try? context.saveUnlessHeld()
    }

    /// A repeating task's own reminder moment after its roll-over, asked of the date the task has when the roll is over.
    /// It goes off once (brief 48): one for the occurrence just done goes with it. One still to come on or after the next
    /// occurrence's day stays for that one ("Water plants every day !8am" typed at 2 pm is tomorrow 8:00; the review of
    /// brief 175). An overdue task's reminder before that day goes, or it would go off for the next and its Complete roll
    /// that one on too (the second review). It is not moved to each occurrence. Since an overdue repeat skips to its next
    /// future date (brief 208), a moment that lay between the old date and the new one goes too: it would ring for an
    /// occurrence that was skipped (tonight's 20:00 on "every day" completed this morning, now due tomorrow).
    ///
    /// A switch that resets with its board (`resetBoard`, never `switchboard`) has the board's day: it begins at the board's
    /// reset, not at midnight (round 37, brief 181, round 2).
    static func settleReminder(of task: TaskItem, now: Date, calendar: Calendar = .current) {
        guard let at = task.reminderDate else { return }
        let nextDay: Date
        if let due = task.dueDate, Flipboard.isMember(task), let board = task.filterSwitchboard {
            nextDay = board.start(ofPeriodDay: board.boardDay(ofDue: due, hasTime: task.hasDueTime, calendar: calendar),
                                  calendar: calendar)
        } else {
            nextDay = task.dueDate.map { calendar.startOfDay(for: $0) } ?? now
        }
        guard at <= now || at < nextDay else { return }
        task.reminderDate = nil
        // Brief 214 (second review): a time alone no longer reminds, so a repeat's own "!9am" stored as a moment (as
        // 0.9.22 stored it) would ring once and leave every later occurrence silent. One case only is kept: the moment
        // cleared is the occurrence's own time to the minute; it stays as "at the time of the task" (0). Any other moment
        // goes as before, since the task cannot say whether it was a clock or a span ("In 1 hour", a snooze): a clock
        // typed on a repeat is stored as an offset when it is saved (`RepeatClockReminder`).
        guard task.reminderOffsetMinutes == nil, task.hasDueTime, let rule = task.recurrenceRule, let due = task.dueDate
        else { return }
        // Whole seconds too (third review): a typed clock has none; a snooze or an "In 1 hour" carries the seconds it was
        // made at, and stays a one-off even when it lands on the task's minute.
        let clock = calendar.dateComponents([.hour, .minute], from: due)
        guard calendar.dateComponents([.hour, .minute], from: at) == clock,
              at.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) == 0,
              calendar.startOfDay(for: at) < calendar.startOfDay(for: due),
              calendar.isDate(rule.firstOccurrence(onOrAfter: calendar.startOfDay(for: at), calendar: calendar),
                              inSameDayAs: at) else { return }
        task.reminderOffsetMinutes = 0
    }

    /// What completing a repeating task changes besides its date, so Undo can put it all back (round 32, brief 157; the
    /// data review's B6): the roll-over moves the date, may store an anchor or a time in the rule, clears the task's own
    /// reminder moment, may store an offset in its place (`settleReminder`), and opens the checklist.
    /// `Flipboard.RowFlip` is the same for a switch.
    struct RollOver: Equatable {
        let dueDate: Date?
        let recurrence: String?
        let reminderDate: Date?
        /// Brief 214 (second review): what `settleReminder` may write.
        let reminderOffsetMinutes: Int?
        /// The ticked sub-tasks, by id, with when each was ticked.
        let ticked: [UUID: Date]

        /// Read before the completion.
        init(_ task: TaskItem) {
            dueDate = task.dueDate
            recurrence = task.recurrence
            reminderDate = task.reminderDate
            reminderOffsetMinutes = task.reminderOffsetMinutes
            var ticked: [UUID: Date] = [:]
            for subtask in task.subtasks ?? [] where subtask.isCompleted {
                ticked[subtask.id] = subtask.completedAt ?? .distantPast
            }
            self.ticked = ticked
        }
    }

    /// Undo of a repeating task's completion: the date, the rule, the reminder moment and the ticks as `rollOver` found
    /// them. A sub-task ticked or deleted since is left as it is.
    static func undo(_ rollOver: RollOver, on task: TaskItem, in context: ModelContext) {
        task.dueDate = rollOver.dueDate
        task.recurrence = rollOver.recurrence
        task.reminderDate = rollOver.reminderDate
        task.reminderOffsetMinutes = rollOver.reminderOffsetMinutes
        for subtask in task.subtasks ?? [] where !subtask.isCompleted {
            guard let tickedAt = rollOver.ticked[subtask.id] else { continue }
            subtask.isCompleted = true
            subtask.completedAt = tickedAt == .distantPast ? nil : tickedAt
            subtask.touch()
        }
        task.touch()
        try? context.save()
    }

    /// `toggleCompletion`'s checklist half, kept out of its branches (the roll-over's time handling is
    /// brief 31's).
    private static func followParent(_ task: TaskItem, wasCompleted: Bool, closedAt: Date?) {
        for subtask in task.subtasks ?? [] {
            let reopen: Bool
            if wasCompleted {
                reopen = subtask.isCompleted && closedAt != nil && subtask.completedAt == closedAt
            } else if task.isCompleted {
                if !subtask.isCompleted {
                    subtask.isCompleted = true
                    subtask.completedAt = task.completedAt
                    subtask.touch()
                }
                continue
            } else {
                reopen = subtask.isCompleted  // rolled over to its next occurrence
            }
            if reopen {
                subtask.isCompleted = false
                subtask.completedAt = nil
                subtask.touch()
            }
        }
    }

    // MARK: Subtasks (brief 32)

    /// Adds a subtask at the end of `parent`'s checklist: the title (trimmed to one line), the parent's
    /// Group, nothing else. Given a subtask as the parent, it goes to that subtask's own parent (one level).
    @discardableResult
    static func addSubtask(_ title: String, to parent: TaskItem, in context: ModelContext) throws -> TaskItem {
        let title = TaskLimits.clampedTitle(TaskLimits.singleLine(title))
        guard !title.isEmpty else { throw ActionError.emptyTitle }
        let parent = parent.parent ?? parent
        let subtask = TaskItem(title: title, project: parent.project)
        subtask.sortOrder = ((parent.subtasks ?? []).map(\.sortOrder).max() ?? -1) + 1
        context.insert(subtask)
        subtask.parent = parent
        parent.touch()
        try context.saveUnlessHeld()
        return subtask
    }

    /// The quick-add card's sub-task lines, in order, after its task. Blank titles are skipped.
    static func addSubtasks(_ titles: [String], to parent: TaskItem, in context: ModelContext) throws {
        for title in titles where !TaskLimits.clampedTitle(TaskLimits.singleLine(title)).isEmpty {
            try addSubtask(title, to: parent, in: context)
        }
    }

    /// The one-level rule: only a task in its own right takes subtasks, and only a task without subtasks
    /// becomes one.
    static func canNest(_ task: TaskItem, under parent: TaskItem) -> Bool {
        task.persistentModelID != parent.persistentModelID && parent.parent == nil && (task.subtasks ?? []).isEmpty
    }

    /// Makes `task` the last subtask of `parent`, dropping what subtasks don't have (date, time, repeat,
    /// reminder, deadline, priority, labels) and taking the parent's Group. False, and nothing changed,
    /// when the one-level rule forbids it. The label that hides a task from Claude (`hiddenLabel`, "@private") stays:
    /// a task marked private stays private wherever it sits (round 32, brief 157; `ClaudeAccessRule.isVisible`).
    @discardableResult
    static func makeSubtask(_ task: TaskItem, of parent: TaskItem, in context: ModelContext,
                            hiddenLabel: String = ClaudeSettings().rule.hiddenLabel) -> Bool {
        guard canNest(task, under: parent) else { return false }
        task.sortOrder = ((parent.subtasks ?? []).map(\.sortOrder).max() ?? -1) + 1
        task.parent = parent
        task.project = parent.project
        task.dueDate = nil
        task.hasDueTime = false
        task.recurrence = nil
        task.reminderOffsetMinutes = nil
        task.reminderDate = nil
        task.deadline = nil
        task.priority = Priority.p4.rawValue
        task.labels = (task.labels ?? []).filter { ClaudeAccessRule.isSameLabel($0.name, hiddenLabel) }
        task.touch()
        try? context.saveUnlessHeld()
        return true
    }

    /// Moves a task to a Group (nil: the Inbox), its checklist with it.
    static func setProject(_ project: Project?, of task: TaskItem, in context: ModelContext) {
        task.project = project
        for subtask in task.subtasks ?? [] where subtask.project?.persistentModelID != project?.persistentModelID {
            subtask.project = project
            subtask.touch()
        }
        task.touch()
        try? context.saveUnlessHeld()
    }

    /// Puts a subtask at `index` in its parent's checklist (clamped) and numbers the checklist 0, 1, 2… Only the one that was moved is
    /// dated (`place`).
    static func moveSubtask(_ subtask: TaskItem, to index: Int, in context: ModelContext) {
        guard let parent = subtask.parent else { return }
        var order = parent.orderedSubtasks.filter { $0.persistentModelID != subtask.persistentModelID }
        order.insert(subtask, at: max(0, min(index, order.count)))
        for (i, item) in order.enumerated() where item.sortOrder != i {
            item.sortOrder = i
            if item.persistentModelID == subtask.persistentModelID { item.touch() }
        }
        try? context.save()
    }

    /// Writes the places a row dragged in a list sorted by hand asks for (`ManualOrder.changes`), to those tasks alone, in one save.
    /// Only the one that was `moved` is dated: the others get a number on the way, and nobody has changed them. Dated too, each of them
    /// came back if another device had deleted it before the drag, and was left alone by what Claude had asked for before it.
    static func place(_ tasks: [TaskItem], at places: [UUID: Int], moved: UUID, in context: ModelContext) {
        guard !places.isEmpty else { return }
        for task in tasks {
            guard let place = places[task.id], task.sortOrder != place else { continue }
            task.sortOrder = place
            if task.id == moved { task.touch() }
        }
        do { try context.saveUnlessHeld() } catch { context.takeBack() }
    }

    /// The Repeat menu (task popout, its date card, Custom…): sets or clears the task's repeat and saves, as typing
    /// its words would (brief 97, `RecurrenceRule.picked`): a task with no date gets the repeat's next occurrence
    /// ("Every month on the 28th" picked on the 11th starts on the 28th; it used to start today); a dated one keeps
    /// its day and time. A monthly or yearly repeat keeps the day the task returns to (`keepingAnchor`): picking
    /// "Every month" again on a "31st" task due Feb 28 used to store the plain rule, and the task repeated on the 28th
    /// from then on. A timed task's repeat keeps its time (`RecurrenceRule.timed`).
    static func setRecurrence(_ rule: RecurrenceRule?, on task: TaskItem, in context: ModelContext, now: Date = Date(),
                              calendar: Calendar = .current) {
        if let rule {
            let pick = rule.picked(due: task.dueDate, hasTime: task.hasDueTime, previous: task.recurrenceRule, now: now,
                                   calendar: calendar)
            if task.dueDate == nil {
                task.dueDate = pick.due
                task.hasDueTime = false
            }
            task.recurrenceRule = pick.rule
        } else {
            task.recurrenceRule = nil
        }
        task.touch()
        try? context.save()
    }

    /// Keeps a repeating task's rule on the task's time after something changed `dueDate` or `hasDueTime`
    /// (the editor's time and date setters). Does not save; the caller does.
    static func syncRepeatTime(of task: TaskItem) {
        guard let rule = task.recurrenceRule else { return }
        let timed = rule.timed(to: task.dueDate, hasTime: task.hasDueTime)
        if timed.time != rule.time { task.recurrenceRule = timed }
    }

    /// A task without a time moves to the day `date` falls on here, from its start (brief 92): a date picker hands back the
    /// picked day at the time of day of the date it opened on (an anchor's 05:00 or 06:00 in New York), which across a
    /// clock change is neither an anchor nor a midnight here, and the one place couldn't anchor it. A timed task keeps its
    /// time on the new day; with `keepTime: false` (Snooze, an undo) it takes `date` as its moment.
    static func reschedule(_ task: TaskItem, to date: Date?, keepTime: Bool = true, calendar: Calendar = .current,
                           in context: ModelContext) {
        if let date, let old = task.dueDate, task.hasDueTime, keepTime {
            let comps = calendar.dateComponents([.hour, .minute], from: old)
            task.dueDate = calendar.date(bySettingHour: comps.hour ?? 9, minute: comps.minute ?? 0, second: 0, of: date)
        } else if let date, !task.hasDueTime {
            task.dueDate = calendar.startOfDay(for: date)
        } else {
            task.dueDate = date
            if date == nil {
                task.hasDueTime = false
                // A reminder before the due time has nothing left to count from (round 25, after brief 127): kept, it
                // would come back unasked the day the task is given a time again. Every "Remove Date" comes through here.
                task.reminderOffsetMinutes = nil
            }
        }
        syncRepeatTime(of: task)
        task.touch()
        try? context.saveUnlessHeld()
    }

    /// Every stored field `reschedule` writes (brief 213), read before and after a move so the toast's Undo can put them
    /// back: the date; whether it has a time (a move to no date takes it away); the reminder's offset before the due time
    /// (a move to no date takes that away too); the repeat's rule, whose time follows a timed task's (`syncRepeatTime`).
    /// The task's own reminder moment (`reminderDate`) is not one of them: a move leaves it where it is. The modification
    /// stamp (`updatedAt`) is written by every move and every Undo (`touch`), and is not put back.
    struct MovedFields: Equatable {
        var dueDate: Date?
        var hasDueTime: Bool
        var reminderOffsetMinutes: Int?
        var recurrence: String?

        init(_ task: TaskItem) {
            dueDate = task.dueDate
            hasDueTime = task.hasDueTime
            reminderOffsetMinutes = task.reminderOffsetMinutes
            recurrence = task.recurrence
        }

        func apply(to task: TaskItem) {
            task.dueDate = dueDate
            task.hasDueTime = hasDueTime
            task.reminderOffsetMinutes = reminderOffsetMinutes
            task.recurrence = recurrence
        }
    }

    /// A move of a task's date made outside its card, as its Undo needs it: the task (by id), whether it was completed,
    /// and the fields as the move found them and as it left them.
    struct Move: Equatable {
        let id: UUID
        let title: String
        let wasCompleted: Bool
        let before: MovedFields
        let after: MovedFields
    }

    /// `reschedule`, and what it changed, for the toast's Undo (brief 213): a row's swipe, menu and calendar, a drop on a
    /// day. Nil when it changed nothing (Tomorrow on a task already due tomorrow), which shows no toast.
    @discardableResult
    static func move(_ task: TaskItem, to date: Date?, calendar: Calendar = .current, in context: ModelContext) -> Move? {
        let before = MovedFields(task)
        reschedule(task, to: date, calendar: calendar, in: context)
        let after = MovedFields(task)
        guard after != before else { return nil }
        return Move(id: task.id, title: task.title, wasCompleted: task.isCompleted, before: before, after: after)
    }

    /// Undo of a `move`: the fields as the move found them, saved; true if it put them back. It does nothing while the
    /// move no longer applies: the task is gone, it was completed or reopened since, or any field the move wrote has
    /// changed since (its card, a sync, another move). Fetched by id: the task may have gone since (brief 157).
    @discardableResult
    static func undo(_ move: Move, in context: ModelContext) -> Bool {
        guard let task = task(withID: move.id, in: context), task.isCompleted == move.wasCompleted,
              MovedFields(task) == move.after else { return false }
        move.before.apply(to: task)
        task.touch()
        try? context.save()
        return true
    }

    /// A task moved to another Group (nil: to none) outside its card, as its Undo needs it (round 44): the Groups by id.
    struct GroupMove: Equatable {
        let id: UUID
        let before: UUID?
        let after: UUID?
    }

    /// `setProject`, and what it changed; nil when the task is there already.
    static func move(_ task: TaskItem, toGroup group: Project?, in context: ModelContext) -> GroupMove? {
        let before = task.project?.id
        guard before != group?.id else { return nil }
        setProject(group, of: task, in: context)
        return GroupMove(id: task.id, before: before, after: group?.id)
    }

    /// Undo of a move to a Group, the checklist with it: nothing if the task or the Group it came from has gone, or it was moved
    /// again since.
    @discardableResult
    static func undo(_ move: GroupMove, in context: ModelContext) -> Bool {
        guard let task = task(withID: move.id, in: context), task.project?.id == move.after else { return false }
        var group: Project?
        if let id = move.before {
            group = (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })))?.first
            guard group != nil else { return false }
        }
        setProject(group, of: task, in: context)
        return true
    }

    /// Sets (or, with nil, removes) the task's own reminder moment ("!15m", brief 48) and saves. Its
    /// notification follows on the save (`NotificationScheduler.triggers`).
    static func setReminderDate(_ date: Date?, of task: TaskItem, in context: ModelContext) {
        guard task.reminderDate != date else { return }
        task.reminderDate = date
        task.touch()
        try? context.save()
    }

    static func delete(_ task: TaskItem, in context: ModelContext) {
        context.delete(task)
        try? context.saveUnlessHeld()
    }

    /// The task with this id in `context`'s store (or waiting to be inserted), nil when there is none: what an action
    /// that runs a moment after it was asked for acts on (round 32, brief 157), never the model it was asked with.
    static func task(withID id: UUID, in context: ModelContext) -> TaskItem? {
        try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first
    }

    struct DefaultFilter {
        /// Seed key for `SeedIdentity.savedFilter`; never change it, unlike the display name.
        let key: String
        let name: String
        let query: String
        let colorHex: String
    }

    static let defaultFilters: [DefaultFilter] = [
        DefaultFilter(key: "focus", name: "Focus", query: "(p1 | p2) & (overdue | today)", colorHex: "#E5484D"),
        DefaultFilter(key: "this-week", name: "This week", query: "next 7 days | overdue", colorHex: "#5E81F4"),
        DefaultFilter(key: "waiting", name: "Waiting", query: "@waiting", colorHex: "#9A9A9A"),
        DefaultFilter(key: "unscheduled", name: "Unscheduled", query: "no date & !recurring", colorHex: "#B07CF5"),
    ]

    nonisolated static let didSeedDefaultsKey = "didSeedDefaults"

    /// Adds a few starter filters on a brand-new install so the feature is discoverable.
    ///
    /// Each default filter gets the same stable id on every device (`SeedIdentity`), and is skipped if a
    /// filter with that id or that name already exists. A device that seeds before its first CloudKit
    /// import still creates copies, but they share ids with the other devices' copies, and
    /// `Deduplicator` collapses them after the import. The per-device flag only saves the fetch.
    /// When a seed is made on HITList's own engine (brief 143, the review's finding 11): long ago, the same on every
    /// device, so a seed loses to any marker (a default filter the person deleted stays deleted on a new device) and to
    /// any copy iCloud holds (one the person edited keeps the edit), and two devices' untouched seeds are one record.
    static let engineSeedDate = Date(timeIntervalSinceReferenceDate: 0) // 2001-01-01 00:00 UTC

    /// `engine`: which engine syncs this launch's store (`SyncEngineSwitch`). On the mirror the seed keeps today's
    /// stamps exactly: there `Deduplicator` keeps the earliest `createdAt`, and an old stamp would let a pristine seed
    /// win over the person's copy.
    static func seedDefaultsIfNeeded(in context: ModelContext, defaults: UserDefaults = AppGroup.defaults,
                                     engine: SyncEngineBoard.Engine = SyncEngineSwitch.current) {
        guard !defaults.bool(forKey: didSeedDefaultsKey) else { return }
        do {
            let existing = try context.fetch(FetchDescriptor<SavedFilter>())
            let ids = Set(existing.map(\.id))
            let names = Set(existing.map { Deduplicator.nameKey($0.name) })
            for (i, seed) in defaultFilters.enumerated() {
                let id = SeedIdentity.savedFilter(seed.key)
                guard !ids.contains(id), !names.contains(Deduplicator.nameKey(seed.name)) else { continue }
                let filter = SavedFilter(name: seed.name, query: seed.query, colorHex: seed.colorHex, sortOrder: i)
                filter.id = id
                if engine == .own {
                    filter.createdAt = engineSeedDate
                    filter.updatedAt = engineSeedDate
                }
                context.insert(filter)
            }
            try context.save()
            defaults.set(true, forKey: didSeedDefaultsKey)
        } catch {
            context.takeBack()
            print("seedDefaults failed: \(error)")
        }
    }

    #if DEBUG
    /// Developer aid (round 31): `-seedSyncLoad N` puts N ordinary tasks in four Groups on an empty side store, so a
    /// first sync of a store that size can be timed on a device (the engine's store writes on the main thread).
    /// Debug builds only, side stores only, once.
    static func seedSyncLoadIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments,
                                        storeName: String = ModelContainerFactory.storeName) {
        guard let index = arguments.firstIndex(of: "-seedSyncLoad"), arguments.indices.contains(index + 1),
              let count = Int(arguments[index + 1]), count > 0, storeName != ModelContainerFactory.mainStoreName,
              ((try? context.fetchCount(FetchDescriptor<TaskItem>())) ?? 1) == 0 else { return }
        do {
            let groups = try (1...4).map { try findOrCreateProject(named: "Load \($0)", in: context) }
            let label = try findOrCreateLabel(named: "load", in: context)
            let today = Date()
            for i in 0..<min(count, 20_000) {
                let due = i % 3 == 0 ? Calendar.current.date(byAdding: .day, value: i % 60, to: today) : nil
                context.insert(TaskItem(title: "Load task \(i + 1)",
                                        notes: i % 5 == 0 ? "A note of ordinary length, as a real task has." : "",
                                        priority: 1 + i % 4, dueDate: due, project: groups[i % groups.count],
                                        labels: i % 4 == 0 ? [label] : []))
            }
            try context.save()
        } catch {
            print("-seedSyncLoad failed: \(error)")
        }
    }

    /// Developer aid (brief 193): `-seedGrownStore 600,4400` fills an empty side store with a store shaped like George's
    /// after his Todoist import of completed tasks: `open` open top-level tasks (every twentieth with a checklist of two
    /// sub-tasks besides) over 30 Groups, 40 labels, dates, times, repeats and reminders, with five loose switches and a daily Switchboard of three, and `completed`
    /// completed tasks whose completion moments spread over the eight years before now, some in each Group and a fifth
    /// in none. The same arguments make the same store (a fixed generator), so a store seeded for one build can be
    /// seeded again for another. A third and fourth number say how many Groups and labels the tasks are spread over
    /// (`-seedGrownStore 150,4800,8,5`): with few of each, as George has them, a Group holds 480 tasks and a label as many,
    /// and whatever reads all of a Group's tasks costs four times as much (round 46). Debug builds only, side stores only,
    /// once; a Release build opens the store a Debug build seeded (same app group, same `HITLIST_STORE_SUFFIX`).
    @MainActor
    static func seedGrownStoreIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments,
                                          storeName: String = ModelContainerFactory.storeName, now: Date = Date()) {
        guard let index = arguments.firstIndex(of: "-seedGrownStore"), arguments.indices.contains(index + 1),
              let size = GrownStoreSize(arguments[index + 1]), storeName != ModelContainerFactory.mainStoreName,
              ((try? context.fetchCount(FetchDescriptor<TaskItem>())) ?? 1) == 0 else { return }
        do {
            try seedGrownStore(size, in: context, now: now)
            print("-seedGrownStore \(size.open),\(size.completed) seeded \(storeName)")
        } catch {
            print("-seedGrownStore failed: \(error)")
        }
        fflush(stdout)
    }

    /// How many open and completed tasks `-seedGrownStore` makes ("600,4400"), and over how many Groups and labels ("150,4800,8,5").
    struct GrownStoreSize: Equatable {
        let open: Int
        let completed: Int
        var groups = 30
        var labels = 40

        init(open: Int, completed: Int, groups: Int = 30, labels: Int = 40) {
            self.open = open
            self.completed = completed
            self.groups = groups
            self.labels = labels
        }

        init?(_ text: String) {
            let parts = text.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2 || parts.count == 4, let open = parts[0], let completed = parts[1], open >= 0, completed >= 0,
                  open + completed > 0, open + completed <= 50_000 else { return nil }
            guard parts.count == 4 else {
                self.init(open: open, completed: completed)
                return
            }
            guard let groups = parts[2], let labels = parts[3], (1...200).contains(groups), (2...200).contains(labels) else { return nil }
            self.init(open: open, completed: completed, groups: groups, labels: labels)
        }
    }

    /// The grown store itself (`seedGrownStoreIfRequested`), into `context`, saved once at the end.
    @MainActor
    static func seedGrownStore(_ size: GrownStoreSize, in context: ModelContext, now: Date = Date()) throws {
        var random = SeedRandom(seed: UInt64(size.open) &* 1_000_003 &+ UInt64(size.completed))
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let groups = try (1...size.groups).map { try findOrCreateProject(named: "Grown \($0)", in: context) }
        let labels = try (1...size.labels).map { try findOrCreateLabel(named: "grown-\($0)", in: context) }
        let saved = [("Grown p1", "p1"), ("Grown errands", "@grown-1 | @grown-2"), ("Grown week", "next 7 days & !#\"Grown 3\"")]
        for (i, filter) in saved.enumerated() {
            context.insert(SavedFilter(name: filter.0, query: filter.1, colorHex: "#B07CF5", sortOrder: 100 + i))
        }
        func pickLabels() -> [TaskLabel] {
            switch random.next(100) {
            case 0..<55: return []
            case 55..<85: return [labels[random.next(labels.count)]]
            default:
                let a = random.next(labels.count)
                return [labels[a], labels[(a + 1 + random.next(labels.count - 1)) % labels.count]]
            }
        }
        // Open tasks: a quarter in no Group (the Inbox), the rest over the Groups; dated tasks a month back to two
        // months ahead, a third of them at a time; repeats, reminders, deadlines and notes as a real list has them.
        let rules: [RecurrenceRule] = [.daily, .weekly, .monthly, .weekdays]
        var parents: [TaskItem] = []
        for n in 0..<size.open {
            let group = random.next(4) == 0 ? nil : groups[random.next(groups.count)]
            let dated = random.next(100) < 45
            let timed = dated && random.next(3) == 0
            var due: Date?
            if dated {
                let day = cal.date(byAdding: .day, value: random.next(90) - 30, to: today) ?? today
                due = timed ? cal.date(bySettingHour: 7 + random.next(13), minute: 15 * random.next(4), second: 0, of: day) : day
            }
            let task = TaskItem(title: "Grown task \(n + 1)", notes: random.next(5) == 0 ? "A note of ordinary length, as a real task has." : "",
                                priority: 1 + random.next(4), dueDate: due, hasDueTime: timed, project: group,
                                labels: pickLabels(),
                                recurrence: dated && random.next(100) < 12 ? rules[random.next(rules.count)] : nil)
            if timed, random.next(3) == 0 { task.reminderOffsetMinutes = [0, 10, 30, 60][random.next(4)] }
            if random.next(50) == 0 { task.reminderDate = now.addingTimeInterval(Double(1 + random.next(14)) * 86_400) }
            if random.next(40) == 0 { task.deadline = cal.date(byAdding: .day, value: 3 + random.next(30), to: today) }
            task.createdAt = now.addingTimeInterval(-Double(random.next(400 * 86_400)))
            task.updatedAt = task.createdAt
            context.insert(task)
            // Every twentieth task has a checklist of two.
            if n % 20 == 0 { parents.append(task) }
        }
        for parent in parents {
            for i in 1...2 {
                let subtask = TaskItem(title: "Grown step \(i)", project: parent.project)
                subtask.sortOrder = i
                subtask.createdAt = parent.createdAt
                context.insert(subtask)
                subtask.parent = parent
            }
        }
        // Completed tasks over the eight years before now: a fifth in no Group, the rest over every Group (each Group
        // gets one before any gets two), most dated near their completion, a few that repeated once.
        let span = 8 * 365 * 86_400
        for n in 0..<size.completed {
            let group: Project? = n < groups.count ? groups[n] : (random.next(5) == 0 ? nil : groups[random.next(groups.count)])
            let done = now.addingTimeInterval(-Double(60 + random.next(span)))
            let dated = random.next(100) < 60
            let task = TaskItem(title: "Done task \(n + 1)", priority: 1 + random.next(4),
                                dueDate: dated ? cal.startOfDay(for: done.addingTimeInterval(-Double(random.next(3)) * 86_400)) : nil,
                                project: group, labels: pickLabels())
            task.isCompleted = true
            task.completedAt = done
            task.createdAt = done.addingTimeInterval(-Double(random.next(60 * 86_400)))
            task.updatedAt = done
            context.insert(task)
        }
        try context.save()
        // A few switches, as his Flipboard has: five loose and a daily board of three.
        for (i, title) in ["Grown water", "Grown stretch", "Grown journal", "Grown vitamins", "Grown inbox zero"].enumerated() {
            try Flipboard.createSwitch(title: title, rule: i % 2 == 0 ? .daily : .weekly, in: context, now: now)
        }
        let board = try Flipboard.createSwitchboard(name: "Grown evening", cadence: .daily, in: context)
        for title in ["Grown dishes", "Grown lunch", "Grown lights"] {
            try Flipboard.createSwitch(title: title, rule: Flipboard.cadenceRule(.daily), board: board, in: context, now: now)
        }
        try context.save()
    }

    /// A small fixed generator (SplitMix64), so a grown store is the same store every time it is seeded.
    struct SeedRandom {
        private var state: UInt64
        init(seed: UInt64) { state = seed }

        mutating func next(_ bound: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Int(z % UInt64(max(1, bound)))
        }
    }

    /// Developer aid (round 32, the move's rehearsal: `dev/SYNC-ENGINE.md` section 14, stage 4):
    /// `-seedFromNewestBackup` fills an empty side store from the newest daily backup of the real store on this
    /// device (`LocalBackup.directory`, which every build on a device shares), ids kept, so that a Debug Mac and a
    /// Debug iPhone hold the same items under the same ids as the real devices do. It reads the backup and writes
    /// only the side store; it prints counts and never a title. Debug builds only, side stores only, once.
    @MainActor
    static func seedFromNewestBackupIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments,
                                                storeName: String = ModelContainerFactory.storeName,
                                                directory: URL = LocalBackup.directory) {
        guard arguments.contains("-seedFromNewestBackup"), storeName != ModelContainerFactory.mainStoreName,
              ((try? context.fetchCount(FetchDescriptor<TaskItem>())) ?? 1) == 0 else { return }
        guard let url = LocalBackup.backups(in: directory).last else {
            print("REHEARSAL no backup of the real store on this device")
            return
        }
        do {
            let snapshot = try Snapshot.from(json: try Data(contentsOf: url))
            let summary = try SnapshotBuilder.restore(snapshot, into: context, overwriteNewer: true)
            try context.save()
            print("REHEARSAL \(url.lastPathComponent): \(snapshot.tasks.count) tasks, \(snapshot.projects.count) groups, "
                  + "\(snapshot.labels.count) labels; \(summary.description)")
        } catch {
            print("REHEARSAL failed: \(error)")
        }
        fflush(stdout)
    }
    #endif

    /// Developer aid: `HITList -seedSampleData` inserts one task with a project, a label and a sub-task so
    /// every record type and field exists in CloudKit (needed once before deploying the schema to
    /// Production). Only into a side store (`HITLIST_STORE_SUFFIX`, which a Development build sets for itself): never into
    /// HITList.store, from where the sample would reach every device.
    static func seedSampleDataIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments,
                                          storeName: String = ModelContainerFactory.storeName) {
        guard arguments.contains("-seedSampleData") else { return }
        guard storeName != ModelContainerFactory.mainStoreName else {
            print("-seedSampleData ignored: it seeds only a side store (HITLIST_STORE_SUFFIX=schema), never \(storeName)")
            return
        }
        do {
            let project = try findOrCreateProject(named: "Sample Project", in: context)
            let label = try findOrCreateLabel(named: "sample", in: context)
            let task = TaskItem(title: "Sample task (safe to delete)", notes: "Created by -seedSampleData", priority: 2,
                                dueDate: Calendar.current.startOfDay(for: Date()), project: project, labels: [label])
            // Schema V5's `reminderDate` (brief 48) reaches CloudKit only on a record that has one. A side store
            // never schedules notifications (`NotificationScheduler.bootstrap`), so this one never goes off.
            task.reminderDate = Date().addingTimeInterval(15 * 60)
            // Every other optional field too, for the same reason: Development learns a field only from a record
            // that carries it, and Production rejects a record with a field it lacks, after which that device
            // exports nothing. V2's `deadline`, `locationName` and `flipPeriodStart` were left out of this seed,
            // so neither environment had them, and the first flip of a switch on a friend's Mac stopped his sync
            // (2026-11-06). `CloudKitSchemaTests` fails when a field is left out here or is missing from Production.
            task.deadline = Calendar.current.startOfDay(for: Date().addingTimeInterval(7 * 86_400))
            task.locationName = "Sample location"
            task.reminderOffsetMinutes = 30
            task.flipPeriodStart = Date()
            task.recurrence = RecurrenceRule.weekly.encoded
            context.insert(task)
            // A completed task, so `completedAt` is carried too.
            let done = TaskItem(title: "Sample completed task (safe to delete)", notes: "Created by -seedSampleData",
                                project: project, labels: [label])
            done.isCompleted = true
            done.completedAt = Date()
            context.insert(done)
            try context.save()
            // Schema V3's `parent` reaches CloudKit only on a record that has one.
            try addSubtask("Sample sub-task (safe to delete)", to: task, in: context)
            // Schema V4's Profile, the same way (brief 34).
            try ProfileStore(context: context).seedSampleProfiles()
            // Schema V6's Switchboard (brief 72) and a switch on it, both opted in and the board weekly on a chosen
            // day, so CD_Switchboard, CD_switchboard and CD_overdueBecomesTask reach Development with real values.
            let board = Switchboard(name: "Sample Switchboard (safe to delete)")
            board.cadence = "weekly"
            board.resetMinutes = 9 * 60
            board.resetWeekday = 7
            board.overdueBecomesTask = true
            context.insert(board)
            let sample = try Flipboard.createSwitch(title: "Sample switch (safe to delete)", rule: .weekly, in: context)
            sample.switchboard = board
            sample.overdueBecomesTask = true
            try context.save()
        } catch {
            print("seedSampleData failed: \(error)")
        }
    }

    /// Developer aid for screenshots and sessions: `HITList -seedDemoData` fills an empty side store with a
    /// believable week, each line typed the way quick add reads it (so the data is exactly what a person would
    /// have), with Groups, labels, repeats, two brain-dump tasks for the Inbox and two loose Flipboard switches,
    /// then two Switchboards (brief 72, `demoBoards`): "Before Bed" (daily, 04:00, four switches, one with a time,
    /// two flipped) and "Deep Clean" (weekly, three switches, one flipped).
    /// Only a side store, like `-seedSampleData`, and only an empty one, so a relaunch doesn't double it.
    static let demoLines = [
        "Call the dentist tomorrow 9am p2 #Home",
        "Buy groceries today 6pm #Home @errands",
        "Reply to Sam about the lease today p2 #Work @waiting",
        "Finish the quarterly report fri p1 #Work",
        "Pay rent fri 5pm p1 #Finance @bills every month",
        "Book flights for the trip next week #Personal",
        "Gym today 7am #Health every weekday",
        "Renew passport p3 #Personal",
        "Read the article Alex sent",
        "Birthday present ideas for Mom",
        "Water the plants every 3 days @flipboard",
        "Take out the recycling every week @flipboard",
    ]

    static func seedDemoDataIfRequested(in context: ModelContext, arguments: [String] = CommandLine.arguments,
                                        storeName: String = ModelContainerFactory.storeName, now: Date = Date()) {
        guard arguments.contains("-seedDemoData") else { return }
        guard storeName != ModelContainerFactory.mainStoreName else {
            print("-seedDemoData ignored: it seeds only a side store (HITLIST_STORE_SUFFIX=demo), never \(storeName)")
            return
        }
        guard (try? context.fetchCount(FetchDescriptor<TaskItem>())) == 0 else { return }
        let parser = QuickAddParser(now: now, weekStart: Preferences.weekStartWeekday())
        do {
            // The Flipboard's own label first (green, its stable id), so "@flipboard" in a line finds it rather than
            // making a gray one: a real store's switches come from the Flipboard and show it green.
            _ = try Flipboard.label(in: context)
            for line in demoLines {
                _ = try create(from: parser.parse(line), defaultProject: nil, defaultLabel: nil, in: context)
            }
            try seedDemoBoards(in: context, now: now)
        } catch {
            print("seedDemoData failed: \(error)")
        }
    }

    /// A demo Switchboard: its name, cadence, and its switches (title, time, flipped).
    struct DemoBoard {
        let name: String
        let cadence: SwitchboardSchedule.Cadence
        let switches: [(title: String, time: PickerTime?, flipped: Bool)]
    }

    static let demoBoards = [
        DemoBoard(name: "Before Bed", cadence: .daily, switches: [
            ("Take meds", PickerTime(hour: 21, minute: 0), false),
            ("Brush teeth", nil, true),
            ("Floss", nil, true),
            ("Read 20 minutes", nil, false),
        ]),
        DemoBoard(name: "Deep Clean", cadence: .weekly, switches: [
            ("Vacuum", nil, true),
            ("Clean the bathroom", nil, false),
            ("Change the sheets", nil, false),
        ]),
    ]

    private static func seedDemoBoards(in context: ModelContext, now: Date) throws {
        for demo in demoBoards {
            let board = try Flipboard.createSwitchboard(name: demo.name, cadence: demo.cadence, in: context)
            for item in demo.switches {
                let task = try Flipboard.createSwitch(title: item.title, rule: Flipboard.cadenceRule(demo.cadence),
                                                      time: item.time, board: board, in: context, now: now)
                if item.flipped { Flipboard.flip(task, in: context, now: now) }
            }
        }
    }

    enum ActionError: LocalizedError {
        case emptyTitle
        var errorDescription: String? { "A task needs a title." }
    }
}

extension ModelContext {
    /// `save()`, but for work done inside `TaskActions.savingOnce`, which is saved whole at its end.
    @MainActor
    func saveUnlessHeld() throws {
        if !TaskActions.holdsSaves { try TapWatch.shared.piece("save") { try save() } }
    }
}

import SwiftUI
