import Foundation
import SwiftData
import HITListCore

/// A task said to Siri in one breath (brief 238), as Siri hands it over: "Remind me to buy dog food tomorrow at five in HITList"
/// comes as a title and a date, "Add milk to my Home list in HITList" as a title and a list. What is new and what changes a task
/// that is there come in the same shape; what was not said is nil. Apart from the schemas' own types (`ReminderSchemas`), which
/// need the 27 SDK, so that the tests run it everywhere.
struct SiriRequest {
    enum Group: Equatable { case inbox, group(UUID) }

    var title: String?
    var note: String?
    var links: [URL] = []
    var labels: [String] = []
    var due: DateComponents?
    var repeats: Calendar.RecurrenceRule?
    /// HITList's flag is a task's priority: flagged is priority 1.
    var isFlagged: Bool?
    var group: Group?
    var isCompleted: Bool?
    var hasPictures = false
    /// "When I get home."
    var hasPlace = false

    /// Something to write into a task, its completion apart.
    var changesATask: Bool {
        title != nil || !(note ?? "").isEmpty || !links.isEmpty || !labels.isEmpty || due != nil || repeats != nil || isFlagged != nil
            || group != nil
    }
}

/// Why nothing came of it, in words Siri says to somebody who may not be looking at a screen. Each says that nothing was saved.
enum SiriRefusal: Error, Equatable, CustomLocalizedStringResourceConvertible {
    case noSuchRepeat(SystemDates.NoSuchRepeat)
    case noSuchDate
    case place
    case nothingToChange
    case labelsStay
    case alreadyDone(String)
    case switchKeepsItsDays(String)
    case notSaved

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noSuchRepeat(.ends): "HITList’s repeats have no end, so nothing was saved. Say it again without the end."
        case .noSuchRepeat(.withinADay): "HITList repeats a task once a day at most, so nothing was saved."
        case .noSuchRepeat(.shape):
            "HITList has no such repeat, so nothing was saved. It has every day, every weekday, every two weeks, or every month on the 15th."
        case .noSuchDate: "HITList couldn’t make out that date, so nothing was saved."
        case .place: "HITList can’t remind you at a place, so nothing was saved. Say it again with a day or a time."
        case .nothingToChange: "HITList didn’t hear what to change, so the task is as it was."
        case .labelsStay: "Siri can give a task a label but not take one off. Open HITList for that."
        case .alreadyDone(let title): "‘\(title)’ is already done, so nothing was changed."
        case .switchKeepsItsDays(let title): "‘\(title)’ is a Flipboard switch, and its days are set on the Flipboard. Nothing was changed."
        case .notSaved: "HITList couldn’t save that. Open HITList and try again."
        }
    }
}

extension IntentActions {
    // MARK: A new task

    /// The task Siri was asked for. With no date and no repeat of Siri's the words go the way all spoken words go
    /// (`addSpokenTask`), which finds a date Siri left in them. What Siri took out itself is taken as it is, and the title stays as
    /// it was said but for HITList's own marks ("p1", "#Home"): "Call May about the June trip" has no second date to look for.
    ///
    /// A time of Siri's own reminds at the time, as "Remind me at five to call mom" does on the card (brief 175): the sentence that
    /// brings a time here is "Remind me to …", and Siri does not hand those words on. A day alone reminds of nothing.
    @discardableResult
    static func createTask(_ said: SiriRequest, in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) throws -> AddedTask {
        guard !said.hasPlace else { throw SiriRefusal.place }
        let title = said.title ?? "", group = try read(said.group, in: context)
        let date = try firstDate(said, now: now, calendar: calendar)
        return try kept(in: context) {
            let task: TaskItem
            if let date {
                guard let words = SpokenTask.text(fromSiri: title) else { throw IntentFailure.emptyTitle }
                var read = StreamInbox.quickAddParser(now: now, in: context).parseMarks(in: words)
                read.title = SpokenTask.capitalized(read.title)
                (read.dueDate, read.hasDueTime, read.recurrence) = (date.due, date.hasTime, date.rule)
                read.reminderOffsetMinutes = date.hasTime ? 0 : nil
                do { task = try TaskActions.create(from: read, defaultProject: group, defaultLabel: nil, in: context) }
                catch TaskActions.ActionError.emptyTitle { throw IntentFailure.emptyTitle }
            } else {
                let added = try addSpokenTask(title, group: group?.id, in: context, now: now)
                guard let found = self.task(id: added.id, in: context) else { throw IntentFailure.taskNotFound }
                task = found
            }
            try write(said, to: task, in: context)
            // All of it is said back, the Group and the repeat too: nobody is looking.
            var line = addedDialog(for: task, now: now, inFull: true) + "."
            if said.hasPictures { line += " HITList keeps words only, so the picture was left out." }
            return AddedTask(id: task.id, title: task.title, dialog: line)
        }
    }

    /// The first date of a new task, and its repeat; nil when Siri named neither.
    private static func firstDate(_ said: SiriRequest, now: Date, calendar: Calendar) throws -> (due: Date, hasTime: Bool, rule: RecurrenceRule?)? {
        guard said.due != nil || said.repeats != nil else { return nil }
        let given = try said.due.map { try read($0, on: nil, now: now, calendar: calendar) }
        guard let system = said.repeats else { return given.map { ($0.date, $0.hasTime, nil) } }
        return try firstDate(of: read(system, due: given?.date, calendar: calendar), given: given, now: now, calendar: calendar)
    }

    /// A repeat starts on the first of its own days from the date that was given, or from today, at the time of either; when none was
    /// given and today's time has gone by, on the one after, as quick add has it.
    private static func firstDate(of repeats: (rule: RecurrenceRule, time: RecurrenceRule.TimeOfDay?), given: (date: Date, hasTime: Bool)?,
                                  now: Date, calendar: Calendar) throws -> (due: Date, hasTime: Bool, rule: RecurrenceRule?) {
        var due = repeats.rule.firstOccurrence(onOrAfter: given?.date ?? calendar.startOfDay(for: now), calendar: calendar)
        var hasTime = given?.hasTime ?? false
        if !hasTime, let time = repeats.time {
            guard let at = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: due) else { throw SiriRefusal.noSuchDate }
            (due, hasTime) = (at, true)
            if given == nil, at <= now { due = repeats.rule.anchored(to: at, calendar: calendar).nextOccurrence(after: at, calendar: calendar) }
        }
        return (due, hasTime, repeats.rule.anchored(to: due, calendar: calendar).timed(to: due, hasTime: hasTime, calendar: calendar))
    }

    // MARK: A change to one

    /// Changes the task as it was said, all of it or nothing, and says what became of it. Nothing that can't be had back is
    /// replaced: a note joins the description there is, a label the labels.
    @discardableResult
    static func changeTask(_ id: UUID, _ said: SiriRequest, in context: ModelContext, now: Date = Date(), calendar: Calendar = .current) throws -> String {
        guard let task = task(id: id, in: context), !task.isSubtask else { throw IntentFailure.taskNotFound }
        guard !said.hasPlace else { throw SiriRefusal.place }
        guard said.changesATask || said.isCompleted != nil else { throw SiriRefusal.nothingToChange }
        guard !task.isCompleted || said.isCompleted == false else { throw SiriRefusal.alreadyDone(task.title) }
        guard !Flipboard.isMember(task) || (said.due == nil && said.repeats == nil) else { throw SiriRefusal.switchKeepsItsDays(task.title) }
        // Siri hands over the labels a task is to have: fewer than it has is one to be taken off.
        let has = (task.labels ?? []).map(\.name), asked = labelNames(said.labels)
        let bringsOne = asked.contains { name in !has.contains { same($0, name) } }
        let takesOne = has.contains { name in !asked.contains { same($0, name) } }
        guard asked.isEmpty || bringsOne || !takesOne else { throw SiriRefusal.labelsStay }
        var title: String?
        if let given = said.title, given != task.title {
            guard let words = SpokenTask.text(fromSiri: given) else { throw IntentFailure.emptyTitle }
            title = TaskLimits.clampedTitle(TaskLimits.singleLine(words))
        }
        let group = try read(said.group, in: context), date = try newDate(said, of: task, now: now, calendar: calendar)

        return try kept(in: context) {
            let wasDone = task.isCompleted
            if wasDone { TaskActions.toggleCompletion(task, in: context, now: now, calendar: calendar) }
            if let title { task.title = title }
            if let date {
                (task.dueDate, task.hasDueTime, task.recurrenceRule) = (date.due, date.hasTime, date.rule)
                TaskActions.syncRepeatTime(of: task)
            }
            try write(said, to: task, in: context)
            if said.group != nil { TaskActions.setProject(group, of: task, in: context) }
            task.touch()
            guard said.isCompleted != true else { return try complete(id, in: context, now: now) }
            guard said.changesATask else { return wasDone ? "‘\(task.title)’ is open again." : reopen(task, in: context, now: now) }
            return changedDialog(for: task, said, now: now)
        }
    }

    /// The date and repeat a change leaves a task with; nil when it has nothing to say of them. A day alone keeps the task's time and an
    /// hour alone its day, as in the app.
    private static func newDate(_ said: SiriRequest, of task: TaskItem, now: Date, calendar: Calendar) throws
        -> (due: Date?, hasTime: Bool, rule: RecurrenceRule?)? {
        guard said.due != nil || said.repeats != nil else { return nil }
        var given: (date: Date, hasTime: Bool)?
        if let parts = said.due {
            var new = try read(parts, on: task.dueDate, now: now, calendar: calendar)
            if !new.hasTime, task.hasDueTime, let old = task.dueDate {
                let clock = calendar.dateComponents([.hour, .minute], from: old)
                new = (calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: new.date) ?? new.date, true)
            }
            given = new
        }
        guard let system = said.repeats else { return (given?.date, given?.hasTime ?? false, task.recurrenceRule) }
        let repeats = try read(system, due: given?.date ?? task.dueDate, calendar: calendar)
        guard given == nil, let due = task.dueDate, calendar.startOfDay(for: due) >= calendar.startOfDay(for: now) else {
            // Overdue, a repeat of its own days starts again from today, never from the old date.
            let kept = given ?? task.dueDate.flatMap { due -> (date: Date, hasTime: Bool)? in
                guard task.hasDueTime else { return nil }
                let clock = calendar.dateComponents([.hour, .minute], from: due)
                return try? read(clock, on: nil, now: now, calendar: calendar)
            }
            return try firstDate(of: repeats, given: kept, now: now, calendar: calendar)
        }
        // A task still to come keeps its day, as when the repeat is picked in its Repeat menu.
        var (day, hasTime) = (due, task.hasDueTime)
        if !hasTime, let time = repeats.time, let at = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: due) {
            (day, hasTime) = (at, true)
        }
        let pick = repeats.rule.picked(due: day, hasTime: hasTime, previous: task.recurrenceRule, now: now, calendar: calendar)
        return (pick.due, pick.hasTime, pick.rule)
    }

    // MARK: What both have

    /// The note, the links, the labels and the flag. The caller saves.
    private static func write(_ said: SiriRequest, to task: TaskItem, in context: ModelContext) throws {
        var notes = task.notes
        for words in [said.note ?? ""] + said.links.map(\.absoluteString) {
            let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty, !holds(notes, words) else { continue }
            // Siri may hand back the description it read with the new words in it.
            notes = notes.isEmpty || holds(words, notes) ? words : notes + "\n" + words
        }
        if notes != task.notes { task.notes = TaskLimits.clampedNotes(notes) }

        let has = task.labels ?? []
        let new = labelNames(said.labels).filter { name in !has.contains { same($0.name, name) } }
        if !new.isEmpty { task.labels = has + (try new.map { try TaskActions.findOrCreateLabel(named: $0, in: context) }) }

        let isFlagged = task.priorityValue == .p1
        if let flag = said.isFlagged, flag != isFlagged { task.priorityValue = flag ? .p1 : .p4 }
    }

    /// Whether `text` has all of `words`, line for line. "ID" is not in "Bring ID card": it is a note of its own, and would be lost.
    private static func holds(_ text: String, _ words: String) -> Bool {
        func lines(_ text: String) -> [String] {
            text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let text = lines(text), words = lines(words)
        return text.indices.contains { text[$0...].starts(with: words) }
    }

    /// The names of labels, each once, without the mark people say or write before them.
    private static func labelNames(_ given: [String]) -> [String] {
        given.reduce(into: []) { names, name in
            let name = name.trimmingCharacters(in: CharacterSet(charactersIn: "@#").union(.whitespacesAndNewlines))
            if !name.isEmpty, !names.contains(where: { same($0, name) }) { names.append(name) }
        }
    }

    private static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    /// The Group that was named; nil for the Inbox and for none.
    private static func read(_ group: SiriRequest.Group?, in context: ModelContext) throws -> Project? {
        guard case .group(let id)? = group else { return nil }
        guard let project = try groups(ids: [id], in: context).first else { throw IntentFailure.groupNotFound }
        return project
    }

    private static func read(_ parts: DateComponents, on day: Date?, now: Date, calendar: Calendar) throws -> (date: Date, hasTime: Bool) {
        guard let date = SystemDates.due(from: parts, on: day, now: now, calendar: calendar) else { throw SiriRefusal.noSuchDate }
        return date
    }

    private static func read(_ system: Calendar.RecurrenceRule, due: Date?, calendar: Calendar) throws
        -> (rule: RecurrenceRule, time: RecurrenceRule.TimeOfDay?) {
        do { return try SystemDates.repeats(from: system, due: due, calendar: calendar) }
        catch let why as SystemDates.NoSuchRepeat { throw SiriRefusal.noSuchRepeat(why) }
    }

    /// Does the work and saves it once, or takes all of it back: Siri never says of a task that it is there when it isn't. What the
    /// person has pending in the app goes in first, so that only this can be taken back.
    private static func kept<T>(in context: ModelContext, _ work: () throws -> T) throws -> T {
        if context.hasChanges {
            do { try context.save() } catch {
                context.readAfterAFailedSave()
                throw SiriRefusal.notSaved
            }
        }
        let result: T
        do { result = try TaskActions.savingOnce(work) } catch {
            if context.hasChanges { context.takeBack() }
            throw error
        }
        do { try context.save() } catch {
            context.takeBack()
            throw SiriRefusal.notSaved
        }
        return result
    }

    /// "Changed ‘Buy milk’: due tomorrow 17:00, every Monday, in Home." What was asked for and nothing else.
    private static func changedDialog(for task: TaskItem, _ said: SiriRequest, now: Date) -> String {
        var parts: [String] = []
        if said.due != nil || said.repeats != nil, let due = task.dueDate { parts.append("due " + spokenDue(due, hasTime: task.hasDueTime, now: now)) }
        if said.repeats != nil, let rule = task.recurrenceRule { parts.append(spoken(rule)) }
        if said.group != nil { parts.append("in " + (task.project?.name ?? InboxGroup.name)) }
        if !said.labels.isEmpty { parts.append("with " + labelNames(said.labels).map { "@" + $0 }.joined(separator: " and ")) }
        if let flag = said.isFlagged { parts.append(flag ? "priority 1" : "no priority") }
        if !(said.note ?? "").isEmpty || !said.links.isEmpty { parts.append("with your note") }
        return parts.isEmpty ? "It’s ‘\(task.title)’ now." : "Changed ‘\(task.title)’: \(parts.joined(separator: ", "))."
    }

    /// "every weekday", "every Tuesday and Friday": the row's words inside a sentence, the days in full to be heard.
    static func spoken(_ rule: RecurrenceRule) -> String {
        let shown = rule.displayText(weekStart: Preferences.weekStartWeekday())
        var words: String = shown.prefix(1).lowercased() + shown.dropFirst()
        for (short, full) in zip(RepeatWords.shortWeekdays, RepeatWords.weekdays) {
            words = words.replacingOccurrences(of: "\\b\(short)\\b", with: full, options: .regularExpression)
        }
        return words
    }

    // MARK: Finding the one that is meant

    /// The tasks Siri may mean by `text`: one with that very title, else the open ones that have its words in theirs, else those
    /// completed in the last week ("Mark buy milk as not done"). Siri does what it was asked to the only one there is and asks which
    /// where there are two, so none is given that was not named: not by letters in the middle of a word ("tea" is not "Call the
    /// team"), nor by its description, as in search (`SaidName`).
    static func tasksMeant(by text: String, in context: ModelContext, now: Date = Date()) throws -> [TaskItem] {
        let text = withoutArticle(text)
        guard !text.isEmpty else { return try suggestedTasks(in: context, now: now) }
        let open = TaskOrdering.sorted(try openTopLevelTasks(in: context).filter {
            FlipboardSwitch.listing(for: $0, now: now) != .hidden && SaidName.isSaid(text, of: $0.title)
        }, now: now)
        if open.contains(where: { isNamed($0.title, text) }) { return onlyTheNamed(text, open, name: \.title) }
        var recent = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted }, sortBy: [SortDescriptor(\.completedAt, order: .reverse)])
        recent.fetchLimit = 300
        let since = now.addingTimeInterval(-7 * 86_400)
        let done = try context.fetch(recent).filter {
            !$0.isSubtask && ($0.completedAt ?? .distantPast) > since && SaidName.isSaid(text, of: $0.title)
        }
        // "Buy milk" is done, "Buy milk and eggs" is not: Siri asks which of the two.
        return open.isEmpty ? onlyTheNamed(text, done, name: \.title) : open + done.filter { isNamed($0.title, text) }
    }

    /// The Groups Siri may mean, and whether the Inbox is one: "Home", "my Home list", "the inbox". By their words, as a task is.
    static func groupsMeant(by text: String, in context: ModelContext) throws -> (inbox: Bool, groups: [Project]) {
        var text = withoutArticle(text)
        let all = try self.groups(in: context)
        guard !text.isEmpty else { return (false, all) }
        func found() -> (inbox: Bool, groups: [Project]) {
            let groups = onlyTheNamed(text, all.filter { SaidName.isSaid(text, of: $0.name) }, name: \.name)
            return (InboxGroup.isNamed(text, groups: groups.map(\.name)), groups)
        }
        // "My list" is not "Reading list": it names none, and what is in none is in the Inbox.
        if ["list", "group"].contains(text.lowercased()), !all.contains(where: { isNamed($0.name, text) }) { return (true, []) }
        let first = found()
        guard !first.inbox, first.groups.isEmpty,
              let word = ["list", "group"].first(where: { text.lowercased().hasSuffix(" " + $0) }) else { return first }
        text = String(text.dropLast(word.count + 1))
        return found()
    }

    private static func withoutArticle(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let article = ["the ", "my "].first(where: { text.lowercased().hasPrefix($0) }) else { return text }
        return String(text.dropFirst(article.count))
    }

    /// Those called just `text`, when there are any: Siri asks which one is meant only where it can't be told.
    private static func onlyTheNamed<Item>(_ text: String, _ items: [Item], name: (Item) -> String) -> [Item] {
        let named = items.filter { isNamed(name($0), text) }
        return named.isEmpty ? items : named
    }

    private static func isNamed(_ name: String, _ text: String) -> Bool {
        name.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
}
