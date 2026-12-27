import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 218: George's last import, rehearsed. A made-up Todoist account on two days, 24 days apart, each read through
/// the real client from a stubbed `URLProtocol` (nothing here reaches todoist.com), one row for each kind of thing that
/// changes while a person goes on living in Todoist after importing. The first import is written as 0.9.21 wrote it on
/// 2 December (its record of ids has no mark and no title match), then the store is lived in, then one of two roads is
/// taken through the card's own model: import again, or Undo and then import.
///
/// The measure is `truth`: what the account of the second day becomes in an empty store. After his last import HITList's
/// open tasks should be those, once each, and nothing of his own should be gone. "Import again" leaves what came before
/// as it was, and the preview's orange line says so; "Undo, then import" is a first import again, from whatever version
/// Undo was pressed on. With `HITLIST_MEASURE=1` (`TEST_RUNNER_HITLIST_MEASURE=1` through xcodebuild) the whole table is
/// printed.
@MainActor
final class TodoistLastImportTests: XCTestCase {
    private let now = Date()
    /// The day of the first import.
    private lazy var day0 = now.addingTimeInterval(-24 * 86_400)
    private lazy var first = MadeUpTodoist.dayZero(now: now, day0: day0)
    private lazy var last = MadeUpTodoist.later(now: now, day0: day0)
    private var folder: URL!

    override func setUp() async throws {
        StubTodoist.reset()
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-218-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        StubTodoist.reset()
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Import again

    /// The importer brings only ids it has not brought before: what came on the first day stays as it was, whatever became
    /// of it in Todoist. Of the 44 tasks open there, 5 are here as Todoist has them, and 41 are open here that are not so
    /// there (completed, deleted, or as they were three weeks ago).
    func testImportingAgainLeavesWhatCameBeforeAsItWas() async throws {
        let truth = try await truth()
        let road = try await lived("again", ownThingsBefore: true, touched: true)
        let before = try road.rows()
        try await road.connectAndImport(last)
        let after = try road.rows()
        for (id, row) in before { XCTAssertEqual(after[id], row, "a row that was here changed") }
        XCTAssertEqual(try road.asTodoistHasThem(truth), ["Unchanged", "New, in a project that came", "New, in a new project", "New, with sub-tasks",
                                                          "His own task of the same title and Group"],
                       "everything else is not as Todoist has it")
        // (His own two tasks, "Mine: …", left out.)
        let right = Set(try truth.open()), here = Set(try road.open().filter { !$0.hasPrefix("“Mine: ") })
        XCTAssertEqual([right.count, right.intersection(here).count, here.subtracting(right).count], [44, 5, 41])
        // The orange line said so before Import: of the 42 that came he deleted one here and ticked two; seven of the rest
        // are completed, deleted or archived there. Open there and not here: the one deleted, one of the two ticked, and the
        // four that 0.9.21 kept no word of (below).
        XCTAssertEqual(road.earlierLine, "39 open tasks from your import on \(day0Words) stay as they are here, though 7 are no longer open in Todoist. Import skips 6 more that are open there but not here. To take over every change made there, first press “Undo last import” above.")
        // The preview also says which tasks it holds back: 0.9.21 wrote no title match down.
        XCTAssertTrue(road.said.contains { $0.contains("4 open tasks were already in Todoist when you last imported") }, "\(road.said)")
        XCTAssertEqual(road.model.message, "Imported 6 tasks, 3 Groups, 2 labels, 1 filter from Todoist. 40 tasks already here were skipped.")
        if Self.measures { printTable("IMPORT AGAIN", road, truth: truth) }
    }

    /// The switch does not help: what was completed in Todoist since is "already here", and stays open here.
    func testImportingAgainWithCompletedTasksLeavesThemOpenHere() async throws {
        let road = try await lived("again-completed", ownThingsBefore: false, touched: false)
        try await road.connectAndImport(first, completed: true)
        try await road.connectAndImport(last, completed: true)
        for title in ["Return the drill", "Clean the garage", "Haircut", "Send the parcel"] {
            XCTAssertFalse(try road.task(title).isCompleted, title)
        }
        XCTAssertTrue(road.said.contains("completed: 10 are already here."), "\(road.said)")
    }

    // MARK: Undo, then import

    /// Undo is a row for as long as the device keeps the receipt: weeks, launches and updates later. (The receipt is a
    /// file of the app's own on the device that imported: another device offers no Undo.)
    func testUndoIsOfferedWeeksLaterForAReceiptOf0921() async throws {
        let road = try await lived("offered", ownThingsBefore: false, touched: true)
        // As 0.9.21 (36) wrote it: no `completedTaskIDs`; the record has no mark.
        let receipt = String(decoding: try Data(contentsOf: road.receiptURL), as: UTF8.self)
        XCTAssertFalse(receipt.contains("completedTaskIDs"))
        let record = String(decoding: try Data(contentsOf: road.ledgerURL), as: UTF8.self)
        XCTAssertFalse(record.contains("recordsMatches") || record.contains("matchesUnrecordedBefore"))
        road.model.reloadReceipts()
        XCTAssertEqual(road.model.receipt?.date, day0)
        XCTAssertTrue(road.model.undoSubtitle.hasSuffix(": 44 tasks, 5 Groups, 3 labels, 2 filters"), road.model.undoSubtitle)
        let end = " Importing again brings its tasks back as Todoist has them; the backup saved first is only for something lost."
        XCTAssertTrue(road.model.undoQuestion(context: road.context).hasSuffix("Since then 3 tasks have been completed and 9 tasks changed here; they go too. Wait for the filled bolt on your other devices first: what you added there under these tasks, and this device hasn’t heard of, goes with them." + end),
                      road.model.undoQuestion(context: road.context))
        // On the app's own engine that is fetched first (`testUndoAsksICloudFirst`), and the question does not say to wait.
        road.hearFirst = { true }
        XCTAssertTrue(road.makeModel().undoQuestion(context: road.context).hasSuffix("changed here; they go too." + end))
        XCTAssertEqual(road.model.undoButtonTitle(context: road.context), "Remove 42 tasks", "one deleted here, one holding a line of his")
    }

    /// Where nothing of his is in what came, the record empties with the Undo and the next import is a first one: every
    /// open task as Todoist has it, once, its Groups, labels and filters too.
    func testUndoThenImportIsWhatTodoistHas() async throws {
        let truth = try await truth()
        let road = try await lived("undone", ownThingsBefore: false, touched: false)
        try await road.undo()
        XCTAssertEqual(try road.fetch(TaskItem.self).count, 0, "Undo takes everything the import made")
        XCTAssertEqual(try road.names(), [[], [], []], "its Groups, labels and filters too")
        XCTAssertEqual(TodoistImportLedger.load(at: road.ledgerURL), TodoistImportLedger())
        try await road.connectAndImport(last)
        XCTAssertEqual(try road.open(), try truth.open())
        XCTAssertEqual(try road.names(), try truth.names())
        // Completed tasks brought in between are a run of their own, undone first; one import then brings both.
        let both = try await lived("undone-both", ownThingsBefore: false, touched: false)
        try await both.connectAndImport(first, completed: true)
        try await both.undo()
        try await both.undo()
        XCTAssertNil(both.model.receipt)
        try await both.connectAndImport(last, completed: true)
        XCTAssertEqual(try both.open(), try truth.open())
        XCTAssertEqual(try both.top().filter(\.isCompleted).count, 11, "every completion, once")
    }

    /// The account read first, Undo pressed with its preview open: the preview is planned again as a first import, and the
    /// token pasted once also reads the completed tasks.
    func testUndoWithThePreviewOpenPlansItAgain() async throws {
        let truth = try await truth()
        let road = try await lived("preview-open", ownThingsBefore: false, touched: false)
        try await road.connectAndImport(first, completed: true)
        try await road.connect(last)
        XCTAssertEqual(road.model.plan.map(TodoistImportCard.confirmTitle), "Import 6 tasks")
        XCTAssertTrue(road.model.earlierImport?.line?.hasSuffix("first press “Undo last import” above, twice.") == true, "\(road.model.earlierImport?.line ?? "-")")
        try await road.undo()
        XCTAssertTrue(road.model.earlierImport?.line?.hasSuffix("first press “Undo last import” above.") == true, "\(road.model.earlierImport?.line ?? "-")")
        try await road.undo()
        XCTAssertNil(road.model.earlierImport?.line, "nothing of an earlier import is left")
        XCTAssertEqual(road.model.plan.map(TodoistImportCard.confirmTitle), "Import 44 tasks")
        road.model.setBringCompleted(true, context: road.context)
        for _ in 0..<2_000 where road.model.completedReading != nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(road.model.plan.map(TodoistImportCard.confirmTitle), "Import 55 tasks")
        await road.model.run(context: road.context)
        XCTAssertEqual(try road.open(), try truth.open())
        XCTAssertEqual(try road.top().filter(\.isCompleted).count, 11)
    }

    /// What Undo takes and keeps after three weeks here, and what the import then brings.
    func testWhatUndoKeepsAndTakesOfHisThreeWeeksHere() async throws {
        let truth = try await truth()
        let road = try await lived("kept", ownThingsBefore: true, touched: true)
        try await road.undo()
        XCTAssertEqual(Set(try road.top().map(\.title)), ["Build the desk", "Buy stamps", "Call the bank", "Mine: ring Grandma", "Mine: sharpen the knives"],
                       "his own tasks, and the one holding a checklist line of his; what he completed, renamed, moved, dated, labelled, noted or made a switch goes")
        XCTAssertEqual(Set(try road.fetch(Project.self).map(\.name)), ["Work", "Mine: Music", "Home"], "Home holds a task of his")
        XCTAssertEqual(Set(try road.fetch(TaskLabel.self).map(\.name)), ["Focus", "Mine: label", "flipboard"])
        XCTAssertEqual(try road.fetch(SavedFilter.self).map(\.name), ["Mine: urgent"])
        try await road.connectAndImport(last)
        let wrong = Set(MadeUpTodoist.cases.map(\.what)).subtracting(try road.asTodoistHasThem(truth))
        XCTAssertEqual(wrong, ["Checklist line added here", "His own of the same title, completed here",
                               "His own task in a Group that came", "His own task in the Inbox"])
        XCTAssertEqual(try road.top().filter { $0.title == "Buy stamps" }.map(\.isCompleted).sorted { !$0 && $1 }, [false, true],
                       "his own, ticked here, stays his; Todoist's, still open there, comes")
        XCTAssertEqual(try road.top().filter { $0.title.hasPrefix("Mine: ") }.count, 2, "his own tasks stay")
        if Self.measures { printTable("UNDO, IMPORT (his own things in what came)", road, truth: truth) }
    }

    /// Fault 1 of 0.9.23. Before the first import he had a Group (or label) of a name Todoist has too, or since then a Group
    /// that came holds something of his: Undo left the record holding that Group and nothing that said when the import was,
    /// so every task he added in Todoist since was taken for one that was there on the first day, and never came. Now an
    /// import with no import left to undo is a first one: nothing is held back.
    func testUndoneOverAGroupOfHisEverythingInTodoistComes() async throws {
        let truth = try await truth()
        for touched in [false, true] {
            let road = try await lived("matched-\(touched)", ownThingsBefore: true, touched: touched)
            try await road.undo()
            XCTAssertFalse(TodoistImportLedger.load(at: road.ledgerURL).isEmpty, "his Group Work, matched by name, stays recorded")
            try await road.connectAndImport(last)
            XCTAssertFalse(road.said.contains { $0.contains("were already in Todoist when you last imported") }, "\(road.said)")
            let missing = Set(try truth.open()).subtracting(try road.open())
            // The task Undo kept, holding a checklist line of his, is here as he left it: Todoist's own is not made beside it.
            XCTAssertEqual(missing, touched ? ["“Build the desk” · open · Home"] : [])
            XCTAssertEqual(try road.top().filter { $0.title == "Build the desk" }.count, 1)
        }
    }

    /// The same for an Undo pressed on 0.9.21 or 0.9.23 before the update: neither left a word about it (0.9.21's record has
    /// no marks at all; 0.9.23's names what Undo took), and the next import here is a first one.
    func testAnUndoPressedOnAnEarlierVersionIsFollowedByAFirstImportToo() async throws {
        let truth = try await truth()
        for version in ["0.9.21", "0.9.23"] {
            let road = try await lived("undone-on-\(version)", ownThingsBefore: true, touched: false)
            let receipt = try XCTUnwrap(TodoistImporter.loadReceipt(at: road.receiptURL))
            let before = TodoistImportLedger.load(at: road.ledgerURL)
            try await road.undo()
            // As that version's Undo left the record: what the run brought gone, his own matched names kept, no new word.
            var left = before
            let named = Set(receipt.taskIDs + receipt.checklistIDs + receipt.groupIDs + receipt.labelIDs + receipt.madeFilterIDs)
            for (id, place) in before.tasks where place.id.map(named.contains) ?? true { left.tasks[id] = nil }
            for (id, place) in before.filters where place.id.map(named.contains) ?? true { left.filters[id] = nil }
            for (id, place) in before.groups where place.id.map(named.contains) ?? true { left.groups[id] = nil }
            for (id, place) in before.labels where place.id.map(named.contains) ?? true { left.labels[id] = nil }
            if version == "0.9.23" { left.undoneTasks = Set(before.tasks.keys) }
            XCTAssertEqual(Array(left.groups.keys), ["work"])
            XCTAssertEqual(try left.unrecordedMatchesBefore(in: road.context, receipts: []), .distantFuture, "the record alone cannot say when")
            try left.save(at: road.ledgerURL)
            try await road.connectAndImport(last, completed: true)
            XCTAssertEqual(Set(try truth.open()).subtracting(try road.open()), [], version)
            XCTAssertEqual(try road.top().filter(\.isCompleted).map(\.project?.name).filter { $0 == nil }.count, 0, "\(version): in their Groups")
        }
    }

    /// The import after Undo begins the record again, so where it stops part way its rest is not taken for tasks that were
    /// there at an earlier import: it comes at the next one, and nothing twice.
    func testAnImportAfterUndoThatStopsPartWayBringsItsRestLater() async throws {
        var bigger = last
        for n in 0..<60 { bigger.add("bulk-\(n)", "Bulk \(n)", in: "home", added: day0.addingTimeInterval(-86_400)) }
        let truth = Road("truth-bigger", folder: folder, now: now)
        try await truth.connectAndImport(bigger)
        let road = try await lived("stopped", ownThingsBefore: true, touched: false)
        try await road.undo()
        try await road.connect(bigger)
        let plan = try XCTUnwrap(road.model.plan)
        XCTAssertEqual(plan.taskCount, 102)
        road.model.cancel()
        var saves = 0
        do {
            _ = try await TodoistImporter.run(plan, in: road.context, now: now, backup: { _ in }, receiptURL: road.receiptURL, ledgerURL: road.ledgerURL,
                                              save: { context in
                                                  saves += 1
                                                  if saves == 2 { throw CocoaError(.fileWriteOutOfSpace) }
                                                  try context.save()
                                              })
            XCTFail("the second batch cannot be saved")
        } catch let stopped as TodoistImporter.Stopped {
            XCTAssertEqual(stopped.written, 50)
        }
        XCTAssertTrue(TodoistImportLedger.load(at: road.ledgerURL).recordsMatches)
        try await road.connectAndImport(bigger)
        XCTAssertTrue(road.model.message?.hasPrefix("Imported 52 tasks") == true, road.model.message ?? "-")
        XCTAssertEqual(try road.open(), try truth.open())
    }

    /// The import after such an Undo on 0.9.23 wrote the unknown moment down, and from then on nothing new in Todoist came at
    /// any later import. That word means the first import was undone before it ran, so nothing is held back now: what that
    /// import left in Todoist comes at the next one, with what is new since, and nothing twice.
    func testARecordThatHeldBackEverythingForGoodBringsItNow() async throws {
        let truth = try await truth()
        let road = try await lived("held-for-good", ownThingsBefore: true, touched: false)
        try await road.undo()
        try await road.connectAndImport(last)
        // As 0.9.23 left it: the seven it held back are not here, and the moment is "not known".
        var record = TodoistImportLedger.load(at: road.ledgerURL)
        for id in ["vet", "roses", "quote", "quote-0", "haircut-2", "tap", "memoir", "kettle"] {
            if let row = record.tasks[id]?.id, let task = TaskActions.task(withID: row, in: road.context) { road.context.delete(task) }
            record.tasks[id] = nil
        }
        try road.context.save()
        record.recordsMatches = false
        record.matchesUnrecordedBefore = .distantFuture
        try record.save(at: road.ledgerURL)
        XCTAssertEqual(Set(try truth.open()).subtracting(try road.open()).count, 7, "setup")

        try await road.connectAndImport(last)
        XCTAssertTrue(road.model.message?.hasPrefix("Imported 7 tasks") == true, road.model.message ?? "-")
        XCTAssertEqual(try road.open(), try truth.open(), "all of them, once each")
        let after = TodoistImportLedger.load(at: road.ledgerURL)
        XCTAssertNil(after.matchesUnrecordedBefore)
        XCTAssertTrue(after.recordsMatches, "a record that writes its matches down from here on")
    }

    /// Fault 2 of 0.9.23. He imports again first, sees it is not what he wanted, and undoes both. A task completed in Todoist
    /// and made again there under the same title was matched to the old one still open here; Undo removes the old one, and
    /// the new one was then "deleted here since" and never came. For a record 0.9.21 began and for one begun since.
    func testImportedAgainThenUndoneATaskMadeAgainComes() async throws {
        let truth = try await truth()
        for since0922 in [false, true] {
            let road = try await lived("again-undone-\(since0922)", ownThingsBefore: false, touched: false, recordsMatches: since0922)
            try await road.connectAndImport(last)
            XCTAssertEqual(try road.top().filter { $0.title == "Haircut" }.count, 1, "matched to the old one")
            try await road.undo()
            try await road.undo()
            XCTAssertEqual(try road.fetch(TaskItem.self).count, 0)
            try await road.connectAndImport(last)
            XCTAssertEqual(try road.open(), try truth.open())
            XCTAssertEqual(road.said.last { $0.hasPrefix("already ") }, "already 0, deleted here 0, same title [], held []")
        }
    }

    /// The same with both Undos pressed on 0.9.23 before the update: it left the match to the old task in the record, and the
    /// moment it had written down. Neither holds the new task back.
    func testAMatchLeftBehindByAnEarlierVersionsUndoHoldsNothingBack() async throws {
        let truth = try await truth()
        let road = try await lived("again-undone-on-0.9.23", ownThingsBefore: false, touched: false)
        let old = try road.task("Haircut").id
        try await road.connectAndImport(last)
        let match = try XCTUnwrap(TodoistImportLedger.load(at: road.ledgerURL).tasks["haircut-2"])
        XCTAssertEqual(match.id, old, "setup: matched to the old one by its title")
        try await road.undo()
        try await road.undo()
        var left = TodoistImportLedger()
        left.tasks["haircut-2"] = match
        left.matchesUnrecordedBefore = day0
        left.undoneTasks = ["haircut"]
        try left.save(at: road.ledgerURL)
        try await road.connectAndImport(last)
        XCTAssertEqual(try road.open(), try truth.open())
    }

    /// The same match with an older import still here: Undo of the import that made the old task forgets the match with it,
    /// whichever run wrote it down, so the task made again in Todoist comes at the next import.
    func testAMatchToATaskUndoRemovedIsForgottenWithIt() async throws {
        let road = Road("three-runs", folder: folder, now: now)
        var inbox = first
        inbox.items = first.items.filter { ($0["id"] as? String) == "stamps" }
        try await road.firstImport(inbox, on: day0.addingTimeInterval(-86_400), recordsMatches: true)
        try await road.connectAndImport(first)
        try await road.connectAndImport(last)
        XCTAssertEqual(road.model.receipts.count, 3)
        try await road.undo()
        try await road.undo()
        XCTAssertEqual(try road.top().map(\.title), ["Buy stamps"], "the oldest import is still here")
        XCTAssertNil(TodoistImportLedger.load(at: road.ledgerURL).tasks["haircut-2"])
        try await road.connect(last)
        XCTAssertEqual(road.model.plan?.tasks.filter { $0.title == "Haircut" }.count, 1)
        XCTAssertEqual(road.model.plan?.deletedHereCount, 0)
    }

    /// Fault 3 of 0.9.23. After Undo, with a Group or label of his left in the record, the switch brought completed tasks only,
    /// before their Groups were here again: every one came without its Group. Now both come in one run, in their Groups.
    func testAfterUndoOneImportBringsOpenAndCompletedInTheirGroups() async throws {
        let truth = Road("truth-both", folder: folder, now: now)
        try await truth.connectAndImport(last, completed: true)
        for completedBrought in [false, true] {
            let road = try await lived("both-\(completedBrought)", ownThingsBefore: true, touched: false)
            if completedBrought { try await road.connectAndImport(first, completed: true) }
            while TodoistImporter.loadReceipt(at: road.receiptURL) != nil { try await road.undo() }
            try await road.connectAndImport(last, completed: true)
            XCTAssertTrue(road.said.contains { $0.hasPrefix("button: Import 5") && $0.hasSuffix(" tasks") }, "\(road.said)")
            XCTAssertEqual(Set(try truth.open()).subtracting(try road.open()), [])
            XCTAssertEqual(try road.top().filter(\.isCompleted).map(road.words), try truth.top().filter(\.isCompleted).map(truth.words))
        }
    }

    /// While an import is still here, nothing of this changes: the switch still brings completed tasks only (brief 188, data
    /// review 1), and one deleted here since is not brought again.
    func testWithAnImportStillHereTheSwitchAndHisDeletionsHoldAsBefore() async throws {
        let road = try await lived("still-here", ownThingsBefore: true, touched: true)
        try await road.connect(last, completed: true)
        XCTAssertEqual(road.model.plan?.taskCount, 0)
        XCTAssertEqual(road.model.plan?.completedReport?.completedOnly, true)
        road.model.setBringCompleted(false, context: road.context)
        XCTAssertEqual(road.model.plan?.deletedHereCount, 1, "Cancel the gym")
        XCTAssertFalse(try XCTUnwrap(road.model.plan).tasks.contains { $0.title == "Cancel the gym" })
    }

    /// A task stands for the one its import made it from, whatever either is called now: 0.9.23 could tie a second of its title
    /// to it, and with that one completed and the first renamed in Todoist, the first is still here and does not come again.
    func testATaskStandsForTheOneItsImportMadeItFrom() async throws {
        let road = try await lived("made-from", ownThingsBefore: false, touched: false, recordsMatches: true)
        var record = TodoistImportLedger.load(at: road.ledgerURL)
        let shelf = try XCTUnwrap(record.tasks["renamed"]?.id)
        XCTAssertEqual(shelf, try road.task("Fix the shelf").id)
        record.tasks["second-of-the-title"] = .init(run: UUID(), id: shelf)
        try record.save(at: road.ledgerURL)
        try await road.connect(last)
        XCTAssertFalse(try XCTUnwrap(road.model.plan).tasks.contains { $0.todoistID == "renamed" }, "“Fix the shelf in the hall” there now")
        XCTAssertEqual(road.model.earlierImport?.heldBack, 0)
    }

    /// What says an import is left to undo is the receipts' file: none, or none whose run the record names (one from
    /// Todoist's files, with a run's id since 0.9.21 and without one before; one that died before its record was written), and
    /// the next import is a first one; one that is there and cannot be read says nothing, and the record holds as it did.
    func testOnlyTheReceiptsSayThatEveryImportWasUndone() async throws {
        let road = try await lived("receipts", ownThingsBefore: true, touched: true)
        let ledger = TodoistImportLedger.load(at: road.ledgerURL)
        XCTAssertFalse(TodoistImporter.everyRunUndone(at: road.receiptURL, ledger: ledger))
        XCTAssertTrue(TodoistImporter.everyRunUndone(at: folder.appending(path: "none.json"), ledger: ledger))
        var fromFiles = TodoistImporter.Receipt(date: day0, taskIDs: [UUID()], checklistIDs: [], groupIDs: [], labelIDs: [])
        let files = folder.appending(path: "files.json")
        for run in [nil, UUID()] {
            fromFiles.runID = run
            try TodoistImporter.saveReceipts([fromFiles], at: files)
            XCTAssertTrue(TodoistImporter.everyRunUndone(at: files, ledger: ledger))
            try TodoistImporter.saveReceipts([fromFiles] + TodoistImporter.loadReceipts(at: road.receiptURL), at: files)
            XCTAssertFalse(TodoistImporter.everyRunUndone(at: files, ledger: ledger))
        }

        try Data("not a receipt".utf8).write(to: road.receiptURL)
        XCTAssertFalse(TodoistImporter.everyRunUndone(at: road.receiptURL, ledger: ledger))
        try await road.connect(last)
        XCTAssertEqual(road.model.plan?.taskCount, 6, "nothing comes twice")
        XCTAssertEqual(road.model.plan?.deletedHereCount, 1, "and what he deleted here does not come back")
        XCTAssertNil(road.model.earlierImport?.line, "no Undo to point at")
    }

    /// A Group and a label of his own, matched by name at the first import and deleted here since, are made again after Undo,
    /// as Todoist has them; before Undo they are not (brief 188, data review 2).
    func testAGroupOfHisDeletedSinceIsMadeAgainOnlyAfterUndo() async throws {
        let road = try await lived("group-gone", ownThingsBefore: true, touched: false)
        for group in try road.fetch(Project.self) where group.name == "Work" { road.context.delete(group) }
        for label in try road.fetch(TaskLabel.self) where label.name == "Focus" { road.context.delete(label) }
        try road.context.save()
        try await road.connect(last)
        XCTAssertEqual(road.model.plan?.account?.groupsDeletedHere, ["Work"])
        try await road.undo()
        XCTAssertEqual(road.model.plan?.account?.groupsDeletedHere, [])
        XCTAssertTrue(road.model.plan?.groupsToMake.contains("Work") == true)
        XCTAssertTrue(road.model.plan?.labelsToMake.contains("Focus") == true)
        await road.model.run(context: road.context)
        XCTAssertEqual(try road.task("Standup").project?.name, "Work")
    }

    // MARK: The way he walks

    /// A Mac as his is, by the released versions' own code (`Review218OldVersions`): the first import on 0.9.21, the
    /// completed tasks two days later on 0.9.23, three weeks lived in both apps. Then his steps on this version, with every
    /// sentence he meets: the token, Undo last import until its row is gone, the switch, Import.
    func testHisStepsWithBothEarlierImportsHere() async throws {
        let road = Road("his-mac", folder: folder, now: now)
        let context = road.context
        let work = Project(name: "Work")
        context.insert(work)
        context.insert(TaskItem(title: "Call the bank", project: work))
        context.insert(TaskItem(title: "Buy stamps"))
        try context.save()
        first.serve()
        let client = TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]), log: { _ in })
        let account = try await client.readAccount(token: "made-up"), listing = await client.readCompleted(token: "made-up", account: account, now: day0) { _ in }
        let open = TodoistAccountMapping.plan(account, existing: try Importer0921.existing(in: context, ledgerURL: road.ledgerURL), now: day0)
        _ = try await Importer0921.run(open, in: context, now: day0, backup: { _ in }, receiptURL: road.receiptURL, ledgerURL: road.ledgerURL)
        let day2 = day0.addingTimeInterval(2 * 86_400)
        let done = TodoistAccountMapping.plan(account, existing: try Importer0923.existing(in: context, ledgerURL: road.ledgerURL, completed: true, receiptURL: road.receiptURL),
                                              now: day2, completed: listing)
        _ = try await Importer0923.run(done, in: context, now: day2, backup: { _ in }, receiptURL: road.receiptURL, ledgerURL: road.ledgerURL)
        try live(in: road)
        road.hearFirst = { true }
        road.model = road.makeModel()

        func button() throws -> String { TodoistImportCard.confirmTitle(try XCTUnwrap(road.model.plan)) }
        func moment(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }
        let day = day0Words, tail = " Importing again brings its tasks back as Todoist has them; the backup saved first is only for something lost."
        let stays = " Its tasks go, even ones completed or changed since. A task holding a checklist line you added stays, and so does a Group or label that holds something of yours."

        // Read my Todoist: what stays, how many, and what to press how often. (Of the 42 that came he deleted one here and
        // ticked two; open there and not here: that one, one of the two, his own of the same title that he ticked, and three
        // reopened, unarchived or shared since, which 0.9.21's record cannot tell from tasks of his.)
        try await road.connect(last)
        XCTAssertEqual(road.model.earlierImport?.line, "39 open tasks from your import on \(day) stay as they are here, though 7 are no longer open in Todoist. Import skips 6 more that are open there but not here. To take over every change made there, first press “Undo last import” above, twice.")
        XCTAssertEqual(try button(), "Import 6 tasks")

        // Undo last import, once: the completed tasks. The preview stays open.
        XCTAssertEqual(road.model.undoSubtitle, "\(moment(day2)): 3 completed tasks. Then the import before it")
        XCTAssertEqual(road.model.undoQuestion(context: context), "The import of \(moment(day2)) made 3 completed tasks.\(stays) Earlier imports stay; Undo takes them back one at a time.\(tail)")
        XCTAssertEqual(road.model.undoButtonTitle(context: context), "Remove 3 tasks")
        await road.model.undoShowingWork(context: context)
        XCTAssertEqual(road.model.message, "Removed 3 completed tasks from the last import.")
        XCTAssertEqual(road.model.earlierImport?.line, "39 open tasks from your import on \(day) stay as they are here, though 7 are no longer open in Todoist. Import skips 6 more that are open there but not here. To take over every change made there, first press “Undo last import” above.")

        // Twice: the first import. One task stays, for the line he had added to it, and the preview says so.
        XCTAssertEqual(road.model.undoSubtitle, "\(moment(day0)): 42 tasks, 4 Groups, 3 labels, 2 filters")
        XCTAssertEqual(road.model.undoQuestion(context: context), "The import of \(moment(day0)) made 42 tasks, 4 Groups, 3 labels, 2 filters.\(stays) A filter you edited since stays. Since then 2 tasks have been completed and 9 tasks changed here; they go too.\(tail)")
        XCTAssertEqual(road.model.undoButtonTitle(context: context), "Remove 40 tasks")
        await road.model.undoShowingWork(context: context)
        XCTAssertEqual(road.model.message, "Removed 40 tasks, 3 Groups, 3 labels, 2 filters from the last import. 1 task holding a checklist line you added stayed. 1 Group or label that now holds something of yours stayed.")
        XCTAssertNil(road.model.receipt, "the row is gone")
        XCTAssertEqual(road.model.earlierImport?.line, "1 task stays as it is here because you had added to it, whatever Todoist has now. “Copy what can’t come across” lists it.")
        XCTAssertTrue(road.model.plan?.leftBehindText.contains("Tasks that stay as they are here (Todoist may have changed them since):\n- Build the desk") == true)
        XCTAssertEqual(road.model.plan?.skipped.map(\.title), ["Call the bank"], "his own, open here too")
        XCTAssertEqual(try button(), "Import 42 tasks")

        // Bring completed tasks, then Import: everything open in Todoist is open here once, and what is completed there too.
        road.model.setBringCompleted(true, context: context)
        for _ in 0..<2_000 where road.model.completedReading != nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(try button(), "Import 53 tasks")
        await road.model.run(context: context)
        XCTAssertEqual(road.model.message, "Imported 42 tasks, 11 completed tasks, 4 Groups, 4 labels, 2 filters from Todoist. 2 tasks already here were skipped.")
        let truth = try await truth()
        // (The one Undo kept is here as he left it, with his line; “Buy stamps” is here as Todoist's, beside his own ticked one.)
        XCTAssertEqual(Set(try truth.open()).subtracting(try road.open()), ["“Build the desk” · open · Home"])
        XCTAssertEqual(try road.top().filter { $0.title == "Build the desk" && !$0.isCompleted }.map { $0.orderedSubtasks.map(\.title) }, [["Mine: find the screws"]])
        XCTAssertEqual(try road.top().filter { $0.title.hasPrefix("Mine: ") }.count, 2, "his own stay")
        XCTAssertEqual(try road.top().filter { $0.isCompleted && $0.title != "Buy stamps" }.count, 11)
    }

    // MARK: Undo saves the backup first

    /// Before anything is removed, the same named backup Import takes: it holds every task Undo then takes, and Import JSON
    /// brings them back under their own ids.
    func testUndoSavesTheNamedBackupFirstAndItBringsEverythingBack() async throws {
        let road = try await lived("backup", ownThingsBefore: true, touched: true)
        let before = try road.rows(), names = try road.names()
        let backups = folder.appending(path: "Backups")
        let settings = "todoist-218-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: settings))
        defer { defaults.removePersistentDomain(forName: settings) }
        var atBackup: [Int] = []
        road.model = road.makeModel(backup: { context in
            atBackup.append(try context.fetchCount(FetchDescriptor<TaskItem>()))
            try TodoistImportBackup.take(context: context, directory: backups, owns: true, defaults: defaults)
        })
        try await road.undo()
        XCTAssertEqual(atBackup, [before.count], "taken once, with every task still here")
        XCTAssertTrue(road.model.message?.hasPrefix("Removed 40 tasks") == true, road.model.message ?? "-")
        let kept = TodoistImportBackup.kept(in: backups)
        XCTAssertEqual(kept.count, 1)
        let snapshot = try Snapshot.from(json: try Data(contentsOf: try XCTUnwrap(kept.first)))
        XCTAssertEqual(snapshot.tasks.count, before.count)
        _ = try SnapshotBuilder.restore(snapshot, into: road.context, addMissing: true)
        XCTAssertEqual(try road.rows(), before, "every task back, as it was, under its own id")
        XCTAssertEqual(try road.names().map(Set.init), names.map(Set.init))
    }

    /// On the app's own engine what the other devices have sent is fetched before anything else, the row saying so and taking
    /// no press. Where it cannot be, nothing is touched and he is asked once more; going on then does not ask iCloud again.
    /// SwiftData's mirror has no such call (its question says to wait for the bolt).
    func testUndoAsksICloudFirst() async throws {
        let road = try await lived("hearing", ownThingsBefore: false, touched: true)
        let before = try road.rows()
        var calls: [String] = []
        var answers = [false, true]
        road.hearFirst = { [weak road] in
            calls.append("iCloud, hearing \(road?.model.isHearing == true), busy \(road?.model.isBusy == true)")
            return answers.removeFirst()
        }
        road.model = road.makeModel(backup: { _ in calls.append("backup") })
        try await road.undo()
        XCTAssertEqual(calls, ["iCloud, hearing true, busy true"])
        XCTAssertTrue(road.model.askUnheard)
        XCTAssertFalse(road.model.isBusy)
        XCTAssertEqual(try road.rows(), before, "nothing was touched")
        XCTAssertNil(road.model.message)
        road.model.askUnheard = false
        await road.model.undoShowingWork(context: road.context, unheard: true)
        XCTAssertEqual(calls.last, "backup", "he goes on: iCloud is not asked again")
        XCTAssertNil(road.model.receipt)

        let heard = try await lived("heard", ownThingsBefore: false, touched: false)
        heard.hearFirst = { calls.append("iCloud"); return answers.removeFirst() }
        heard.model = heard.makeModel(backup: { _ in calls.append("backup") })
        try await heard.undo()
        XCTAssertEqual(calls.suffix(2), ["iCloud", "backup"])
        XCTAssertFalse(heard.model.askUnheard)
        XCTAssertNil(heard.model.receipt)

        let board = SyncEngineBoard()
        XCTAssertNil(TodoistImportModel.hearing(on: board), "the mirror")
        board.show(nil, engine: .own)
        let ask = try XCTUnwrap(TodoistImportModel.hearing(on: board))
        let answered = await ask()
        XCTAssertFalse(answered, "no engine runs here")
    }

    /// Import's own rule: a backup that cannot be written stops it before anything is touched, and the message says why. The
    /// row stays, so Undo can be pressed again.
    func testABackupThatCannotBeWrittenStopsUndoWithNothingRemoved() async throws {
        let road = try await lived("no-backup", ownThingsBefore: false, touched: true)
        let before = try road.rows(), names = try road.names()
        let receipts = try Data(contentsOf: road.receiptURL), record = try Data(contentsOf: road.ledgerURL)
        var full = true
        road.model = road.makeModel(backup: { _ in if full { throw CocoaError(.fileWriteOutOfSpace) } })
        try await road.undo()
        XCTAssertEqual(road.model.message, "Undo stopped before anything was removed: " + CocoaError(.fileWriteOutOfSpace).localizedDescription)
        XCTAssertEqual(try road.rows(), before)
        XCTAssertEqual(try road.names(), names)
        XCTAssertFalse(road.context.hasChanges, "nothing waits to be saved")
        XCTAssertEqual(try Data(contentsOf: road.receiptURL), receipts)
        XCTAssertEqual(try Data(contentsOf: road.ledgerURL), record)
        XCTAssertNotNil(road.model.receipt, "the row stays")
        XCTAssertNil(road.model.undoing)
        full = false
        try await road.undo()
        XCTAssertNil(road.model.receipt)
    }

    // MARK: The orange line

    /// It counts what the receipts' own runs made, open here now: not a checklist line, not a task of his matched by title,
    /// not one ticked here, not a completed task that came as one; and of those, what is no longer open in Todoist.
    func testTheOrangeLineCountsOnlyWhatIsTrue() async throws {
        let road = try await lived("line", ownThingsBefore: true, touched: false)
        try await road.connect(first)
        XCTAssertEqual(road.model.earlierImport, TodoistEarlierImport(open: 42, goneThere: 0, day: day0Words, undos: 1), "the account as it was")
        XCTAssertEqual(road.model.earlierImport?.line, "42 open tasks from your import on \(day0Words) stay as they are here. Import only adds what’s new in Todoist. To take over every change made there, first press “Undo last import” above.")

        // Three weeks on: eight are not open there any more (the one made again there under its old title too).
        try await road.connect(last)
        XCTAssertEqual(road.model.earlierImport?.goneThere, 8)
        // Ticked here, one of the eight leaves both counts; one deleted here leaves the first.
        TaskActions.toggleCompletion(try road.task("Return the drill"), in: road.context, now: now)
        TaskActions.delete(try road.task("Email Sam"), in: road.context)
        try await road.connect(last)
        // (Open there and not here: that one, and three made before the first day that 0.9.21 kept no word of: one reopened
        // since, one in a project unarchived since, one in a project shared since.)
        XCTAssertEqual(road.model.earlierImport, TodoistEarlierImport(open: 40, goneThere: 7, heldBack: 4, day: day0Words, undos: 1))
        XCTAssertEqual(road.model.plan?.account?.alreadyThereThenTitles.sorted(), ["Flat: descale the kettle", "Reopened: fix the tap", "Shelved: write the memoir"])
        XCTAssertEqual(road.model.earlierImport?.line, "40 open tasks from your import on \(day0Words) stay as they are here, though 7 are no longer open in Todoist. Import skips 4 more that are open there but not here. To take over every change made there, first press “Undo last import” above.")

        // A second import from the API, and then the completed ones as a third: the days are no longer one.
        try await road.connectAndImport(last)
        try await road.connectAndImport(last, completed: true)
        try await road.connect(last)
        XCTAssertEqual(road.model.earlierImport, TodoistEarlierImport(open: 46, goneThere: 7, heldBack: 4, day: nil, undos: 3))
        XCTAssertTrue(road.model.earlierImport?.line?.hasPrefix("46 open tasks from your earlier imports stay as they are here, though 7 are no longer open in Todoist.") == true)

        // An answer with a task that could not be read may lack one that is open: nothing is claimed.
        var unreadable = last
        unreadable.items.append(["id": "broken"])
        try await road.connect(unreadable)
        XCTAssertEqual(road.model.earlierImport?.goneThere, 0)
        XCTAssertEqual(road.model.earlierImport?.open, 46)

        // Another account's token: none of them is open there, and the line says so before anything is done.
        var other = MadeUpTodoist()
        other.projects = [MadeUpTodoist.project("inbox", "Inbox", "charcoal", 0)]
        other.add("theirs", "Someone else's task", in: "inbox", added: now)
        try await road.connect(other)
        XCTAssertTrue(road.model.earlierImport?.line?.contains("though 46 are no longer open in Todoist.") == true)

        // The record lost, Import knows them by title only and brings again whatever was renamed or moved since: the line says
        // that. (It is no other device's import, so nothing says to connect elsewhere.)
        try FileManager.default.removeItem(at: road.ledgerURL)
        try await road.connect(last)
        XCTAssertEqual(road.model.earlierImport?.line, "46 open tasks from your earlier imports stay as they are here. Any renamed or moved since comes again. To take over every change made in Todoist, first press “Undo last import” above, 3 times.")
        XCTAssertNil(road.model.plan?.secondDeviceWarning)
        XCTAssertEqual(road.model.plan?.skippedByTitleLine?.contains("other devices"), false)
    }

    /// The import's day as this device writes it, its year only when that is another, and never broken over two lines.
    func testTheDayIsSaidShortAndNeverBroken() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func at(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
        }
        let december = try at(2026, 12, 2)
        let same = TodoistImporter.dayWords(december, now: try at(2026, 12, 27)), later = TodoistImporter.dayWords(december, now: try at(2027, 1, 3))
        XCTAssertEqual(same, december.formatted(.dateTime.month(.abbreviated).day()).replacingOccurrences(of: " ", with: "\u{00A0}"))
        XCTAssertFalse(same.contains("2026"))
        XCTAssertTrue(later.contains("2026"))
        XCTAssertFalse(same.contains(" ") || later.contains(" "), "no space the line can break at")
    }

    /// The line is not part of the plan: a task ticked on the phone while the preview is open never makes Import show the
    /// preview again.
    func testATickElsewhereWhileThePreviewIsOpenDoesNotStopImport() async throws {
        let road = try await lived("ticked", ownThingsBefore: false, touched: false)
        try await road.connect(last)
        TaskActions.toggleCompletion(try road.task("Return the drill"), in: road.context, now: now)
        await road.model.run(context: road.context)
        XCTAssertNil(road.model.previewNote)
        XCTAssertTrue(road.model.message?.hasPrefix("Imported 6 tasks") == true, road.model.message ?? "-")
        XCTAssertNil(road.model.earlierImport, "it goes with the preview")
    }

    // MARK: Reminders

    /// After an import, after Undo and after the import that follows, the card plans the reminders again. Run here as the
    /// app's pass runs them (`NotificationScheduler.reminderPlan` and its diff over what is pending), on a pretend pending
    /// list: the device's own notification centre is never asked. No reminder of a task Undo took is left.
    func testRemindersFollowUndoAndTheImportAfterIt() async throws {
        var early = first
        early["timed"]["due"] = MadeUpTodoist.due(MadeUpTodoist.day(3, from: now) + "T10:00:00")
        early.reminders = [["id": "r0", "item_id": "timed", "type": "relative", "minute_offset": 45]]
        let road = Road("reminders", folder: folder, now: now)
        let pending = Pending()
        road.model = road.makeModel(reschedule: { pending.plan(for: $0) })
        let mine = TaskItem(title: "Mine: ring Grandma", dueDate: now.addingTimeInterval(2 * 86_400), hasDueTime: true)
        mine.reminderOffsetMinutes = 0
        road.context.insert(mine)
        try road.context.save()

        try await road.connectAndImport(early)
        try await pending.wait(for: 1)
        let old = try road.task("Dentist").id.uuidString
        XCTAssertEqual(Set(pending.requests.keys), [old, mine.id.uuidString])
        try await road.undo()
        try await pending.wait(for: 2)
        XCTAssertEqual(Set(pending.requests.keys), [mine.id.uuidString], "the old one's reminder went with it; his own stays")
        try await road.connectAndImport(last)
        try await pending.wait(for: 3)
        let dentist = try road.task("Dentist")
        XCTAssertNotEqual(dentist.id.uuidString, old)
        XCTAssertEqual(Set(pending.requests.keys), [dentist.id.uuidString, mine.id.uuidString], "as Todoist has it now, 30 minutes before")
        XCTAssertEqual(dentist.reminderOffsetMinutes, 30)
    }

    /// A pretend list of pending notifications, brought in line with the store by the app's own plan and diff.
    @MainActor
    final class Pending {
        private(set) var requests: [String: String] = [:]
        private(set) var passes = 0

        func plan(for context: ModelContext, now: Date = Date()) {
            let fetched = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted }))) ?? []
            let items = fetched.filter { $0.dueDate != nil || $0.reminderDate != nil }.map { NotificationPlan.Item($0, now: now) }
            let plan = NotificationScheduler.reminderPlan(tasks: items, settings: .init(remindersOn: true, everyTimedTask: false), now: now)
            let diff = plan.diff(pending: requests)
            for gone in diff.remove { requests[gone] = nil }
            for request in diff.add { requests[request.identifier] = request.fingerprint }
            passes += 1
        }

        /// The card plans them in a task of its own, a moment after its message.
        func wait(for count: Int) async throws {
            for _ in 0..<400 where passes < count { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(passes, count, "the card asked for a pass")
        }
    }

    /// Undo, the open tasks, then connected again for the completed ones: the same.
    func testAfterUndoOpenTasksFirstThenCompleted() async throws {
        let road = try await lived("open-first", ownThingsBefore: true, touched: false)
        try await road.undo()
        try await road.connectAndImport(last)
        try await road.connectAndImport(last, completed: true)
        let done = try road.top().filter(\.isCompleted)
        XCTAssertEqual(done.count, 11)
        XCTAssertEqual(done.filter { $0.project == nil }.count, 0, "in their Groups")
    }

    /// For a friend on the earlier sync (the mirror merges Groups of one name, the oldest staying): a second device that
    /// hears of the new Group before it hears that the old one was deleted files the tasks in the old one, and they
    /// lose their Group when its deletion comes.
    func testOnTheEarlierSyncAGroupMadeAgainCanLoseItsTasks() throws {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        let old = Project(name: "Home"), new = Project(name: "Home")
        old.createdAt = day0
        old.updatedAt = day0
        context.insert(old)
        context.insert(new)
        let task = TaskItem(title: "Book the vet", project: new)
        context.insert(task)
        try context.save()
        try Deduplicator.run(in: context, profileLog: { _, _, _ in }, byName: true)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.id), [old.id], "the older Group stays")
        context.delete(old)
        try context.save()
        XCTAssertNil(task.project, "and its deletion leaves the task in the Inbox")
    }

    // MARK: Building the roads

    /// The first import's day as the preview writes it.
    private var day0Words: String { TodoistImporter.dayWords(day0, now: now) }

    private static let measures = ProcessInfo.processInfo.environment["HITLIST_MEASURE"] == "1"

    /// The account of the last day in an empty store.
    private func truth() async throws -> Road {
        let road = Road("truth", folder: folder, now: now)
        try await road.connectAndImport(last)
        return road
    }

    // MARK: A store and the card over it

    @MainActor
    final class Road {
        let name: String
        let container: ModelContainer
        var context: ModelContext { container.mainContext }
        let receiptURL: URL, ledgerURL: URL
        let now: Date
        var said: [String] = []
        /// The orange line of the last preview imported from.
        var earlierLine: String?
        /// On the app's own engine: what fetches the other devices' changes before Undo. Nil: SwiftData's mirror.
        var hearFirst: (() async -> Bool)?
        lazy var model = makeModel()

        /// The card's model over this store, with harmless closures unless a test brings its own.
        func makeModel(reschedule: @escaping (ModelContext) async -> Void = { _ in },
                       backup: @escaping (ModelContext) throws -> Void = { _ in }) -> TodoistImportModel {
            TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL,
                               reader: TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]), log: { _ in }),
                               backup: backup, reschedule: reschedule, isInMemory: { false }, hearFirst: hearFirst, clock: { [now] in now })
        }

        init(_ name: String, folder: URL, now: Date, container: ModelContainer = ModelContainerFactory.preview()) {
            self.name = name
            self.now = now
            self.container = container
            receiptURL = folder.appending(path: "\(name)-receipts.json")
            ledgerURL = folder.appending(path: "\(name)-ids.json")
        }

        func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }
        func task(_ title: String, file: StaticString = #filePath, line: UInt = #line) throws -> TaskItem {
            try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == title }, "no task \(title)", file: file, line: line)
        }

        /// The first import, on its day, written as 0.9.21 wrote it (`recordsMatches`: as 0.9.22 and later write it).
        func firstImport(_ account: MadeUpTodoist, on day: Date, recordsMatches: Bool = false) async throws {
            account.serve()
            let read = try await TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]), log: { _ in })
                .readAccount(token: "made-up")
            let plan = TodoistAccountMapping.plan(read, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL, receiptURL: receiptURL),
                                                  now: day)
            _ = try await TodoistImporter.run(plan, in: context, now: day, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL)
            if recordsMatches { return }
            // 0.9.21 wrote no mark and no title match (`git show v0.9.21:HITList/Services/Import/TodoistImportLedger.swift`).
            var record = TodoistImportLedger.load(at: ledgerURL)
            record.recordsMatches = false
            record.matchesUnrecordedBefore = nil
            for id in plan.titleMatches.keys { record.tasks.removeValue(forKey: id) }
            try record.save(at: ledgerURL)
        }

        /// As he does it: the token, the read, the preview, Import (once, with what the preview shows).
        func connect(_ account: MadeUpTodoist, completed: Bool = false) async throws {
            account.serve()
            model.openToken()
            model.token = "made-up"
            await model.connect(context: context)
            XCTAssertNil(model.tokenError)
            if completed {
                model.setBringCompleted(true, context: context)
                for _ in 0..<2_000 where model.completedReading != nil { try await Task.sleep(for: .milliseconds(5)) }
                XCTAssertNil(model.completedReading)
            }
        }

        func connectAndImport(_ account: MadeUpTodoist, completed: Bool = false) async throws {
            try await connect(account, completed: completed)
            let plan = try XCTUnwrap(model.plan)
            said.append("button: \(TodoistImportCard.confirmTitle(plan))")
            said += plan.accountNotes.map { "note: \($0)" } + plan.completedNotes.map { "completed: \($0)" }
            said.append("already \(plan.alreadyHereCount), deleted here \(plan.deletedHereCount), same title \(plan.skipped.map(\.title)), held \(plan.account?.alreadyThereThenTitles ?? [])")
            earlierLine = model.earlierImport?.line
            guard plan.hasWork else { said.append("nothing to import"); return }
            await model.run(context: context)
            said.append("said: \(model.message ?? "-")")
        }

        /// Undo last import, as he presses it.
        func undo() async throws {
            model.reloadReceipts()
            XCTAssertNotNil(model.receipt, "Undo last import is offered")
            said.append("undo row: \(model.undoSubtitle)")
            said.append("undo asks: \(model.undoQuestion(context: context))")
            said.append("undo button: \(model.undoButtonTitle(context: context))")
            await model.undoShowingWork(context: context)
            said.append("undo said: \(model.message ?? "-")")
        }

        // MARK: What is here, in words

        func words(_ t: TaskItem) -> String {
            let cal = Calendar.current
            func days(_ date: Date, timed: Bool) -> String {
                let day = timed ? DayAnchor.localDay(of: date, calendar: cal) : DayAnchor.day(of: date, calendar: cal)
                let n = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: DayAnchor.start(of: day, calendar: cal)).day ?? 0
                return n == 0 ? "today" : String(format: "%+d d", n)
            }
            func clock(_ date: Date) -> String {
                let p = cal.dateComponents([.hour, .minute], from: date)
                return String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
            }
            var parts = ["“\(t.title)”", t.isCompleted ? "DONE" : "open", t.project?.name ?? "Inbox"]
            if let due = t.dueDate { parts.append("due " + days(due, timed: t.hasDueTime) + (t.hasDueTime ? " " + clock(due) : "")) }
            if let rule = t.recurrenceRule { parts.append(rule.displayText) }
            if t.priority < 4 { parts.append("p\(t.priority)") }
            if let deadline = t.deadline { parts.append("deadline " + days(deadline, timed: false)) }
            if let offset = t.reminderOffsetMinutes { parts.append("reminds \(offset) min before") }
            if let moment = t.reminderDate { parts.append("reminds " + days(moment, timed: true) + " " + clock(moment)) }
            let labels = t.labelList.map(\.name)
            if !labels.isEmpty { parts.append(labels.map { "@\($0)" }.joined(separator: " ")) }
            let lines = t.orderedSubtasks
            if !lines.isEmpty { parts.append(lines.map { ($0.isCompleted ? "[x] " : "[ ] ") + $0.title }.joined(separator: ", ")) }
            if !t.notes.isEmpty { parts.append("notes “\(t.notes.replacingOccurrences(of: "\n", with: " / "))”") }
            return parts.joined(separator: " · ")
        }

        func top() throws -> [TaskItem] { try fetch(TaskItem.self).filter { $0.parent == nil }.sorted { ($0.title, $0.createdAt) < ($1.title, $1.createdAt) } }
        /// The open tasks, each in words.
        func open() throws -> [String] { try top().filter { !$0.isCompleted }.map(words) }
        func byTitle() throws -> [String: [String]] { Dictionary(grouping: try top(), by: \.title).mapValues { $0.map(words) } }
        /// Groups in order, labels and filters.
        func names() throws -> [[String]] {
            [try fetch(Project.self).sorted { $0.sortOrder < $1.sortOrder }.map(\.name), try fetch(TaskLabel.self).map(\.name).sorted(),
             try fetch(SavedFilter.self).map { "\($0.name): \($0.query)" }.sorted()]
        }
        /// Every task, by id, in words.
        func rows() throws -> [UUID: String] { Dictionary(uniqueKeysWithValues: try fetch(TaskItem.self).map { ($0.id, words($0)) }) }
        /// The lines of the table that are here as Todoist has them.
        func asTodoistHasThem(_ truth: Road) throws -> Set<String> {
            let here = try byTitle(), right = try truth.byTitle()
            return Set(MadeUpTodoist.cases.filter { entry in
                entry.titles.flatMap { here[$0] ?? [] } == entry.titles.flatMap { right[$0] ?? [] }
            }.map(\.what))
        }
    }

    /// A store as his is: the first import 24 days ago, and what he did here while he tried it.
    private func lived(_ name: String, ownThingsBefore: Bool, touched: Bool, recordsMatches: Bool = false) async throws -> Road {
        let road = Road(name, folder: folder, now: now)
        let context = road.context
        if ownThingsBefore {
            // Before the import: a Group and a label of the same names as Todoist's, two tasks of the same titles.
            let work = Project(name: "Work")
            context.insert(work)
            context.insert(TaskLabel(name: "Focus"))
            context.insert(TaskItem(title: "Call the bank", project: work))
            context.insert(TaskItem(title: "Buy stamps"))
            try context.save()
        }
        try await road.firstImport(first, on: day0, recordsMatches: recordsMatches)
        if touched { try live(in: road) }
        return road
    }

    /// Three weeks here, lightly: he ticked, changed, moved and deleted a few of what came, and made things of his own.
    private func live(in road: Road) throws {
        let context = road.context
        let since = day0.addingTimeInterval(86_400)
        TaskActions.toggleCompletion(try road.task("Email Sam"), in: context, now: since)
        TaskActions.toggleCompletion(try road.task("Send the parcel"), in: context, now: since)
        TaskActions.toggleCompletion(try road.task("Buy stamps"), in: context, now: since)
        let lamp = try road.task("Buy a lamp")
        lamp.title = "Buy a reading lamp"
        lamp.touch()
        TaskActions.reschedule(try road.task("Wash the car"), to: now.addingTimeInterval(9 * 86_400), in: context)
        TaskActions.reschedule(try road.task("Call the plumber"), to: now.addingTimeInterval(9 * 86_400), in: context)
        let music = Project(name: "Mine: Music")
        context.insert(music)
        TaskActions.setProject(music, of: try road.task("Learn chords"), in: context)
        TaskActions.delete(try road.task("Cancel the gym"), in: context)
        try TaskActions.addSubtask("Mine: find the screws", to: try road.task("Build the desk"), in: context)
        let stretch = try road.task("Stretch")
        try Flipboard.add(stretch, in: context, now: since)
        _ = Flipboard.flip(stretch, in: context, now: since)
        TaskActions.toggleCompletion(try road.task("Back up the laptop"), in: context, now: since)
        let lease = try road.task("Read the lease")
        let label = TaskLabel(name: "Mine: label")
        context.insert(label)
        lease.labels = (lease.labels ?? []) + [label]
        lease.touch()
        let school = try road.task("Choose a school")
        school.notes = "Mine: the one by the river"
        school.touch()
        let home = try XCTUnwrap(try road.fetch(Project.self).first { $0.name == "Home" })
        context.insert(TaskItem(title: "Mine: sharpen the knives", project: home))
        context.insert(TaskItem(title: "Mine: ring Grandma"))
        context.insert(SavedFilter(name: "Mine: urgent", query: "p1"))
        try context.save()
    }

    private func printTable(_ title: String, _ road: Road, truth: Road) {
        print("218-ROAD \(title)")
        for line in road.said { print("218-SAID \(line)") }
        let here = (try? road.byTitle()) ?? [:], right = (try? truth.byTitle()) ?? [:]
        func joined(_ map: [String: [String]], _ titles: [String]) -> String {
            let found = titles.flatMap { map[$0] ?? [] }
            return found.isEmpty ? "nothing" : found.joined(separator: "  AND  ")
        }
        for entry in MadeUpTodoist.cases {
            let a = joined(here, entry.titles), b = joined(right, entry.titles)
            let mark = a == b ? "=" : "X"
            print("218-ROW \(mark) | \(entry.what) | here: \(a) | Todoist: \(b)")
        }
        print("218-NAMES here \((try? road.names()) ?? []) | Todoist \((try? truth.names()) ?? [])")
    }
}

/// The same roads with iCloud under them: a Mac and a phone, each the app's own engine, on one pretend iCloud.
@MainActor
final class TodoistLastImportEngineTests: XCTestCase {
    typealias Device = SyncEngineTwoDeviceTests.Device
    private var cloud: FakeCloud!
    private var devices: [Device] = []
    private var folder: URL!
    private let now = Date()

    override func setUp() async throws {
        StubTodoist.reset()
        cloud = FakeCloud()
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-218-engine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for device in devices { await device.engine.stop() }
        devices = []
        cloud = nil
        StubTodoist.reset()
        try? FileManager.default.removeItem(at: folder)
    }

    private func device(_ name: String) async -> Device {
        let device = Device(name, cloud: cloud)
        devices.append(device)
        await device.start()
        return device
    }

    /// Undo and the import on the Mac, "sync now" racing the import: the phone ends with what the Mac has, Todoist's open
    /// tasks once each and his own. A change made on a phone before Undo goes with the task; one made after it, on a phone
    /// that has not heard yet, brings the old task back beside the new one (the engine's rule for a change after a deletion).
    func testUndoThenImportOnTheMacReachesThePhone() async throws {
        let day0 = now.addingTimeInterval(-24 * 86_400)
        let mac = await device("Mac"), phone = await device("Phone")
        let truth = TodoistLastImportTests.Road("truth", folder: folder, now: now)
        try await truth.connectAndImport(MadeUpTodoist.later(now: now, day0: day0))
        let road = TodoistLastImportTests.Road("mac", folder: folder, now: now, container: mac.container)
        let onPhone = TodoistLastImportTests.Road("phone", folder: folder, now: now, container: phone.container)
        try await road.firstImport(MadeUpTodoist.dayZero(now: now, day0: day0), on: day0)
        try await mac.sync()
        try await phone.sync()
        XCTAssertEqual(try onPhone.open(), try road.open(), "setup: the phone holds the first import")
        XCTAssertNil(onPhone.model.receipt, "the phone offers no Undo: the receipt is the Mac's")

        // On the phone: a task ticked, one given a time and a reminder, and one of his own in a Group that came, which Undo
        // then keeps (0.9.23 brought nothing added in Todoist since after such an Undo).
        TaskActions.toggleCompletion(try onPhone.task("Email Sam"), in: phone.context, now: now)
        let ink = try onPhone.task("Order ink")
        ink.dueDate = now.addingTimeInterval(2 * 86_400)
        ink.hasDueTime = true
        ink.reminderOffsetMinutes = 0
        ink.touch()
        phone.context.insert(TaskItem(title: "Mine: made on the phone", project: try onPhone.fetch(Project.self).first { $0.name == "Work" }))
        try phone.save()
        let pending = TodoistLastImportTests.Pending()
        pending.plan(for: phone.context)
        XCTAssertEqual(Array(pending.requests.keys), [ink.id.uuidString])
        try await phone.sync()
        try await mac.sync()
        // The phone goes offline: one change before the Mac's Undo, one after it.
        func rename(_ title: String, _ to: String) throws {
            let task = try onPhone.task(title)
            task.title = to
            task.touch()
            try phone.save()
        }
        try rename("Buy a lamp", "Buy a lamp (offline, before)")
        try await Task.sleep(for: .milliseconds(30))
        try await road.undo()
        XCTAssertEqual(try road.top().map(\.title), ["Mine: made on the phone"])
        XCTAssertEqual(try road.fetch(Project.self).map(\.name), ["Work"])
        try await Task.sleep(for: .milliseconds(30))
        try rename("Wash the car", "Wash the car (offline, after)")

        let racing = Task { @MainActor in
            for _ in 0..<8 { try? await mac.engine.core.syncNow(); await Task.yield() }
        }
        try await road.connectAndImport(MadeUpTodoist.later(now: now, day0: day0))
        await racing.value
        for _ in 0..<2 {
            try await mac.sync()
            try await phone.sync()
        }
        try await mac.sync()

        XCTAssertEqual(try onPhone.rows(), try road.rows(), "both devices hold the same")
        XCTAssertEqual(Set(try road.open()).symmetricDifference(try truth.open()).count, 2)
        XCTAssertEqual(try road.top().filter { $0.title.hasPrefix("Wash the car") }.map(\.title), ["Wash the car", "Wash the car (offline, after)"])
        XCTAssertEqual(try road.top().filter { $0.title.hasPrefix("Buy a lamp") }.map(\.title), ["Buy a lamp"])
        XCTAssertEqual(try road.top().filter { $0.title.hasPrefix("Mine: ") }.map { $0.project?.name }, ["Work"])
        // The phone's reminders, planned from what the sync left there: the taken task's is gone, Todoist's is in.
        pending.plan(for: phone.context)
        XCTAssertEqual(Array(pending.requests.keys), [try onPhone.task("Dentist").id.uuidString])

        let records = await cloud.records()
        let live = records.filter { !$0.record.isDeleted }
        XCTAssertEqual(live.filter { $0.record.key.type == "TaskItem" }.count, try road.fetch(TaskItem.self).count)
        let names = Set(live.map(\.record.key.name))
        var dangling: [String] = []
        for record in live {
            for (field, value) in record.record.fields {
                var targets: [String] = []
                switch value {
                case .reference(let name): targets = [name]
                case .referenceList(let list): targets = list
                default: break
                }
                if targets.contains(where: { !names.contains($0) }) { dangling.append(field) }
            }
        }
        XCTAssertEqual(dangling, ["project"], "only the old task that came back points at its deleted Group")
        let statuses = [await mac.status, await phone.status]
        XCTAssertTrue(statuses.allSatisfy(\.isSynced), "\(statuses)")
    }
}

/// How long each step takes with 400 open tasks and 5,000 completed ones, on a store on disk, a Mac and a phone on a
/// pretend iCloud (so without the network). On demand only (`HITLIST_MEASURE=1`, through xcodebuild as
/// `TEST_RUNNER_HITLIST_MEASURE=1`): about four minutes in a Debug build, most of them the engine's whole compares, one for
/// each save that inserts rows. Prints "218-MEASURE …" and judges nothing but the counts.
@MainActor
final class TodoistLastImportScaleTests: XCTestCase {
    typealias Device = SyncEngineTwoDeviceTests.Device

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MEASURE"] == "1", "on demand: HITLIST_MEASURE=1")
    }

    func testFourHundredOpenAndFiveThousandCompleted() async throws {
        StubTodoist.reset()
        let folder = FileManager.default.temporaryDirectory.appending(path: "todoist-218-scale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { StubTodoist.reset(); try? FileManager.default.removeItem(at: folder) }
        let now = Date(), day0 = now.addingTimeInterval(-24 * 86_400)
        let cloud = FakeCloud()
        func disk(_ name: String) -> ModelContainer {
            ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList-r218-\(name).store"), useCloudKit: false).container
        }
        let mac = Device("Mac", cloud: cloud, container: disk("mac")), phone = Device("Phone", cloud: cloud, container: disk("phone"))
        mac.engine.echo = nil
        phone.engine.echo = nil
        await mac.start()
        await phone.start()
        let road = TodoistLastImportTests.Road("mac", folder: folder, now: now, container: mac.container)

        var clock = ContinuousClock.now
        @discardableResult func lap(_ what: String) -> Double {
            let end = ContinuousClock.now
            let d = (end - clock).components
            let seconds = Double(d.seconds) + Double(d.attoseconds) / 1e18
            print(String(format: "218-MEASURE %@: %.2f s", what, seconds))
            clock = ContinuousClock.now
            return seconds
        }
        final class Saves: @unchecked Sendable { var at: [Date] = [] }
        let saves = Saves()
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: mac.context, queue: nil) { _ in saves.at.append(Date()) }
        defer { NotificationCenter.default.removeObserver(token) }
        func gaps(_ what: String) {
            let g = zip(saves.at.dropFirst(), saves.at).map { $0.timeIntervalSince($1) }
            print(String(format: "218-MEASURE   %@: %d saves, longest between two %.2f s", what, saves.at.count, g.max() ?? 0))
            saves.at = []
        }

        // The named backup as the app takes it, timed inside each Undo and each import.
        let backups = folder.appending(path: "Backups")
        let settings = "todoist-218-scale-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: settings))
        defer { defaults.removePersistentDomain(forName: settings) }
        road.model = road.makeModel(backup: { context in
            let start = Date()
            let kept = try TodoistImportBackup.take(context: context, directory: backups, owns: true, defaults: defaults)
            let bytes = kept.flatMap { try? Data(contentsOf: $0).count } ?? 0
            print(String(format: "218-MEASURE   the backup first: %.2f s, %d bytes", Date().timeIntervalSince(start), bytes))
        })

        let first = MadeUpTodoist.big(open: 400, completed: 5_000, now: now, day0: day0, later: false)
        let last = MadeUpTodoist.big(open: 400, completed: 5_000, now: now, day0: day0, later: true)
        clock = ContinuousClock.now
        try await road.firstImport(first, on: day0)
        lap("the first import, 400 open (read, plan, write)"); gaps("first import")
        try await road.connect(first, completed: true)
        lap("connect, read 5,000 completed from the stub, plan")
        XCTAssertEqual(road.model.plan?.completed.count, 5_000)
        await road.model.run(context: road.context)
        lap("import 5,000 completed"); gaps("completed import")
        try await mac.sync()
        lap("the Mac's sync after it (no network)")
        try await phone.sync()
        lap("the phone's sync after it (no network)")

        try await road.undo()
        lap("Undo of 5,000 completed (the main thread held)"); gaps("Undo of 5,000")
        try await mac.sync(); lap("the Mac's sync after it"); try await phone.sync(); lap("the phone's sync after it")
        try await road.undo()
        lap("Undo of 400 open (the main thread held)"); gaps("Undo of 400")
        try await mac.sync(); lap("the Mac's sync after it"); try await phone.sync(); lap("the phone's sync after it")
        XCTAssertEqual(try road.fetch(TaskItem.self).count, 0)

        try await road.connect(last, completed: true)
        lap("connect again, read 5,000 completed, plan")
        let plan = try XCTUnwrap(road.model.plan)
        print("218-MEASURE   the button says \(TodoistImportCard.confirmTitle(plan))")
        await road.model.run(context: road.context)
        lap("import of both"); gaps("import of both")
        try await mac.sync(); lap("the Mac's sync after it"); try await phone.sync(); lap("the phone's sync after it")
        XCTAssertEqual(try phone.context.fetchCount(FetchDescriptor<TaskItem>()), try mac.context.fetchCount(FetchDescriptor<TaskItem>()))
        // And once more, nothing new.
        try await road.connect(last, completed: false)
        lap("connect once more, plan (nothing new)")
        let start = Date()
        let line = try TodoistImporter.earlierImport(in: road.context, account: try XCTUnwrap(road.model.account), receiptURL: road.receiptURL,
                                                     ledgerURL: road.ledgerURL, now: now)
        print(String(format: "218-MEASURE   the orange line's count alone: %.3f s (%@)", Date().timeIntervalSince(start), line?.line ?? "-"))
        for line in road.said { print("218-MEASURE said \(line)") }
        let bytes = [road.receiptURL, road.ledgerURL].map { (try? Data(contentsOf: $0).count) ?? 0 }
        print("218-MEASURE   receipts \(bytes[0]) bytes, record \(bytes[1]) bytes; iCloud \(await cloud.records().filter { !$0.record.isDeleted }.count) live, \(await cloud.records().filter(\.record.isDeleted).count) markers")
        await mac.engine.stop()
        await phone.engine.stop()
    }
}

extension MadeUpTodoist {
    /// A plain account of some size: `open` tasks (a tenth repeating, a third dated, a tenth with two sub-tasks) over 25
    /// projects and 20 labels, and `completed` completed ones over three years. `later`: three weeks on, a quarter of the
    /// open ones completed and as many new, half of the rest re-dated.
    static func big(open: Int, completed: Int, now: Date, day0: Date, later: Bool) -> MadeUpTodoist {
        var a = MadeUpTodoist()
        a.projects = [project("inbox", "Inbox", "charcoal", 0)]
        for n in 1...25 { a.projects.append(project("p\(n)", "Project \(n)", "blue", n)) }
        for n in 1...20 { a.labels.append(label("l\(n)", "label-\(n)", "teal", n)) }
        let old = day0.addingTimeInterval(-40 * 86_400)
        for n in 0..<open {
            let gone = later && n % 4 == 0
            let id = gone ? "new-\(n)" : "t\(n)"
            a.add(id, gone ? "New task \(n)" : "Task \(n)", in: n % 5 == 0 ? "inbox" : "p\(1 + n % 25)", added: gone ? now.addingTimeInterval(-86_400) : old) { row in
                row["priority"] = 1 + n % 4
                if n % 3 == 0 { row["labels"] = ["label-\(1 + n % 20)"] }
                if n % 5 == 0 { row["description"] = "A note of ordinary length, as a real task has." }
                if n % 10 == 0 { row["due"] = due(day(1 + n % 9, from: later ? now : day0), "every 9 days", every: true) }
                else if n % 3 == 0 { row["due"] = due(day(n % 30, from: later && n % 2 == 0 ? now : day0)) }
            }
            if n % 10 == 1 {
                for k in 0..<2 { a.add("\(id)-\(k)", "Step \(k)", in: n % 5 == 0 ? "inbox" : "p\(1 + n % 25)", added: old) { $0["parent_id"] = id } }
            }
        }
        for n in 0..<completed {
            let at = day0.addingTimeInterval(-Double(n + 1) * 5.2 * 3600)
            var row = Row()
            row["id"] = "done-\(n)"
            row["project_id"] = n % 5 == 0 ? "inbox" : "p\(1 + n % 25)"
            row["content"] = "Finished thing \(n)"
            row["priority"] = 1 + n % 4
            row["checked"] = true
            row["labels"] = n % 7 == 0 ? ["label-\(1 + n % 20)"] : [String]()
            row["completed_at"] = moment(at)
            row["added_at"] = moment(at.addingTimeInterval(-86_400 * 3))
            row["description"] = n % 5 == 0 ? "Notes for thing \(n)" : ""
            if let json = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) { a.completed.append(.init(moment: at, workspace: nil, json: json)) }
        }
        return a
    }
}

/// A made-up Todoist account (no real person's tasks) in the shapes the sync endpoint and the completed listing are
/// documented to answer, on the day of a first import (`dayZero`) and 24 days later (`later`).
struct MadeUpTodoist: @unchecked Sendable {
    typealias Row = [String: Any]
    var projects: [Row] = []
    var sections: [Row] = []
    var items: [Row] = []
    var labels: [Row] = []
    var filters: [Row] = []
    var reminders: [Row] = []
    var notes: [Row] = []
    var archived: [Row] = []
    var completed: [TodoistCompletedFixture.Entry] = []

    struct Case {
        var what: String
        /// Every title the thing has had, in Todoist or here.
        var titles: [String]
        init(_ what: String, _ titles: String...) { self.what = what; self.titles = titles }
    }

    /// One line of the table each.
    static let cases: [Case] = [
        Case("Unchanged", "Pay the water bill"),
        Case("Completed in Todoist", "Return the drill"),
        Case("Deleted in Todoist", "Look at bikes"),
        Case("Renamed in Todoist", "Fix the shelf", "Fix the shelf in the hall"),
        Case("Given another date", "Renew the insurance"),
        Case("Date taken off", "Sort the photos"),
        Case("Given a time and a reminder", "Dentist"),
        Case("Moved to another project", "Order ink"),
        Case("Moved to a new project", "Plant the bulbs"),
        Case("Moved into a new section", "Draft the deck"),
        Case("Priority and label changed", "Write the review"),
        Case("Description changed", "Book the hall"),
        Case("Comment added", "Ask the landlord"),
        Case("Deadline changed", "File the claim"),
        Case("Repeat rolled on", "Water the plants"),
        Case("Timed repeat rolled on", "Standup"),
        Case("Repeat's words changed", "Change the sheets"),
        Case("Repeat ended for good", "Take the antibiotics"),
        Case("Sub-tasks: one done, one renamed, one deleted, one added", "Pack for the trip", "Sunscreen", "USB-C charger"),
        Case("Sub-task given a date of its own", "Plan the party", "Invitations"),
        Case("Parent completed with its sub-tasks", "Clean the garage", "Sweep", "Boxes"),
        Case("Plain task given sub-tasks", "Groceries", "Milk", "Eggs"),
        Case("Sub-task made a task of its own", "Paint the fence", "Buy brushes"),
        Case("Task put under another", "Buy paint rollers"),
        Case("Its project archived", "Pack the tent"),
        Case("Its project deleted", "Call the contractor"),
        Case("Its project renamed", "Pay the club fees"),
        Case("Its label renamed", "Reply from the council"),
        Case("Its label deleted", "Read the manual"),
        Case("New, in a project that came", "New: book the vet"),
        Case("New, in a new project", "New: prune the roses"),
        Case("New, with sub-tasks", "New: kitchen quote"),
        Case("Completed, and made again with the same title", "Haircut"),
        Case("Completed on the first day, reopened since", "Reopened: fix the tap"),
        Case("In a project archived then, unarchived since", "Shelved: write the memoir"),
        Case("In a project shared with him since", "Flat: descale the kettle"),
        Case("Completed here, open in Todoist", "Email Sam"),
        Case("Renamed here", "Buy a lamp", "Buy a reading lamp"),
        Case("Given another date here", "Wash the car"),
        Case("Moved here to a Group of his", "Learn chords"),
        Case("Deleted here, open in Todoist", "Cancel the gym"),
        Case("Checklist line added here", "Build the desk"),
        Case("Made a Flipboard switch here", "Stretch"),
        Case("Repeat completed here, not there", "Back up the laptop"),
        Case("His label put on it here", "Read the lease"),
        Case("Notes written here", "Choose a school"),
        Case("Completed here and in Todoist", "Send the parcel"),
        Case("Given another date in both", "Call the plumber"),
        Case("His own task of the same title and Group", "Call the bank"),
        Case("His own of the same title, completed here", "Buy stamps"),
        Case("His own task in a Group that came", "Mine: sharpen the knives"),
        Case("His own task in the Inbox", "Mine: ring Grandma"),
    ]

    // MARK: Dates as Todoist writes them

    static func day(_ n: Int, from base: Date) -> String {
        let cal = Calendar.current
        let p = cal.dateComponents([.year, .month, .day], from: cal.date(byAdding: .day, value: n, to: base) ?? base)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    static func moment(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
    static func due(_ date: String, _ words: String = "", every: Bool = false) -> Row {
        ["date": date, "string": words.isEmpty ? date : words, "lang": "en", "is_recurring": every]
    }

    // Small typed builders: a long literal of mixed values is what the runner's older compiler gives up on.
    static func project(_ id: String, _ name: String, _ color: String, _ order: Int) -> Row {
        var row = Row()
        row["id"] = id; row["name"] = name; row["color"] = color; row["child_order"] = order; row["inbox_project"] = id == "inbox"
        return row
    }
    static func archived(_ id: String, _ name: String) -> Row {
        var row = Row()
        row["id"] = id; row["name"] = name; row["is_archived"] = true
        return row
    }
    static func section(_ id: String, _ name: String, in project: String, _ order: Int) -> Row {
        var row = Row()
        row["id"] = id; row["name"] = name; row["project_id"] = project; row["section_order"] = order
        return row
    }
    static func label(_ id: String, _ name: String, _ color: String, _ order: Int) -> Row {
        var row = Row()
        row["id"] = id; row["name"] = name; row["color"] = color; row["item_order"] = order
        return row
    }
    static func filter(_ id: String, _ name: String, _ query: String, _ color: String, _ order: Int) -> Row {
        var row = label(id, name, color, order)
        row["query"] = query
        return row
    }

    // MARK: Editing

    subscript(_ id: String) -> Row {
        get { items.first { $0["id"] as? String == id } ?? [:] }
        set { if let i = items.firstIndex(where: { $0["id"] as? String == id }) { items[i] = newValue } }
    }

    mutating func add(_ id: String, _ content: String, in project: String, added: Date, _ edit: (inout Row) -> Void = { _ in }) {
        var row = Row()
        row["id"] = id
        row["project_id"] = project
        row["content"] = content
        row["priority"] = 1
        row["labels"] = [String]()
        row["child_order"] = items.count + 1
        row["added_at"] = Self.moment(added)
        row["checked"] = false
        edit(&row)
        items.append(row)
    }

    /// Completed in Todoist: it leaves the sync's answer and is in the completed listing.
    mutating func complete(_ id: String, at moment: Date) {
        var row = self[id]
        items.removeAll { $0["id"] as? String == id }
        row["checked"] = true
        row["completed_at"] = Self.moment(moment)
        guard let json = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
        completed.append(.init(moment: moment, workspace: nil, json: json))
    }

    mutating func delete(_ id: String) { items.removeAll { $0["id"] as? String == id } }

    // MARK: Serving

    /// The sync endpoint's full answer, the read to catch up (nothing changed), the archived listing and the completed one.
    func serve() {
        var user = Row()
        user["id"] = "me"
        user["inbox_project_id"] = "inbox"
        user["lang"] = "en"
        user["joined_at"] = Self.moment(Date().addingTimeInterval(-1_200 * 86_400))
        var counted = Row()
        counted["project_id"] = "home"
        counted["completed_items"] = completed.count
        var full = Row()
        full["sync_token"] = "made-up-1"
        full["full_sync"] = true
        full["user"] = user
        full["completed_info"] = [counted]
        let lists: [String: [Row]] = ["projects": projects, "sections": sections, "items": items, "labels": labels, "filters": filters,
                                      "reminders": reminders, "notes": notes]
        for (name, list) in lists { full[name] = list }
        let sync = (try? JSONSerialization.data(withJSONObject: full)) ?? Data()
        let archivedPage = (try? JSONSerialization.data(withJSONObject: ["results": archived, "next_cursor": NSNull()] as Row)) ?? Data()
        let entries = completed.sorted { $0.moment > $1.moment }
        StubTodoist.answer = { request in
            switch request.url?.path {
            case "/api/v1/projects/archived": return (200, archivedPage)
            case "/api/v1/tasks/completed/by_completion_date": return (200, TodoistCompletedFixture.page(for: request.url!, from: entries, pageSize: 200))
            default:
                return StubTodoist.body(of: request).contains("sync_token=%2A") ? (200, sync)
                    : (200, Data(#"{"sync_token":"made-up-2","full_sync":false,"items":[],"projects":[]}"#.utf8))
            }
        }
    }

    // MARK: The day of the first import

    static func dayZero(now: Date, day0: Date) -> MadeUpTodoist {
        var a = MadeUpTodoist()
        let old = day0.addingTimeInterval(-40 * 86_400)
        a.projects = [project("inbox", "Inbox", "charcoal", 0), project("home", "Home", "green", 1), project("work", "Work", "blue", 2),
                      project("trip", "Trip", "teal", 3), project("gone", "Kitchen refit", "red", 4), project("club", "Club", "orange", 5)]
        a.archived = [archived("shelved", "Shelved")]
        a.sections = [section("s-week", "This week", in: "work", 1)]
        a.labels = [label("l1", "Focus", "teal", 1), label("l2", "Waiting", "grey", 2), label("l3", "Extra", "red", 3)]
        a.filters = [filter("f1", "Hot", "p1", "red", 1), filter("f2", "Week", "7 days", "blue", 2), filter("f3", "Old one", "p4", "grey", 3)]

        a.add("same", "Pay the water bill", in: "home", added: old) { $0["due"] = due(day(30, from: day0)) }
        a.add("done", "Return the drill", in: "home", added: old) { $0["due"] = due(day(3, from: day0)) }
        a.add("deleted", "Look at bikes", in: "home", added: old)
        a.add("renamed", "Fix the shelf", in: "home", added: old)
        a.add("redated", "Renew the insurance", in: "home", added: old) { $0["due"] = due(day(5, from: day0)) }
        a.add("undated", "Sort the photos", in: "home", added: old) { $0["due"] = due(day(2, from: day0)) }
        a.add("timed", "Dentist", in: "home", added: old) { $0["due"] = due(day(26, from: day0)) }
        a.add("moved", "Order ink", in: "home", added: old)
        a.add("moved-new", "Plant the bulbs", in: "home", added: old)
        a.add("sectioned", "Draft the deck", in: "work", added: old)
        a.add("priority", "Write the review", in: "work", added: old)
        a.add("described", "Book the hall", in: "home", added: old) { $0["description"] = "Ask for Friday" }
        a.add("commented", "Ask the landlord", in: "home", added: old)
        a.add("deadline", "File the claim", in: "work", added: old) { $0["deadline"] = ["date": day(10, from: day0), "lang": "en"] as Row }
        a.add("rolled", "Water the plants", in: "home", added: old) { $0["due"] = due(day(1, from: day0), "every 3 days", every: true) }
        a.add("standup", "Standup", in: "work", added: old) { $0["due"] = due(day(1, from: day0) + "T09:30:00", "every day at 09:30", every: true) }
        a.add("rewords", "Change the sheets", in: "home", added: old) { $0["due"] = due(day(4, from: day0), "every 7 days", every: true) }
        a.add("ended", "Take the antibiotics", in: "home", added: old) { $0["due"] = due(day(0, from: day0), "every day", every: true) }
        a.add("pack", "Pack for the trip", in: "home", added: old)
        for (n, line) in ["Passport", "Charger", "Socks", "Adapter"].enumerated() {
            a.add("pack-\(n)", line, in: "home", added: old) { $0["parent_id"] = "pack" }
        }
        a.add("party", "Plan the party", in: "home", added: old)
        a.add("party-0", "Invitations", in: "home", added: old) { $0["parent_id"] = "party" }
        a.add("party-1", "Cake", in: "home", added: old) { $0["parent_id"] = "party" }
        a.add("garage", "Clean the garage", in: "home", added: old)
        a.add("garage-0", "Sweep", in: "home", added: old) { $0["parent_id"] = "garage" }
        a.add("garage-1", "Boxes", in: "home", added: old) { $0["parent_id"] = "garage" }
        a.add("groceries", "Groceries", in: "home", added: old)
        a.add("fence", "Paint the fence", in: "home", added: old)
        a.add("fence-0", "Buy brushes", in: "home", added: old) { $0["parent_id"] = "fence" }
        a.add("rollers", "Buy paint rollers", in: "home", added: old)
        a.add("tent", "Pack the tent", in: "trip", added: old)
        a.add("contractor", "Call the contractor", in: "gone", added: old)
        a.add("fees", "Pay the club fees", in: "club", added: old)
        a.add("council", "Reply from the council", in: "home", added: old) { $0["labels"] = ["Waiting"] }
        a.add("manual", "Read the manual", in: "home", added: old) { $0["labels"] = ["Extra"] }
        a.add("haircut", "Haircut", in: "home", added: old) { $0["due"] = due(day(1, from: day0)) }
        // Things only he will touch.
        a.add("sam", "Email Sam", in: "work", added: old)
        a.add("lamp", "Buy a lamp", in: "home", added: old)
        a.add("car", "Wash the car", in: "home", added: old) { $0["due"] = due(day(28, from: day0)) }
        a.add("chords", "Learn chords", in: "home", added: old)
        a.add("gym", "Cancel the gym", in: "home", added: old)
        a.add("desk", "Build the desk", in: "home", added: old)
        a.add("stretch", "Stretch", in: "home", added: old) { $0["due"] = due(day(0, from: day0), "every day", every: true) }
        a.add("backup", "Back up the laptop", in: "work", added: old) { $0["due"] = due(day(1, from: day0), "every 7 days", every: true) }
        a.add("lease", "Read the lease", in: "home", added: old)
        a.add("school", "Choose a school", in: "home", added: old)
        a.add("parcel", "Send the parcel", in: "home", added: old)
        a.add("plumber", "Call the plumber", in: "home", added: old) { $0["due"] = due(day(2, from: day0)) }
        a.add("bank", "Call the bank", in: "work", added: old)
        a.add("stamps", "Buy stamps", in: "inbox", added: old)
        // Completed long before the first import, as the completed listing has them.
        for n in 0..<3 {
            a.add("ancient-\(n)", "Done before \(n)", in: "home", added: old)
            a.complete("ancient-\(n)", at: day0.addingTimeInterval(Double(-20 - n) * 86_400))
        }
        return a
    }

    // MARK: 24 days later

    static func later(now: Date, day0: Date) -> MadeUpTodoist {
        var a = dayZero(now: now, day0: day0)
        let old = day0.addingTimeInterval(-40 * 86_400), since = day0.addingTimeInterval(5 * 86_400)
        // Projects, sections, labels, filters.
        a.projects.removeAll { ["trip", "gone"].contains($0["id"] as? String) }
        a.archived = [archived("trip", "Trip")]
        a.projects = a.projects.map { row in
            var row = row
            if row["id"] as? String == "club" { row["name"] = "Rugby Club" }
            return row
        }
        a.projects += [project("shelved", "Shelved", "grey", 6), project("garden", "Garden", "lime_green", 7), project("flat", "Flat", "violet", 8)]
        a.sections.append(section("s-next", "Next", in: "work", 2))
        a.labels = [label("l1", "Focus", "teal", 1), label("l2", "On hold", "grey", 2), label("l4", "Errand run", "blue", 4)]
        a.filters = [filter("f1", "Hot", "p1 | p2", "red", 1), filter("f2", "Week", "7 days", "blue", 2), filter("f4", "New one", "p3", "green", 4)]
        a.items.removeAll { ["trip", "gone"].contains($0["project_id"] as? String) }

        // What changed.
        a.complete("done", at: day0.addingTimeInterval(4 * 86_400))
        a.delete("deleted")
        a["renamed"]["content"] = "Fix the shelf in the hall"
        a["redated"]["due"] = due(day(6, from: now))
        a["undated"]["due"] = nil
        a["timed"]["due"] = due(day(5, from: now) + "T14:15:00")
        a.reminders = [["id": "r1", "item_id": "timed", "type": "relative", "minute_offset": 30]]
        a["moved"]["project_id"] = "work"
        a["moved-new"]["project_id"] = "garden"
        a["sectioned"]["section_id"] = "s-next"
        a["priority"]["priority"] = 4
        a["priority"]["labels"] = ["Focus"]
        a["described"]["description"] = "They only have Saturday"
        a.notes = [["id": "n1", "item_id": "commented", "content": "She says yes", "posted_at": moment(since)]]
        a["deadline"]["deadline"] = ["date": day(12, from: now), "lang": "en"] as Row
        a["rolled"]["due"] = due(day(2, from: now), "every 3 days", every: true)
        a["standup"]["due"] = due(day(1, from: now) + "T09:30:00", "every day at 09:30", every: true)
        a["rewords"]["due"] = due(day(4, from: now), "every 14 days", every: true)
        a.complete("ended", at: day0.addingTimeInterval(7 * 86_400))
        a.complete("pack-0", at: day0.addingTimeInterval(3 * 86_400))
        a["pack-1"]["content"] = "USB-C charger"
        a.delete("pack-2")
        a.add("pack-9", "Sunscreen", in: "home", added: since) { $0["parent_id"] = "pack" }
        a["party-0"]["due"] = due(day(3, from: now))
        for id in ["garage", "garage-0", "garage-1"] { a.complete(id, at: day0.addingTimeInterval(9 * 86_400)) }
        a.add("groceries-0", "Milk", in: "home", added: since) { $0["parent_id"] = "groceries" }
        a.add("groceries-1", "Eggs", in: "home", added: since) { $0["parent_id"] = "groceries" }
        a["fence-0"]["parent_id"] = nil
        a["rollers"]["parent_id"] = "fence"
        a["council"]["labels"] = ["On hold"]
        a["manual"]["labels"] = [String]()
        a.complete("haircut", at: day0.addingTimeInterval(86_400))
        a.complete("parcel", at: day0.addingTimeInterval(2 * 86_400))
        a["stretch"]["due"] = due(day(0, from: now), "every day", every: true)
        a["backup"]["due"] = due(day(1, from: now), "every 7 days", every: true)
        a["plumber"]["due"] = due(day(4, from: now))

        // What is new to HITList.
        a.add("vet", "New: book the vet", in: "home", added: since) { $0["due"] = due(day(2, from: now)) }
        a.add("roses", "New: prune the roses", in: "garden", added: since)
        a.add("quote", "New: kitchen quote", in: "home", added: since)
        a.add("quote-0", "Measure", in: "home", added: since) { $0["parent_id"] = "quote" }
        a.add("haircut-2", "Haircut", in: "home", added: since) { $0["due"] = due(day(20, from: now)) }
        a.add("tap", "Reopened: fix the tap", in: "home", added: old)
        a.add("memoir", "Shelved: write the memoir", in: "shelved", added: old)
        a.add("kettle", "Flat: descale the kettle", in: "flat", added: old)
        return a
    }
}
