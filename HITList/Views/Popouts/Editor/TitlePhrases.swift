import Foundation
import SwiftData
import HITListCore

/// What the quick-add phrases typed into the task editor's title set (brief 65), read against the task: the
/// same `QuickAddParser` as the quick-add card, but a phrase sets only what it names and the task keeps the
/// rest. A day keeps the task's time of day (as picking a day in the date card does); a time alone lands on the
/// task's own day; a repeat alone keeps the task's day and time (as the Repeat pill does). On an undated task a
/// time or a repeat is dated as quick add would date it (the next 9 am, the repeat's first day).
///
/// The editor's rows show these over the task while it is typed (`EditorFields`) and Confirm saves them
/// (`apply(to:in:)`): the phrase leaves the title and the fields take its values.
struct TitlePhrases: Equatable {
    struct Due: Equatable {
        var date: Date
        var hasTime: Bool
    }

    /// The title as Confirm saves it: the text without the phrases read (each with one space beside it), every
    /// other character as typed, on one line, trimmed. Empty when the title is only phrases (the stored one stays).
    var title: String
    /// Nil: no day or time typed (the task's stay).
    var due: Due?
    /// Typed, and already anchored and timed to the task's due date as it will be.
    var recurrence: RecurrenceRule?
    var priority: Priority?
    var projectName: String?
    /// Added to the task's labels.
    var labelNames: [String] = []
    /// "!15mb", "!15 minutes before" (0 for "!at", "!At time of task": at the due time).
    var reminderOffsetMinutes: Int?
    /// "!15m", "!In 15 minutes": that long from the parser's now; "!4pm": that time on the task's due day (brief 175).
    var reminderDate: Date?
    /// The clock time typed ("!8:45am") that `reminderDate` came from, which on a timed repeat is saved as an offset
    /// (brief 214: `RepeatClockReminder`); nil for any other reminder.
    var reminderClock: ReminderClock?

    /// Nothing but words: Confirm sets no field.
    var isEmpty: Bool {
        due == nil && recurrence == nil && priority == nil && projectName == nil && labelNames.isEmpty
            && reminderOffsetMinutes == nil && reminderDate == nil
    }

    /// `result` is the parse of `text` (`TaskEditorDraft.parsed`); `dueDate`, `hasDueTime` and `repeats` are the task's;
    /// `now` is the parser's.
    init(text: String, result: QuickAddResult, dueDate: Date?, hasDueTime: Bool, repeats: RecurrenceRule? = nil,
         calendar: Calendar = .current, now: Date = Date()) {
        let read = result.tokens.filter { !$0.isSuperseded }
        let kinds = Set(read.map(\.kind))

        var title = text
        let spans = read.compactMap { QuickAddDisabledPhrase($0, in: text).map { $0.start..<($0.start + $0.length) } }
        for span in spans.sorted(by: { $0.lowerBound > $1.lowerBound }) { title = TaskEditorDraft.removing(span, from: title) }
        self.title = TaskLimits.singleLine(title).trimmingCharacters(in: .whitespacesAndNewlines)

        if kinds.contains(.date), var parsed = result.dueDate {
            // "starting <day>" leans on a repeat (brief 127): with none typed, the task's own starts on its first day
            // on or after that one, as quick add starts a typed one ("starting nov 10" on a Monday repeat: Nov 16).
            if !kinds.contains(.recurrence), let rule = repeats,
               read.contains(where: { $0.kind == .date && $0.text.lowercased().hasPrefix("starting") }) {
                let start = rule.firstOccurrence(onOrAfter: calendar.startOfDay(for: parsed), calendar: calendar)
                parsed = result.hasDueTime ? Self.day(start, at: parsed, calendar: calendar) : start
            }
            if result.hasDueTime {
                due = Due(date: parsed, hasTime: true)
            } else if hasDueTime, let current = dueDate {
                due = Due(date: Self.day(parsed, at: current, calendar: calendar), hasTime: true)
            } else {
                due = Due(date: calendar.startOfDay(for: parsed), hasTime: false)
            }
        } else if kinds.contains(.time), let parsed = result.dueDate {
            due = Due(date: dueDate.map { Self.day($0, at: parsed, calendar: calendar) } ?? parsed, hasTime: true)
        } else if kinds.contains(.recurrence), dueDate == nil, let parsed = result.dueDate {
            due = Due(date: parsed, hasTime: result.hasDueTime)
        }

        if kinds.contains(.recurrence), let rule = result.recurrence {
            let day = due?.date ?? dueDate
            let timed = due?.hasTime ?? hasDueTime
            recurrence = day.map { rule.anchored(to: $0, calendar: calendar).timed(to: $0, hasTime: timed, calendar: calendar) } ?? rule
        }
        if kinds.contains(.priority) { priority = result.priority }
        if kinds.contains(.project) { projectName = result.projectName }
        labelNames = result.labelNames
        reminderOffsetMinutes = result.reminderOffsetMinutes
        reminderDate = result.reminderDate
        // A clock time goes off on the task's due day as it will be saved, typed or its own (brief 175).
        if let clock = result.reminderClock {
            reminderDate = clock.date(dueDay: due?.date ?? dueDate, now: now, calendar: calendar)
            reminderClock = clock
        }
    }

    /// The reminder fields as they are saved (brief 214): a clock on a timed repeat becomes the offset it is, given the
    /// fields the task will have (`RepeatClockReminder`).
    static func savedReminder(offset: Int?, moment: Date?, phrases: TitlePhrases, due: Date?, hasDueTime: Bool,
                              repeats: Bool) -> (offset: Int?, moment: Date?) {
        guard let clock = phrases.reminderClock, phrases.reminderDate != nil else { return (offset, moment) }
        return RepeatClockReminder.stored(offset: offset, moment: moment, clock: clock, due: due, hasDueTime: hasDueTime,
                                          repeats: repeats)
    }

    /// `day`'s date at `time`'s hour and minute.
    static func day(_ day: Date, at time: Date, calendar: Calendar) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0,
                             of: calendar.startOfDay(for: day)) ?? day
    }

    /// Confirm: the fields take the phrases' values (the title is the draft's to save). Groups and labels nobody
    /// has yet are made, as quick add makes them; a Group moves the checklist with the task. Saves.
    @MainActor
    func apply(to task: TaskItem, in context: ModelContext) throws {
        if let due {
            task.dueDate = due.date
            task.hasDueTime = due.hasTime
        }
        if let recurrence {
            task.recurrenceRule = recurrence
        } else if due != nil {
            TaskActions.syncRepeatTime(of: task)
        }
        if let priority { task.priorityValue = priority }
        if let projectName {
            TaskActions.setProject(try TaskActions.findOrCreateProject(named: projectName, in: context), of: task, in: context)
        }
        if !labelNames.isEmpty {
            var labels = task.labels ?? []
            for name in labelNames where !labels.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                labels.append(try TaskActions.findOrCreateLabel(named: name, in: context))
            }
            task.labels = labels
        }
        // Zero is kept: at the due time, the task's own (Settings' default fills only nil; the review of brief 175).
        if let reminderOffsetMinutes { task.reminderOffsetMinutes = max(0, reminderOffsetMinutes) }
        if let reminderDate { task.reminderDate = reminderDate }
        let saved = Self.savedReminder(offset: task.reminderOffsetMinutes, moment: task.reminderDate, phrases: self,
                                       due: task.dueDate, hasDueTime: task.hasDueTime, repeats: task.recurrence != nil)
        task.reminderOffsetMinutes = saved.offset
        task.reminderDate = saved.moment
        task.touch()
        try context.save()
    }
}

/// What the task editor's rows show (brief 65): the task's values, with whatever the title's phrases set laid
/// over them, exactly as Confirm will save them. The date row, the Group row, the check's colour and every pill
/// read from here, so "today" highlighted in the title reads "Today" on the date row before anything is saved.
struct EditorFields: Equatable {
    var dueDate: Date?
    var hasDueTime: Bool
    var recurrence: RecurrenceRule?
    var priority: Priority
    /// Nil is the Inbox.
    var projectName: String?
    /// Sorted as `TaskItem.labelList` sorts them.
    var labelNames: [String]
    var reminderOffsetMinutes: Int?
    var reminderDate: Date?

    @MainActor
    init(task: TaskItem) {
        dueDate = task.dueDate
        hasDueTime = task.hasDueTime
        recurrence = task.recurrenceRule
        priority = task.priorityValue
        projectName = task.project?.name
        labelNames = task.labelList.map(\.name)
        reminderOffsetMinutes = task.reminderOffsetMinutes
        reminderDate = task.reminderDate
    }

    /// These fields once `phrases` are saved (`TitlePhrases.apply`).
    func applying(_ phrases: TitlePhrases) -> EditorFields {
        var fields = self
        if let due = phrases.due {
            fields.dueDate = due.date
            fields.hasDueTime = due.hasTime
        }
        if let rule = phrases.recurrence {
            fields.recurrence = rule
        } else if phrases.due != nil, let rule = fields.recurrence {
            fields.recurrence = rule.timed(to: fields.dueDate, hasTime: fields.hasDueTime)
        }
        if let priority = phrases.priority { fields.priority = priority }
        if let name = phrases.projectName {
            // A Group of that name already there is the one it lands in, with its own spelling.
            fields.projectName = name
        }
        for name in phrases.labelNames where !fields.labelNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            fields.labelNames.append(name)
        }
        fields.labelNames.sort()
        if let minutes = phrases.reminderOffsetMinutes { fields.reminderOffsetMinutes = max(0, minutes) }
        if let date = phrases.reminderDate { fields.reminderDate = date }
        let saved = TitlePhrases.savedReminder(offset: fields.reminderOffsetMinutes, moment: fields.reminderDate,
                                               phrases: phrases, due: fields.dueDate, hasDueTime: fields.hasDueTime,
                                               repeats: fields.recurrence != nil)
        fields.reminderOffsetMinutes = saved.offset
        fields.reminderDate = saved.moment
        return fields
    }

    /// The time of day as the date card's time row and the reminder card take it; nil without one.
    var timeParts: (hour: Int, minute: Int)? {
        guard hasDueTime, let dueDate else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: dueDate)
        return (parts.hour ?? 9, parts.minute ?? 0)
    }
}
