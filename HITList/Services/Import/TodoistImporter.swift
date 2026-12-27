import Foundation
import SwiftData
import SwiftUI
import OSLog
import HITListCore

/// Brief 137: writes a `TodoistPlan` into the store, additively. It makes Groups, labels and tasks and never edits
/// or deletes what was there. A local backup is taken before the first record (on the real store; a Debug side store
/// has none to take), tasks are made the way `TaskActions.create` and `addSubtask` make them, in batches with one save
/// each, and the ids of what was made go in a receipt on this device (not synced) so "Undo last import" can remove
/// exactly those. The sync mirror is left alone: the saves are ordinary saves.
///
/// Brief 187: a plan from Todoist's API brings more through the same path: every project's Group (in Todoist's order,
/// with its colour), every personal label (with its colour), each task's reminders and place, and saved filters. The
/// receipt names the filters too, and the run (`runID`) whose Todoist ids the device remembers beside it
/// (`TodoistImportLedger`), so a second connection brings only what is new and Undo forgets that run's ids.
///
/// Round 2 (data review): every run keeps its own receipt, and Undo takes back the last one, then the one before
/// (A1); a receipt names each batch before the store saves it, so no failed write leaves saved tasks in no receipt
/// (C3); Undo keeps an imported task holding a checklist line of his (A2). Nothing here has a default that reaches the
/// app's own files: the caller names the receipt, the record of ids and the backup (B3).
@MainActor
enum TodoistImporter {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    struct Receipt: Codable, Equatable {
        var date: Date
        var taskIDs: [UUID]
        /// Checklist lines (sub-tasks), removed with their task.
        var checklistIDs: [UUID]
        var groupIDs: [UUID]
        var labelIDs: [UUID]
        /// Brief 187: saved filters the run made. Absent from receipts written by 0.9.11 to 0.9.20.
        var filterIDs: [UUID]? = nil
        /// Brief 187: the run, as the device's record of Todoist ids names it. Absent before 0.9.21.
        var runID: UUID? = nil
        /// Brief 188: completed tasks the run made from Todoist's completed listing (not in `taskIDs`). Absent from a
        /// receipt of a run that brought none, and from every receipt written before 0.9.22.
        var completedTaskIDs: [UUID]? = nil

        var madeFilterIDs: [UUID] { filterIDs ?? [] }
        var madeCompletedIDs: [UUID] { completedTaskIDs ?? [] }

        var summary: String {
            var parts: [String] = []
            let completed = madeCompletedIDs.count
            if !taskIDs.isEmpty || completed == 0 { parts.append(TodoistMapping.count(taskIDs.count, "task")) }
            if completed > 0 { parts.append("\(TodoistCompleted.number(completed)) completed \(completed == 1 ? "task" : "tasks")") }
            if !groupIDs.isEmpty { parts.append(TodoistMapping.count(groupIDs.count, "Group")) }
            if !labelIDs.isEmpty { parts.append(TodoistMapping.count(labelIDs.count, "label")) }
            if !madeFilterIDs.isEmpty { parts.append(TodoistMapping.count(madeFilterIDs.count, "filter")) }
            return parts.joined(separator: ", ")
        }
    }

    struct Undone: Equatable {
        var tasks = 0
        /// Brief 188: completed tasks the import made from Todoist's completed listing, removed.
        var completed = 0
        var groups = 0
        var labels = 0
        /// Groups and labels the import made that now hold something of the person's own, so they stay.
        var kept = 0
        /// Imported tasks that hold a checklist line the person added: they stay, with their lines (round 2, A2).
        var tasksKept = 0
        /// Brief 187: saved filters the import made, removed.
        var filters = 0
        /// Saved filters the import made and the person has edited since: they stay.
        var filtersKept = 0
    }

    /// `run` and `undo` refuse a call while an import runs (round 2, C4).
    struct Busy: Error, LocalizedError {
        var errorDescription: String? { "An import is already running." }
    }
    private static var isRunning = false

    /// An import that stopped part way: `written` tasks were saved (and are in the receipt, so Undo last import removes
    /// them); the batch being made when `underlying` was thrown was rolled back.
    struct Stopped: Error {
        var written: Int
        var underlying: Error
    }

    static let batchSize = 50
    /// Brief 188: completed tasks are saved in batches of their own size (measured at 5,000; see `run`). A stop part way
    /// still leaves Undo exact: each batch is named in the receipt before it is saved, as every batch is.
    static let completedBatchSize = 50

    /// The receipts of a store, one per run, oldest first, in the app's own Application Support (never the App Group, never
    /// iCloud): a Debug run on a side store keeps its own, and so does the in-memory fallback (data review F6).
    nonisolated static var receiptURL: URL {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let name = ModelContainerFactory.isRunningInMemory ? "\(store), in memory" : store
        return URL.applicationSupportDirectory.appending(path: "Todoist import (\(name)).json")
    }

    /// Every run's receipt, oldest first. A file written before round 2 holds one receipt: it reads as one run.
    static func loadReceipts(at url: URL) -> [Receipt] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let runs = try? JSONDecoder().decode([Receipt].self, from: data) { return runs }
        return (try? JSONDecoder().decode(Receipt.self, from: data)).map { [$0] } ?? []
    }

    static func saveReceipts(_ receipts: [Receipt], at url: URL) throws {
        guard !receipts.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(receipts).write(to: url, options: .atomic)
    }

    /// The last run's receipt: what "Undo last import" takes back.
    static func loadReceipt(at url: URL) -> Receipt? { loadReceipts(at: url).last }

    /// Brief 218: no import from Todoist's API is left here to undo (one from the files, which knows no Todoist ids, does not
    /// count). The receipts say so: a run writes its receipt before its first task is saved, and Undo takes it away last,
    /// with the file once none is left. A file that is there and cannot be read says nothing: then the answer is no, and
    /// the record holds as it did.
    static func everyRunUndone(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return true }
        let receipts = loadReceipts(at: url)
        return !receipts.isEmpty && !receipts.contains { $0.runID != nil }
    }

    /// What the plan needs to know of the store: Group and label names, every open task's title and Group, the saved
    /// filters, and what earlier connections to Todoist's API brought (the device's record).
    /// Brief 188: `completed` also reads every completed task's title and moment (rule 14), only when completed tasks
    /// are being planned.
    /// `receiptURL`: the store's receipts, where a record written by 0.9.21 finds its first run's moment (data review,
    /// second reading); without them it is found from the rows the record names.
    static func existing(in context: ModelContext, ledgerURL: URL, completed: Bool = false,
                         receiptURL: URL? = nil) throws -> TodoistExisting {
        let groups = try context.fetch(FetchDescriptor<Project>()).map(\.name)
        let labels = try context.fetch(FetchDescriptor<TaskLabel>()).map(\.name)
        let open = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted }))
            .map { TodoistExisting.OpenTask(title: $0.title, groupName: $0.project?.name, id: $0.id.uuidString) }
        let filters = try context.fetch(FetchDescriptor<SavedFilter>()).map { TodoistExisting.Filter(name: $0.name, query: $0.query) }
        var ledger = TodoistImportLedger.load(at: ledgerURL)
        // Brief 218: with every import undone, what the record still names is read as before a first import.
        let everyRunUndone = receiptURL.map(everyRunUndone(at:)) ?? false
        if everyRunUndone { ledger = try ledger.begunAgain(in: context) }
        var brought = try ledger.brought(in: context, receipts: receiptURL.map(loadReceipts(at:)) ?? [])
        brought.everyRunUndone = everyRunUndone
        var existing = TodoistExisting(groupNames: groups, labelNames: labels, openTasks: open, filters: filters, brought: brought)
        if completed {
            // Rule 14 stands in for a missing record only (data review 3): a completed task the record's completions
            // name is known by its keys, and is not offered to "same title, same second", where it could hide another
            // task of that title completed in the same bulk action that never came.
            let recorded = Set(ledger.completions.values.compactMap(\.id))
            var done = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted })
            done.propertiesToFetch = [\.id, \.title, \.completedAt]
            for task in try context.fetch(done) where !recorded.contains(task.id) {
                guard let at = task.completedAt else { continue }
                let key = TodoistExisting.CompletedTask(title: task.title, completedAt: at)
                // Each row stands in for one completion (data review, second reading, item 2).
                if !existing.completedTasks.insert(key).inserted { existing.completedTaskCounts[key, default: 1] += 1 }
            }
        }
        return existing
    }

    /// Writes the plan. `backup` runs before the first record is made (the app's is `TodoistImportBackup.take`); a throw
    /// stops the import with nothing written. `progress` is told how many tasks are made after each batch. A throw after
    /// that is a `Stopped` naming how many tasks were saved; `save` is the batch's save (tests make it fail).
    static func run(_ plan: TodoistPlan, in context: ModelContext, now: Date = .now,
                    backup: (ModelContext) throws -> Void,
                    receiptURL: URL,
                    ledgerURL: URL,
                    save: (ModelContext) throws -> Void = { try $0.save() },
                    progress: (Int) -> Void = { _ in }) async throws -> Receipt {
        guard !isRunning else { throw Busy() }
        isRunning = true
        defer { isRunning = false }
        try backup(context)
        let runID = UUID()
        var receipt = Receipt(date: now, taskIDs: [], checklistIDs: [], groupIDs: [], labelIDs: [], runID: runID)
        let earlier = loadReceipts(at: receiptURL)
        // Written only when this run adds to it: an import from the files never touches it.
        let ledgerBefore = TodoistImportLedger.load(at: ledgerURL)
        var ledger = ledgerBefore
        // Brief 218: as the plan read it (`existing`): with every import undone, this run begins the record again. It is
        // written with the first batch saved, so a run that stops before that leaves the file as it was.
        if plan.account != nil, everyRunUndone(at: receiptURL) { ledger = try ledgerBefore.begunAgain(in: context) }
        // Data review, second reading: a record this run begins writes down every title match, and says so; a record 0.9.21
        // began gets its first run's moment written down (found from its receipts and rows), so an Undo of that run's
        // receipt cannot lose it. Brief 218: a moment that cannot be found is not written down (0.9.23 wrote
        // `distantFuture`, which held everything back at every later import); it is looked for again the next time.
        if plan.account != nil {
            if ledger.isEmpty || ledger.matchesUnrecordedBefore == .distantFuture {
                ledger.recordsMatches = true
                ledger.matchesUnrecordedBefore = nil
            } else if !ledger.recordsMatches, ledger.matchesUnrecordedBefore == nil {
                let found = (try? ledgerBefore.unrecordedMatchesBefore(in: context, receipts: earlier)) ?? nil
                ledger.matchesUnrecordedBefore = found == .distantFuture ? nil : found
            }
        }

        var groups: [String: Project] = [:]
        var allGroups = try context.fetch(FetchDescriptor<Project>())
        for group in allGroups where groups[group.name.lowercased()] == nil { groups[group.name.lowercased()] = group }
        var labels: [String: TaskLabel] = [:]
        for label in try context.fetch(FetchDescriptor<TaskLabel>()) where labels[label.name.lowercased()] == nil {
            labels[label.name.lowercased()] = label
        }

        func group(named name: String, colorHex: String? = nil) -> Project {
            if let found = groups[name.lowercased()] { return found }
            // As `TaskActions.findOrCreateProject` makes one: at the end; the palette's next colour unless Todoist's is given.
            let color = colorHex ?? Color.palette[allGroups.count % Color.palette.count].hex
            let made = Project(name: name, colorHex: color, sortOrder: allGroups.count)
            context.insert(made)
            allGroups.append(made)
            groups[name.lowercased()] = made
            receipt.groupIDs.append(made.id)
            return made
        }
        func label(named name: String) throws -> TaskLabel {
            if let found = labels[name.lowercased()] { return found }
            let made: TaskLabel
            if name.caseInsensitiveCompare(FlipboardSwitch.labelName) == .orderedSame {
                // The Flipboard's own label, with its stable id: the app's, so Undo never takes it away.
                made = try Flipboard.label(in: context)
            } else {
                if let hex = plan.labelColors[name.lowercased()] { made = TaskLabel(name: name, colorHex: hex) } else { made = TaskLabel(name: name) }
                context.insert(made)
                receipt.labelIDs.append(made.id)
            }
            labels[name.lowercased()] = made
            // A label an earlier run made and still recorded keeps that run's mark (round 2, C2).
            if let todoistName = plan.labelTodoistNames[name.lowercased()], ledger.labels[todoistName.lowercased()]?.id != made.id {
                ledger.labels[todoistName.lowercased()] = .init(run: runID, id: made.id)
            }
            return made
        }

        var made = 0
        var written = 0
        /// The receipt as of the last batch the store saved.
        var saved: Receipt?
        // Each batch: the receipt names it first, then the store saves it (round 2, C3: a receipt that could not be
        // written stops the batch before anything of it is saved, and Undo ignores ids it does not find), then the
        // device's record of Todoist ids, which counts only what is saved. The batch being made when something throws
        // is rolled back (round 32, review 151 B5).
        func commit() throws {
            try saveReceipts(earlier + [receipt], at: receiptURL)
            try save(context)
            written = made
            saved = receipt
            if ledger != ledgerBefore { try ledger.save(at: ledgerURL) }
        }
        // Brief 188 (data review 1): a Todoist task matched to one of his by title and Group is recorded against his, so
        // that once he completes, renames, moves or deletes his own it never comes back open. Never over a place the
        // record already has; Undo of this run keeps it (his task is in no receipt).
        for (todoistID, mine) in plan.titleMatches.sorted(by: { $0.key < $1.key }) where ledger.tasks[todoistID] == nil {
            if let id = UUID(uuidString: mine) { ledger.tasks[todoistID] = .init(run: runID, id: id) }
        }
        do {
            if plan.account != nil {
                // Every project's Group in Todoist's order and colour, and every label, worn or not (brief 187).
                for line in plan.projects {
                    guard let todoistID = line.todoistID else { continue }
                    let destination: Project
                    switch line.destination {
                    // A Group deleted here since is not made again (brief 188, data review 2); its record stays.
                    case .inbox, .deletedHere: continue
                    case .newGroup(let name), .existingGroup(let name), .joins(let name):
                        destination = group(named: name, colorHex: line.colorHex)
                    }
                    // A Group an earlier run recorded keeps that run's mark, so undoing this run leaves it known (C2).
                    if ledger.groups[todoistID]?.id != destination.id { ledger.groups[todoistID] = .init(run: runID, id: destination.id) }
                }
                for name in plan.labelsToMake { _ = try label(named: name) }
            }
            for (index, planned) in plan.tasks.enumerated() {
                // As `TaskActions.create` makes a task (title clamped, deadline at its day's start), notes and checklist added.
                let task = TaskItem(title: TaskLimits.clampedTitle(planned.title), notes: TaskLimits.clampedNotes(planned.notes), priority: planned.priority.rawValue,
                                    dueDate: planned.due, hasDueTime: planned.hasDueTime,
                                    project: planned.groupName.map { group(named: $0) }, labels: try planned.labels.map(label(named:)),
                                    recurrence: planned.recurrence)
                if let deadline = planned.deadline { task.deadline = Calendar.current.startOfDay(for: deadline) }
                // Reminders as `TaskActions.create` keeps them: an offset only with a time; a moment of its own; a place.
                if planned.hasDueTime, let offset = planned.reminderOffsetMinutes { task.reminderOffsetMinutes = max(0, offset) }
                task.reminderDate = planned.reminderDate
                if let place = planned.locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty {
                    task.locationName = place
                }
                // The file's order, a millisecond apart, for lists that sort by when a task was made.
                task.createdAt = now.addingTimeInterval(Double(index) / 1000)
                task.updatedAt = task.createdAt
                context.insert(task)
                receipt.taskIDs.append(task.id)
                if let todoistID = planned.todoistID { ledger.tasks[todoistID] = .init(run: runID, id: task.id) }
                // As `TaskActions.addSubtask` makes a checklist line: the title on one line, the parent's Group, in order.
                var lineIDs: [UUID] = []
                for (order, line) in planned.checklist.enumerated() {
                    let subtask = TaskItem(title: TaskLimits.clampedTitle(TaskLimits.singleLine(line)), project: task.project)
                    subtask.sortOrder = order
                    context.insert(subtask)
                    subtask.parent = task
                    receipt.checklistIDs.append(subtask.id)
                    lineIDs.append(subtask.id)
                }
                // Each line's Todoist id names its line here when the two lists match, else the task the lines are in.
                let lineTodoistIDs = planned.checklistTodoistIDs
                for (n, todoistID) in lineTodoistIDs.enumerated() {
                    let here = lineTodoistIDs.count == lineIDs.count ? lineIDs[n] : task.id
                    ledger.tasks[todoistID] = .init(run: runID, id: here)
                }
                made += 1
                if made % batchSize == 0 {
                    try commit()
                    progress(made)
                    await Task.yield()
                }
            }
            // Brief 188: completed tasks, after the open ones (whose Groups and labels they may wear). Nothing is made
            // for them but themselves: a Group or label not found here is not made (rules 6, 7, 11), the record of open
            // tasks is not written (rule 12), and each is complete at Todoist's moment.
            if !plan.completed.isEmpty {
                receipt.completedTaskIDs = []
                var inBatch = 0
                for (index, planned) in plan.completed.enumerated() {
                    let task = TaskItem(title: TaskLimits.clampedTitle(planned.title), notes: TaskLimits.clampedNotes(planned.notes),
                                        priority: planned.priority.rawValue, dueDate: planned.due, hasDueTime: planned.hasDueTime,
                                        recurrence: nil)
                    if let deadline = planned.deadline { task.deadline = Calendar.current.startOfDay(for: deadline) }
                    task.isCompleted = true
                    task.completedAt = planned.completedAt ?? now
                    // When Todoist says it was added; else as the open tasks are, in order, a millisecond apart.
                    task.createdAt = planned.addedAt ?? now.addingTimeInterval(Double(plan.tasks.count + index) / 1000)
                    task.updatedAt = now
                    context.insert(task)
                    // Its Group and labels once it is in the store: given to a task not yet inserted, a Group holding
                    // hundreds of tasks made each insert about five times slower (measured, brief 188, item 20).
                    task.project = planned.groupName.flatMap { groups[$0.lowercased()] }
                    let worn = planned.labels.compactMap { labels[$0.lowercased()] }
                    if !worn.isEmpty { task.labels = worn }
                    receipt.completedTaskIDs?.append(task.id)
                    for key in planned.completionKeys { ledger.completions[key] = .init(run: runID, id: task.id) }
                    made += 1
                    inBatch += 1
                    if inBatch == completedBatchSize {
                        inBatch = 0
                        try commit()
                        progress(made)
                        await Task.yield()
                    }
                }
            }
            if !plan.filters.isEmpty {
                // Saved filters after the tasks, at the end of the list, in Todoist's order (brief 187, rule 10).
                var order = try context.fetch(FetchDescriptor<SavedFilter>()).count
                for planned in plan.filters {
                    let filter = SavedFilter(name: planned.name, query: planned.query, colorHex: planned.colorHex, sortOrder: order)
                    order += 1
                    context.insert(filter)
                    receipt.filterIDs = receipt.madeFilterIDs + [filter.id]
                    ledger.filters[planned.todoistID] = .init(run: runID, id: filter.id)
                }
            }
            try commit()
        } catch {
            // The unsaved batch is taken back by deleting its new rows. Not `rollback()`: it left them on the Group they
            // were put in, emptied, and the next save wrote them as blank tasks (seen in
            // `testAStoppedImportSaysWhatWasWrittenAndCanBeUndone`).
            let pending = context.insertedModelsArray
            for model in pending { context.delete(model) }
            try? context.save()
            // The receipt keeps only what was saved (it may name the batch just taken back).
            try? saveReceipts(earlier + (saved.map { [$0] } ?? []), at: receiptURL)
            log.error("Todoist import stopped after \(written) tasks: \(error.localizedDescription, privacy: .public)")
            throw Stopped(written: written, underlying: error)
        }
        progress(made)
        log.notice("Todoist import: \(receipt.summary, privacy: .public)")
        return receipt
    }

    /// Brief 218: what earlier imports from Todoist's API brought that is still open here, for the preview's line
    /// (`TodoistEarlierImport`): tasks a receipt here names and the record knows by the id that same import brought them
    /// with, open now. So no checklist line, no completed task that came as one, no task of his that matched by title; and
    /// not one the record lost, which this import could bring a second time. Of those, the ones whose Todoist task is not
    /// open in `account`; none is said to be gone when the account was not read whole. Nil when no import from the API is
    /// left here to undo.
    static func earlierImport(in context: ModelContext, account: TodoistAccount, receiptURL: URL, ledgerURL: URL,
                              now: Date) throws -> TodoistEarlierImport? {
        let receipts = loadReceipts(at: receiptURL)
        guard let first = receipts.firstIndex(where: { $0.runID != nil }) else { return nil }
        let fetched = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted }))
        let openHere = Set(fetched.filter { $0.parent == nil }.map(\.id))
        var made: [UUID: Set<UUID>] = [:]
        for receipt in receipts { if let run = receipt.runID { made[run] = openHere.intersection(receipt.taskIDs) } }
        let openThere = TodoistAccountMapping.openItemIDs(in: account)
        var runOf: [UUID: UUID] = [:]
        var stillOpenThere = Set<UUID>()
        for (todoistID, place) in TodoistImportLedger.load(at: ledgerURL).tasks {
            guard let id = place.id, made[place.run]?.contains(id) == true else { continue }
            runOf[id] = place.run
            if openThere?.contains(todoistID) ?? true { stillOpenThere.insert(id) }
        }
        let runs = Set(runOf.values)
        let day = runs.count == 1 ? receipts.first { $0.runID == runs.first }.map { dayWords($0.date, now: now) } : nil
        return TodoistEarlierImport(open: runOf.count, goneThere: runOf.count - stillOpenThere.count, day: day, undos: receipts.count - first)
    }

    /// "Dec 2", as this device writes a day; with its year when that is not this one ("Dec 2, 2026"). Its spaces do not
    /// break: on an iPhone 16 the line ended in "Dec" and the next began with the day.
    static func dayWords(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let words = date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? day : day.year())
        return words.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// Brief 188 (the supervisor's ruling on a review of 0.9.21's import): Undo stays offered for good, so its question
    /// says what of the run he has lived in since: its open tasks completed here since, and its tasks changed here since
    /// (`updatedAt` later than the import wrote it: the run's moment, a millisecond apart a task).
    static func changedSince(_ receipt: Receipt, in context: ModelContext) throws -> (completed: Int, changed: Int) {
        let open = Set(receipt.taskIDs), done = Set(receipt.madeCompletedIDs)
        let all = open.union(done)
        guard !all.isEmpty else { return (0, 0) }
        let written = receipt.date.addingTimeInterval(Double(all.count) / 1000 + 2)
        var completed = 0, changed = 0
        for task in try context.fetch(FetchDescriptor<TaskItem>()) where all.contains(task.id) {
            if open.contains(task.id), task.isCompleted { completed += 1 } else if task.updatedAt > written { changed += 1 }
        }
        return (completed, changed)
    }

    /// Round 3 (ruling 10): how many of the receipt's tasks Undo would remove now: the ones still here, less those that
    /// hold a checklist line the person added (they stay).
    static func tasksUndoWouldRemove(_ receipt: Receipt, in context: ModelContext) throws -> Int {
        let lineIDs = Set(receipt.checklistIDs)
        let ids = Set(receipt.taskIDs).union(receipt.madeCompletedIDs)
        return try context.fetch(FetchDescriptor<TaskItem>()).filter { task in
            ids.contains(task.id) && !(task.subtasks ?? []).contains { !lineIDs.contains($0.id) }
        }.count
    }

    /// Undo that could not write (brief 218). `removed` false: the store did not take the removal; it waits in the context and
    /// goes with whatever is saved next. True: the tasks are gone, and what is left (the emptied Groups, the record, the
    /// receipt) was not written; the receipt is still here, so Undo pressed again finishes it.
    struct UndoStopped: Error {
        var removed: Bool
        var underlying: Error
    }

    /// Removes exactly what the receipt names: its tasks (their checklists with them), except one that holds a checklist
    /// line the person added (it stays, with its lines); the saved filters it made that were not edited since; then the
    /// Groups and labels it made that hold nothing else now; and the Todoist ids that run remembered and Undo removed.
    /// The receipt goes from the list, and the run before it becomes the last. Ids it does not find are passed over. A write
    /// that fails is an `UndoStopped`.
    @discardableResult
    static func undo(_ receipt: Receipt, in context: ModelContext, receiptURL: URL, ledgerURL: URL) throws -> Undone {
        guard !isRunning else { throw Busy() }
        var undone = Undone()
        let lineIDs = Set(receipt.checklistIDs)
        let madeIDs = Set(receipt.taskIDs)
        // Brief 188: the completed tasks the run made go as its open ones do.
        let completedIDs = Set(receipt.madeCompletedIDs)
        let taskIDs = madeIDs.union(lineIDs).union(completedIDs)
        // Everything read before anything is deleted, so an error before the save means nothing was touched (brief 218).
        let tasks = try context.fetch(FetchDescriptor<TaskItem>()).filter { taskIDs.contains($0.id) }
        let filterIDs = Set(receipt.madeFilterIDs)
        let filters = filterIDs.isEmpty ? [] : try context.fetch(FetchDescriptor<SavedFilter>()).filter { filterIDs.contains($0.id) }
        var stillHere = Set<UUID>()
        // Top tasks first: their checklists go with them (cascade); a line moved elsewhere goes on its own. Row by row,
        // so the sync engine sees every deletion at `willSave` (round 2, C6).
        // Brief 188 (data review 4): plain deletes, as 0.9.21 made them. A Group or label let go of its tasks first saved
        // faster (0.7 s for 5,000 against about 3 s) but left the Group and label unregistered at `didSave`, so every
        // Undo's save told the sync engine "everything" where it had named its keys. The card says Undo is working.
        for task in tasks where task.parent == nil || !taskIDs.contains(task.parent!.id) {
            let hisLines = (task.subtasks ?? []).filter { !lineIDs.contains($0.id) }
            if !hisLines.isEmpty, madeIDs.contains(task.id) || completedIDs.contains(task.id) {
                undone.tasksKept += 1
                stillHere.insert(task.id)
                for line in task.subtasks ?? [] { stillHere.insert(line.id) }
                continue
            }
            if madeIDs.contains(task.id) { undone.tasks += 1 }
            if completedIDs.contains(task.id) { undone.completed += 1 }
            context.delete(task)
        }
        for filter in filters {
            // The editors and the sidebar's reorder touch a filter; one touched since the import is the person's now.
            if filter.updatedAt.timeIntervalSince(filter.createdAt) > 1 {
                undone.filtersKept += 1
                stillHere.insert(filter.id)
            } else {
                context.delete(filter)
                undone.filters += 1
            }
        }
        do { try context.save() } catch { throw UndoStopped(removed: false, underlying: error) }
        do { try finishUndo(receipt, &undone, stillHere: &stillHere, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL) } catch {
            throw UndoStopped(removed: true, underlying: error)
        }
        log.notice("Todoist import undone: \(undone.tasks) tasks, \(undone.completed) completed (\(undone.tasksKept) kept), \(undone.groups) Groups, \(undone.labels) labels, \(undone.filters) filters")
        return undone
    }

    /// The rest of Undo, once the tasks and filters are gone: the Groups and labels left empty, the record, the receipt.
    private static func finishUndo(_ receipt: Receipt, _ undone: inout Undone, stillHere: inout Set<UUID>, in context: ModelContext,
                                   receiptURL: URL, ledgerURL: URL) throws {
        let groupIDs = Set(receipt.groupIDs)
        for group in try context.fetch(FetchDescriptor<Project>()) where groupIDs.contains(group.id) {
            if (group.tasks ?? []).isEmpty { context.delete(group); undone.groups += 1 } else { undone.kept += 1; stillHere.insert(group.id) }
        }
        let labelIDs = Set(receipt.labelIDs)
        for label in try context.fetch(FetchDescriptor<TaskLabel>()) where labelIDs.contains(label.id) {
            if (label.tasks ?? []).isEmpty { context.delete(label); undone.labels += 1 } else { undone.kept += 1; stillHere.insert(label.id) }
        }
        try context.save()
        if let run = receipt.runID {
            // Only the ids this receipt names are forgotten (round 3, data review N1): a receipt read part way through
            // its run never forgets what the rest of the run brought.
            let named = Set(receipt.taskIDs + receipt.checklistIDs + receipt.groupIDs + receipt.labelIDs + receipt.madeFilterIDs
                            + receipt.madeCompletedIDs)
            let before = TodoistImportLedger.load(at: ledgerURL)
            var ledger = before
            ledger.forget(run: run, named: named, stillHere: stillHere)
            if ledger != before { try ledger.save(at: ledgerURL) }
        }
        var receipts = loadReceipts(at: receiptURL)
        if let index = receipts.lastIndex(of: receipt) { receipts.remove(at: index) }
        try saveReceipts(receipts, at: receiptURL)
    }
}
