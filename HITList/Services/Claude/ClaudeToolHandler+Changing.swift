import Foundation
import SwiftData
import HITListCore

/// add_tasks and update_tasks (brief 222). Everything an item asks for is looked up and checked before anything of it is
/// written, so one that can't be done leaves its task as it was; then it is done by the app's own code, as a person's tap does.
extension ClaudeToolHandler {
    // MARK: A batch

    /// What became of one item of a batch.
    struct Outcome {
        var row: ClaudeAnswer.Fields
        /// What was written to, for the sync log. Empty when there was nothing to change.
        var written: [UUID]
    }

    /// Does each item in its turn and answers for each in order; one that can't be done stops no other. An error only when none of
    /// them came to anything. One save, one line in the sync log and one `didWrite` for the call, however many there were; when they
    /// can't be saved, none of them was done, and each says so (`kept`).
    ///
    /// `done`: what is said of it, "added". `extra`, `logged`: what is true of a call that changed something, asked once it is over. `saved`:
    /// once it is in the store.
    func batch(_ tool: String, _ items: [JSONValue], done: String, rows name: String = "tasks", extra: () -> ClaudeAnswer.Fields = { [:] },
               logged: () -> [String: String] = { [:] }, saved: () -> Void = {}, each: (JSONValue) throws -> Outcome) -> MCPToolResult {
        var rows: [ClaudeAnswer.Fields] = [], written: [UUID] = [], changed = 0, unchanged = 0
        func failed(_ index: Int, _ error: Error) -> ClaudeAnswer.Fields {
            var row: ClaudeAnswer.Fields = ["item": .int(index + 1), "error": .string(Self.message(of: error))]
            if let (name, words) = Self.given(items[index]) { row[name] = .string(ClaudeArguments.shown(words)) }
            return row
        }
        do {
            try kept {
                for (index, item) in items.enumerated() {
                    do {
                        let outcome = try each(item)
                        rows.append(outcome.row)
                        if outcome.written.isEmpty { unchanged += 1 } else { changed += 1 }
                        written += outcome.written.filter { !written.contains($0) }
                    } catch where error is ToolError || error is ClaudeInputError {
                        rows.append(failed(index, error))
                    }
                }
            }
        } catch {
            (changed, unchanged) = (0, 0)
            rows = items.indices.map { failed($0, error) }
        }
        if changed > 0 {
            let kind = name == "tasks" ? (changed == 1 ? "task" : "tasks") : (changed == 1 ? "list" : "lists")
            var fields = ["tool": tool, "count": String(changed), name: written.map(\.uuidString).joined(separator: ",")]
            if cameAt != nil { fields["asked"] = ClaudeDates.moment(now, calendar: calendar) }
            log("Claude \(done) \(changed) \(kind)", fields.merging(logged()) { mine, _ in mine })
            didWrite()
            saved()
        }
        let failed = items.count - changed - unchanged
        var answer: ClaudeAnswer.Fields = [done: .int(changed)]
        if unchanged > 0 { answer["unchanged"] = .int(unchanged) }
        if failed > 0 { answer["failed"] = .int(failed) }
        if changed > 0 { answer.add(extra()) }
        answer[name] = .array(Self.fitted(rows).map(ClaudeAnswer.object))
        return .answer(.object(answer), isError: changed + unchanged == 0)
    }

    /// What tells a failed item from the others: the id it had, or its words.
    private static func given(_ item: JSONValue) -> (String, String)? {
        if let words = item.stringValue { return UUID(uuidString: words.trimmingCharacters(in: .whitespaces)) == nil ? ("given", words) : ("id", words) }
        for name in ["id", "title", "text", "name"] {
            if let words = item[name]?.stringValue { return (name, words) }
        }
        return nil
    }

    // MARK: add_tasks

    func addTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let given = try ClaudeArguments.given(arguments, to: ClaudeTools.addTasks)
        let items = try ClaudeArguments.items(given["tasks"], of: ClaudeTools.addTasks, "tasks", "tasks")
        guard !items.isEmpty else { throw ToolError("add_tasks needs at least one task.") }
        var unseen: [String] = []
        let lists = try lists()
        return batch(ClaudeTools.addTasks, items, done: "added", extra: { Self.notSeen(unseen) }) { item in
            let fields = try ClaudeTaskFields(item, adding: true)
            let task: TaskItem
            if case .set(let id)? = fields.parent {
                task = try addSubtask(fields, under: id)
            } else {
                task = try addTask(fields, lists, unseen: &unseen)
                lists.learn(task, isVisible: isVisible(task))
            }
            dateAsAsked([task] + (task.subtasks ?? []))
            var row = row(task, listingSubtasks: !fields.subtasks.isEmpty)
            row.add(notes(on: task, fields))
            row.add(remindIfMissed(task, gave: true))
            return Outcome(row: row, written: [task.id])
        }
    }

    private static func notSeen(_ names: [String]) -> ClaudeAnswer.Fields {
        names.isEmpty ? [:] : ["not_seen_before": .array(names.map(ClaudeAnswer.string))]
    }

    /// What was cut, and that the task is out of Claude's sight from now on.
    private func notes(on task: TaskItem, _ fields: ClaudeTaskFields) -> ClaudeAnswer.Fields {
        var notes: ClaudeAnswer.Fields = [:]
        if fields.isTitleCut { notes["title_cut"] = .string("The title was longer than HITList keeps, so only its first \(TaskLimits.titleCharacters) characters were saved.") }
        if let words = fields.description?.value, words.count > TaskLimits.notesCharacters { notes["description_cut"] = .string(Self.descriptionCut) }
        if !isVisible(task) { notes["note"] = .string("It has the label @\(rule.hiddenLabel), so you do not see it from now on.") }
        return notes
    }

    /// Under a task, only words: the app reads no date out of a checklist's line, and a sub-task has nowhere to keep one.
    private func addSubtask(_ fields: ClaudeTaskFields, under id: UUID) throws -> TaskItem {
        let more = fields.beyondASubtask
        guard more.isEmpty else {
            throw ToolError("A sub-task has only a title and a description: leave out \(more.joined(separator: ", ")), or leave out parent_id to add a task of its own.")
        }
        let parent = try parentTask(id)
        guard !parent.isCompleted else { throw ToolError("The task it would go under is completed: reopen_tasks opens that again first.") }
        let title = fields.title ?? TaskLimits.clampedTitle(TaskLimits.singleLine(fields.text ?? ""))
        guard !title.isEmpty else { throw ToolError("A sub-task needs a title.") }
        let subtask = try asOfThen([parent]) { try TaskActions.addSubtask(title, to: parent, in: context) }
        try describe(subtask, fields)
        return subtask
    }

    /// The task a sub-task is to go under: one Claude sees, and in its own right.
    private func parentTask(_ id: UUID) throws -> TaskItem {
        guard let parent = try? visibleTask(id) else { throw ToolError("parent_id: \(ToolError.noTaskThere.message)") }
        if let above = parent.parent {
            throw ToolError("parent_id is itself a sub-task, and sub-tasks go one level deep. Its task has the id \(above.id.uuidString).")
        }
        return parent
    }

    private func describe(_ task: TaskItem, _ fields: ClaudeTaskFields) throws {
        guard let words = fields.description?.value else { return }
        task.notes = TaskLimits.clampedNotes(words)
        task.touch() // brief 143: the notes carry their own moment
    }

    private func addTask(_ fields: ClaudeTaskFields, _ lists: Lists, unseen: inout [String]) throws -> TaskItem {
        // The words first, as quick add reads them; then each field, which wins over them.
        var new = try fields.text.map { try quickAdd($0, lists) } ?? QuickAddResult(title: fields.title ?? "")
        try takeDate(fields.due, into: &new)
        if let priority = fields.priority { new.priority = Priority(rawValue: priority) ?? .p4 }
        switch fields.group {
        case .set(let name)?: new.projectName = try groupName(name, lists)
        case .removed?: new.projectName = nil
        case nil: break
        }
        // On the card "#Shared" is Shared Tasks, which the people in it see. A task from here is the person's alone.
        guard !isSharedTasks(new.projectName, lists) else { throw ToolError.sharedTasks }
        if let deadline = fields.deadline?.value { new.deadline = try day(deadline, "deadline") }
        if let place = fields.location { new.locationName = place.value }
        try takeReminders(fields, into: &new)
        for name in try labelNames((fields.labels ?? []) + fields.addLabels, lists) where !Self.holds(new.labelNames, name) { new.labelNames.append(name) }
        let names = unseenNames(of: new, lists).filter { !FlipboardSwitch.hasLabel([String($0.dropFirst())]) }

        // A Flipboard switch: by its field, or by the Flipboard's own label.
        let place = try switchPlace(fields.switchboard)
        let hasLabel = FlipboardSwitch.hasLabel(new.labelNames)
        guard place.isSwitch != false || !hasLabel else { throw ToolError.switchBothWays }
        let isSwitch = place.isSwitch ?? hasLabel
        guard fields.flips == nil || isSwitch else { throw ToolError.flipsWithoutASwitch }
        if place.isSwitch == true, new.tokens.contains(where: { !$0.isSuperseded && $0.kind == .date }) { throw ToolError.switchHasNoDay }
        new.labelNames = asTheyAreSpelled(rule.labelsKeepingAccess(new.labelNames), lists)

        let task: TaskItem
        if place.isSwitch == true {
            task = try addSwitch(new, on: place.board, flips: fields.flips)
        } else {
            task = try TaskActions.create(from: new, defaultProject: nil, defaultLabel: nil, in: context)
            // "@flipboard" on a task that doesn't repeat is a label and no switch: it is given what a switch needs.
            if isSwitch, !Flipboard.isMember(task) { try Flipboard.add(task, in: context, now: now) }
            if let flips = fields.flips { Flipboard.setTarget(flips, for: task, in: context, now: now) }
        }
        try describe(task, fields)
        try TaskActions.addSubtasks(fields.subtasks, to: task, in: context)
        unseen += names.filter { !unseen.contains($0) }
        return task
    }

    /// A line of quick add, as the card reads it (no list defaults: the plain card), with ISO 8601 times taken in.
    func quickAdd(_ text: String, _ lists: Lists) throws -> QuickAddResult {
        var text = TaskLimits.singleLine(text)
        if text.contains(#/\d[Tt]\d\d:\d\d/#), let words = ClaudeDates.quickAddWords(text, calendar: calendar) { text = words }
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { throw ToolError("text is empty: a task needs a title.") }
        let parser = QuickAddParser(now: now, calendar: calendar, knownProjects: lists.groups.map(\.name) + [SharedTasksGroup.name],
                                    knownLabels: lists.labels.map(\.name), weekStart: weekStart)
        var draft = QuickAddDraft(context: .plain, text: text)
        // "Pay invoice #1042" holds a number, not a Group, but where Claude sees a Group of that name ("#2027").
        for token in draft.parsed(parser, .final).tokens where token.kind == .project && Self.isANumber(token.text) {
            let name = token.text.filter(\.isNumber)
            if !lists.groups.contains(where: { $0.name == name && lists.isSeen($0) }) { draft.disable(token) }
        }
        let read = draft.result(parser)
        guard !read.title.isEmpty else { throw ToolError.onlySyntax }
        return read
    }

    /// "none", in the other words for it.
    private static func isNoDate(_ words: String) -> Bool { ["no date", "clear", "remove"].contains(words.lowercased()) }

    private func takeDate(_ due: ClaudeTaskFields.Change<String>?, into new: inout QuickAddResult) throws {
        guard let due else { return }
        // "friday, no time" of a new task is friday.
        let phrase = due.value.map { Self.isNoDate($0) ? "" : ClaudeDates.taken(from: $0).phrase } ?? ""
        let date = phrase.isEmpty ? nil : try readDate(phrase).result
        new.dueDate = date?.dueDate
        new.hasDueTime = date?.hasDueTime ?? false
        new.recurrence = date?.recurrence
        new.tokens = date?.tokens ?? []
        // One said in the date's words, or none: what the line said leaned on the date it had.
        new.reminderOffsetMinutes = date?.reminderOffsetMinutes
        if let date, date.reminderDate != nil { new.reminderDate = date.reminderDate; new.reminderClock = date.reminderClock }
    }

    private func takeReminders(_ fields: ClaudeTaskFields, into new: inout QuickAddResult) throws {
        switch fields.reminderMinutes {
        case .set(let minutes)?:
            guard new.hasDueTime else { throw ToolError.reminderWithoutATime }
            new.reminderOffsetMinutes = minutes
        case .removed?: new.reminderOffsetMinutes = nil
        case nil: break
        }
        guard let at = fields.reminderAt else { return }
        new.reminderDate = try at.value.map(moment)
        new.reminderClock = nil
    }

    private func addSwitch(_ new: QuickAddResult, on board: Switchboard?, flips: Int?) throws -> TaskItem {
        let cadence = board.map { Flipboard.cadenceRule($0.cadenceValue) }
        let repeats = new.recurrence?.withoutTime ?? cadence ?? Flipboard.defaultRule
        let time = new.hasDueTime ? new.dueDate.map { PickerTime($0, calendar: calendar) } : nil
        let task = try Flipboard.createSwitch(title: new.title, rule: repeats, flipTarget: flips ?? 1, time: time, board: board, in: context, now: now)
        // What the switch card has no place for and the switch's own editor has.
        task.priority = new.priority.rawValue
        task.deadline = new.deadline.map { calendar.startOfDay(for: $0) }
        task.locationName = new.locationName
        task.reminderOffsetMinutes = new.reminderOffsetMinutes
        task.reminderDate = new.reminderDate
        for name in new.labelNames where !Self.holds(Self.labelNames(task), name) {
            task.labels = (task.labels ?? []) + [try TaskActions.findOrCreateLabel(named: name, in: context)]
        }
        if let name = new.projectName { task.project = try TaskActions.group(typed: name, in: context) }
        task.touch()
        return task
    }

    // MARK: update_tasks

    func updateTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let given = try ClaudeArguments.given(arguments, to: ClaudeTools.updateTasks)
        let items = try ClaudeArguments.items(given["tasks"], of: ClaudeTools.updateTasks, "tasks", "tasks")
        guard !items.isEmpty else { throw ToolError("update_tasks needs at least one task.") }
        // HITList has no undo for words that are replaced: they come back in the answer, whole, and this is what it has room for.
        var room = cameAt == nil ? Self.room - items.count * Self.bones : Self.roomAfterWaiting, unseen: [String] = [], names = Set<String>()
        let lists = try lists()
        return batch(ClaudeTools.updateTasks, items, done: "updated", extra: { Self.notSeen(unseen) }, logged: { ["fields": names.sorted().joined(separator: ",")] }) { item in
            let fields = try ClaudeTaskFields(item, adding: false)
            guard let id = fields.id else { throw ToolError.noTaskThere }
            let task = try visibleTask(id), before = Held(task)
            try checkIsAsItWas([task])
            let said = try asOfThen(family(of: task)) {
                try task.isSubtask ? changeSubtask(task, fields, room: &room) : changeTask(task, fields, lists, room: &room, unseen: &unseen)
            }
            lists.learn(task, isVisible: isVisible(task))
            names.formUnion(fields.names)
            let after = Held(task), previous = before.fields(replacedBy: after, now: now, calendar: calendar)
            var row = row(task, listingSubtasks: !fields.subtasks.isEmpty)
            if before == after { row["unchanged"] = true } else if !previous.isEmpty { row["previous"] = .object(previous) }
            row.add(said)
            row.add(notes(on: task, fields))
            row.add(remindIfMissed(task, gave: before.moment != after.moment || before.minutes != after.minutes))
            return Outcome(row: row, written: before == after ? [] : [task.id])
        }
    }

    private func changeSubtask(_ task: TaskItem, _ fields: ClaudeTaskFields, room: inout Int) throws -> ClaudeAnswer.Fields {
        let more = fields.beyondASubtask
        guard more.isEmpty else {
            throw ToolError("This is a sub-task, which has only a title and a description: \(more.joined(separator: ", ")) \(more.count == 1 ? "is" : "are") its task's.")
        }
        var parent: TaskItem?
        switch fields.parent {
        case .set(let id)?:
            let found = try parentTask(id)
            if found.persistentModelID != task.parent?.persistentModelID { parent = try nesting(task, under: found) }
        case .removed?: throw ToolError.staysASubtask
        case nil: break
        }
        let notes = try newNotes(fields, of: task, room: &room)
        write(to: task, title: fields.title, notes: notes)
        if let parent { TaskActions.makeSubtask(task, of: parent, in: context, hiddenLabel: rule.hiddenLabel) }
        return [:]
    }

    /// `parent`, when the app's one-level rule lets `task` go under it.
    private func nesting(_ task: TaskItem, under parent: TaskItem) throws -> TaskItem {
        // Said the same whatever is in the way, as one of them may be a sub-task Claude doesn't see.
        guard TaskActions.canNest(task, under: parent) else {
            throw ToolError("HITList can't put it under that task: only a task without sub-tasks goes under another, and not under itself. Nothing changed.")
        }
        guard !parent.isCompleted || task.isCompleted else { throw ToolError("The task it would go under is completed: reopen_tasks opens that again first.") }
        return parent
    }

    private func write(to task: TaskItem, title: String?, notes: String?) {
        var changed = false
        if let title, title != task.title { task.title = title; changed = true }
        if let notes, notes != task.notes { task.notes = notes; changed = true }
        if changed { task.touch() }
    }

    /// The description to write; nil to leave it. What it replaces must fit in the answer, or it is not replaced.
    private func newNotes(_ fields: ClaudeTaskFields, of task: TaskItem, room: inout Int) throws -> String? {
        if fields.isDescriptionEmpty {
            // Some models fill in a field they mean to leave alone.
            guard task.notes.isEmpty else { throw ToolError("description is empty: \"none\" erases the one it has, and leaving description out keeps it. Nothing changed.") }
            return nil
        }
        // The other words it may replace are short.
        if fields.title != nil { room -= Self.size(task.title) }
        if fields.location != nil { room -= Self.size(task.locationName ?? "") }
        if fields.labels != nil || !fields.addLabels.isEmpty || !fields.removeLabels.isEmpty { room -= Self.labelNames(task).reduce(0) { $0 + Self.size($1) + 1 } }
        guard let change = fields.description else { return nil }
        let notes = change.value.map(TaskLimits.clampedNotes) ?? ""
        guard notes != task.notes else { return nil }
        let size = Self.size(task.notes)
        guard size <= room else {
            if cameAt != nil {
                throw ToolError("This had to wait for HITList, and of a change that waited you hear too little to have back the description it replaces "
                    + "(\(task.notes.count) characters), for which HITList has no undo. Ask for it again now. Nothing changed.")
            }
            throw ToolError(size > Self.room - Self.bones * 2
                ? "Its description is too long to be given back once it is replaced (\(task.notes.count) characters), and HITList has no undo for it. The user can change it in HITList. Nothing changed."
                : "The descriptions replaced in this call are too long to be given back in one answer: change this one in a call of its own. Nothing changed.")
        }
        room -= size
        return notes
    }

    private func changeTask(_ task: TaskItem, _ fields: ClaudeTaskFields, _ lists: Lists, room: inout Int, unseen: inout [String]) throws -> ClaudeAnswer.Fields {
        if fields.parent != nil, let parent = try newParent(of: task, fields) {
            write(to: task, title: fields.title, notes: try newNotes(fields, of: task, room: &room))
            TaskActions.makeSubtask(task, of: parent, in: context, hiddenLabel: rule.hiddenLabel)
            return ["note": "HITList can't make it a task of its own again."]
        }
        let wasSwitch = Flipboard.isMember(task)
        let labelling = try newLabels(fields, of: task, isSwitch: wasSwitch, lists)
        let place = try switchPlace(fields.switchboard)
        guard place.isSwitch == nil || labelling.asks == nil || place.isSwitch == labelling.asks else { throw ToolError.switchBothWays }
        let isSwitch = place.isSwitch ?? labelling.asks ?? wasSwitch
        if isSwitch, !wasSwitch, task.isCompleted { throw ToolError("It is completed, and a Flipboard switch is a task still to be done: reopen_tasks opens it again first.") }
        guard fields.flips == nil || isSwitch else { throw ToolError.flipsWithoutASwitch }
        let date = try newDate(fields.due, of: task, isSwitch: wasSwitch && isSwitch)
        let deadline = try fields.deadline?.value.map { try day($0, "deadline") }
        let reminderAt = try fields.reminderAt?.value.map(moment)
        if case .set? = fields.reminderMinutes, !(date?.hasTime ?? task.hasDueTime) { throw ToolError.reminderWithoutATime }
        let group = try fields.group?.value.flatMap { try groupName($0, lists) }
        guard task.isCompleted == false || fields.subtasks.isEmpty else { throw ToolError("It is completed: reopen_tasks opens it again first, and then it takes sub-tasks.") }
        let notes = try newNotes(fields, of: task, room: &room)
        // Everything is found and read: from here on it is done.
        let new = QuickAddResult(projectName: group, labelNames: labelling.added)
        let names = unseenNames(of: new, lists).filter { !FlipboardSwitch.hasLabel([String($0.dropFirst())]) }

        write(to: task, title: fields.title, notes: notes)
        try writeFields(to: task, fields, date: date, deadline: deadline, reminderAt: reminderAt, labels: labelling.names)
        if fields.group != nil, group.map({ !Self.isSame($0, task.project?.name) }) ?? (task.project != nil) {
            TaskActions.setProject(try group.map { try TaskActions.findOrCreateProject(named: $0, in: context) }, of: task, in: context)
        }
        let had = Set((task.subtasks ?? []).map(\.id))
        try TaskActions.addSubtasks(fields.subtasks, to: task, in: context)
        dateAsAsked((task.subtasks ?? []).filter { !had.contains($0.id) })
        try changeSwitch(task, wasSwitch: wasSwitch, isSwitch: isSwitch, place: place, date: date, flips: fields.flips)
        unseen += names.filter { !unseen.contains($0) }
        return labelling.note.map { ["note": .string($0)] } ?? [:]
    }

    /// The task it is to go under, for a task of its own; nil when it is one already and is to stay so.
    private func newParent(of task: TaskItem, _ fields: ClaudeTaskFields) throws -> TaskItem? {
        guard case .set(let id)? = fields.parent else { return nil }
        let more = fields.beyondASubtask
        guard more.isEmpty else {
            throw ToolError("A sub-task has only a title and a description: give parent_id without \(more.joined(separator: ", ")). Nothing changed.")
        }
        guard !Flipboard.isMember(task) else { throw ToolError("It is a Flipboard switch, which can't be a sub-task: switchboard \"none\" takes it off the Flipboard first.") }
        return try nesting(task, under: try parentTask(id))
    }

    private func writeFields(to task: TaskItem, _ fields: ClaudeTaskFields, date: NewDate?, deadline: Date?, reminderAt: Date?, labels: [String]) throws {
        var changed = false
        func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<TaskItem, Value>, _ value: Value) {
            guard task[keyPath: path] != value else { return }
            task[keyPath: path] = value
            changed = true
        }
        if let date, !date.isASwitchs {
            set(\.dueDate, date.due)
            set(\.hasDueTime, date.hasTime)
            set(\.recurrence, date.repeats?.encoded)
            // A reminder before the time leans on it (brief 127): with none it has nothing to count from.
            if !date.hasTime { set(\.reminderOffsetMinutes, nil) }
        }
        if let minutes = date?.minutes { set(\.reminderOffsetMinutes, minutes) }
        if let at = date?.moment { set(\.reminderDate, at) }
        if let change = fields.reminderMinutes { set(\.reminderOffsetMinutes, change.value) }
        if fields.reminderAt != nil { set(\.reminderDate, reminderAt) }
        if fields.deadline != nil, deadline.map({ day in task.deadline.map { !calendar.isDate($0, inSameDayAs: day) } ?? true }) ?? (task.deadline != nil) {
            set(\.deadline, deadline)
        }
        if let priority = fields.priority { set(\.priority, priority) }
        if let place = fields.location { set(\.locationName, place.value) }
        if Set(labels) != Set(Self.labelNames(task)) {
            task.labels = try labels.map { name in try task.labels?.first { $0.name == name } ?? TaskActions.findOrCreateLabel(named: name, in: context) }
            changed = true
        }
        if changed { task.touch() }
    }

    // MARK: A task's date

    /// What `due` makes of a task's date. The words name what changes and the rest stays, as in the app's own editor
    /// (`TitlePhrases`): a day alone keeps the time, a time alone the day, and the repeat stays with either.
    struct NewDate {
        var due: Date?
        var hasTime = false
        var repeats: RecurrenceRule?
        /// A reminder said in the words ("friday 6pm !30mb").
        var minutes: Int?
        var moment: Date?
        /// For a switch: only its repeat and its time are taken, by the Flipboard's own rules.
        var isASwitchs = false
        var time: PickerTime?
        var givesTime = false
    }

    private func newDate(_ change: ClaudeTaskFields.Change<String>?, of task: TaskItem, isSwitch: Bool) throws -> NewDate? {
        guard let change else { return nil }
        guard case .set(let words) = change, !Self.isNoDate(words) else {
            guard !isSwitch else { throw ToolError.switchNeedsItsRepeat }
            return NewDate()
        }
        let taken = ClaudeDates.taken(from: words)
        let read = taken.phrase.isEmpty ? nil : try readDate(taken.phrase, hasTime: task.hasDueTime, hasDay: task.dueDate != nil)
        guard !isSwitch else { return try newDate(ofASwitch: task, read: read?.result, taken: taken) }

        var date = NewDate(due: task.dueDate, hasTime: task.hasDueTime && task.dueDate != nil, repeats: task.recurrenceRule)
        if let read {
            let phrases = TitlePhrases(text: read.text, result: read.result, dueDate: task.dueDate, hasDueTime: task.hasDueTime, repeats: task.recurrenceRule,
                                       calendar: calendar, now: now)
            if let due = phrases.due { (date.due, date.hasTime) = (due.date, due.hasTime) }
            if let rule = phrases.recurrence {
                // Said again, "every month" is the repeat the task has: one of the 31st that November has at the 30th stays one of the
                // 31st, as when it is picked again in the Repeat menu.
                let plain = RecurrenceRule(frequency: rule.frequency, interval: rule.interval, weekdays: rule.weekdays, place: rule.place)
                date.repeats = plain.keepingAnchor(of: task.recurrenceRule, due: date.due, calendar: calendar)
                // "every monday" on a task due on a Thursday is due the Monday after: `due` says when. One that has no days of
                // its own ("every 2 weeks", "every month") stays on the day the task has.
                let namesADay = read.result.tokens.contains { !$0.isSuperseded && $0.kind == .date }
                if !namesADay, let due = date.due { date.due = first(of: rule, onOrAfter: due, hasTime: date.hasTime) }
            }
            let reminder = TitlePhrases.savedReminder(offset: phrases.reminderOffsetMinutes, moment: phrases.reminderDate, phrases: phrases, due: date.due,
                                                      hasDueTime: date.hasTime, repeats: date.repeats != nil)
            (date.minutes, date.moment) = (reminder.offset.map { max(0, $0) }, reminder.moment)
        }
        if taken.time, date.hasTime {
            date.due = date.due.map { calendar.startOfDay(for: $0) }
            date.hasTime = false
        }
        if taken.repeats { date.repeats = nil }
        date.repeats = date.repeats?.timed(to: date.due, hasTime: date.hasTime, calendar: calendar)
        // The day it is on already is left as it is stored: a day is kept at a moment of its own (`DayAnchor`).
        if !date.hasTime, !task.hasDueTime, let due = date.due, let old = task.dueDate, calendar.isDate(due, inSameDayAs: old) { date.due = old }
        return date
    }

    private func first(of rule: RecurrenceRule, onOrAfter due: Date, hasTime: Bool) -> Date {
        let day = calendar.startOfDay(for: due), first = rule.firstOccurrence(onOrAfter: day, calendar: calendar)
        guard !calendar.isDate(first, inSameDayAs: day) else { return due }
        return hasTime ? TitlePhrases.day(first, at: due, calendar: calendar) : first
    }

    private func newDate(ofASwitch task: TaskItem, read: QuickAddResult?, taken: ClaudeDates.Taken) throws -> NewDate {
        guard !taken.repeats else { throw ToolError.switchNeedsItsRepeat }
        let tokens = read?.tokens.filter { !$0.isSuperseded } ?? []
        // The app moves a switch by its flips alone (brief 196): moved to another day, a red one is green with nothing done.
        guard !tokens.contains(where: { $0.kind == .date }) else { throw ToolError.switchHasNoDay }
        var date = NewDate(due: task.dueDate, hasTime: task.hasDueTime, repeats: tokens.contains { $0.kind == .recurrence } ? read?.recurrence?.withoutTime : nil,
                           minutes: read?.reminderOffsetMinutes, moment: read?.reminderDate, isASwitchs: true)
        if tokens.contains(where: { $0.kind == .time }), let at = read?.dueDate {
            (date.time, date.givesTime, date.hasTime) = (PickerTime(at, calendar: calendar), true, true)
        } else if taken.time {
            (date.time, date.givesTime, date.hasTime) = (nil, true, false)
        }
        return date
    }

    /// A date phrase as quick add reads it, ISO 8601 taken in, with nothing else in it; and the text it was read from.
    func readDate(_ phrase: String, hasTime: Bool = false, hasDay: Bool = false) throws -> (text: String, result: QuickAddResult) {
        let unreadable = ToolError("\"\(ClaudeArguments.shown(phrase))\" can't be read as a date. Give ISO 8601, \"2026-12-28\" or \"2026-12-28T15:00\", or words such as \"tomorrow 3pm\", \"jan 6\" or \"every monday\".")
        guard let words = ClaudeDates.quickAddWords(phrase, calendar: calendar) else { throw unreadable }
        var parser = QuickAddParser(now: now, calendar: calendar, weekStart: weekStart)
        parser.dueTimeIsSet = hasTime
        parser.dueDayIsSet = hasDay
        let text = "x " + words, result = parser.parse(text)
        let kinds = Set(result.tokens.filter { !$0.isSuperseded }.map(\.kind))
        // "friday #Home p1": the Group and the priority were read, dropped and never spoken of (brief 216, second round).
        guard kinds.isDisjoint(with: [.project, .label, .priority]) else { throw ToolError.dateAndMore }
        guard result.dueDate != nil, !kinds.isDisjoint(with: [.date, .time, .recurrence]), result.title == "x" else { throw unreadable }
        return (text, result)
    }

    /// A day with nothing more: a deadline.
    private func day(_ words: String, _ name: String) throws -> Date {
        let read = try readDate(words).result
        guard let date = read.dueDate, !read.hasDueTime, read.recurrence == nil else { throw ToolError("\(name) is a day, without a time or a repeat, such as \"2026-12-28\".") }
        return calendar.startOfDay(for: date)
    }

    /// A moment still to come: a reminder's.
    private func moment(_ words: String) throws -> Date {
        let read = try readDate(words).result
        guard let date = read.dueDate, read.hasDueTime, read.recurrence == nil else { throw ToolError("reminder_at is one moment, with its time, such as \"2026-12-28T09:00\" or \"tomorrow 9am\".") }
        guard date > now else { throw ToolError("reminder_at is \(ClaudeDates.moment(date, calendar: calendar)), which has gone by: it is \(ClaudeDates.moment(now, calendar: calendar)) here.") }
        return date
    }

    // MARK: Groups and labels

    private static func holds(_ names: [String], _ name: String) -> Bool { names.contains { isSame($0, name) } }

    /// The name of the Group that a name or an id means; nil for the Inbox.
    private func groupName(_ given: String, _ lists: Lists) throws -> String? {
        var name = TaskLimits.singleLine(given)
        if name.hasPrefix("#") { name = String(name.dropFirst()) }
        if name.count > 2, name.hasPrefix("\""), name.hasSuffix("\"") { name = String(name.dropFirst().dropLast()) }
        name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw ToolError("group is a Group's name, or \"Inbox\" for none.") }
        if let id = UUID(uuidString: name) {
            guard let group = lists.groups.first(where: { $0.id == id && lists.isSeen($0) }) else { throw ToolError("No Group with that id. get_overview gives those there are.") }
            return group.name
        }
        // The Inbox is no Group, and a task of the person's own can't be filed under Shared Tasks.
        guard !isSharedTasks(name, lists) else { throw ToolError.sharedTasks }
        guard let own = lists.groups.first(where: { Self.isSame($0.name, name) }) else { return InboxGroup.isNamed(name, groups: []) ? nil : name }
        return own.name
    }

    /// Whether a Group's name means Shared Tasks: it is one of its names, and none of the person's own Groups has it.
    func isSharedTasks(_ name: String?, _ lists: Lists) -> Bool {
        guard SharedTasksGroup.isNamed(name) else { return false }
        return !lists.groups.contains { Self.isSame($0.name, name) && lists.isSeen($0) }
    }

    /// Label names as given ("@errand", an id), each as the person's own label spells it. A new one of several words gets
    /// hyphens, as the label editor gives them.
    private func labelNames(_ given: [String], _ lists: Lists) throws -> [String] {
        let names = try given.map { given -> String in
            var name = TaskLimits.singleLine(given).trimmingCharacters(in: .whitespaces)
            while name.hasPrefix("@") { name.removeFirst() }
            guard !name.isEmpty else { throw ToolError("A label needs a name: one of them is empty.") }
            guard let id = UUID(uuidString: name) else { return name }
            guard let label = lists.labels.first(where: { $0.id == id && lists.isSeen($0) }) else { throw ToolError("No label with that id. get_overview gives those there are.") }
            return label.name
        }
        return asTheyAreSpelled(names, lists).map { name in
            Self.holds(lists.labels.map(\.name), name) ? name : name.split(whereSeparator: \.isWhitespace).joined(separator: "-")
        }
    }

    /// What the label fields make of a task's labels.
    private struct Labelling {
        var names: [String]
        /// Those it did not have.
        var added: [String]
        /// Whether they put it on the Flipboard or take it off, by the Flipboard's own label. Nil: neither.
        var asks: Bool?
        var note: String?
    }

    private func newLabels(_ fields: ClaudeTaskFields, of task: TaskItem, isSwitch: Bool, _ lists: Lists) throws -> Labelling {
        let had = Self.labelNames(task)
        let added = try labelNames((fields.labels ?? []) + fields.addLabels, lists), removed = try labelNames(fields.removeLabels, lists)
        var names = fields.labels == nil ? had : [], notes: [String] = []
        for name in added where !Self.holds(names, name) { names.append(name) }
        names.removeAll { name in removed.contains { ClaudeAccessRule.isSameLabel($0, name) } }
        // Two labels are more than names, and are not lost to a list that leaves them out: the one that lets Claude see the
        // task, and the Flipboard's, which makes it a switch.
        let kept = rule.labelsKeepingAccess(names)
        if kept.count > names.count {
            let shared = had.first { ClaudeAccessRule.isSameLabel($0, rule.sharedLabel) } ?? rule.sharedLabel
            names.append(shared)
            if removed.contains(where: { ClaudeAccessRule.isSameLabel($0, shared) }) { notes.append("It keeps the label @\(shared): that is what lets you see it.") }
        }
        let joins = FlipboardSwitch.hasLabel(added), leaves = FlipboardSwitch.hasLabel(removed)
        if isSwitch, !leaves, !FlipboardSwitch.hasLabel(names) {
            names += had.filter { FlipboardSwitch.hasLabel([$0]) }
            notes.append("It keeps the label @\(Flipboard.labelName), which makes it a switch: remove_labels takes that off.")
        }
        // A task joins the Flipboard whole, with the repeat and the day a switch needs, and its label comes with that (`changeSwitch`).
        if joins, !isSwitch { names = names.filter { name in !FlipboardSwitch.hasLabel([name]) || Self.holds(had, name) } }
        return Labelling(names: names, added: names.filter { !Self.holds(had, $0) }, asks: leaves ? false : joins ? true : nil,
                         note: notes.isEmpty ? nil : notes.joined(separator: " "))
    }

    // MARK: Flipboard switches

    /// Where `switchboard` puts a task. `isSwitch` nil: nothing was said.
    private struct SwitchPlace {
        var isSwitch: Bool?
        var board: Switchboard?
    }

    private func switchPlace(_ change: ClaudeTaskFields.Change<String>?) throws -> SwitchPlace {
        switch change {
        case nil: return SwitchPlace()
        case .removed?: return SwitchPlace(isSwitch: false)
        case .set(let given)?:
            let boards = try visibleBoards()
            if let board = boards.first(where: { Self.isSame(given, $0.name) }) ?? UUID(uuidString: given).flatMap({ id in boards.first { $0.id == id } }) {
                return SwitchPlace(isSwitch: true, board: board)
            }
            guard Self.isSame(given, ClaudeTaskFields.onFlipboard) else {
                let names = boards.isEmpty ? "none yet" : boards.map { "“\($0.name)”" }.joined(separator: ", ")
                throw ToolError("No Switchboard is called “\(ClaudeArguments.shown(given))”. Those there are: \(names). save_lists makes one, and "
                    + "\"\(ClaudeTaskFields.onFlipboard)\" puts a switch on none.")
            }
            return SwitchPlace(isSwitch: true)
        }
    }

    /// The Flipboard's own rules, in the order the switch card's Save has them (`SwitchDraft.save`).
    private func changeSwitch(_ task: TaskItem, wasSwitch: Bool, isSwitch: Bool, place: SwitchPlace, date: NewDate?, flips: Int?) throws {
        guard isSwitch else {
            if wasSwitch { Flipboard.remove(task, in: context) }
            return
        }
        if !wasSwitch {
            // On a board, a task without a repeat takes the board's.
            if task.recurrenceRule == nil, let board = place.board { task.recurrenceRule = Flipboard.cadenceRule(board.cadenceValue) }
            try Flipboard.add(task, in: context, now: now)
        }
        if place.isSwitch == true, task.switchboard?.id != place.board?.id { Flipboard.move(task, to: place.board, in: context, now: now) }
        if let date, date.isASwitchs {
            if date.givesTime { Flipboard.setTime(date.time, for: task, in: context, now: now) }
            if let rule = date.repeats, rule != task.recurrenceRule?.withoutTime { Flipboard.setRule(rule, for: task, in: context, now: now) }
        }
        if let flips { Flipboard.setTarget(flips, for: task, in: context, now: now) }
    }
}

// MARK: - What a task held

/// What update_tasks can change of a task, read before and after: so that the answer says what was replaced, whatever it was
/// that replaced it, and so that a call that changes nothing leaves the task alone (its moment of change is what wins over
/// another device's edit).
@MainActor
struct Held: Equatable {
    var title: String
    var notes: String
    var due: Date?
    var hasTime: Bool
    var repeats: String?
    var deadline: Date?
    var priority: Int
    var labels: [String]
    var group: String?
    var minutes: Int?
    var moment: Date?
    var place: String?
    var isSwitch: Bool
    var board: String?
    var flips: Int
    var parent: UUID?
    var subtasks: Int

    init(_ task: TaskItem) {
        title = task.title
        notes = task.notes
        due = task.dueDate
        hasTime = task.hasDueTime && task.dueDate != nil
        repeats = task.recurrence
        deadline = task.deadline
        priority = task.priority
        labels = task.labelList.map(\.name)
        group = task.project?.name
        minutes = task.reminderOffsetMinutes
        moment = task.reminderDate
        place = task.locationName
        isSwitch = Flipboard.isMember(task)
        board = task.switchboard?.name
        // Only a switch is flipped; what another task has there means nothing.
        flips = isSwitch ? Flipboard.clampedTarget(task.flipTarget) : 1
        parent = task.parent?.id
        subtasks = task.subtasks?.count ?? 0
    }

    /// The fields that are no longer as they were, each written so that update_tasks puts it back.
    func fields(replacedBy after: Held, now: Date, calendar: Calendar) -> ClaudeAnswer.Fields {
        let none = ClaudeAnswer.string("none")
        func day(_ date: Date?) -> ClaudeAnswer { date.map { .string(ClaudeDates.day($0, calendar: calendar)) } ?? none }
        var fields: ClaudeAnswer.Fields = [:]
        if title != after.title { fields["title"] = .string(title) }
        if due != after.due || hasTime != after.hasTime || repeats != after.repeats {
            fields["due"] = dueWords(replacedBy: after, calendar: calendar).map(ClaudeAnswer.string)
        }
        if deadline != after.deadline { fields["deadline"] = day(deadline) }
        if priority != after.priority { fields["priority"] = .int(priority) }
        if labels != after.labels { fields["labels"] = .array(labels.map(ClaudeAnswer.string)) }
        if group != after.group { fields["group"] = .string(group ?? InboxGroup.name) }
        if let parent, parent != after.parent { fields["parent_id"] = .string(parent.uuidString) }
        if minutes != after.minutes { fields["reminder_minutes_before"] = minutes.map(ClaudeAnswer.int) ?? none }
        // One that has gone off is nothing to put back.
        if moment != after.moment { fields["reminder_at"] = moment.flatMap { $0 > now ? .string(ClaudeDates.moment($0, calendar: calendar)) : nil } ?? none }
        if place != after.place { fields["location"] = place.map(ClaudeAnswer.string) ?? none }
        if isSwitch != after.isSwitch || board != after.board { fields["switchboard"] = isSwitch ? .string(board ?? ClaudeTaskFields.onFlipboard) : none }
        if isSwitch, flips != after.flips { fields["flips"] = .int(flips) }
        if notes != after.notes { fields["description"] = notes.isEmpty ? none : .string(notes) }
        return fields
    }

    private var rule: RecurrenceRule? { repeats.flatMap(RecurrenceRule.init(encoded:)) }

    /// The date in one phrase that `due` reads back as it was, whatever the task has now. What is as it was is not in it. Nil when
    /// that is all of it: a switch that only moved its day has nothing `due` could put back, since its day is its flips' to say.
    private func dueWords(replacedBy after: Held, calendar: Calendar) -> String? {
        let staysASwitch = isSwitch && after.isSwitch
        guard due != nil || staysASwitch else { return "none" }
        var words: [String] = []
        if let due {
            if !staysASwitch {
                words.append(hasTime ? ClaudeDates.moment(due, calendar: calendar) : ClaudeDates.day(due, calendar: calendar))
            } else if hasTime, !after.hasTime || ClaudeDates.clock(due, calendar: calendar) != after.due.map({ ClaudeDates.clock($0, calendar: calendar) }) {
                words.append(ClaudeDates.clock(due, calendar: calendar))
            }
        }
        if let rule {
            if rule != after.rule { words.append(Self.words(of: rule, due: due, calendar: calendar)) }
        } else if after.repeats != nil {
            words.append("no repeat")
        }
        if !hasTime, after.hasTime { words.append("no time") }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// A monthly or yearly repeat that a short month has brought forward says the day it goes back to: due on Feb 28, "every
    /// month on the 31st" (`RecurrenceRule.anchorDay`).
    private static func words(of rule: RecurrenceRule, due: Date?, calendar: Calendar) -> String {
        guard let due else { return ClaudeDates.words(of: rule) }
        let parts = calendar.dateComponents([.month, .day], from: due)
        guard rule.place == nil, let day = rule.anchorDay, day != parts.day else { return ClaudeDates.words(of: rule) }
        let place: RecurrenceRule.Place = rule.frequency == .yearly ? .date(month: parts.month ?? 1, day: day) : .day(day)
        return ClaudeDates.words(of: RecurrenceRule(frequency: rule.frequency, interval: rule.interval, place: place))
    }
}
