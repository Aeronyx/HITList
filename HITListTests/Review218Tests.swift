import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Review 218: each test is a way a person loses something with the last import, or is told Todoist came over whole when it
/// did not. **Every one fails on 1eac9a27** and is the builder's to take over; none asks for a particular fix. They use the
/// builder's made-up account and roads (`TodoistLastImportTests.Road`, `MadeUpTodoist`): no network, no real store. Which of
/// them 0.9.23 had is in the review's report.
@MainActor
final class Review218Tests: XCTestCase {
    private typealias Road = TodoistLastImportTests.Road
    private let now = Date()
    private lazy var day0 = now.addingTimeInterval(-24 * 86_400)
    private lazy var old = day0.addingTimeInterval(-40 * 86_400)
    private lazy var first = MadeUpTodoist.dayZero(now: now, day0: day0)
    private lazy var last = MadeUpTodoist.later(now: now, day0: day0)
    private var folder: URL!

    override func setUp() async throws {
        StubTodoist.reset()
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-r218-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        StubTodoist.reset()
        try? FileManager.default.removeItem(at: folder)
    }

    private func road(_ name: String) -> Road { Road(name, folder: folder, now: now) }

    /// The account of the last day in an empty store.
    private func truth() async throws -> Road {
        let road = road("truth")
        try await road.connectAndImport(last)
        return road
    }

    private func undoAll(_ road: Road) async throws {
        while TodoistImporter.loadReceipt(at: road.receiptURL) != nil { try await road.undo() }
    }

    private func open(_ title: String, _ road: Road) throws -> [TaskItem] { try road.top().filter { $0.title == title && !$0.isCompleted } }

    /// Everything the preview says before Import is pressed, in one string.
    private func preview(_ road: Road) -> String {
        let plan = road.model.plan
        let above: [String?] = [road.model.earlierImport?.line, road.model.previewNote, plan?.secondDeviceWarning, plan?.skippedByTitleLine]
        var lines: [String] = above.compactMap { $0 }
        lines += plan?.accountNotes ?? []
        lines += plan?.completedNotes ?? []
        return lines.joined(separator: "\n")
    }

    /// The two files put back as they were before `work`: what is on disk when the process dies inside it after the store's
    /// save and before the record and the receipt are written (`TodoistImporter.undo` writes them last).
    private func dyingBeforeTheFilesAreWritten(_ road: Road, _ work: () async throws -> Void) async throws {
        let receipts = try Data(contentsOf: road.receiptURL), record = try? Data(contentsOf: road.ledgerURL)
        try await work()
        try receipts.write(to: road.receiptURL)
        if let record { try record.write(to: road.ledgerURL) }
        road.model = road.makeModel()
    }

    // MARK: Open in Todoist, ticked here: never brought after Undo

    /// George's own path. A task of his had the title and Group of one in Todoist; his import of completed tasks on 0.9.23
    /// wrote the match down; he ticked his own since. Every import undone, "a first import": Todoist's, still open there, is
    /// "already here" and does not come.
    func testATaskOpenInTodoistComesThoughHisOwnOfTheSameTitleIsTickedHere() async throws {
        let road = road("ticked-own")
        let work = Project(name: "Work")
        road.context.insert(work)
        let mine = TaskItem(title: "Call the bank", project: work)
        road.context.insert(mine)
        try road.context.save()
        try await road.firstImport(first, on: day0)
        try await road.connectAndImport(first, completed: true)
        TaskActions.toggleCompletion(mine, in: road.context, now: now.addingTimeInterval(-86_400))
        try await undoAll(road)
        try await road.connectAndImport(last)
        XCTAssertEqual(try open("Call the bank", road).count, 1, "open in Todoist, and open nowhere here; said: \(road.said.last ?? "-")")
    }

    /// The same for a task Undo kept because it holds a checklist line of his, and which he ticked here.
    func testATaskOpenInTodoistComesThoughTheOneUndoKeptIsTickedHere() async throws {
        let road = road("ticked-kept")
        try await road.firstImport(first, on: day0)
        let desk = try road.task("Build the desk")
        try TaskActions.addSubtask("Mine: find the screws", to: desk, in: road.context)
        TaskActions.toggleCompletion(desk, in: road.context, now: now.addingTimeInterval(-86_400))
        try await undoAll(road)
        try await road.connectAndImport(last)
        XCTAssertEqual(try open("Build the desk", road).count, 1, "open in Todoist, and open nowhere here; said: \(road.said.last ?? "-")")
    }

    // MARK: What Undo kept stays as it was on the first day, and no word says so

    /// One task renamed in Todoist since, one completed there; he had added a line to each here. Undo keeps both, the import
    /// leaves both as they were three weeks ago, and the preview that told him so of 386 tasks says nothing of these.
    func testThePreviewAfterUndoSaysWhichTasksStayAsTheyWere() async throws {
        let road = road("kept")
        try await road.firstImport(first, on: day0)
        for title in ["Fix the shelf", "Return the drill"] { try TaskActions.addSubtask("Mine: a line", to: try road.task(title), in: road.context) }
        try await undoAll(road)
        try await road.connect(last)
        XCTAssertTrue(preview(road).contains("stay as they are"), "before Import, nothing says two tasks are not brought up to date: \(preview(road))")
        await road.model.run(context: road.context)
        XCTAssertEqual(try open("Return the drill", road).count, 1, "(completed in Todoist, still open here)")
        XCTAssertEqual(try open("Fix the shelf in the hall", road).count, 0, "(its name there now)")
    }

    // MARK: The orange line is silent where most is missing

    /// The process dies inside Undo after the removal is saved (the builder read this and did not run it). The receipt is
    /// still here, the tasks are not: the record reads them as deleted by hand. Import then brings what is new only, 40 of
    /// Todoist's 44 are missing, and the Groups "deleted here since" are not made again. Undo pressed once more mends it.
    func testUndoCutShortAfterTheRemovalIsSaidAndNothingIsMissing() async throws {
        let truth = try await truth()
        let road = road("undo-cut-short")
        try await road.firstImport(first, on: day0)
        try await dyingBeforeTheFilesAreWritten(road) { try await road.undo() }
        XCTAssertEqual(try road.fetch(TaskItem.self).count, 0)
        try await road.connect(last)
        // The coordinator's ruling 5: the line says how many will not come and to press Undo last import; pressed as it says,
        // nothing is missing.
        let line = try XCTUnwrap(road.model.earlierImport?.line, "no orange line says what will not come, nor to press Undo last import again")
        // (41 that came then; and three 0.9.21 kept no word of, which its record holds back too.)
        XCTAssertEqual(road.model.earlierImport?.heldBack, 44)
        XCTAssertEqual([road.model.plan?.deletedHereCount, road.model.plan?.account?.alreadyThereThen], [41, 3])
        XCTAssertTrue(line.contains(" open in Todoist are not open here, and Import skips them") && line.contains("first press “Undo last import” above."), line)
        for _ in 0..<(road.model.earlierImport?.undos ?? 0) { try await road.undo() }
        XCTAssertNil(road.model.earlierImport?.line, "and then it is gone")
        await road.model.run(context: road.context)
        let missing = Set(try truth.top().map(\.title)).subtracting(try road.top().map(\.title))
        XCTAssertEqual(missing.count, 0, "missing after “\(road.model.message ?? "-")”")
    }

    /// The store cannot be saved (a full disk; here the process may not write past 4 KB, set once the backup is made). Undo's
    /// deletions wait in the app's own context and go with whatever he saves next (an import that cannot be saved takes its
    /// rows back). The coordinator's ruling 6: Undo says exactly that, and that a backup was saved first.
    func testUndoThatCannotSaveSaysItsTasksGoWithTheNextSave() async throws {
        let store = folder.appending(path: "HITList-r218.store")
        let container = ModelContainerFactory.open(schema: HITListSchema.schema, url: store, useCloudKit: false).container
        let road = Road("full-disk", folder: folder, now: now, container: container)
        try await road.firstImport(first, on: day0)
        let handler = signal(SIGXFSZ, SIG_IGN)
        var usual = rlimit()
        getrlimit(RLIMIT_FSIZE, &usual)
        defer { setrlimit(RLIMIT_FSIZE, &usual); signal(SIGXFSZ, handler) }
        road.model = road.makeModel(backup: { [usual] _ in
            var small = usual
            small.rlim_cur = 4_096
            setrlimit(RLIMIT_FSIZE, &small)
        })
        try await road.undo()
        setrlimit(RLIMIT_FSIZE, &usual)
        let said = road.model.message ?? "-"
        XCTAssertTrue(said.hasPrefix("Undo could not save: ") && said.hasSuffix(" The tasks go with the next change HITList saves. A backup was saved first."), said)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.parent == nil })), 44, "not yet")
        XCTAssertNotNil(road.model.receipt, "Undo is still offered")
        road.context.insert(TaskItem(title: "Mine: typed afterwards"))
        try road.context.save()
        let onDisk = try ModelContext(container).fetch(FetchDescriptor<TaskItem>()).filter { $0.parent == nil }
        XCTAssertEqual(onDisk.map(\.title), ["Mine: typed afterwards"], "they went with it, as it said: “\(said)”")
        // Pressed again, with room on the disk, Undo finishes: the row goes.
        road.model = road.makeModel()
        try await road.undo()
        XCTAssertNil(road.model.receipt)
    }

    /// The store is saved and the record is not (the same full disk a moment later): "Undo failed", and every task is gone.
    func testUndoWhoseRecordCannotBeWrittenDoesNotSayItFailed() async throws {
        let road = road("record-not-written")
        road.context.insert(Project(name: "Work"))
        try road.context.save()
        try await road.firstImport(first, on: day0)
        let path = folder.path
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
        road.model = road.makeModel(backup: { _ in try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path) })
        try await road.undo()
        let here = try road.top().count, said = road.model.message ?? "-"
        XCTAssertFalse(said.hasPrefix("Undo failed") && here == 0, "“\(said)”, with \(here) of 44 tasks left")
        // Ruling 6: it says the tasks are gone and to press Undo again, and that finishes it.
        XCTAssertTrue(said.hasPrefix("The import’s tasks are gone, but HITList could not note it: ") && said.hasSuffix(" Press Undo last import again."), said)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        road.model = road.makeModel()
        try await road.undo()
        XCTAssertNil(road.model.receipt)
    }

    /// The same silence for a friend who tidied up by hand: everything the import brought deleted here, Undo never pressed.
    func testTheOrangeLineSpeaksOfWhatWasDeletedHere() async throws {
        let road = road("tidied-by-hand")
        try await road.firstImport(first, on: day0, recordsMatches: true)
        for task in try road.top() { TaskActions.delete(task, in: road.context) }
        try await road.connect(last)
        XCTAssertEqual(road.model.plan?.deletedHereCount, 41, "open in Todoist and held back")
        XCTAssertNotNil(road.model.earlierImport?.line, "41 open tasks of Todoist's will not come, and nothing says what to press")
    }

    /// With nothing else new in the account the preview does not even open.
    func testNothingToImportIsNotSaidOfAnAccountWithOpenTasks() async throws {
        var account = MadeUpTodoist()
        account.projects = [MadeUpTodoist.project("inbox", "Inbox", "charcoal", 0), MadeUpTodoist.project("home", "Home", "green", 1)]
        for n in 0..<8 { account.add("t\(n)", "Task \(n)", in: "home", added: old) }
        let road = road("nothing")
        try await road.firstImport(account, on: day0, recordsMatches: true)
        for task in try road.top() { TaskActions.delete(task, in: road.context) }
        account.serve()
        StubTodoist.answer = Self.withoutCompletedInfo(StubTodoist.answer)
        try await road.connectAsServed()
        XCTAssertNotEqual(road.model.message, "Nothing to import: the Todoist account has no open tasks, labels or filters.", "it has eight")
        // And eight that could not be read are not none.
        let other = self.road("unreadable")
        var broken = account
        broken.items = (0..<8).map { ["id": "b\($0)", "project_id": "home"] }
        broken.serve()
        StubTodoist.answer = Self.withoutCompletedInfo(StubTodoist.answer)
        try await other.connectAsServed()
        XCTAssertNotEqual(other.model.message, "Nothing to import: the Todoist account has no open tasks, labels or filters.", "eight could not be read")
    }

    /// An import from Todoist's files, 0.9.11 to 0.9.20's only way, was never undone. Its Undo is offered, its tasks stay as
    /// they were, and the orange line says nothing; what he is told is to connect on another device.
    func testTheOrangeLineSpeaksOfAnImportFromFiles() async throws {
        for writtenBy in ["0.9.20", "0.9.23"] {
            let road = road("files-\(writtenBy)")
            try await importFiles(["Return the drill", "Fix the shelf", "Renew the insurance", "Pay the water bill"], project: "Home", into: road, as: writtenBy)
            try await road.connect(last)
            XCTAssertNotNil(road.model.receipt, "Undo last import is offered above")
            XCTAssertNotNil(road.model.earlierImport?.line, "\(writtenBy): 4 tasks stay as they are, and all he is told is: \(preview(road))")
        }
    }

    /// The same one under the token's import: the line obeyed to the letter, pressed as often as it says, does not "take over
    /// every change made there". (George's own steps, until the row is gone, do.)
    func testTheOrangeLineCountsThePressesOverAnImportFromFiles() async throws {
        let truth = try await truth()
        let road = road("files-under")
        try await importFiles(["Return the drill", "Fix the shelf", "Renew the insurance", "Pay the water bill"], project: "Home", into: road, as: "0.9.20")
        try await road.firstImport(first, on: day0, recordsMatches: true)
        try await road.connect(last)
        let presses = try XCTUnwrap(road.model.earlierImport?.undos)
        for _ in 0..<presses { try await road.undo() }
        await road.model.run(context: road.context)
        XCTAssertEqual(Set(try road.open()).symmetricDifference(try truth.open()).sorted(), [], "after the \(presses) press the line asked for")
    }

    /// "One from the files does not count" (`everyRunUndone`), but every receipt since 0.9.21 has a run's id, a files' one
    /// too: with one of those still here, the first fault is back. All of the token's imports undone, what was added in
    /// Todoist since 2 December is held back.
    func testAnImportFromFilesStillHereHoldsNothingBack() async throws {
        let road = road("files-still-here")
        road.context.insert(Project(name: "Work"))
        try road.context.save()
        try await importFiles(["Kept on purpose"], project: "Archive", into: road, as: "0.9.23")
        try await road.firstImport(first, on: day0)
        try await road.undo()
        XCTAssertEqual(try road.top().map(\.title), ["Kept on purpose"])
        try await road.connectAndImport(last)
        XCTAssertEqual(try road.top().count, 45, "44 open in Todoist and his own; said: \(road.said.filter { $0.contains("earlier version") })")
    }

    // MARK: The backup put back after Undo

    /// Undo promises a backup; put back (Import JSON), every task is here again, and the app no longer knows any of them came
    /// from Todoist: Undo is not offered, and the next import adds a second copy of all that changed on either side.
    func testABackupPutBackAfterUndoLeavesAWayBack() async throws {
        XCTExpectFailure("Open, by the coordinator's ruling 2: a restored backup's tasks are nobody's import. Undo's question says that importing again brings the tasks back and the backup is only for something lost.")
        let truth = try await truth()
        let road = road("restored")
        try await road.firstImport(first, on: day0, recordsMatches: true)
        let backup = try SnapshotBuilder.build(from: road.context)
        try await undoAll(road)
        try SnapshotBuilder.restore(backup, into: road.context, addMissing: true)
        XCTAssertEqual(try road.top().count, 44)
        try await road.connect(last)
        XCTAssertNotNil(road.model.receipt, "the import's tasks are here again and nothing can take them back")
        XCTAssertFalse(preview(road).contains("No import from Todoist is on this device"), "it is this device's own import")
        await road.model.run(context: road.context)
        XCTAssertEqual(try road.open().count, try truth.open().count, "open here against open in Todoist")
        let twice = Dictionary(grouping: try road.top().filter { !$0.isCompleted }, by: \.title).filter { $0.value.count > 1 }.keys.sorted()
        XCTAssertEqual(twice, [], "here twice")
    }

    // MARK: The orange line while completed tasks are asked for

    /// With an import here and the switch on, the run brings completed tasks only. The orange line, first on the card, says
    /// “Import only adds what’s new”; the six open tasks new in Todoist are not added.
    func testTheOrangeLineIsTrueWhileCompletedTasksAreAskedFor() async throws {
        let road = road("switch-on")
        try await road.firstImport(first, on: day0, recordsMatches: true)
        try await road.connect(last, completed: true)
        let line = try XCTUnwrap(road.model.earlierImport?.line)
        await road.model.run(context: road.context)
        if line.contains("Import only adds what’s new") {
            XCTAssertEqual(try road.top().filter { $0.title.hasPrefix("New: ") }.count, 3, "new in Todoist, not added; the line said “\(line)”")
        }
    }

    // MARK: The title rule: one of his stands in for more than itself

    /// Two tasks of one title in one project, and one of his of that title: both are skipped, "2 tasks already here".
    func testOneTaskOfHisStandsInForOneOfTodoists() async throws {
        let road = road("two-of-one-title")
        let home = Project(name: "Home")
        road.context.insert(home)
        road.context.insert(TaskItem(title: "Laundry", project: home))
        try road.context.save()
        var account = first
        account.items = []
        account.add("l1", "Laundry", in: "home", added: old) { $0["due"] = MadeUpTodoist.due(MadeUpTodoist.day(1, from: self.now)) }
        account.add("l2", "Laundry", in: "home", added: old) { $0["due"] = MadeUpTodoist.due(MadeUpTodoist.day(8, from: self.now)) }
        try await road.connectAndImport(account)
        XCTAssertEqual(try open("Laundry", road).count, 2, "two open in Todoist, one here")
    }

    /// Todoist's of the same title has a date, a note and twelve sub-tasks: none comes, and nothing says any was left.
    func testWhatATaskOfTheSameTitleHoldsInTodoistIsSaidToBeLeft() async throws {
        let road = road("same-title")
        road.context.insert(TaskItem(title: "Groceries"))
        try road.context.save()
        var account = first
        account.items = []
        account.add("g", "Groceries", in: "inbox", added: old) { row in
            row["due"] = MadeUpTodoist.due(MadeUpTodoist.day(1, from: self.now))
            row["description"] = "For Friday's dinner"
        }
        for n in 0..<12 { account.add("g-\(n)", "Line \(n)", in: "inbox", added: old) { $0["parent_id"] = "g" } }
        try await road.connect(account)
        let told = preview(road) + (road.model.plan?.leftBehindText ?? "")
        await road.model.run(context: road.context)
        let here = try road.task("Groceries")
        XCTAssertTrue(here.orderedSubtasks.count == 12 || told.contains("sub-task") || told.contains("12"),
                      "12 sub-tasks open in Todoist, \(here.orderedSubtasks.count) here, and all he was told is: \(told)")
    }

    /// A line of his in a checklist hides a whole task of Todoist's (a checklist line counts as "an open task of that title").
    func testAChecklistLineHereDoesNotStandInForATask() async throws {
        let road = road("line-hides-task")
        let home = Project(name: "Home")
        road.context.insert(home)
        let shopping = TaskItem(title: "Shopping", project: home)
        road.context.insert(shopping)
        try TaskActions.addSubtask("Milk", to: shopping, in: road.context)
        var account = first
        account.items = []
        account.add("m", "Milk", in: "home", added: old) { $0["due"] = MadeUpTodoist.due(MadeUpTodoist.day(1, from: self.now)) }
        try await road.connectAndImport(account)
        XCTAssertEqual(try open("Milk", road).count, 1, "open in Todoist, due tomorrow; here a line of “Shopping”")
    }

    // MARK: The import after Undo dies in its first batch

    /// The receipt and the first batch are saved, the record is not yet: what is on disk is the record from before Undo's
    /// "first import" and a receipt. Every later import then holds back what was added in Todoist since 2 December, for
    /// good, and says 0.9.21 took it for tasks of his. (0.9.23 did so with no crash.)
    func testAnImportCutShortInItsFirstBatchHoldsNothingBackLater() async throws {
        let truth = try await truth()
        let road = road("import-cut-short")
        road.context.insert(Project(name: "Work"))
        try road.context.save()
        try await road.firstImport(first, on: day0)
        try await undoAll(road)
        try await road.connect(last)
        let plan = try XCTUnwrap(road.model.plan)
        road.model.cancel()
        struct Died: Error {}
        var receipts: Data?, record: Data?
        do {
            _ = try await TodoistImporter.run(plan, in: road.context, now: now, backup: { _ in }, receiptURL: road.receiptURL, ledgerURL: road.ledgerURL, save: { context in
                try context.save()
                receipts = try? Data(contentsOf: road.receiptURL)
                record = try? Data(contentsOf: road.ledgerURL)
                throw Died()
            })
        } catch {}
        try XCTUnwrap(receipts).write(to: road.receiptURL)
        try XCTUnwrap(record).write(to: road.ledgerURL)
        // Everything new since came with the batch that was saved, but for what he adds next.
        var after = last
        after.add("next", "Added after the crash", in: "home", added: now.addingTimeInterval(-60))
        try await road.connectAndImport(after)
        XCTAssertEqual(try open("Added after the crash", road).count, 1, "held back: \(road.said.filter { $0.contains("earlier version") })")
        XCTAssertEqual(Set(try truth.open()).subtracting(try road.open()), [])
    }

    // MARK: Helpers

    /// The stub's answer with no word of completed tasks, as an account that never completed one gives.
    private static func withoutCompletedInfo(_ answer: (@Sendable (URLRequest) -> (Int, Data))?) -> (@Sendable (URLRequest) -> (Int, Data))? {
        { request in
            let (status, data) = answer?(request) ?? (404, Data())
            guard var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], json["completed_info"] != nil else { return (status, data) }
            json["completed_info"] = nil
            return (status, (try? JSONSerialization.data(withJSONObject: json)) ?? data)
        }
    }

    /// Todoist's own CSV of one project, imported through the card, its receipt as that version wrote it (0.9.20 one receipt,
    /// not a list, and no run's id: `TodoistAccountImportTests.receiptFrom0920`).
    private func importFiles(_ titles: [String], project: String, into road: Road, as version: String) async throws {
        let head = "TYPE,CONTENT,DESCRIPTION,PRIORITY,INDENT,AUTHOR,RESPONSIBLE,DATE,DATE_LANG,TIMEZONE,DURATION,DURATION_UNIT,DEADLINE,DEADLINE_LANG"
        var csv: String = head + "\r\n"
        for title in titles { csv += "task,\(title),,4,1,Someone (1),,,,,,None,,\r\n" }
        let file = TodoistFiles.File(name: "\(project) [2200000001].csv", data: Data(csv.utf8))
        road.model.load([file], context: road.context)
        await road.model.run(context: road.context)
        XCTAssertEqual(try road.top().count, titles.count, road.model.message ?? "-")
        guard version == "0.9.20", var receipt = TodoistImporter.loadReceipt(at: road.receiptURL) else { return }
        receipt.runID = nil
        try JSONEncoder().encode(receipt).write(to: road.receiptURL)
        road.model = road.makeModel()
    }
}

extension TodoistLastImportTests.Road {
    /// `connect` with the stub answering as it was left.
    func connectAsServed() async throws {
        model.openToken()
        model.token = "made-up"
        await model.connect(context: context)
        XCTAssertNil(model.tokenError)
    }
}
