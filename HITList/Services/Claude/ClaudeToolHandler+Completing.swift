import Foundation
import SwiftData
import HITListCore

/// complete_tasks, reopen_tasks, delete_tasks and restore_tasks (brief 222).
///
/// A batch may name a task and its sub-tasks. What is done to a task is done to what is under it, so a sub-task named beside its
/// task goes with it and is not done a second time: ticked again after a repeating task has moved on, it would be ticked for the
/// next date. An id named twice is done once, for the same reason.
extension ClaudeToolHandler {
    /// The ids of a call, each once and in order, with what they stand for before anything is done.
    private struct Named {
        struct Item {
            let given: JSONValue
            let task: Result<TaskItem, Error>
            /// Where in the call the task of this sub-task is.
            var above: Int?
        }

        var items: [Item]

        /// Those that stand for themselves, then those that go with a task named too.
        var order: [Int] { items.indices.filter { items[$0].above == nil } + items.indices.filter { items[$0].above != nil } }
    }

    private func named(_ arguments: [String: JSONValue], to tool: String) throws -> Named {
        let given = try ClaudeArguments.given(arguments, to: tool)
        var items: [Named.Item] = [], ids = Set<UUID>(), places: [PersistentIdentifier: Int] = [:]
        for value in try ClaudeArguments.items(given["ids"], of: tool, "ids", "ids") {
            let id = Result { try ClaudeArguments.id(value) }
            if case .success(let id) = id, !ids.insert(id).inserted { continue }
            let task = id.flatMap { id in Result { try visibleTask(id) } }
            if case .success(let task) = task { places[task.persistentModelID] = items.count }
            items.append(Named.Item(given: value, task: task, above: nil))
        }
        guard !items.isEmpty else { throw ToolError("\(tool) needs at least one id, from find_tasks.") }
        for index in items.indices {
            guard case .success(let task) = items[index].task, let parent = task.parent else { continue }
            items[index].above = places[parent.persistentModelID]
        }
        return Named(items: items)
    }

    /// `batch`, for ids: each task before the sub-tasks that go with it, and the answers in the order asked. `alongside` answers
    /// for a sub-task whose task was done in the same call.
    private func batch(_ tool: String, _ named: Named, done: String, extra: () -> ClaudeAnswer.Fields = { [:] }, saved: () -> Void = {},
                       each: (_ index: Int, _ task: TaskItem) throws -> Outcome,
                       alongside: (_ index: Int, _ task: TaskItem) throws -> Outcome) -> MCPToolResult {
        batch(tool, named.items.map(\.given), done: done, extra: extra, saved: saved) {
            var outcomes: [Int: Result<Outcome, Error>] = [:]
            for index in named.order {
                let item = named.items[index]
                // Where its task came to nothing, a sub-task stands for itself.
                var isWithItsTask = false
                if let above = item.above, case .success(let outcome)? = outcomes[above] { isWithItsTask = !outcome.written.isEmpty }
                outcomes[index] = try attempt {
                    let task = try item.task.get()
                    return try isWithItsTask ? alongside(index, task) : each(index, task)
                }
            }
            return named.items.indices.compactMap { outcomes[$0] }
        }
    }

    /// What became of a task, then the task as it is now. `wasDue`: the date a repeating one had, beside the one it has.
    private func result(_ words: String, _ task: TaskItem, wasDue: String? = nil) -> ClaudeAnswer.Fields {
        var row: ClaudeAnswer.Fields = ["result": .string(words), "title": .string(task.title)]
        row["was_due"] = wasDue.map(ClaudeAnswer.string)
        row.add(self.row(task))
        return row
    }

    // MARK: complete_tasks

    /// What completing a task did.
    enum Completion {
        case done
        /// A repeating task went on from this date to the one it has.
        case moved(from: Date, hadTime: Bool)
        case flipped
        /// One more flip of a switch that takes several.
        case counted(flips: Int, of: Int)
    }

    /// Completes a task as a tap in the app does. `undo` is for the app's Undo toast (`didComplete`), once it is saved.
    func complete(_ task: TaskItem) throws -> (completion: Completion, undo: CompletedTask) {
        guard !task.isCompleted else { throw ToolError("That task is already completed.") }
        if Flipboard.isMember(task) { return try flip(task) }
        let repeats = task.recurrenceRule != nil
        let revert: CompletedTask.Revert = if repeats, let due = task.dueDate { .restoreDueDate(due) } else { .uncomplete }
        // Taken before the roll-over: Undo puts the reminder and the ticked sub-tasks back too (round 32, brief 157).
        let rollOver: TaskActions.RollOver? = if case .restoreDueDate = revert { TaskActions.RollOver(task) } else { nil }
        let hadTime = task.hasDueTime
        // The handler's own calendar, as for everything else it reads and writes: a repeat rolls on from the start of
        // its day in that zone (brief 92), which CI's UTC runner told apart from the device's.
        TaskActions.toggleCompletion(task, in: context, now: now, calendar: calendar)
        let undo = CompletedTask(id: task.id, title: task.title, revert: revert, rollOver: rollOver)
        if case .restoreDueDate(let due) = revert { return (.moved(from: due, hadTime: hadTime), undo) }
        return (.done, undo)
    }

    /// A Flipboard switch flips, as a tap on its row, a widget or Siri flips it (brief 216): its interval restarts from
    /// today, a charger counts one flip, and one that is done for now stays as it is. Rolled over like any other repeat, a
    /// charger was done at the first flip, and a switch never flipped was marked completed and gone from the Flipboard.
    private func flip(_ task: TaskItem) throws -> (completion: Completion, undo: CompletedTask) {
        let undo = Flipboard.completion(for: task)
        let outcome = Flipboard.flip(task, in: context, now: now)
        guard outcome != .ignored else { throw ToolError.alreadyFlipped }
        if case .counted(let flips) = outcome { return (.counted(flips: flips, of: Flipboard.clampedTarget(task.flipTarget)), undo) }
        return (.flipped, undo)
    }

    func completeTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let named = try named(arguments, to: ClaudeTools.completeTasks)
        var undos: [CompletedTask] = []
        return batch(ClaudeTools.completeTasks, named, done: "completed", saved: { undos.forEach(didComplete) }, each: { _, task in
            if task.isCompleted { return Outcome(row: result("already completed", task), written: []) }
            try checkIsAsItWas(withSubtasks(task))
            let ticked = task.orderedSubtasks.filter { $0.isCompleted && isVisible($0) }, reminder = task.reminderDate
            let (completion, undo) = try asOfThen(family(of: task)) { try complete(task) }
            undos.append(undo)
            var row: ClaudeAnswer.Fields
            switch completion {
            case .done: row = result("completed", task)
            case .flipped: row = result("flipped to done for now", task)
            case .counted: row = result("one flip counted, still due", task)
            case .moved(let due, let hadTime):
                row = result("moved to its next date", task, wasDue: dateText(due, hasTime: hadTime))
                // Done ahead of its day: the person may have ticked today's already.
                if calendar.startOfDay(for: due) > calendar.startOfDay(for: now) {
                    row["note"] = "It was not due before that day, which is the one now done."
                }
            }
            // Its next date begins with its list open, and without the reminder of the last. The app's Undo puts them back for five
            // seconds; after that only what is said here can.
            let opened = ticked.filter { !$0.isCompleted }.map { ClaudeAnswer.string($0.id.uuidString) }
            if !opened.isEmpty { row["subtasks_were_done"] = .array(opened) }
            if let reminder, reminder > now, task.reminderDate == nil { row["reminder_was_at"] = .string(dateText(reminder, hasTime: true)) }
            return Outcome(row: row, written: [task.id])
        }, alongside: { _, task in
            let words = task.isCompleted ? "completed with its task" : "done with its task, which repeats, and open again for its next date"
            return Outcome(row: result(words, task), written: [task.id])
        })
    }

    // MARK: reopen_tasks

    func reopenTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        let named = try named(arguments, to: ClaudeTools.reopenTasks)
        return batch(ClaudeTools.reopenTasks, named, done: "reopened", each: { _, task in
            try asOfThen(family(of: task)) { try reopen(task) }
        }, alongside: { _, task in
            // One ticked on its own, at another time, does not open with its task.
            guard task.isCompleted else { return Outcome(row: result("open again with its task", task), written: [task.id]) }
            return try asOfThen([task]) { try reopen(task) }
        })
    }

    private func reopen(_ task: TaskItem) throws -> Outcome {
        if Flipboard.isMember(task) {
            guard Flipboard.side(of: task, now: now, calendar: calendar) == .green else {
                return Outcome(row: result("already due", task), written: [])
            }
            try checkIsAsItWas([task])
            Flipboard.flipBack(task, in: context, now: now)
            return Outcome(row: result("flipped back to due", task), written: [task.id])
        }
        guard task.isCompleted else {
            guard task.recurrenceRule != nil else { return Outcome(row: result("already open", task), written: []) }
            throw ToolError("It is not completed. A repeating task moves to its next date when it is done: to go back, give update_tasks "
                + "the date it had as due, and complete_tasks the sub-tasks that were done.")
        }
        try checkIsAsItWas(withSubtasks(task))
        TaskActions.toggleCompletion(task, in: context, now: now, calendar: calendar)
        var row = result("open again", task)
        if task.parent?.isCompleted == true {
            row["note"] = "Its task is still completed, and only a search finds an open sub-task of a completed task."
        }
        return Outcome(row: row, written: [task.id])
    }

    // MARK: delete_tasks

    /// Said by the last four tools while the person does not allow them.
    func askMayOrganize() throws {
        guard mayOrganize else { throw ToolError.notAllowed }
    }

    func deleteTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        try askMayOrganize()
        let named = try named(arguments, to: ClaudeTools.deleteTasks)
        let tasks = named.items.map { try? $0.task.get() }
        // Told and written down before anything goes: a task that is gone can't be read, and with no copy there is no way back.
        let rows = tasks.map { $0.map(whole) ?? [:] }, ids = tasks.map { $0?.id }
        do {
            let going = named.items.indices.filter { named.items[$0].above == nil }.compactMap { tasks[$0] }
            if !going.isEmpty { try deleted.add(entries(for: going), now: now) }
        } catch {
            throw ToolError("HITList could not keep a copy of what would be deleted, so nothing was deleted: \(error.localizedDescription)")
        }
        let until = ClaudeDates.day(now.addingTimeInterval(ClaudeDeletedTasks.keeps), calendar: calendar)
        return batch(ClaudeTools.deleteTasks, named, done: "deleted", extra: { ["restorable_until": .string(until)] },
                     each: { index, task in
            try checkIsAsItWas(withSubtasks(task))
            TaskActions.delete(task, in: context)
            return Outcome(row: rows[index], written: ids[index].map { [$0] } ?? [])
        }, alongside: { index, _ in
            var row: ClaudeAnswer.Fields = ["result": "deleted with its task"]
            row.add(rows[index])
            return Outcome(row: row, written: ids[index].map { [$0] } ?? [])
        })
    }

    /// These tasks and what is under them, as a backup holds them.
    private func entries(for tasks: [TaskItem]) -> [ClaudeDeletedTasks.Entry] {
        tasks.map { task in
            var family = [task], next = 0, labels: [UUID: [String]] = [:]
            // One level by the app's rule; two devices can make it more, until the next tidying.
            while next < family.count {
                family += family[next].orderedSubtasks.filter { below in !family.contains { $0.id == below.id } }
                next += 1
            }
            for task in family { labels[task.id] = Self.labelNames(task) }
            return ClaudeDeletedTasks.Entry(deletedAt: now, account: deleted.account, tasks: family.map(SnapshotBuilder.record),
                                            labels: labels, labelsAbove: task.parent.map(Self.labelNames), group: task.project?.name,
                                            board: task.switchboard?.name)
        }
    }

    // MARK: restore_tasks

    func restoreTasks(_ arguments: [String: JSONValue]) throws -> MCPToolResult {
        try askMayOrganize()
        let given = try ClaudeArguments.given(arguments, to: ClaudeTools.restoreTasks)
        let ids = try ClaudeArguments.items(given["ids"], of: ClaudeTools.restoreTasks, "ids", "ids")
        // Asked again of the rule as it is today: what the person has hidden since does not come back through Claude.
        let entries = try deleted.entries(now: now).filter(isSeen), gone = try missing(from: entries)
        func isHidden(_ id: UUID, _ entry: ClaudeDeletedTasks.Entry) -> Bool {
            id != entry.id && (entry.labels[id] ?? []).contains(where: rule.hides(label:))
        }
        // One that an edit on another device brought back came without its sub-tasks: those are still to be had here. (Of one that is
        // hidden nothing is said, and it comes back all the same.)
        let restorable = entries.filter { entry in entry.tasks.contains { gone.contains($0.id) && !isHidden($0.id, entry) } }
        guard !ids.isEmpty else { return .answer(.object(told(restorable: restorable))) }
        // All of them at once, as the road back reads the whole store.
        let asked = Set(ids.compactMap { try? ClaudeArguments.id($0) })
        let coming = entries.filter { entry in entry.id.map(asked.contains) == true && entry.tasks.contains { gone.contains($0.id) } }
        do { try kept { try bringBack(coming, gone: gone) } } catch {
            throw ToolError("HITList couldn't bring them back: \(error.localizedDescription)")
        }
        var back = Set<UUID>()
        let answer = batch(ClaudeTools.restoreTasks, ids, done: "restored") { value in
            let id = try ClaudeArguments.id(value)
            if let entry = restorable.first(where: { $0.id == id }), back.insert(id).inserted {
                return Outcome(row: try told(entry, gone: gone), written: [id])
            }
            if let task = try? visibleTask(id) {
                return Outcome(row: result(back.contains(id) ? "restored" : "not deleted", task), written: [])
            }
            if let whole = restorable.first(where: { entry in entry.tasks.contains { $0.id == id } && !isHidden(id, entry) })?.id {
                throw ToolError("It was deleted with its task, and comes back with it: that task's id is \(whole.uuidString).")
            }
            throw ToolError("Nothing with that id was deleted by Claude on this device in the last \(ClaudeTools.keptDays) days, and each "
                + "device keeps only what it deleted itself. An empty list of ids says what can be restored here.")
        }
        // Forgotten once they are there.
        try? deleted.remove(Set(coming.compactMap(\.id)).subtracting(try missing(from: coming)), now: now)
        return answer
    }

    /// Of all these tasks and sub-tasks, those that are not in the store.
    private func missing(from entries: [ClaudeDeletedTasks.Entry]) throws -> Set<UUID> {
        let ids = entries.flatMap { $0.tasks.map(\.id) }
        guard !ids.isEmpty else { return [] }
        return Set(ids).subtracting(try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { ids.contains($0.id) })).map(\.id))
    }

    /// The last deleted first; all of them, or as many as an answer holds, and then how many more there are.
    private func told(restorable entries: [ClaudeDeletedTasks.Entry]) -> ClaudeAnswer.Fields {
        var rows: [ClaudeAnswer] = [], room = Self.room
        for entry in entries {
            guard let task = entry.tasks.first else { continue }
            let moment = ClaudeDates.moment(entry.deletedAt, calendar: calendar)
            let row: ClaudeAnswer = ["title": .string(task.title), "deleted": .string(moment), "id": .string(task.id.uuidString)]
            room -= ClaudeAnswer.length(row.text) + 1
            guard room > 0 else { break }
            rows.append(row)
        }
        var answer: ClaudeAnswer.Fields = ["restorable": .int(entries.count)]
        if rows.count < entries.count { answer["not_listed"] = .int(entries.count - rows.count) }
        answer["tasks"] = .array(rows)
        return answer
    }

    private func isSeen(_ entry: ClaudeDeletedTasks.Entry) -> Bool {
        guard let task = entry.tasks.first else { return false }
        let names = entry.labels[task.id] ?? []
        guard let above = task.parentID else { return rule.allows(labelNames: names) }
        guard !names.contains(where: rule.hides(label:)) else { return false }
        if let parent = TaskActions.task(withID: above, in: context) { return isVisible(parent) }
        return rule.allows(labelNames: entry.labelsAbove ?? [])
    }

    /// The tasks again under their own ids, by the road a backup comes back (`SnapshotBuilder.restore`). An edit made now, so
    /// that it beats the deletion it undoes on the other devices, as the Flipboard's Undo does (brief 143).
    ///
    /// Each goes where it belongs now. The very Group, Switchboard and labels by their ids; else those of their names, for one was
    /// deleted and made again, or two devices' became one on the mirror (`Deduplicator`). One of the name that holds only hidden
    /// tasks is told as none, and so is none here. A sub-task goes where its task is, wherever that has gone meanwhile.
    private func bringBack(_ entries: [ClaudeDeletedTasks.Entry], gone: Set<UUID>) throws {
        guard !entries.isEmpty else { return }
        let back = Date(), groups = try groups(), boards = try Flipboard.switchboards(in: context)
        var labels = try labels()
        let records = try entries.flatMap { entry in
            try entry.tasks.filter { gone.contains($0.id) }.map { record in
                var record = record
                record.updatedAt = back
                record.labelIDs = try labelIDs(of: record, entry, &labels)
                if let parent = record.parentID.flatMap({ TaskActions.task(withID: $0, in: context) }) {
                    record.projectID = parent.project?.id
                    return record
                }
                record.projectID = record.projectID.map { id in
                    guard !groups.contains(where: { $0.id == id }), let name = entry.group else { return id }
                    return groups.first { Self.isSameName($0.name, name) && isSeen($0.tasks) }?.id ?? id
                }
                record.switchboardID = record.switchboardID.map { id in
                    guard !boards.contains(where: { $0.id == id }), let name = entry.board else { return id }
                    return boards.first { Self.isSameName($0.name, name) && isSeen($0.switches) }?.id ?? id
                }
                return record
            }
        }
        let backup = Snapshot(deviceName: "", projects: [], labels: [], tasks: records, filters: [])
        try SnapshotBuilder.restore(backup, into: context, now: back)
    }

    /// The labels it had that are there, by their ids or their names. The one that hides it from Claude is made again when it is gone:
    /// a hidden sub-task that came back without it was seen (the review of round 42).
    private func labelIDs(of record: Snapshot.TaskRecord, _ entry: ClaudeDeletedTasks.Entry, _ labels: inout [TaskLabel]) throws -> [UUID] {
        var ids = record.labelIDs.filter { id in labels.contains { $0.id == id } }
        func has(_ name: String) -> Bool { labels.contains { ids.contains($0.id) && ClaudeAccessRule.isSameLabel($0.name, name) } }
        for name in entry.labels[record.id] ?? [] where !has(name) {
            let isTheRules = rule.goesBy(label: name)
            if let label = labels.first(where: { ClaudeAccessRule.isSameLabel($0.name, name) && (isTheRules || isSeen($0.tasks)) }) {
                ids.append(label.id)
            } else if rule.hides(label: name) {
                let label = try TaskActions.findOrCreateLabel(named: name, in: context)
                labels.append(label)
                ids.append(label.id)
            }
        }
        return ids
    }

    /// One that is back, and what it was in or had that is there no more.
    private func told(_ entry: ClaudeDeletedTasks.Entry, gone: Set<UUID>) throws -> ClaudeAnswer.Fields {
        guard let record = entry.tasks.first, let task = TaskActions.task(withID: record.id, in: context) else {
            throw ToolError("HITList couldn't bring it back.")
        }
        guard gone.contains(record.id) else {
            var row = result("restored", task)
            row["note"] = "It was here already, without all the sub-tasks that were deleted with it: they are back under it."
            return row
        }
        // What lets Claude see it may have gone with a label, or with the task it was under.
        if !isVisible(task), task.parent == nil, rule.mode == .onlyShared {
            task.labels = (task.labels ?? []) + [try TaskActions.findOrCreateLabel(named: rule.sharedLabel, in: context)]
            task.touch()
        }
        var notes: [String] = []
        if record.parentID != nil, task.parent == nil { notes.append("The task it was under is gone, so it is a task of its own.") }
        if record.projectID != nil, task.project == nil, task.parent == nil {
            notes.append("Its Group\(entry.group.map { " “\($0)”" } ?? "") is gone, so it is in the Inbox.")
        }
        if record.switchboardID != nil, task.switchboard == nil {
            notes.append("Its Switchboard\(entry.board.map { " “\($0)”" } ?? "") is gone, so it is on none.")
        }
        let has = Self.labelNames(task)
        let lost = (entry.labels[record.id] ?? []).filter { name in !has.contains { ClaudeAccessRule.isSameLabel($0, name) } }
        if !lost.isEmpty { notes.append("No longer a label: \(lost.map { "@" + $0 }.joined(separator: ", ")).") }
        var row = result("restored", task)
        if !notes.isEmpty { row["note"] = .string(notes.joined(separator: " ")) }
        return row
    }
}
