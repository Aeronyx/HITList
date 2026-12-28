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

    /// Does each item in its turn; one that can't be done stops no other. The rest is as below.
    func batch(_ tool: String, _ items: [JSONValue], done: String, rows name: String = "tasks", extra: () -> ClaudeAnswer.Fields = { [:] },
               logged: () -> [String: String] = { [:] }, saved: () -> Void = {}, each: (JSONValue) throws -> Outcome) -> MCPToolResult {
        batch(tool, items, done: done, rows: name, extra: extra, logged: logged, saved: saved) {
            try items.map { item in try attempt { try each(item) } }
        }
    }

    /// Does the work of a call, all of it saved at once, and answers for each item in order: an error only when none of them came to
    /// anything. When it can't be saved none of them was done, and each says so (`kept`). One line in the sync log and one `didWrite`
    /// for the call, however many there were.
    ///
    /// `done`: what is said of it, "added". `extra`, `logged`: what is true of a call that changed something, asked once it is over.
    /// `saved`: once it is in the store. `all`: what became of each item.
    func batch(_ tool: String, _ items: [JSONValue], done: String, rows name: String = "tasks", extra: () -> ClaudeAnswer.Fields = { [:] },
               logged: () -> [String: String] = { [:] }, saved: () -> Void = {}, all: () throws -> [Result<Outcome, Error>]) -> MCPToolResult {
        let outcomes: [Result<Outcome, Error>]
        do { outcomes = try kept(all) } catch { outcomes = items.map { _ in .failure(error) } }
        var rows: [ClaudeAnswer.Fields] = [], written: [UUID] = [], changed = 0, unchanged = 0, said: [String: Int] = [:], helped: [String: Int] = [:]
        for (index, outcome) in outcomes.enumerated() {
            switch outcome {
            case .success(let outcome):
                rows.append(outcome.row)
                if outcome.written.isEmpty { unchanged += 1 } else { changed += 1 }
                written += outcome.written.filter { !written.contains($0) }
            case .failure(let error):
                // The same trouble with twenty of them is told once, and so is what helps with several.
                var words = Self.message(of: error)
                if let item = said[words] {
                    words = "as item \(item)"
                } else {
                    said[words] = index + 1
                    if let error = error as? ToolError, let help = error.help {
                        if let item = helped[help] { words = error.message + " Item \(item) says which there are." } else { helped[help] = index + 1 }
                    }
                }
                var row: ClaudeAnswer.Fields = ["item": .int(index + 1), "error": .string(words)]
                if let (name, words) = Self.given(items[index]) { row[name] = .string(ClaudeArguments.shown(words)) }
                rows.append(row)
            }
        }
        if changed > 0 {
            let kind = name == "tasks" ? (changed == 1 ? "task" : "tasks") : (changed == 1 ? "list" : "lists")
            var fields = ["tool": tool, "count": String(changed), name: written.map(\.uuidString).joined(separator: ",")]
            if hasWaited { fields["asked"] = ClaudeDates.moment(now, calendar: calendar) }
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

    /// One item's work. What it was given wrong is its own trouble; a store that can't be read or written is the whole call's, and is
    /// thrown on.
    func attempt<Value>(_ work: () throws -> Value) throws -> Result<Value, Error> {
        do { return .success(try work()) } catch where error is ToolError || error is ClaudeInputError { return .failure(error) }
    }

    /// What tells a failed item from the others: the id it had, or its words.
    private static func given(_ item: JSONValue) -> (String, String)? {
        if let words = item.stringValue {
            let isAnID = UUID(uuidString: words.trimmingCharacters(in: .whitespaces)) != nil
            return (isAnID ? "id" : "given", words)
        }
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
        var unseen: [String] = [], open = try openByTitle()
        let lists = try lists()
        return batch(ClaudeTools.addTasks, items, done: "added", extra: { Self.notSeen(unseen) }) { item in
            let fields = try ClaudeTaskFields(item, adding: true)
            let task: TaskItem
            if case .set(let id)? = fields.parent {
                task = try addSubtask(fields, under: id)
            } else {
                task = try asOfThen([TaskItem]()) { try addTask(fields, lists, unseen: &unseen) }
                lists.learn(task, isVisible: isVisible(task))
            }
            var row = row(task)
            if !fields.subtasks.isEmpty { row["subtasks"] = Self.told(task.orderedSubtasks) }
            var notes = [reminderHasGone(task), Self.note(onTheSame: open[SameTitle(task), default: []].filter(isVisible))]
            if !isVisible(task) { notes.append(Self.isHidden(rule)) }
            Self.note(notes.compactMap { $0 }, in: &row)
            open[SameTitle(task), default: []].append(task)
            row.add(cuts(of: fields))
            row.add(remindIfMissed(task, gave: true))
            return Outcome(row: row, written: [task.id])
        }
    }

    /// What a new task is one more of: its title, whatever its case, and the task it is under.
    private struct SameTitle: Hashable {
        let title: String
        let parent: UUID?

        @MainActor
        init(_ task: TaskItem) {
            title = task.title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            parent = task.parent?.id
        }
    }

    /// Every open task by its title, those Claude doesn't see too: only of the few that are asked for is that looked up.
    private func openByTitle() throws -> [SameTitle: [TaskItem]] {
        var wanted = FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted })
        wanted.relationshipKeyPathsForPrefetching = [\.parent]
        return Dictionary(grouping: try context.fetch(wanted)) { SameTitle($0) }
    }

    /// A second one is added all the same, as it may be meant.
    private static func note(onTheSame tasks: [TaskItem]) -> String? {
        guard let first = tasks.first else { return nil }
        let what = first.isSubtask ? "sub-task" : "task", ids = tasks.prefix(3).map(\.id.uuidString).joined(separator: ", ")
        guard tasks.count > 1 else { return "An open \(what) with this title was there already: its id is \(ids)." }
        return "\(tasks.count) open \(what)s with this title were there already: \(ids)\(tasks.count > 3 ? " and more" : "")."
    }

    /// A reminder so many minutes before the due time that its moment is past. The app makes up for it at once while the due time is
    /// ahead, and not after that (`NotificationPlan`, `.early`). (Of one whose moment went by on the way here `remindIfMissed` speaks.)
    private func reminderHasGone(_ task: TaskItem) -> String? {
        guard !task.isCompleted, task.hasDueTime, let due = task.dueDate, let minutes = task.reminderOffsetMinutes else { return nil }
        let moment = due.addingTimeInterval(-Double(minutes) * 60), gone = "The moment of its reminder, \(dateText(moment, hasTime: true)), has gone by"
        guard moment <= now else { return nil }
        guard due <= cameAt ?? now else { return gone + ": the user is notified now." }
        return gone + ", and its due time too: it will not ring\(task.recurrenceRule == nil ? "" : " this time")."
    }

    private static func notSeen(_ names: [String]) -> ClaudeAnswer.Fields {
        names.isEmpty ? [:] : ["not_seen_before": .array(names.map(ClaudeAnswer.string))]
    }

    private static func isHidden(_ rule: ClaudeAccessRule) -> String { "It has the label @\(rule.hiddenLabel), so you do not see it from now on." }

    /// What was longer than HITList keeps, and so was cut.
    private func cuts(of fields: ClaudeTaskFields) -> ClaudeAnswer.Fields {
        var cuts: ClaudeAnswer.Fields = [:]
        if fields.isTitleCut {
            let kept = TaskLimits.titleCharacters
            cuts["title_cut"] = .string("The title was longer than HITList keeps, so only its first \(kept) characters were saved.")
        }
        if let words = fields.description?.value, words.count > TaskLimits.notesCharacters {
            cuts["description_cut"] = .string(Self.descriptionCut)
        }
        return cuts
    }

    /// Under a task, only words: the app reads no date out of a checklist's line, and a sub-task has nowhere to keep one.
    private func addSubtask(_ fields: ClaudeTaskFields, under id: UUID) throws -> TaskItem {
        let more = fields.beyondASubtask
        guard more.isEmpty else {
            throw ToolError("A sub-task has only a title and a description: leave out \(more.joined(separator: ", ")), or leave out "
                + "parent_id to add a task of its own.")
        }
        let parent = try parentTask(id)
        guard !parent.isCompleted else { throw ToolError.parentIsCompleted }
        let title = try fields.title ?? plainTitle(fields.text ?? "")
        return try asOfThen([parent]) {
            let subtask = try TaskActions.addSubtask(title, to: parent, in: context)
            describe(subtask, fields)
            return subtask
        }
    }

    /// A line for a sub-task: words alone. A date or a label in it is not kept as a title that says it, and not dropped.
    private func plainTitle(_ text: String) throws -> String {
        let read = try quickAdd(text, try lists()), more = read.tokens.filter { !$0.isSuperseded }.map(\.text)
        guard more.isEmpty else {
            throw ToolError("A sub-task has only a title and a description, and this line says more (\(more.joined(separator: ", "))): give its "
                + "words as title, or leave out parent_id to add a task of its own.")
        }
        return TaskLimits.clampedTitle(read.title)
    }

    /// The task a sub-task is to go under: one Claude sees, and in its own right.
    private func parentTask(_ id: UUID) throws -> TaskItem {
        guard let parent = try? visibleTask(id) else { throw ToolError("parent_id: \(ToolError.noTaskThere.message)") }
        if let above = parent.parent {
            throw ToolError("parent_id is itself a sub-task, and sub-tasks go one level deep. Its task has the id \(above.id.uuidString).")
        }
        return parent
    }

    private func describe(_ task: TaskItem, _ fields: ClaudeTaskFields) {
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
        for name in try labelNames((fields.labels ?? []) + fields.addLabels, lists) where !Self.holds(new.labelNames, name) {
            new.labelNames.append(name)
        }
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
        describe(task, fields)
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
        let task = try Flipboard.createSwitch(title: new.title, rule: repeats, flipTarget: flips ?? 1, time: time, board: board,
                                              in: context, now: now)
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
        var room = hasWaited ? Self.roomAfterWaiting : Self.room - items.count * Self.bones, unseen: [String] = [], names = Set<String>()
        // As each task was before the call, and which of its fields have been given back: where two items name one task, all of
        // their `previous` together put it back, each field once.
        var asFound: [UUID: Held] = [:], givenBack: [UUID: Set<String>] = [:]
        let lists = try lists()
        return batch(ClaudeTools.updateTasks, items, done: "updated", extra: { Self.notSeen(unseen) },
                     logged: { ["fields": names.sorted().joined(separator: ",")] }) { item in
            let fields = try ClaudeTaskFields(item, adding: false)
            guard let id = fields.id else { throw ToolError.noTaskThere }
            let task = try visibleTask(id), before = Held(task), hadBelow = Set((task.subtasks ?? []).map(\.id))
            try checkIsAsItWas([task])
            let said = try asOfThen(family(of: task)) {
                try task.isSubtask ? changeSubtask(task, fields, room: &room) : changeTask(task, fields, lists, room: &room, unseen: &unseen)
            }
            lists.learn(task, isVisible: isVisible(task))
            names.formUnion(fields.names)
            let after = Held(task), isChanged = before != after
            // Moved, a repeat may come sooner than is meant: the rent of the 31st, paid on the 29th, is due again on the 31st.
            var row = row(task, sayingNext: before.repeats != nil && !after.isSwitch && !after.isOnTheDay(of: before, calendar: calendar))
            if !fields.subtasks.isEmpty { row["added_subtasks"] = Self.told(task.orderedSubtasks.filter { !hadBelow.contains($0.id) }) }
            var notes = [said, after.left(alone: fields.nulls)]
            if isChanged {
                let first = asFound[id] ?? before
                asFound[id] = first
                var told = givenBack[id, default: []]
                // Nothing of a description is replaced by words after it: a long one is not said again.
                let isAddedTo = fields.addToDescription != nil && before.notes.count > Self.previewCharacters && told.insert("description").inserted
                row.add(first.fields(replacedBy: after, but: &told, now: now, calendar: calendar))
                if isAddedTo {
                    told.remove("description")
                    notes.append("The words are after the \(before.notes.count) characters its description had, which are as they were. To take them "
                        + "back, give description all of it without them: get_tasks has it.")
                }
                givenBack[id] = told
            } else {
                row["unchanged"] = true
            }
            if before.minutes != after.minutes || before.due != after.due { notes.append(reminderHasGone(task)) }
            if isChanged, task.isCompleted { notes.append("It is completed and stays so: reopen_tasks opens it.") }
            Self.note(notes.compactMap { $0 }, in: &row)
            row.add(cuts(of: fields))
            row.add(remindIfMissed(task, gave: before.moment != after.moment || before.minutes != after.minutes))
            return Outcome(row: row, written: isChanged ? [task.id] : [])
        }
    }

    /// Words beside a row, after those it has.
    private static func note(_ words: [String], in row: inout ClaudeAnswer.Fields) {
        let all = [row["note"]?.stringValue].compactMap { $0 } + words
        if !all.isEmpty { row["note"] = .string(all.joined(separator: " ")) }
    }

    /// New sub-tasks, each with the id it is ticked by.
    private static func told(_ subtasks: [TaskItem]) -> ClaudeAnswer {
        .array(subtasks.map { ["title": .string($0.title), "id": .string($0.id.uuidString)] })
    }

    private func changeSubtask(_ task: TaskItem, _ fields: ClaudeTaskFields, room: inout Int) throws -> String? {
        let more = fields.beyondASubtask
        guard more.isEmpty else {
            throw ToolError("This is a sub-task, which has only a title and a description: \(more.joined(separator: ", ")) "
                + (more.count == 1 ? "is" : "are") + " its task's.")
        }
        var parent: TaskItem?
        switch fields.parent {
        case .set(let id)?:
            let found = try parentTask(id)
            if found.persistentModelID != task.parent?.persistentModelID { parent = try nesting(task, under: found) }
        case .removed?: throw ToolError.staysASubtask
        case nil: break
        }
        write(to: task, title: fields.title, notes: try newNotes(fields, of: task, room: &room))
        if let parent { TaskActions.makeSubtask(task, of: parent, in: context, hiddenLabel: rule.hiddenLabel) }
        return nil
    }

    /// `parent`, when the app's one-level rule lets `task` go under it.
    private func nesting(_ task: TaskItem, under parent: TaskItem) throws -> TaskItem {
        // Said the same whatever is in the way, as one of them may be a sub-task Claude doesn't see.
        guard TaskActions.canNest(task, under: parent) else {
            throw ToolError("HITList can't put it under that task: only a task without sub-tasks goes under another, and not under "
                + "itself. Nothing changed.")
        }
        guard !parent.isCompleted || task.isCompleted else { throw ToolError.parentIsCompleted }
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
            guard task.notes.isEmpty else {
                throw ToolError("description is empty: \"none\" erases the one it has, and leaving description out keeps it. Nothing changed.")
            }
            return nil
        }
        // The other words it may replace are short.
        if fields.title != nil { room -= Self.size(task.title) }
        if fields.location != nil { room -= Self.size(task.locationName ?? "") }
        if fields.labels != nil || !fields.addLabels.isEmpty || !fields.removeLabels.isEmpty {
            room -= Self.labelNames(task).reduce(0) { $0 + Self.size($1) + 1 }
        }
        if let words = fields.addToDescription {
            let notes = task.notes.isEmpty ? words : task.notes + "\n" + words
            guard notes.count <= TaskLimits.notesCharacters else {
                throw ToolError("With these words its description would have \(notes.count) characters, and HITList keeps "
                    + "\(TaskLimits.notesCharacters). Nothing changed.")
            }
            if task.notes.count <= Self.previewCharacters { room -= Self.size(task.notes) }
            return notes
        }
        guard let change = fields.description else { return nil }
        let notes = change.value.map(TaskLimits.clampedNotes) ?? ""
        guard notes != task.notes else { return nil }
        if let kept = Self.lengthOfTheCut(notes, of: task.notes) {
            throw ToolError("That has the first \(kept) characters of its description, as an answer cut it, in place of all \(task.notes.count), "
                + "and the rest would be lost: get_tasks has it whole. Nothing changed.")
        }
        let size = Self.size(task.notes)
        guard size <= room else {
            guard !hasWaited else {
                throw ToolError("This had to wait for HITList, and of a change that waited you hear too little to have back the description it "
                    + "replaces (\(task.notes.count) characters), for which HITList has no undo. Ask for it again now. Nothing changed.")
            }
            guard size > Self.room - Self.bones * 2 else {
                throw ToolError("The descriptions replaced in this call are too long to be given back in one answer: change this one in a "
                    + "call of its own. Nothing changed.")
            }
            throw ToolError("Its description is too long to be given back once it is replaced (\(task.notes.count) characters), and HITList "
                + "has no undo for it. The user can change it in HITList. Nothing changed.")
        }
        room -= size
        return notes
    }

    /// How much of `whole` stands in `given` as an answer cut it: its beginning, then "…", whatever comes after; or the beginning
    /// a list shows, alone. Nil when it is no such thing.
    static func lengthOfTheCut(_ given: String, of whole: String) -> Int? {
        if whole.count > previewCharacters, given == whole.prefix(previewCharacters) { return previewCharacters }
        guard let dots = given.firstIndex(of: "…") else { return nil }
        let start = given[..<dots]
        // A few letters and "…" are somebody's own words.
        guard start.count >= 40, whole.count > start.count, whole.hasPrefix(start), !whole.dropFirst(start.count).hasPrefix("…") else { return nil }
        return start.count
    }

    /// Nil, or what there is to say of it besides.
    private func changeTask(_ task: TaskItem, _ fields: ClaudeTaskFields, _ lists: Lists, room: inout Int,
                            unseen: inout [String]) throws -> String? {
        if fields.parent != nil, let parent = try newParent(of: task, fields) {
            write(to: task, title: fields.title, notes: try newNotes(fields, of: task, room: &room))
            TaskActions.makeSubtask(task, of: parent, in: context, hiddenLabel: rule.hiddenLabel)
            return "HITList can't make it a task of its own again."
        }
        let wasSwitch = Flipboard.isMember(task)
        let labelling = try newLabels(fields, of: task, isSwitch: wasSwitch, lists)
        let place = try switchPlace(fields.switchboard)
        guard place.isSwitch == nil || labelling.asks == nil || place.isSwitch == labelling.asks else { throw ToolError.switchBothWays }
        let isSwitch = place.isSwitch ?? labelling.asks ?? wasSwitch
        guard !isSwitch || wasSwitch || !task.isCompleted else {
            throw ToolError("It is completed, and a Flipboard switch is a task still to be done: reopen_tasks opens it again first.")
        }
        guard fields.flips == nil || isSwitch else { throw ToolError.flipsWithoutASwitch }
        let date = try newDate(fields.due, of: task, isSwitch: wasSwitch && isSwitch)
        let deadline = try fields.deadline?.value.map { try day($0, "deadline") }
        let reminderAt = try fields.reminderAt?.value.map(moment)
        if case .set? = fields.reminderMinutes, !(date?.hasTime ?? task.hasDueTime) { throw ToolError.reminderWithoutATime }
        let group = try fields.group?.value.flatMap { try groupName($0, lists) }
        guard !task.isCompleted || fields.subtasks.isEmpty else {
            throw ToolError("It is completed: reopen_tasks opens it again first, and then it takes sub-tasks.")
        }
        let notes = try newNotes(fields, of: task, room: &room)
        // Everything is found and read: from here on it is done.
        let new = QuickAddResult(projectName: group, labelNames: labelling.added)
        let names = unseenNames(of: new, lists).filter { !FlipboardSwitch.hasLabel([String($0.dropFirst())]) }

        write(to: task, title: fields.title, notes: notes)
        try writeFields(to: task, fields, date: date, deadline: deadline, reminderAt: reminderAt, labels: labelling.names)
        if fields.group != nil, group.map({ !Self.isSame($0, task.project?.name) }) ?? (task.project != nil) {
            TaskActions.setProject(try group.map { try TaskActions.findOrCreateProject(named: $0, in: context) }, of: task, in: context)
        }
        try TaskActions.addSubtasks(fields.subtasks, to: task, in: context)
        try changeSwitch(task, wasSwitch: wasSwitch, isSwitch: isSwitch, place: place, date: date, flips: fields.flips)
        unseen += names.filter { !unseen.contains($0) }
        guard !isVisible(task) else { return labelling.note }
        return Self.isHidden(rule)
    }

    /// The task it is to go under, for a task of its own; nil when it is one already and is to stay so.
    private func newParent(of task: TaskItem, _ fields: ClaudeTaskFields) throws -> TaskItem? {
        guard case .set(let id)? = fields.parent else { return nil }
        let more = fields.beyondASubtask
        guard more.isEmpty else {
            throw ToolError("A sub-task has only a title and a description: give parent_id without \(more.joined(separator: ", ")). "
                + "Nothing changed.")
        }
        guard !Flipboard.isMember(task) else {
            throw ToolError("It is a Flipboard switch, which can't be a sub-task: switchboard \"none\" takes it off the Flipboard first.")
        }
        return try nesting(task, under: try parentTask(id))
    }

    private func writeFields(to task: TaskItem, _ fields: ClaudeTaskFields, date: NewDate?, deadline: Date?, reminderAt: Date?,
                             labels: [String]) throws {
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
        if fields.deadline != nil {
            // The day it has already is left as it is stored.
            let isTheSame = if let deadline, let old = task.deadline { calendar.isDate(old, inSameDayAs: deadline) } else { false }
            if !isTheSame { set(\.deadline, deadline) }
        }
        if let priority = fields.priority { set(\.priority, priority) }
        if let place = fields.location { set(\.locationName, place.value) }
        if Set(labels) != Set(Self.labelNames(task)) {
            let had = task.labels ?? []
            task.labels = try labels.map { name in
                try had.first { $0.name == name } ?? TaskActions.findOrCreateLabel(named: name, in: context)
            }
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
            let phrases = TitlePhrases(text: read.text, result: read.result, dueDate: task.dueDate, hasDueTime: task.hasDueTime,
                                       repeats: task.recurrenceRule, calendar: calendar, now: now)
            if let due = phrases.due { (date.due, date.hasTime) = (due.date, due.hasTime) }
            if let rule = phrases.recurrence {
                // A day said with it says when it starts.
                let namesADay = read.result.tokens.contains { !$0.isSuperseded && $0.kind == .date }
                if !namesADay { date.due = start(of: rule, date.due, hasTime: date.hasTime) }
                // Said again, "every month" is the repeat the task has: one of the 31st that November has at the 30th stays one of the
                // 31st, as when it is picked again in the Repeat menu.
                let plain = RecurrenceRule(frequency: rule.frequency, interval: rule.interval, weekdays: rule.weekdays, place: rule.place)
                date.repeats = plain.keepingAnchor(of: task.recurrenceRule, due: date.due, calendar: calendar)
            }
            let reminder = TitlePhrases.savedReminder(offset: phrases.reminderOffsetMinutes, moment: phrases.reminderDate, phrases: phrases,
                                                      due: date.due, hasDueTime: date.hasTime, repeats: date.repeats != nil)
            (date.minutes, date.moment) = (reminder.offset.map { max(0, $0) }, reminder.moment)
        }
        if taken.time, date.hasTime {
            date.due = date.due.map { calendar.startOfDay(for: $0) }
            date.hasTime = false
        }
        if taken.repeats { date.repeats = nil }
        date.repeats = date.repeats?.timed(to: date.due, hasTime: date.hasTime, calendar: calendar)
        // The day it is on already is left as it is stored: a day is kept at a moment of its own (`DayAnchor`).
        if !date.hasTime, !task.hasDueTime, let due = date.due, let old = task.dueDate, calendar.isDate(due, inSameDayAs: old) {
            date.due = old
        }
        return date
    }

    /// When a repeat given alone starts. The date the task has stays where it is still to come and, for a repeat with days of its
    /// own (weekdays, the 15th, the last day), is one of them; else it is the first such day from today, or today for one without
    /// ("every 3 days"). Counted on from the old date, rent overdue since the 1st was due on the last day of the month after.
    private func start(of rule: RecurrenceRule, _ due: Date?, hasTime: Bool) -> Date {
        let today = calendar.startOfDay(for: now), first = rule.firstOccurrence(onOrAfter: today, calendar: calendar)
        guard let due else { return first }
        let day = calendar.startOfDay(for: due)
        if day >= today, calendar.isDate(rule.firstOccurrence(onOrAfter: day, calendar: calendar), inSameDayAs: day) { return due }
        guard hasTime else { return first }
        // Where today's time has gone by it is the next, as quick add has it.
        let at = TitlePhrases.day(first, at: due, calendar: calendar)
        return at > now ? at : rule.withoutTime.anchored(to: at, calendar: calendar).nextOccurrence(after: at, calendar: calendar)
    }

    private func newDate(ofASwitch task: TaskItem, read: QuickAddResult?, taken: ClaudeDates.Taken) throws -> NewDate {
        guard !taken.repeats else { throw ToolError.switchNeedsItsRepeat }
        let tokens = read?.tokens.filter { !$0.isSuperseded } ?? []
        // The app moves a switch by its flips alone (brief 196): moved to another day, a red one is green with nothing done.
        guard !tokens.contains(where: { $0.kind == .date }) else { throw ToolError.switchHasNoDay }
        let repeats = tokens.contains { $0.kind == .recurrence } ? read?.recurrence?.withoutTime : nil
        var date = NewDate(due: task.dueDate, hasTime: task.hasDueTime, repeats: repeats, minutes: read?.reminderOffsetMinutes,
                           moment: read?.reminderDate, isASwitchs: true)
        if tokens.contains(where: { $0.kind == .time }), let at = read?.dueDate {
            (date.time, date.givesTime, date.hasTime) = (PickerTime(at, calendar: calendar), true, true)
        } else if taken.time {
            (date.time, date.givesTime, date.hasTime) = (nil, true, false)
        }
        return date
    }

    /// A date phrase as quick add reads it, ISO 8601 taken in, with nothing else in it; and the text it was read from.
    func readDate(_ phrase: String, hasTime: Bool = false, hasDay: Bool = false) throws -> (text: String, result: QuickAddResult) {
        let given = "\"\(ClaudeArguments.shown(phrase))\"", isARepeat = phrase.contains(#/(?i)\b(every|each|daily|weekly|monthly|yearly|annually|hourly|repeat\w*)\b/#)
        let unreadable = isARepeat ? ToolError("\(given) can't be read as a repeat.", help: Self.repeats)
            : ToolError("\(given) can't be read as a date. Give ISO 8601, \"2026-12-28\" or \"2026-12-28T15:00\", or words such as "
                + "\"tomorrow 3pm\", \"jan 6\" or \"every monday\".")
        let said = isARepeat ? ClaudeDates.startsAsQuickAddSaysThem(phrase) : phrase
        guard let words = ClaudeDates.quickAddWords(said, calendar: calendar) else { throw unreadable }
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

    /// The repeats there are, and those that are asked for and are not there: so that a wording is tried again and an idea isn't.
    static let repeats = "There are: every day, every 3 days, every weekday, every mon and thu, every week, every 2 weeks on tue, every "
        + "month, every month on the 15th, on the last day or on the second or last friday, every 3 months, every year on may 4, and each "
        + "with a time, such as 9am, and with its first day, such as starting jan 4. There is none on the last working day, on two days of "
        + "a month (two tasks do that), by the hour or with an end."

    /// A day with nothing more: a deadline.
    private func day(_ words: String, _ name: String) throws -> Date {
        let read = try readDate(words).result
        guard let date = read.dueDate, !read.hasDueTime, read.recurrence == nil else {
            throw ToolError("\(name) is a day, without a time or a repeat, such as \"2026-12-28\".")
        }
        return calendar.startOfDay(for: date)
    }

    /// A moment still to come: a reminder's.
    private func moment(_ words: String) throws -> Date {
        let read = try readDate(words).result
        guard let date = read.dueDate, read.hasDueTime, read.recurrence == nil else {
            throw ToolError("reminder_at is one moment, with its time, such as \"2026-12-28T09:00\" or \"tomorrow 9am\".")
        }
        guard date > now else {
            throw ToolError("reminder_at is \(dateText(date, hasTime: true)), which has gone by: it is \(dateText(now, hasTime: true)) here.")
        }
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
            guard let group = lists.groups.first(where: { $0.id == id && lists.isSeen($0) }) else { throw ToolError.noList(.group) }
            return group.name
        }
        // The Inbox is no Group, and a task of the person's own can't be filed under Shared Tasks.
        guard !isSharedTasks(name, lists) else { throw ToolError.sharedTasks }
        if let own = lists.groups.first(where: { Self.isSame($0.name, name) }) { return own.name }
        return InboxGroup.isNamed(name, groups: []) ? nil : name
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
            guard let label = lists.labels.first(where: { $0.id == id && lists.isSeen($0) }) else { throw ToolError.noList(.label) }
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
            if removed.contains(where: { ClaudeAccessRule.isSameLabel($0, shared) }) {
                notes.append("It keeps the label @\(shared): that is what lets you see it.")
            }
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
            let id = UUID(uuidString: given)
            if let board = boards.first(where: { Self.isSame(given, $0.name) }) ?? boards.first(where: { $0.id == id }) {
                return SwitchPlace(isSwitch: true, board: board)
            }
            guard Self.isSame(given, ClaudeTaskFields.onFlipboard) else {
                let names = boards.isEmpty ? "none yet" : boards.map { "“\($0.name)”" }.joined(separator: ", ")
                throw ToolError("No Switchboard is called “\(ClaudeArguments.shown(given))”. Those there are: \(names). save_lists makes "
                    + "one, and \"\(ClaudeTaskFields.onFlipboard)\" puts a switch on none.")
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
            if let rule = date.repeats, rule != task.recurrenceRule?.withoutTime {
                Flipboard.setRule(rule, for: task, in: context, now: now)
            }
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

    /// What was replaced: `previous`, each field as update_tasks takes it back; and of a task that is now a sub-task `gone`, what
    /// it had and can't be given again, as a sub-task has only words and its place. `told`: the fields that were given before in
    /// the call, and are left out; those given now are added.
    func fields(replacedBy after: Held, but told: inout Set<String>, now: Date, calendar: Calendar) -> ClaudeAnswer.Fields {
        var previous: ClaudeAnswer.Fields = [:], gone: ClaudeAnswer.Fields = [:], fields: ClaudeAnswer.Fields = [:]
        for field in replaced(by: after, now: now, calendar: calendar).all where told.insert(field.name).inserted {
            // A sub-task is in its task's Group, wherever it was before.
            let isNoLoss = field.name == "group" && (parent != nil || group == nil)
            if after.parent == nil || ["title", "description", "parent_id"].contains(field.name) {
                previous[field.name] = field.value
            } else if !isNoLoss {
                gone[field.name] = field.value
            }
        }
        if !previous.isEmpty { fields["previous"] = .object(previous) }
        if !gone.isEmpty { fields["gone"] = .object(gone) }
        return fields
    }

    /// Of the fields given as null, those that hold something: nothing was done to them, and what would do it.
    func left(alone nulls: [String]) -> String? {
        let holding = nulls.filter { name in
            switch name {
            case "description": !notes.isEmpty
            case "due": due != nil
            case "deadline": deadline != nil
            case "labels": !labels.isEmpty
            case "group": group != nil && parent == nil
            case "reminder_minutes_before": minutes != nil
            case "reminder_at": moment != nil
            case "location": place != nil
            case "switchboard": isSwitch
            default: false
            }
        }
        guard let last = holding.last else { return nil }
        guard holding.count > 1 else { return "\(last) was null, which leaves it as it is: \"none\" takes it away." }
        return holding.dropLast().joined(separator: ", ") + " and \(last) were null, which leaves them as they are: \"none\" takes them away."
    }

    /// Whether it is due on the day `other` was; without a date neither is on one.
    func isOnTheDay(of other: Held, calendar: Calendar) -> Bool {
        guard let due, let old = other.due else { return due == other.due }
        return calendar.isDate(due, inSameDayAs: old)
    }

    /// The fields that are no longer as they were, each written so that update_tasks puts it back.
    private func replaced(by after: Held, now: Date, calendar: Calendar) -> ClaudeAnswer.Fields {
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
        if moment != after.moment {
            // One that has gone off is nothing to put back.
            let ahead = moment.flatMap { $0 > now ? $0 : nil }
            fields["reminder_at"] = ahead.map { .string(ClaudeDates.moment($0, calendar: calendar)) } ?? none
        }
        if place != after.place { fields["location"] = place.map(ClaudeAnswer.string) ?? none }
        if isSwitch != after.isSwitch || board != after.board {
            fields["switchboard"] = isSwitch ? .string(board ?? ClaudeTaskFields.onFlipboard) : none
        }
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
            } else if hasTime {
                let clock = ClaudeDates.clock(due, calendar: calendar)
                let isTheSame = after.hasTime && after.due.map { ClaudeDates.clock($0, calendar: calendar) } == clock
                if !isTheSame { words.append(clock) }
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
