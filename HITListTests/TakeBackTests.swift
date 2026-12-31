import XCTest
import SwiftData
import SQLite3
@testable import HITList

/// Round 43: what `ModelContext.takeBack()` leaves after a save that failed, in memory and in the file, for each kind of change.
/// On GitHub's macOS 26 a `rollback()` alone went on showing all ten until something else was fetched; on 27 it shows none.
@MainActor
final class TakeBackTests: XCTestCase {
    private var folder: URL!
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var file: URL { folder.appending(path: "HITList.store") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "TakeBack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        // Two Groups, a label, three tasks in the first, the second of them with a checklist, on a Switchboard.
        let home = Project(name: "Home"), work = Project(name: "Work", sortOrder: 1), errand = TaskLabel(name: "errand"), board = Switchboard(name: "Evening")
        for model in [home, work, errand, board] as [any PersistentModel] { context.insert(model) }
        for title in ["One", "Two", "Three"] { context.insert(TaskItem(title: title, project: home, labels: [errand])) }
        try context.save()
        let two = try task("Two")
        two.switchboard = board
        for (order, title) in ["a", "b"].enumerated() {
            let step = TaskItem(title: title, project: home)
            context.insert(step)
            (step.parent, step.sortOrder) = (two, order)
        }
        try context.save()
    }

    override func tearDown() async throws {
        container = nil
        try FileManager.default.removeItem(at: folder)
    }

    private func task(_ title: String) throws -> TaskItem { try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title })).first, title) }
    private func group(_ name: String) throws -> Project { try XCTUnwrap(context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.name == name })).first, name) }
    private func label(_ name: String) throws -> TaskLabel { try XCTUnwrap(context.fetch(FetchDescriptor<TaskLabel>(predicate: #Predicate { $0.name == name })).first, name) }

    /// Everything there is and how it hangs together, from both ends.
    private func told(_ context: ModelContext) throws -> [String] {
        let tasks = try context.fetch(FetchDescriptor<TaskItem>()).map { task -> String in
            let labels = (task.labels ?? []).map(\.name).sorted(), steps = (task.subtasks ?? []).map(\.title).sorted()
            return "\(task.title) p\(task.priority) \(task.isCompleted ? "done" : "open") in \(task.project?.name ?? "-") \(labels) \(steps) under \(task.parent?.title ?? "-") on \(task.switchboard?.name ?? "-")"
        }
        let groups = try context.fetch(FetchDescriptor<Project>()).map { "Group \($0.name) \(($0.tasks ?? []).map(\.title).sorted())" }
        let labels = try context.fetch(FetchDescriptor<TaskLabel>()).map { "@\($0.name) \(($0.tasks ?? []).map(\.title).sorted())" }
        let boards = try context.fetch(FetchDescriptor<Switchboard>()).map { "Switchboard \($0.name) \(($0.switches ?? []).map(\.title).sorted())" }
        let rest = try context.fetch(FetchDescriptor<SavedFilter>()).map { "Filter \($0.name)" } + context.fetch(FetchDescriptor<Profile>()).map { "Profile \($0.displayName)" }
        return tasks.sorted() + groups.sorted() + labels.sorted() + boards.sorted() + rest.sorted()
    }

    private func sql(_ words: [String]) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        for word in words { XCTAssertEqual(sqlite3_exec(db, word, nil, nil, nil), SQLITE_OK, word) }
    }

    /// The store's file refuses every write, as a full disk does: `change` is made, can't be saved and is taken back.
    private func check(_ what: String, line: UInt = #line, _ change: () throws -> Void) throws {
        let before = try told(context), tables = ["ZTASKITEM", "ZPROJECT", "ZTASKLABEL", "ZSAVEDFILTER", "ZPROFILE", "ZSWITCHBOARD"]
        let kinds = ["insert", "update", "delete"]
        try sql(tables.flatMap { table in kinds.map { "create trigger no_\($0)_\(table) before \($0) on \(table) begin select abs(-9223372036854775807 - 1); end;" } })
        try change()
        XCTAssertThrowsError(try context.save(), what, line: line)
        context.takeBack()
        XCTAssertTrue(context.insertedModelsArray.isEmpty && context.changedModelsArray.isEmpty && context.deletedModelsArray.isEmpty,
                      "\(what): nothing waits for the next save", line: line)
        XCTAssertEqual(try told(context), before, "\(what): as it was", line: line)
        try sql(tables.flatMap { table in kinds.map { "drop trigger no_\($0)_\(table);" } })
        // With room again: what is added next is saved, and nothing of what was taken back with it.
        let later = TaskItem(title: "Later", project: try group("Home"))
        context.insert(later)
        try context.save()
        context.delete(later)
        try context.save()
        XCTAssertEqual(try told(context), before, "\(what): after the next saves", line: line)
        func opened() throws -> [String] {
            // A context does not keep its container.
            let anew = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
            return try withExtendedLifetime(anew) { try told(anew.mainContext) }
        }
        XCTAssertEqual(try opened(), before, "\(what): opened anew", line: line)
        // The same once more, as Confirm does after "Couldn't save": now it is kept.
        try change()
        try context.save()
        let wanted = try told(context)
        XCTAssertNotEqual(wanted, before, "\(what): made again", line: line)
        XCTAssertEqual(try opened(), wanted, "\(what): made again and saved", line: line)
    }

    // MARK: New rows

    func testATask() throws { try check("a task") { context.insert(TaskItem(title: "No")) } }

    func testATaskInAGroupWithALabel() throws {
        try check("a task in a Group") { context.insert(TaskItem(title: "No", project: try group("Home"), labels: [try label("errand")])) }
    }

    func testATaskWithAGroupALabelAndAStepOfItsOwn() throws {
        try check("a task with a Group and a label new with it") {
            let new = Project(name: "New"), fresh = TaskLabel(name: "fresh"), no = TaskItem(title: "No", project: new, labels: [fresh]), step = TaskItem(title: "x", project: new)
            for model in [new, fresh, no, step] as [any PersistentModel] { context.insert(model) }
            step.parent = no
        }
    }

    func testSeveralTasksInGroupsNewAndOld() throws {
        try check("three tasks") {
            let new = Project(name: "New")
            context.insert(new)
            for (title, group) in [("Good", new), ("No", new), ("After", try group("Home"))] { context.insert(TaskItem(title: title, project: group)) }
        }
    }

    func testAProfileASwitchboardAndAFilter() throws {
        try check("a profile, a Switchboard and a filter") {
            let profile = Profile()
            profile.displayName = "Sam"
            for model in [profile, Switchboard(name: "Morning"), SavedFilter(name: "Now", query: "today")] as [any PersistentModel] { context.insert(model) }
        }
    }

    // MARK: Changes

    func testWhatATaskSays() throws {
        try check("a title, a priority and a completion") {
            let two = try task("Two")
            (two.title, two.priority, two.isCompleted, two.completedAt) = ("No", 1, true, Date())
        }
    }

    func testWhereATaskIs() throws {
        try check("a Group, a label and a Switchboard") {
            let two = try task("Two")
            (two.project, two.labels, two.switchboard) = (try group("Work"), [], nil)
        }
    }

    func testATaskMovedToAGroupNewWithIt() throws {
        try check("a task in a new Group with a new step") {
            let two = try task("Two"), new = Project(name: "New"), fresh = TaskLabel(name: "fresh"), step = TaskItem(title: "c")
            for model in [new, fresh, step] as [any PersistentModel] { context.insert(model) }
            (two.title, two.project, two.labels) = ("No", new, [fresh])
            (step.parent, step.project) = (two, new)
        }
    }

    /// The editor goes on with the task it has, and asks the store for nothing: what it holds is as it was at once.
    func testWhatIsHeldIsAsItWasAtOnce() throws {
        let two = try task("Two"), home = try group("Home"), step = try task("a")
        try sql(["create trigger no before update on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;"])
        (two.title, two.notes, two.priority, two.project, step.title) = ("No", "No", 1, try group("Work"), "No")
        XCTAssertThrowsError(try context.save())
        context.takeBack()
        XCTAssertEqual([two.title, two.notes, "\(two.priority)", two.project?.name ?? "-", step.title], ["Two", "", "4", "Home", "a"])
        XCTAssertTrue((home.tasks ?? []).contains { $0 === two })
        try sql(["drop trigger no;"])
        two.notes = "Yes"
        try context.save()
        let anew = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        XCTAssertEqual(try anew.mainContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == "Two" })).map(\.notes), ["Yes"])
    }

    // MARK: Deletions

    func testATaskDeletedWithItsSteps() throws { try check("a deletion") { context.delete(try task("Two")) } }

    func testAGroupDeleted() throws { try check("a Group's deletion") { context.delete(try group("Home")) } }

    func testAllOfItAtOnce() throws {
        try check("a task added, one changed and one deleted") {
            context.insert(TaskItem(title: "No", project: try group("Home")))
            let one = try task("One")
            (one.priority, one.project) = (1, try group("Work"))
            context.delete(try task("Two"))
        }
    }
}
