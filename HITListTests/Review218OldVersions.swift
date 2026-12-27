import Foundation
import SwiftData
import SwiftUI
import OSLog
import HITListCore
@testable import HITList

// Review 218: the importer and its record exactly as 0.9.21 (tag v0.9.21) and 0.9.23 (tag v0.9.23) shipped them, renamed,
// so a test can press Import and Undo "on that version" and hand the files it left to the code under review. Taken out
// of git by a script (comments left out); nothing here is the app's.

// MARK: - 0921

struct Ledger0921: Codable, Equatable {
    struct Place: Codable, Equatable {
        var run: UUID
        var id: UUID?
    }

    var tasks: [String: Place] = [:]
    var filters: [String: Place] = [:]
    var groups: [String: Place] = [:]
    var labels: [String: Place] = [:]

    init() {}

    private enum Keys: String, CodingKey { case tasks, filters, groups, labels }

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
    }

    var isEmpty: Bool { tasks.isEmpty && filters.isEmpty && groups.isEmpty && labels.isEmpty }

    nonisolated static var url: URL {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let name = ModelContainerFactory.isRunningInMemory ? "\(store), in memory" : store
        return URL.applicationSupportDirectory.appending(path: "Todoist ids (\(name)).json")
    }

    static func load(at url: URL) -> Ledger0921 {
        guard let data = try? Data(contentsOf: url) else { return Ledger0921() }
        return (try? JSONDecoder().decode(Ledger0921.self, from: data)) ?? Ledger0921()
    }

    func save(at url: URL) throws {
        guard !isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    mutating func forget(run: UUID, named: Set<UUID>, stillHere: Set<UUID>) {
        func keep(_ place: Place) -> Bool {
            guard place.run == run else { return true }
            guard let id = place.id else { return false }
            return !named.contains(id) || stillHere.contains(id)
        }
        tasks = tasks.filter { keep($0.value) }
        filters = filters.filter { keep($0.value) }
        groups = groups.filter { keep($0.value) }
        labels = labels.filter { keep($0.value) }
    }

    @MainActor
    func brought(in context: ModelContext) throws -> TodoistExisting.Brought {
        var taskIDs = Set<String>(), deletedTaskIDs = Set<String>()
        if !tasks.isEmpty {
            let here = Set(try context.fetch(FetchDescriptor<TaskItem>()).map(\.id))
            for (todoistID, place) in tasks {
                if place.id.map(here.contains) ?? true { taskIDs.insert(todoistID) } else { deletedTaskIDs.insert(todoistID) }
            }
        }
        var filterIDs = Set<String>(), deletedFilterIDs = Set<String>()
        if !filters.isEmpty {
            let here = Set(try context.fetch(FetchDescriptor<SavedFilter>()).map(\.id))
            for (todoistID, place) in filters {
                if place.id.map(here.contains) ?? true { filterIDs.insert(todoistID) } else { deletedFilterIDs.insert(todoistID) }
            }
        }
        var groupNames: [String: String] = [:]
        if !groups.isEmpty {
            let byID = Dictionary(try context.fetch(FetchDescriptor<Project>()).map { ($0.id, $0.name) }) { a, _ in a }
            for (todoistID, place) in groups { if let id = place.id, let name = byID[id] { groupNames[todoistID] = name } }
        }
        var labelNames: [String: String] = [:]
        if !labels.isEmpty {
            let byID = Dictionary(try context.fetch(FetchDescriptor<TaskLabel>()).map { ($0.id, $0.name) }) { a, _ in a }
            for (name, place) in labels { if let id = place.id, let now = byID[id] { labelNames[name] = now } }
        }
        return TodoistExisting.Brought(taskIDs: taskIDs, filterIDs: filterIDs, groups: groupNames, labels: labelNames,
                                       deletedTaskIDs: deletedTaskIDs, deletedFilterIDs: deletedFilterIDs)
    }
}

@MainActor
enum Importer0921 {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    struct Receipt: Codable, Equatable {
        var date: Date
        var taskIDs: [UUID]
        var checklistIDs: [UUID]
        var groupIDs: [UUID]
        var labelIDs: [UUID]
        var filterIDs: [UUID]? = nil
        var runID: UUID? = nil

        var madeFilterIDs: [UUID] { filterIDs ?? [] }

        var summary: String {
            var parts = [TodoistMapping.count(taskIDs.count, "task")]
            if !groupIDs.isEmpty { parts.append(TodoistMapping.count(groupIDs.count, "Group")) }
            if !labelIDs.isEmpty { parts.append(TodoistMapping.count(labelIDs.count, "label")) }
            if !madeFilterIDs.isEmpty { parts.append(TodoistMapping.count(madeFilterIDs.count, "filter")) }
            return parts.joined(separator: ", ")
        }
    }

    struct Undone: Equatable {
        var tasks = 0
        var groups = 0
        var labels = 0
        var kept = 0
        var tasksKept = 0
        var filters = 0
        var filtersKept = 0
    }

    struct Busy: Error, LocalizedError {
        var errorDescription: String? { "An import is already running." }
    }
    private static var isRunning = false

    struct Stopped: Error {
        var written: Int
        var underlying: Error
    }

    static let batchSize = 50

    nonisolated static var receiptURL: URL {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let name = ModelContainerFactory.isRunningInMemory ? "\(store), in memory" : store
        return URL.applicationSupportDirectory.appending(path: "Todoist import (\(name)).json")
    }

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

    static func loadReceipt(at url: URL) -> Receipt? { loadReceipts(at: url).last }

    static func existing(in context: ModelContext, ledgerURL: URL) throws -> TodoistExisting {
        let groups = try context.fetch(FetchDescriptor<Project>()).map(\.name)
        let labels = try context.fetch(FetchDescriptor<TaskLabel>()).map(\.name)
        let open = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted }))
            .map { TodoistExisting.OpenTask(title: $0.title, groupName: $0.project?.name) }
        let filters = try context.fetch(FetchDescriptor<SavedFilter>()).map { TodoistExisting.Filter(name: $0.name, query: $0.query) }
        let brought = try Ledger0921.load(at: ledgerURL).brought(in: context)
        return TodoistExisting(groupNames: groups, labelNames: labels, openTasks: open, filters: filters, brought: brought)
    }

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
        let ledgerBefore = Ledger0921.load(at: ledgerURL)
        var ledger = ledgerBefore

        var groups: [String: Project] = [:]
        var allGroups = try context.fetch(FetchDescriptor<Project>())
        for group in allGroups where groups[group.name.lowercased()] == nil { groups[group.name.lowercased()] = group }
        var labels: [String: TaskLabel] = [:]
        for label in try context.fetch(FetchDescriptor<TaskLabel>()) where labels[label.name.lowercased()] == nil {
            labels[label.name.lowercased()] = label
        }

        func group(named name: String, colorHex: String? = nil) -> Project {
            if let found = groups[name.lowercased()] { return found }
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
                made = try Flipboard.label(in: context)
            } else {
                if let hex = plan.labelColors[name.lowercased()] { made = TaskLabel(name: name, colorHex: hex) } else { made = TaskLabel(name: name) }
                context.insert(made)
                receipt.labelIDs.append(made.id)
            }
            labels[name.lowercased()] = made
            if let todoistName = plan.labelTodoistNames[name.lowercased()], ledger.labels[todoistName.lowercased()]?.id != made.id {
                ledger.labels[todoistName.lowercased()] = .init(run: runID, id: made.id)
            }
            return made
        }

        var made = 0
        var written = 0
        var saved: Receipt?
        func commit() throws {
            try saveReceipts(earlier + [receipt], at: receiptURL)
            try save(context)
            written = made
            saved = receipt
            if ledger != ledgerBefore { try ledger.save(at: ledgerURL) }
        }
        do {
            if plan.account != nil {
                for line in plan.projects {
                    guard let todoistID = line.todoistID else { continue }
                    let destination: Project
                    switch line.destination {
                    case .inbox, .deletedHere: continue
                    case .newGroup(let name), .existingGroup(let name), .joins(let name):
                        destination = group(named: name, colorHex: line.colorHex)
                    }
                    if ledger.groups[todoistID]?.id != destination.id { ledger.groups[todoistID] = .init(run: runID, id: destination.id) }
                }
                for name in plan.labelsToMake { _ = try label(named: name) }
            }
            for (index, planned) in plan.tasks.enumerated() {
                let task = TaskItem(title: TaskLimits.clampedTitle(planned.title), notes: TaskLimits.clampedNotes(planned.notes), priority: planned.priority.rawValue,
                                    dueDate: planned.due, hasDueTime: planned.hasDueTime,
                                    project: planned.groupName.map { group(named: $0) }, labels: try planned.labels.map(label(named:)),
                                    recurrence: planned.recurrence)
                if let deadline = planned.deadline { task.deadline = Calendar.current.startOfDay(for: deadline) }
                if planned.hasDueTime, let offset = planned.reminderOffsetMinutes { task.reminderOffsetMinutes = max(0, offset) }
                task.reminderDate = planned.reminderDate
                if let place = planned.locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty {
                    task.locationName = place
                }
                task.createdAt = now.addingTimeInterval(Double(index) / 1000)
                task.updatedAt = task.createdAt
                context.insert(task)
                receipt.taskIDs.append(task.id)
                if let todoistID = planned.todoistID { ledger.tasks[todoistID] = .init(run: runID, id: task.id) }
                var lineIDs: [UUID] = []
                for (order, line) in planned.checklist.enumerated() {
                    let subtask = TaskItem(title: TaskLimits.clampedTitle(TaskLimits.singleLine(line)), project: task.project)
                    subtask.sortOrder = order
                    context.insert(subtask)
                    subtask.parent = task
                    receipt.checklistIDs.append(subtask.id)
                    lineIDs.append(subtask.id)
                }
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
            if !plan.filters.isEmpty {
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
            let pending = context.insertedModelsArray
            for model in pending { context.delete(model) }
            try? context.save()
            try? saveReceipts(earlier + (saved.map { [$0] } ?? []), at: receiptURL)
            log.error("Todoist import stopped after \(written) tasks: \(error.localizedDescription, privacy: .public)")
            throw Stopped(written: written, underlying: error)
        }
        progress(made)
        log.notice("Todoist import: \(receipt.summary, privacy: .public)")
        return receipt
    }

    static func tasksUndoWouldRemove(_ receipt: Receipt, in context: ModelContext) throws -> Int {
        let lineIDs = Set(receipt.checklistIDs)
        let ids = Set(receipt.taskIDs)
        return try context.fetch(FetchDescriptor<TaskItem>()).filter { task in
            ids.contains(task.id) && !(task.subtasks ?? []).contains { !lineIDs.contains($0.id) }
        }.count
    }

    @discardableResult
    static func undo(_ receipt: Receipt, in context: ModelContext, receiptURL: URL, ledgerURL: URL) throws -> Undone {
        guard !isRunning else { throw Busy() }
        var undone = Undone()
        let lineIDs = Set(receipt.checklistIDs)
        let taskIDs = Set(receipt.taskIDs).union(lineIDs)
        let tasks = try context.fetch(FetchDescriptor<TaskItem>()).filter { taskIDs.contains($0.id) }
        var stillHere = Set<UUID>()
        for task in tasks where task.parent == nil || !taskIDs.contains(task.parent!.id) {
            let hisLines = (task.subtasks ?? []).filter { !lineIDs.contains($0.id) }
            if !hisLines.isEmpty, receipt.taskIDs.contains(task.id) {
                undone.tasksKept += 1
                stillHere.insert(task.id)
                for line in task.subtasks ?? [] { stillHere.insert(line.id) }
                continue
            }
            if receipt.taskIDs.contains(task.id) { undone.tasks += 1 }
            context.delete(task)
        }
        let filterIDs = Set(receipt.madeFilterIDs)
        if !filterIDs.isEmpty {
            for filter in try context.fetch(FetchDescriptor<SavedFilter>()) where filterIDs.contains(filter.id) {
                if filter.updatedAt.timeIntervalSince(filter.createdAt) > 1 {
                    undone.filtersKept += 1
                    stillHere.insert(filter.id)
                } else {
                    context.delete(filter)
                    undone.filters += 1
                }
            }
        }
        try context.save()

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
            let named = Set(receipt.taskIDs + receipt.checklistIDs + receipt.groupIDs + receipt.labelIDs + receipt.madeFilterIDs)
            let before = Ledger0921.load(at: ledgerURL)
            var ledger = before
            ledger.forget(run: run, named: named, stillHere: stillHere)
            if ledger != before { try ledger.save(at: ledgerURL) }
        }
        var receipts = loadReceipts(at: receiptURL)
        if let index = receipts.lastIndex(of: receipt) { receipts.remove(at: index) }
        try saveReceipts(receipts, at: receiptURL)
        log.notice("Todoist import undone: \(undone.tasks) tasks (\(undone.tasksKept) kept), \(undone.groups) Groups, \(undone.labels) labels, \(undone.filters) filters")
        return undone
    }
}

// MARK: - 0923

struct Ledger0923: Codable, Equatable {
    struct Place: Codable, Equatable {
        var run: UUID
        var id: UUID?
    }

    var tasks: [String: Place] = [:]
    var filters: [String: Place] = [:]
    var groups: [String: Place] = [:]
    var labels: [String: Place] = [:]
    var completions: [String: Place] = [:]
    var recordsMatches = false
    var matchesUnrecordedBefore: Date?
    var undoneTasks: Set<String> = []

    init() {}

    private enum Keys: String, CodingKey {
        case tasks, filters, groups, labels, completions, recordsMatches, matchesUnrecordedBefore, undoneTasks
    }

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
        if !completions.isEmpty { try c.encode(completions, forKey: .completions) }
        if recordsMatches { try c.encode(true, forKey: .recordsMatches) }
        if let matchesUnrecordedBefore { try c.encode(matchesUnrecordedBefore, forKey: .matchesUnrecordedBefore) }
        if !undoneTasks.isEmpty { try c.encode(undoneTasks.sorted(), forKey: .undoneTasks) }
    }

    var isEmpty: Bool { tasks.isEmpty && filters.isEmpty && groups.isEmpty && labels.isEmpty && completions.isEmpty }

    @MainActor
    func unrecordedMatchesBefore(in context: ModelContext, receipts: [Importer0923.Receipt]) throws -> Date? {
        guard !isEmpty, !recordsMatches else { return nil }
        if let matchesUnrecordedBefore { return matchesUnrecordedBefore }
        let runs = Set([tasks, filters, groups, labels, completions].flatMap(\.values).map(\.run))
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

    nonisolated static var url: URL {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let name = ModelContainerFactory.isRunningInMemory ? "\(store), in memory" : store
        return URL.applicationSupportDirectory.appending(path: "Todoist ids (\(name)).json")
    }

    static func load(at url: URL) -> Ledger0923 {
        guard let data = try? Data(contentsOf: url) else { return Ledger0923() }
        return (try? JSONDecoder().decode(Ledger0923.self, from: data)) ?? Ledger0923()
    }

    func save(at url: URL) throws {
        guard !isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    mutating func forget(run: UUID, named: Set<UUID>, stillHere: Set<UUID>) {
        func keep(_ place: Place) -> Bool {
            guard place.run == run else { return true }
            guard let id = place.id else { return false }
            return !named.contains(id) || stillHere.contains(id)
        }
        undoneTasks.formUnion(tasks.filter { !keep($0.value) }.keys)
        tasks = tasks.filter { keep($0.value) }
        filters = filters.filter { keep($0.value) }
        groups = groups.filter { keep($0.value) }
        labels = labels.filter { keep($0.value) }
        completions = completions.filter { keep($0.value) }
        if isEmpty {
            recordsMatches = false
            matchesUnrecordedBefore = nil
            undoneTasks = []
        }
    }

    @MainActor
    func brought(in context: ModelContext, receipts: [Importer0923.Receipt] = []) throws -> TodoistExisting.Brought {
        var taskIDs = Set<String>(), deletedTaskIDs = Set<String>()
        var completionKeys = Set<String>(), deletedCompletionKeys = Set<String>()
        if !tasks.isEmpty || !completions.isEmpty {
            let here = Set(try context.fetch(FetchDescriptor<TaskItem>()).map(\.id))
            for (todoistID, place) in tasks {
                if place.id.map(here.contains) ?? true { taskIDs.insert(todoistID) } else { deletedTaskIDs.insert(todoistID) }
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
        return TodoistExisting.Brought(taskIDs: taskIDs, filterIDs: filterIDs, groups: groupNames, labels: labelNames,
                                       deletedTaskIDs: deletedTaskIDs, deletedFilterIDs: deletedFilterIDs,
                                       completionKeys: completionKeys, deletedCompletionKeys: deletedCompletionKeys,
                                       deletedGroups: deletedGroups, deletedLabels: deletedLabels,
                                       matchesUnrecordedBefore: try unrecordedMatchesBefore(in: context, receipts: receipts), undoneTaskIDs: undoneTasks)
    }
}

@MainActor
enum Importer0923 {
    private static let log = Logger(subsystem: "com.trammells.hitlist", category: "storage")

    struct Receipt: Codable, Equatable {
        var date: Date
        var taskIDs: [UUID]
        var checklistIDs: [UUID]
        var groupIDs: [UUID]
        var labelIDs: [UUID]
        var filterIDs: [UUID]? = nil
        var runID: UUID? = nil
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
        var completed = 0
        var groups = 0
        var labels = 0
        var kept = 0
        var tasksKept = 0
        var filters = 0
        var filtersKept = 0
    }

    struct Busy: Error, LocalizedError {
        var errorDescription: String? { "An import is already running." }
    }
    private static var isRunning = false

    struct Stopped: Error {
        var written: Int
        var underlying: Error
    }

    static let batchSize = 50
    static let completedBatchSize = 50

    nonisolated static var receiptURL: URL {
        let store = ModelContainerFactory.storeName.replacingOccurrences(of: ".store", with: "")
        let name = ModelContainerFactory.isRunningInMemory ? "\(store), in memory" : store
        return URL.applicationSupportDirectory.appending(path: "Todoist import (\(name)).json")
    }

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

    static func loadReceipt(at url: URL) -> Receipt? { loadReceipts(at: url).last }

    static func existing(in context: ModelContext, ledgerURL: URL, completed: Bool = false,
                         receiptURL: URL? = nil) throws -> TodoistExisting {
        let groups = try context.fetch(FetchDescriptor<Project>()).map(\.name)
        let labels = try context.fetch(FetchDescriptor<TaskLabel>()).map(\.name)
        let open = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted }))
            .map { TodoistExisting.OpenTask(title: $0.title, groupName: $0.project?.name, id: $0.id.uuidString) }
        let filters = try context.fetch(FetchDescriptor<SavedFilter>()).map { TodoistExisting.Filter(name: $0.name, query: $0.query) }
        let ledger = Ledger0923.load(at: ledgerURL)
        let brought = try ledger.brought(in: context, receipts: receiptURL.map(loadReceipts(at:)) ?? [])
        var existing = TodoistExisting(groupNames: groups, labelNames: labels, openTasks: open, filters: filters, brought: brought)
        if completed {
            let recorded = Set(ledger.completions.values.compactMap(\.id))
            var done = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted })
            done.propertiesToFetch = [\.id, \.title, \.completedAt]
            for task in try context.fetch(done) where !recorded.contains(task.id) {
                guard let at = task.completedAt else { continue }
                let key = TodoistExisting.CompletedTask(title: task.title, completedAt: at)
                if !existing.completedTasks.insert(key).inserted { existing.completedTaskCounts[key, default: 1] += 1 }
            }
        }
        return existing
    }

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
        let ledgerBefore = Ledger0923.load(at: ledgerURL)
        var ledger = ledgerBefore
        if plan.account != nil {
            if ledgerBefore.isEmpty {
                ledger.recordsMatches = true
            } else if !ledger.recordsMatches, ledger.matchesUnrecordedBefore == nil {
                ledger.matchesUnrecordedBefore = ((try? ledgerBefore.unrecordedMatchesBefore(in: context, receipts: earlier)) ?? nil) ?? .distantFuture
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
                made = try Flipboard.label(in: context)
            } else {
                if let hex = plan.labelColors[name.lowercased()] { made = TaskLabel(name: name, colorHex: hex) } else { made = TaskLabel(name: name) }
                context.insert(made)
                receipt.labelIDs.append(made.id)
            }
            labels[name.lowercased()] = made
            if let todoistName = plan.labelTodoistNames[name.lowercased()], ledger.labels[todoistName.lowercased()]?.id != made.id {
                ledger.labels[todoistName.lowercased()] = .init(run: runID, id: made.id)
            }
            return made
        }

        var made = 0
        var written = 0
        var saved: Receipt?
        func commit() throws {
            try saveReceipts(earlier + [receipt], at: receiptURL)
            try save(context)
            written = made
            saved = receipt
            if ledger != ledgerBefore { try ledger.save(at: ledgerURL) }
        }
        for (todoistID, mine) in plan.titleMatches.sorted(by: { $0.key < $1.key }) where ledger.tasks[todoistID] == nil {
            if let id = UUID(uuidString: mine) { ledger.tasks[todoistID] = .init(run: runID, id: id) }
        }
        do {
            if plan.account != nil {
                for line in plan.projects {
                    guard let todoistID = line.todoistID else { continue }
                    let destination: Project
                    switch line.destination {
                    case .inbox, .deletedHere: continue
                    case .newGroup(let name), .existingGroup(let name), .joins(let name):
                        destination = group(named: name, colorHex: line.colorHex)
                    }
                    if ledger.groups[todoistID]?.id != destination.id { ledger.groups[todoistID] = .init(run: runID, id: destination.id) }
                }
                for name in plan.labelsToMake { _ = try label(named: name) }
            }
            for (index, planned) in plan.tasks.enumerated() {
                let task = TaskItem(title: TaskLimits.clampedTitle(planned.title), notes: TaskLimits.clampedNotes(planned.notes), priority: planned.priority.rawValue,
                                    dueDate: planned.due, hasDueTime: planned.hasDueTime,
                                    project: planned.groupName.map { group(named: $0) }, labels: try planned.labels.map(label(named:)),
                                    recurrence: planned.recurrence)
                if let deadline = planned.deadline { task.deadline = Calendar.current.startOfDay(for: deadline) }
                if planned.hasDueTime, let offset = planned.reminderOffsetMinutes { task.reminderOffsetMinutes = max(0, offset) }
                task.reminderDate = planned.reminderDate
                if let place = planned.locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty {
                    task.locationName = place
                }
                task.createdAt = now.addingTimeInterval(Double(index) / 1000)
                task.updatedAt = task.createdAt
                context.insert(task)
                receipt.taskIDs.append(task.id)
                if let todoistID = planned.todoistID { ledger.tasks[todoistID] = .init(run: runID, id: task.id) }
                var lineIDs: [UUID] = []
                for (order, line) in planned.checklist.enumerated() {
                    let subtask = TaskItem(title: TaskLimits.clampedTitle(TaskLimits.singleLine(line)), project: task.project)
                    subtask.sortOrder = order
                    context.insert(subtask)
                    subtask.parent = task
                    receipt.checklistIDs.append(subtask.id)
                    lineIDs.append(subtask.id)
                }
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
                    task.createdAt = planned.addedAt ?? now.addingTimeInterval(Double(plan.tasks.count + index) / 1000)
                    task.updatedAt = now
                    context.insert(task)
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
            let pending = context.insertedModelsArray
            for model in pending { context.delete(model) }
            try? context.save()
            try? saveReceipts(earlier + (saved.map { [$0] } ?? []), at: receiptURL)
            log.error("Todoist import stopped after \(written) tasks: \(error.localizedDescription, privacy: .public)")
            throw Stopped(written: written, underlying: error)
        }
        progress(made)
        log.notice("Todoist import: \(receipt.summary, privacy: .public)")
        return receipt
    }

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

    static func tasksUndoWouldRemove(_ receipt: Receipt, in context: ModelContext) throws -> Int {
        let lineIDs = Set(receipt.checklistIDs)
        let ids = Set(receipt.taskIDs).union(receipt.madeCompletedIDs)
        return try context.fetch(FetchDescriptor<TaskItem>()).filter { task in
            ids.contains(task.id) && !(task.subtasks ?? []).contains { !lineIDs.contains($0.id) }
        }.count
    }

    @discardableResult
    static func undo(_ receipt: Receipt, in context: ModelContext, receiptURL: URL, ledgerURL: URL) throws -> Undone {
        guard !isRunning else { throw Busy() }
        var undone = Undone()
        let lineIDs = Set(receipt.checklistIDs)
        let madeIDs = Set(receipt.taskIDs)
        let completedIDs = Set(receipt.madeCompletedIDs)
        let taskIDs = madeIDs.union(lineIDs).union(completedIDs)
        let tasks = try context.fetch(FetchDescriptor<TaskItem>()).filter { taskIDs.contains($0.id) }
        var stillHere = Set<UUID>()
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
        let filterIDs = Set(receipt.madeFilterIDs)
        if !filterIDs.isEmpty {
            for filter in try context.fetch(FetchDescriptor<SavedFilter>()) where filterIDs.contains(filter.id) {
                if filter.updatedAt.timeIntervalSince(filter.createdAt) > 1 {
                    undone.filtersKept += 1
                    stillHere.insert(filter.id)
                } else {
                    context.delete(filter)
                    undone.filters += 1
                }
            }
        }
        try context.save()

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
            let named = Set(receipt.taskIDs + receipt.checklistIDs + receipt.groupIDs + receipt.labelIDs + receipt.madeFilterIDs
                            + receipt.madeCompletedIDs)
            let before = Ledger0923.load(at: ledgerURL)
            var ledger = before
            ledger.forget(run: run, named: named, stillHere: stillHere)
            if ledger != before { try ledger.save(at: ledgerURL) }
        }
        var receipts = loadReceipts(at: receiptURL)
        if let index = receipts.lastIndex(of: receipt) { receipts.remove(at: index) }
        try saveReceipts(receipts, at: receiptURL)
        log.notice("Todoist import undone: \(undone.tasks) tasks, \(undone.completed) completed (\(undone.tasksKept) kept), \(undone.groups) Groups, \(undone.labels) labels, \(undone.filters) filters")
        return undone
    }
}