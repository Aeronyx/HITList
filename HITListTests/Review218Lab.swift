import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Review 218's bench: a store in memory and the two files beside it, over which Import and Undo are pressed on 0.9.21, on
/// 0.9.23 (`Review218OldVersions.swift`: their own code out of git) or on the code under review, straight through the
/// planner (no reader, no network), or through the card's model over the stubbed `URLProtocol` where its words matter.
@MainActor
final class Lab218 {
    enum Version: String { case v0921 = "0.9.21", v0923 = "0.9.23", current }

    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let folder: URL
    let receiptURL: URL, ledgerURL: URL
    let now: Date
    /// Every row an import made here, by its id: the Todoist id it stands for (a completion's key for a completed one).
    var cameFrom: [UUID: String] = [:]
    lazy var model = makeModel()

    init(now: Date = Date(), container: ModelContainer = ModelContainerFactory.preview()) throws {
        self.now = now
        self.container = container
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-r218-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        receiptURL = folder.appending(path: "receipts.json")
        ledgerURL = folder.appending(path: "ids.json")
    }

    func clean() { try? FileManager.default.removeItem(at: folder) }

    /// The card's own model, as the page makes it, with harmless closures.
    func makeModel(backup: @escaping (ModelContext) throws -> Void = { _ in }) -> TodoistImportModel {
        TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL,
                           reader: TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]), log: { _ in }),
                           backup: backup, reschedule: { _ in }, isInMemory: { false }, clock: { [now] in now })
    }

    // MARK: The store

    func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }
    func tasks() throws -> [TaskItem] { try fetch(TaskItem.self) }
    func top() throws -> [TaskItem] { try tasks().filter { $0.parent == nil }.sorted { ($0.title, $0.createdAt) < ($1.title, $1.createdAt) } }
    func open(_ title: String) throws -> [TaskItem] { try top().filter { $0.title == title && !$0.isCompleted } }
    func all(_ title: String) throws -> [TaskItem] { try tasks().filter { $0.title == title } }
    func task(_ title: String, file: StaticString = #filePath, line: UInt = #line) throws -> TaskItem {
        try XCTUnwrap(try tasks().first { $0.title == title }, "no task \(title)", file: file, line: line)
    }
    func group(_ name: String) throws -> Project? { try fetch(Project.self).first { $0.name == name } }
    @discardableResult
    func own(_ title: String, in group: Project? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, project: group)
        context.insert(task)
        try context.save()
        return task
    }
    @discardableResult
    func ownGroup(_ name: String) throws -> Project {
        let group = Project(name: name)
        context.insert(group)
        try context.save()
        return group
    }
    /// A row in words: everything a person sees of it.
    func words(_ t: TaskItem) -> String {
        [t.title, t.isCompleted ? "done" : "open", t.project?.name ?? "Inbox", t.dueDate.map { "\($0.timeIntervalSinceReferenceDate)" } ?? "-",
         t.recurrence ?? "-", "p\(t.priority)", t.labelList.map(\.name).joined(separator: ","), t.notes,
         t.parent?.id.uuidString ?? "-"].joined(separator: "|")
    }

    // MARK: Import and Undo, on a version

    func plan(_ account: TodoistAccount, on version: Version = .current, completed: TodoistCompletedListing? = nil, at moment: Date? = nil) throws -> TodoistPlan {
        let existing: TodoistExisting
        switch version {
        case .v0921: existing = try Importer0921.existing(in: context, ledgerURL: ledgerURL)
        case .v0923: existing = try Importer0923.existing(in: context, ledgerURL: ledgerURL, completed: completed != nil, receiptURL: receiptURL)
        case .current: existing = try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, completed: completed != nil, receiptURL: receiptURL)
        }
        // A released version plans as it did (`Review218OldPlanner.swift`): today's rules never tie several to one here.
        guard version == .current else { return Mapping0923.plan(account, existing: existing, now: moment ?? now, completed: completed) }
        return TodoistAccountMapping.plan(account, existing: existing, now: moment ?? now, completed: completed)
    }

    /// Import pressed on `version`: planned and written. Returns the plan.
    @discardableResult
    func bring(_ account: TodoistAccount, on version: Version = .current, completed: TodoistCompletedListing? = nil, at moment: Date? = nil,
               save: (ModelContext) throws -> Void = { try $0.save() }) async throws -> TodoistPlan {
        let plan = try plan(account, on: version, completed: completed, at: moment)
        guard plan.hasWork else { return plan }
        let taskIDs: [UUID], doneIDs: [UUID]
        switch version {
        case .v0921:
            let receipt = try await Importer0921.run(plan, in: context, now: moment ?? now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL, save: save)
            (taskIDs, doneIDs) = (receipt.taskIDs, [])
        case .v0923:
            let receipt = try await Importer0923.run(plan, in: context, now: moment ?? now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL, save: save)
            (taskIDs, doneIDs) = (receipt.taskIDs, receipt.madeCompletedIDs)
        case .current:
            let receipt = try await TodoistImporter.run(plan, in: context, now: moment ?? now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL, save: save)
            (taskIDs, doneIDs) = (receipt.taskIDs, receipt.madeCompletedIDs)
        }
        for (id, planned) in zip(taskIDs, plan.tasks) { cameFrom[id] = planned.todoistID }
        for (id, planned) in zip(doneIDs, plan.completed) { cameFrom[id] = planned.completionKeys.first }
        return plan
    }

    /// Undo last import pressed on `version`; false when no row offers it.
    @discardableResult
    func undo(on version: Version = .current) throws -> Bool {
        switch version {
        case .v0921:
            guard let receipt = Importer0921.loadReceipt(at: receiptURL) else { return false }
            try Importer0921.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        case .v0923:
            guard let receipt = Importer0923.loadReceipt(at: receiptURL) else { return false }
            try Importer0923.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        case .current:
            guard let receipt = TodoistImporter.loadReceipt(at: receiptURL) else { return false }
            try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        }
        return true
    }

    /// The two files as they are on disk now, to be put back: what a process that died here leaves behind.
    struct Files { var receipts: Data?, ledger: Data? }
    func files() -> Files { Files(receipts: try? Data(contentsOf: receiptURL), ledger: try? Data(contentsOf: ledgerURL)) }
    func putBack(_ files: Files) throws {
        for (data, url) in [(files.receipts, receiptURL), (files.ledger, ledgerURL)] {
            if let data { try data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// Import pressed and the process gone at the first batch: before the store saved it, or after that and before the
    /// record of ids was written. What a relaunch finds: the store as saved, and the two files as they were at that moment.
    enum Death { case beforeTheStoreSaved, beforeTheRecordWasWritten }
    struct Died: Error {}
    func bringAndDie(_ account: TodoistAccount, on version: Version = .current, _ death: Death, atBatch batch: Int = 1) async throws {
        var left: Files?
        var saves = 0
        do {
            _ = try await bring(account, on: version, save: { context in
                saves += 1
                if saves < batch { try context.save(); return }
                if death == .beforeTheRecordWasWritten { try context.save() }
                left = self.files()
                throw Died()
            })
            XCTFail("the import was to stop")
        } catch {}
        try putBack(try XCTUnwrap(left))
    }

    /// Undo pressed and the process gone after the tasks were removed and saved, before the record and the receipt were
    /// written (`TodoistImporter.undo` writes them last).
    func undoAndDieAfterTheRemoval() throws {
        let left = files()
        XCTAssertTrue(try undo())
        try putBack(left)
    }
}

/// A made-up account of a few tasks, built by hand.
enum Small218 {
    static func account(_ projects: [(id: String, name: String)] = [("home", "Home"), ("work", "Work")]) -> TodoistAccount {
        var a = TodoistAccount()
        a.user = .init(id: "me", inboxProjectID: "inbox")
        a.projects = [.init(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true)]
        for (n, p) in projects.enumerated() { a.projects.append(.init(id: p.id, name: p.name, color: "blue", childOrder: n + 1)) }
        return a
    }

    static func item(_ id: String, _ title: String, in project: String = "inbox", added: Date, order: Int = 0, parent: String? = nil,
                     due: String? = nil, labels: [String] = []) -> TodoistAccount.Item {
        var item = TodoistAccount.Item(id: id, projectID: project, content: title)
        item.addedAt = ISO8601DateFormatter().string(from: added)
        item.childOrder = order
        item.parentID = parent
        item.labels = labels
        if let due { item.due = .init(date: due) }
        return item
    }

    static func done(_ item: TodoistAccount.Item, at moment: Date) -> TodoistCompletedEntry {
        TodoistCompletedEntry(item: item, completedAtText: ISO8601DateFormatter().string(from: moment), completedAt: moment, addedAt: nil)
    }

    static func listing(_ entries: [TodoistCompletedEntry]) -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        for entry in entries { listing.add(entry) }
        return listing
    }
}
