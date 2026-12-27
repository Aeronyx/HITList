import Foundation
import SwiftData
import HITListCore

/// Brief 187, rule 12: which Todoist ids this store has brought, so connecting again brings only what is new in Todoist
/// since, even where the person has renamed, moved or completed what came before. A file beside the receipt, per store,
/// in the app's own Application Support (never the App Group, never iCloud): a Debug run on a side store keeps its own.
/// Each id names the run that brought it (`Receipt.runID`) and what it became here (round 2, data review B2), so the
/// next connection counts as "already here" only what is still in the store, and Undo forgets only what it removed.
struct TodoistImportLedger: Codable, Equatable {
    /// What a Todoist id became here, and which run brought it.
    struct Place: Codable, Equatable {
        var run: UUID
        /// The task's, checklist line's, filter's, Group's or label's id here. Nil in a record written before round 2,
        /// which kept only the run: such an id counts as still here.
        var id: UUID?
    }

    /// Todoist item id (a task or a checklist line) → what it became.
    var tasks: [String: Place] = [:]
    /// Todoist filter id → the saved filter.
    var filters: [String: Place] = [:]
    /// Todoist project id → its Group.
    var groups: [String: Place] = [:]
    /// Todoist label name (lowercased) → its label.
    var labels: [String: Place] = [:]
    /// Brief 188, rule 12: a completion (`TodoistCompletedEntry.key`: a repeating task's id and moment, or the id of
    /// one that did not repeat) → the completed task it became. Apart from `tasks`, so an open task's id never hides its
    /// completions and a completion never takes an open task's place. Absent from a record written before 0.9.22.
    var completions: [String: Place] = [:]
    /// Brief 188 (data review, second reading): this record was begun by 0.9.22 or later, which writes down every Todoist
    /// task matched to one of his by title (`titleMatches`). A record without it was begun by 0.9.21, which did not.
    var recordsMatches = false
    /// On a record 0.9.21 began: the moment of its last 0.9.21 run, found once (`unrecordedMatchesBefore`) and written
    /// down by the next run, so an Undo of a receipt does not lose it. `distantFuture`: 0.9.23 wrote it for "not known".
    var matchesUnrecordedBefore: Date?
    /// Todoist item ids a run brought and Undo took back: known as brought, not as left at the first run, so they may
    /// come again (data review, second reading).
    var undoneTasks: Set<String> = []

    init() {}

    private enum Keys: String, CodingKey {
        case tasks, filters, groups, labels, completions, recordsMatches, matchesUnrecordedBefore, undoneTasks
    }

    /// A record from the first round kept a task's and a filter's run only (`[String: UUID]`): read as places with no id.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func places(_ key: Keys) throws -> [String: Place] {
            if let places = try? c.decodeIfPresent([String: Place].self, forKey: key) { return places }
            let runs = try c.decodeIfPresent([String: UUID].self, forKey: key) ?? [:]
            return runs.mapValues { Place(run: $0, id: nil) }
        }
        tasks = try places(.tasks)
        filters = try places(.filters)
        groups = try places(.groups)
        labels = try places(.labels)
        completions = try c.decodeIfPresent([String: Place].self, forKey: .completions) ?? [:]
        recordsMatches = (try? c.decodeIfPresent(Bool.self, forKey: .recordsMatches)) ?? false
        matchesUnrecordedBefore = try? c.decodeIfPresent(Date.self, forKey: .matchesUnrecordedBefore)
        undoneTasks = (try? c.decodeIfPresent(Set<String>.self, forKey: .undoneTasks)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(tasks, forKey: .tasks)
        try c.encode(filters, forKey: .filters)
        try c.encode(groups, forKey: .groups)
        try c.encode(labels, forKey: .labels)
        // Written only when there are some, so a record with none reads as 0.9.21 wrote it.
        if !completions.isEmpty { try c.encode(completions, forKey: .completions) }
        if recordsMatches { try c.encode(true, forKey: .recordsMatches) }
        if let matchesUnrecordedBefore { try c.encode(matchesUnrecordedBefore, forKey: .matchesUnrecordedBefore) }
        if !undoneTasks.isEmpty { try c.encode(undoneTasks.sorted(), forKey: .undoneTasks) }
    }

    /// No id is recorded (the marks above alone are no record: with nothing named, they go too).
    var isEmpty: Bool { tasks.isEmpty && filters.isEmpty && groups.isEmpty && labels.isEmpty && completions.isEmpty }

    /// Brief 188 (data review, second and third readings): before when this record may have matched tasks by title
    /// without writing it down. Nil for no record, and for one begun by 0.9.22 or later (`recordsMatches`). For one
    /// 0.9.21 began, the LATEST of its runs, since every 0.9.21 run matched by title and wrote nothing down (one made in
    /// Todoist between two 0.9.21 connections and matched at the second is not new; later only holds back more, the safe
    /// side): the moment written down, else the latest of each run's own moment, a run's being its receipt's date (when
    /// it began writing) or else the earliest of the tasks and filters it names that are still here (each made at its
    /// run's moment; not its Groups and labels, which may be his own and older). When no run's moment is known,
    /// `distantFuture` (the safe side: no open task the record does not name is brought).
    @MainActor
    func unrecordedMatchesBefore(in context: ModelContext, receipts: [TodoistImporter.Receipt]) throws -> Date? {
        guard !isEmpty, !recordsMatches else { return nil }
        // Brief 218: `distantFuture` written down is 0.9.23's word for "not known": when that import ran, no receipt and no
        // task or filter of an earlier one was here, so 0.9.21's had been undone. It held back everything new in Todoist for
        // good. With that import gone nothing is held back, as after any Undo of them all.
        if let matchesUnrecordedBefore { return matchesUnrecordedBefore == .distantFuture ? nil : matchesUnrecordedBefore }
        let runs = self.runs
        var began: [UUID: Date] = [:]
        for receipt in receipts {
            guard let run = receipt.runID, runs.contains(run) else { continue }
            began[run] = min(began[run] ?? receipt.date, receipt.date)
        }
        let unknown = [tasks, filters, completions].flatMap(\.values).filter { $0.id != nil && began[$0.run] == nil }
        if !unknown.isEmpty {
            let ids = Set(unknown.compactMap(\.id))
            var made: [UUID: Date] = [:]
            for task in try context.fetch(FetchDescriptor<TaskItem>()) where ids.contains(task.id) { made[task.id] = task.createdAt }
            for filter in try context.fetch(FetchDescriptor<SavedFilter>()) where ids.contains(filter.id) { made[filter.id] = filter.createdAt }
            var earliest: [UUID: Date] = [:]
            for place in unknown {
                guard let id = place.id, let at = made[id] else { continue }
                earliest[place.run] = min(earliest[place.run] ?? at, at)
            }
            began.merge(earliest) { receipt, _ in receipt }
        }
        return began.values.max() ?? .distantFuture
    }

    /// Per store; in the in-memory fallback a file of its own, so nothing there can touch the real store's record (data
    /// review F6; the model refuses to read or import there anyway).
    nonisolated static var url: URL {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let name = ModelContainerFactory.isRunningInMemory ? "\(store), in memory" : store
        return URL.applicationSupportDirectory.appending(path: "Todoist ids (\(name)).json")
    }

    static func load(at url: URL) -> TodoistImportLedger {
        guard let data = try? Data(contentsOf: url) else { return TodoistImportLedger() }
        return (try? JSONDecoder().decode(TodoistImportLedger.self, from: data)) ?? TodoistImportLedger()
    }

    func save(at url: URL) throws {
        guard !isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    /// Forgets what `run` brought and Undo removed: only the ids the receipt names (round 3: a receipt read part way never
    /// forgets the rest of its run); what it brought that is still here (a task holding a line of his, a Group or label
    /// holding something of his, a filter he edited) stays known, so it is not brought again. A place written before round
    /// 2 has no id: it goes with its run.
    mutating func forget(run: UUID, named: Set<UUID>, stillHere: Set<UUID>) {
        func keep(_ place: Place) -> Bool {
            // Brief 218: a row this receipt made and Undo removed is gone whichever run wrote its place: a later run matches
            // a task made again in Todoist to the old one here by its title, and kept, that place read as "deleted here
            // since", so the new task never came.
            if let id = place.id, named.contains(id), !stillHere.contains(id) { return false }
            return place.run != run || place.id != nil
        }
        undoneTasks.formUnion(tasks.filter { !keep($0.value) }.keys)
        tasks = tasks.filter { keep($0.value) }
        filters = filters.filter { keep($0.value) }
        groups = groups.filter { keep($0.value) }
        labels = labels.filter { keep($0.value) }
        completions = completions.filter { keep($0.value) }
        // A record emptied by Undo is no record: the next import is a first one again.
        if isEmpty {
            recordsMatches = false
            matchesUnrecordedBefore = nil
            undoneTasks = []
        }
    }

    /// The runs this record names.
    var runs: Set<UUID> { Set([tasks, filters, groups, labels, completions].flatMap(\.values).map(\.run)) }

    /// Brief 218: the record once every import from Todoist's API made here has been undone (`TodoistImporter.everyRunUndone`),
    /// as the next one reads it: a first import. What it names that is still here stays known: a task Undo kept because he
    /// had added to it, a task, Group or label of his own that matched one by name, a filter he edited; a task only while it
    /// is open (one ticked here never stands in for one open in Todoist). The rest goes: what is not here was taken back,
    /// not "deleted here since", and nothing is held back as "there at the last import" (0.9.21 wrote no title match down,
    /// and with its receipt gone nothing says when it ran). It is made each time it is read, never by Undo, so it holds for
    /// an Undo pressed on an earlier version too.
    @MainActor
    func begunAgain(in context: ModelContext) throws -> TodoistImportLedger {
        guard !isEmpty else { return TodoistImportLedger() }
        let tasksHere = Set(try context.fetch(FetchDescriptor<TaskItem>()).map(\.id))
        let openHere = Set(try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted })).map(\.id))
        let filtersHere = Set(try context.fetch(FetchDescriptor<SavedFilter>()).map(\.id))
        let groupsHere = Set(try context.fetch(FetchDescriptor<Project>()).map(\.id))
        let labelsHere = Set(try context.fetch(FetchDescriptor<TaskLabel>()).map(\.id))
        func still(_ places: [String: Place], _ here: Set<UUID>) -> [String: Place] {
            places.filter { $0.value.id.map(here.contains) ?? false }
        }
        var again = TodoistImportLedger()
        again.tasks = still(tasks, openHere)
        again.completions = still(completions, tasksHere)
        again.filters = still(filters, filtersHere)
        again.groups = still(groups, groupsHere)
        again.labels = still(labels, labelsHere)
        // From here on every title match is written down (`TodoistImporter.run`).
        again.recordsMatches = !again.isEmpty
        return again
    }

    /// With every import undone: the open tasks this record names that hold a checklist line. Undo takes an imported task
    /// unless the person had added to it.
    @MainActor
    func keptByUndo(in context: ModelContext) throws -> Set<String> {
        let named = Set(tasks.values.compactMap(\.id))
        guard !named.isEmpty else { return [] }
        let open = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted && $0.parent == nil }))
        return Set(open.filter { named.contains($0.id) && !($0.subtasks ?? []).isEmpty }.map(\.id.uuidString))
    }

    /// What the plan needs: the ids brought and still here, the ones deleted here since (counted apart, not brought
    /// again), and the names the Groups and labels have now, or that they were deleted here since.
    @MainActor
    func brought(in context: ModelContext, receipts: [TodoistImporter.Receipt] = []) throws -> TodoistExisting.Brought {
        var taskIDs = Set<String>(), deletedTaskIDs = Set<String>()
        var completionKeys = Set<String>(), deletedCompletionKeys = Set<String>()
        // Brief 218: which open task or line here each is tied to, its title, and which of them an import here made it from.
        var openRows: [String: String] = [:], titles: [String: String] = [:], madeFrom: [String: String] = [:], lineIDs = Set<String>()
        if !tasks.isEmpty || !completions.isEmpty {
            let rows = try context.fetch(FetchDescriptor<TaskItem>())
            let here = Set(rows.map(\.id))
            let named = Set(tasks.values.compactMap(\.id))
            var open: [UUID: Bool] = [:]
            for row in rows where !row.isCompleted && named.contains(row.id) {
                open[row.id] = row.parent != nil
                titles[row.id.uuidString] = row.title
            }
            // What an import here brought stands for itself still: a task he made a line of another, and a line whose sub-task
            // has a date in Todoist since.
            var madeBy: [UUID: UUID?] = [:]
            for receipt in receipts { for id in receipt.taskIDs + receipt.checklistIDs { madeBy[id] = receipt.runID } }
            for (todoistID, place) in tasks {
                if place.id.map(here.contains) ?? true { taskIDs.insert(todoistID) } else { deletedTaskIDs.insert(todoistID) }
                guard let id = place.id, let isLine = open[id] else { continue }
                openRows[todoistID] = id.uuidString
                if let run = madeBy[id] { if run == place.run { madeFrom[id.uuidString] = todoistID } } else if isLine { lineIDs.insert(todoistID) }
            }
            for (key, place) in completions {
                if place.id.map(here.contains) ?? true { completionKeys.insert(key) } else { deletedCompletionKeys.insert(key) }
            }
        }
        var filterIDs = Set<String>(), deletedFilterIDs = Set<String>()
        if !filters.isEmpty {
            let here = Set(try context.fetch(FetchDescriptor<SavedFilter>()).map(\.id))
            for (todoistID, place) in filters {
                if place.id.map(here.contains) ?? true { filterIDs.insert(todoistID) } else { deletedFilterIDs.insert(todoistID) }
            }
        }
        // Brief 188 (data review 2): a Group or label deleted here since is said, as a task is, so it is not made again
        // and nothing is filed into it. (Before, it was forgotten here, and its project or label made again by name.)
        var groupNames: [String: String] = [:], deletedGroups = Set<String>()
        if !groups.isEmpty {
            let byID = Dictionary(try context.fetch(FetchDescriptor<Project>()).map { ($0.id, $0.name) }) { a, _ in a }
            for (todoistID, place) in groups {
                guard let id = place.id else { continue }
                if let name = byID[id] { groupNames[todoistID] = name } else { deletedGroups.insert(todoistID) }
            }
        }
        var labelNames: [String: String] = [:], deletedLabels = Set<String>()
        if !labels.isEmpty {
            let byID = Dictionary(try context.fetch(FetchDescriptor<TaskLabel>()).map { ($0.id, $0.name) }) { a, _ in a }
            for (name, place) in labels {
                guard let id = place.id else { continue }
                if let now = byID[id] { labelNames[name] = now } else { deletedLabels.insert(name) }
            }
        }
        var brought = TodoistExisting.Brought(taskIDs: taskIDs, filterIDs: filterIDs, groups: groupNames, labels: labelNames,
                                              deletedTaskIDs: deletedTaskIDs, deletedFilterIDs: deletedFilterIDs,
                                              completionKeys: completionKeys, deletedCompletionKeys: deletedCompletionKeys,
                                              deletedGroups: deletedGroups, deletedLabels: deletedLabels,
                                              matchesUnrecordedBefore: try unrecordedMatchesBefore(in: context, receipts: receipts), undoneTaskIDs: undoneTasks)
        brought.rows = openRows
        brought.rowTitles = titles
        brought.madeFrom = madeFrom
        brought.lineIDs = lineIDs
        return brought
    }
}
