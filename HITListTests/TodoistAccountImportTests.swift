import XCTest
import SwiftData
import SwiftUI
import HITListCore
@testable import HITList

/// Brief 187: the bundled account (`TodoistAccountFixture.json`, written from Todoist's documented shapes) through the
/// reviewed path: plan, backup, batches, receipt, the device's record of Todoist ids, undo. Every file goes to a
/// temporary place: the hosted tests share the real app's container, and its receipt is not theirs to touch.
@MainActor
final class TodoistAccountImportTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var receiptURL: URL!
    private var ledgerURL: URL!
    private let now = Date()

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
        let folder = FileManager.default.temporaryDirectory.appending(path: "todoist-187-\(UUID().uuidString)")
        receiptURL = folder.appending(path: "receipt.json")
        ledgerURL = folder.appending(path: "ids.json")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: receiptURL.deletingLastPathComponent())
        container = nil
        context = nil
    }

    private func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }
    private func account() throws -> TodoistAccount { try TodoistAccountFixture.account(now: now) }

    private func plan(_ account: TodoistAccount, sectionsAsLabels: Bool = true) throws -> TodoistPlan {
        TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL),
                                   options: TodoistImportOptions(sectionsAsLabels: sectionsAsLabels), now: now)
    }

    @discardableResult
    private func run(_ plan: TodoistPlan, backup: (ModelContext) throws -> Void = { _ in },
                     save: (ModelContext) throws -> Void = { try $0.save() }) async throws -> TodoistImporter.Receipt {
        try await TodoistImporter.run(plan, in: context, now: now, backup: backup, receiptURL: receiptURL, ledgerURL: ledgerURL, save: save)
    }

    private func task(_ title: String, file: StaticString = #filePath, line: UInt = #line) throws -> TaskItem {
        try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == title }, "no task \(title)", file: file, line: line)
    }

    // MARK: Rule 13: a receipt written by 0.9.11 to 0.9.20 still reads

    /// Encoded by the Receipt exactly as 0.9.20 declares it (`TodoistImporter.swift` at fb4a7ff5), before this change.
    static let receiptFrom0920 = #"{"taskIDs":["11111111-1111-4111-8111-111111111111","22222222-2222-4222-8222-222222222222"],"groupIDs":["44444444-4444-4444-8444-444444444444"],"checklistIDs":["33333333-3333-4333-8333-333333333333"],"date":785000000.5,"labelIDs":["55555555-5555-4555-8555-555555555555"]}"#

    func testRule13_AReceiptWrittenBy0920StillReadsAndUndoes() throws {
        try FileManager.default.createDirectory(at: receiptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.receiptFrom0920.utf8).write(to: receiptURL)
        let receipt = try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertEqual(receipt.taskIDs.map(\.uuidString), ["11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"])
        XCTAssertEqual(receipt.checklistIDs.count, 1)
        XCTAssertEqual(receipt.date, Date(timeIntervalSinceReferenceDate: 785_000_000.5))
        XCTAssertNil(receipt.filterIDs)
        XCTAssertNil(receipt.runID)
        XCTAssertEqual(receipt.summary, "2 tasks, 1 Group, 1 label")
        // Its tasks, made as 0.9.20 made them, are undone as before.
        let task = TaskItem(title: "From 0.9.20")
        task.id = receipt.taskIDs[0]
        context.insert(task)
        try context.save()
        let undone = try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertEqual(undone.tasks, 1)
        XCTAssertEqual(try fetch(TaskItem.self).count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path), "an old receipt touches no record of ids")
    }

    // MARK: The fixture, whole

    func testTheFixtureAccountComesInWhole() async throws {
        let plan = try plan(account())
        // Round 2: Reading list before Errands by `order_key`, the workspace's project after his own.
        XCTAssertEqual(plan.projects.map(\.name), ["Inbox", "Home", "Kitchen", "Pantry", "Garden", "Work", "Work / Admin",
                                                   "Side Project", "Side Project / Admin", "Reading list", "Errands", "Launch"])
        XCTAssertEqual(plan.taskCount, 52)
        XCTAssertEqual(plan.checklistLineCount, 3)
        XCTAssertEqual(plan.subtasksAsTasks, 2)
        XCTAssertEqual(plan.unreadDates.map(\.title), ["Someday, a sailing course"])
        XCTAssertEqual(Set(plan.unreadRepeats.map(\.title)), ["Take out the recycling", "Jeden Tag zehn Minuten üben"])
        XCTAssertEqual(plan.filters.map(\.name), ["Today and overdue", "Urgent work", "Waiting on others", "Next 7 days", "This week at work",
                                                  "Launch this week"])
        XCTAssertEqual(plan.filters.map(\.query), ["( today | overdue ) & ! @Waiting", "(#Work | #\"Work / Admin\") & ( p1 | p2 )",
                                                   "@Waiting & ! #Inbox", "7 days & ! recurring", "#Work & @\"This week\"", "#Launch & 7 days"])
        XCTAssertEqual(plan.filtersLeft.map(\.name), ["Yesterday and today", "Mine", "Calls", "Anything at home", "Before next week"])
        let report = try XCTUnwrap(plan.account)
        XCTAssertEqual(report.archivedProjects, ["2019 Taxes", "Old apartment"])
        XCTAssertEqual(report.completedLeft, 169)
        XCTAssertEqual(report.projectComments, 1)
        XCTAssertEqual(report.unreadLines, ["1 task could not be read", "1 reminder could not be read"])
        XCTAssertEqual([report.remindersAsOffset, report.remindersAsMoment, report.remindersAsPlace, report.remindersInNotes,
                        report.remindersPast], [4, 3, 2, 4, 1])
        XCTAssertEqual(report.timedWithoutReminder, 4)
        XCTAssertEqual(report.autoReminderMinutes, 30)
        XCTAssertEqual(report.flipboardTasks, 2)
        XCTAssertEqual(report.clampedTitles, 1)
        XCTAssertEqual(report.tasksWithoutProject, 1)

        let receipt = try await run(plan)
        XCTAssertEqual(receipt.taskIDs.count, 52)
        XCTAssertEqual(receipt.checklistIDs.count, 3)
        XCTAssertEqual(receipt.groupIDs.count, 11)
        XCTAssertEqual(receipt.madeFilterIDs.count, 6)
        XCTAssertNotNil(receipt.runID)

        // Rule 6: Groups in Todoist's order, with the nearest palette colour.
        let groups = try fetch(Project.self).sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(groups.map(\.name), ["Home", "Kitchen", "Pantry", "Garden", "Work", "Work / Admin", "Side Project",
                                            "Side Project / Admin", "Reading list", "Errands", "Launch"])
        typealias P = TodoistColors.Palette
        XCTAssertEqual(groups.map(\.colorHex), [P.green, P.orange, P.yellow, P.green, P.blue, P.purple, P.purple, P.brown, P.teal, P.red, P.red])
        XCTAssertNil(try task("Call the dentist").project, "Todoist's Inbox is HITList's Inbox")
        XCTAssertEqual(try task("Submit expenses").project?.name, "Work / Admin")
        XCTAssertNil(try fetch(TaskItem.self).first { $0.title == "Get the deposit back" }, "an archived project's tasks stay in Todoist")
        XCTAssertNil(try fetch(TaskItem.self).first { $0.title == "An old thing, done" }, "completed tasks stay in Todoist")

        // Rule 9: every personal label, worn or not, with its colour; Flipboard's own label with its stable id.
        let labels = try fetch(TaskLabel.self)
        XCTAssertEqual(Set(labels.map(\.name)), ["Focus", "Phone", "Waiting", "someday", "flipboard", "Weekend", "This week", "Later",
                                                 "family", "Pharmacy"])
        XCTAssertEqual(labels.first { $0.name == "someday" }?.colorHex, P.pink, "worn by nothing (a heading loses its labels), made anyway")
        XCTAssertEqual(labels.first { $0.name == "Focus" }?.colorHex, P.teal)
        XCTAssertEqual(labels.first { $0.name == "flipboard" }?.id, Flipboard.labelID)
        XCTAssertFalse(receipt.labelIDs.contains(Flipboard.labelID), "Flipboard's label is the app's: Undo never takes it")
        XCTAssertTrue(FlipboardSwitch.hasLabel(try task("Brush the dog").labelList.map(\.name)))

        // Rule 5: dates exactly.
        let calendar = Calendar.current
        let dentist = try task("Call the dentist")
        XCTAssertFalse(dentist.hasDueTime)
        XCTAssertEqual(DayAnchor.day(of: try XCTUnwrap(dentist.dueDate), calendar: calendar),
                       DayAnchor.localDay(of: calendar.date(byAdding: .day, value: 1, to: now)!, calendar: calendar))
        let standup = try task("Standup")
        XCTAssertTrue(standup.hasDueTime)
        XCTAssertEqual(calendar.dateComponents([.hour, .minute], from: try XCTUnwrap(standup.dueDate)), DateComponents(hour: 9, minute: 30))
        XCTAssertEqual(standup.recurrenceRule, .weekdays)
        let madrid = try task("Call the Madrid office")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(utc.component(.hour, from: try XCTUnwrap(madrid.dueDate)), 13, "the moment, wherever this device is")
        XCTAssertEqual(try task("Water the plants").recurrenceRule, RecurrenceRule(frequency: .daily, interval: 3))
        XCTAssertLessThan(try XCTUnwrap(try task("Water the plants").dueDate), calendar.startOfDay(for: now), "overdue stays overdue")
        XCTAssertNil(try task("Take out the recycling").recurrenceRule)
        XCTAssertTrue(try task("Take out the recycling").notes.hasPrefix("Todoist repeat: every other workday"))

        // Rule 7: priority, deadline, duration, assignee, sections as labels, sub-tasks, the title's @.
        let report2 = try task("Finish the quarterly report")
        XCTAssertEqual(report2.priorityValue, .p1)
        XCTAssertNotNil(report2.deadline)
        XCTAssertTrue(report2.notes.contains("Duration in Todoist: 90 minutes"))
        XCTAssertEqual(Set(report2.labelList.map(\.name)), ["Focus", "This week"])
        XCTAssertTrue(try task("Draft the budget").notes.contains("Assigned in Todoist to Sam"))
        XCTAssertEqual(try task("Groceries").orderedSubtasks.map(\.title), ["Bread", "Bread › Sourdough", "Eggs"])
        XCTAssertTrue(try task("Ask about allergies").notes.contains("Under: Groceries"))
        XCTAssertNotNil(try fetch(TaskItem.self).first { $0.title == "Email @sam about the move" })
        let long = try XCTUnwrap(try fetch(TaskItem.self).first { $0.title.hasPrefix("Long pasted note:") })
        XCTAssertEqual(long.title.count, TaskLimits.titleCharacters, "shortened, and counted in the preview")

        // Rule 8: the offset, the moment, the place, the notes.
        XCTAssertEqual(standup.reminderOffsetMinutes, 10)
        XCTAssertTrue(standup.notes.contains("Also reminded in Todoist: 1 hour before"))
        XCTAssertEqual(try task("Finish the quarterly report").reminderOffsetMinutes, 1440)
        XCTAssertEqual(try task("Call the Madrid office").reminderOffsetMinutes, 0, "at its time, Todoist's own")
        XCTAssertNotNil(dentist.reminderDate)
        XCTAssertNil(try task("Pay rent").reminderOffsetMinutes, "a day without a time cannot hold an offset")
        XCTAssertTrue(try task("Pay rent").notes.contains("Also reminded in Todoist: 30 minutes before"))
        XCTAssertEqual(try task("Pick up the prescription").locationName, "Pharmacy on Main")
        let books = try task("Return the library books")
        XCTAssertEqual(books.locationName, "Home")
        XCTAssertTrue(books.notes.contains("Todoist reminded on leaving Home."))
        XCTAssertTrue(books.notes.contains("Also reminded in Todoist: arriving at City Library"))
        let gift = try task("Buy a birthday gift")
        XCTAssertNotNil(gift.reminderDate)
        XCTAssertGreaterThan(try XCTUnwrap(gift.reminderDate), now, "the past one is dropped, the first to come kept")

        // Rule 10: saved filters, parsed, in Todoist's order and colours.
        let filters = try fetch(SavedFilter.self).sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(filters.map(\.name), plan.filters.map(\.name))
        for filter in filters { XCTAssertNil(FilterQuery.validate(filter.query), filter.query) }
        XCTAssertEqual(filters.first?.colorHex, P.red)

        // Rule 11: comments with their day, an attachment as its name and link.
        let lease = try task("Read the lease")
        XCTAssertTrue(lease.notes.hasPrefix("Pages 3 to 5\nThe \"pets\" clause\n"))
        XCTAssertTrue(lease.notes.contains(": The landlord says pets are fine"))
        XCTAssertTrue(lease.notes.contains(": Signed copy attached Attachment: lease-signed.pdf https://example.com/files/lease-signed.pdf"))
        XCTAssertTrue(try task("Groceries").notes.contains("Eggs: A dozen"))
        XCTAssertFalse(try task("Finish the quarterly report").notes.contains("A deleted comment"))
        XCTAssertTrue(try task("Finish the quarterly report").notes.contains("Numbers are in the shared sheet"))
    }

    // MARK: Rule 2: the token is written nowhere

    func testRule2_NothingTheImportWritesHoldsTheTokenOrTheAddress() async throws {
        let lines = LogLines()
        StubTodoist.reset()
        StubTodoist.answer = { request in
            request.url?.path == "/api/v1/projects/archived" ? (200, Data(TodoistAccountFixture.archivedPage.utf8))
                : (200, (try? TodoistAccountFixture.data()) ?? Data())
        }
        defer { StubTodoist.reset() }
        let client = TodoistAPIClient(session: TodoistAPIClient.makeSession(protocolClasses: [StubTodoist.self]), log: { lines.append($0) })
        let secret = "a-real-looking-token-0000000000000000000000"
        let account = try await client.readAccount(token: secret)
        let plan = try plan(account)
        try await run(plan)
        let receiptText = try String(contentsOf: receiptURL, encoding: .utf8)
        let ledgerText = try String(contentsOf: ledgerURL, encoding: .utf8)
        for marker in [secret, TodoistAccountFixture.tokenMarker, "fixture-person@example.com", "sam@example.com"] {
            XCTAssertFalse(receiptText.contains(marker), marker)
            XCTAssertFalse(ledgerText.contains(marker), marker)
            XCTAssertFalse(String(describing: plan).contains(marker), marker)
            XCTAssertFalse(String(describing: account).contains(marker), marker)
            XCTAssertFalse(plan.leftBehindText.contains(marker), marker)
            XCTAssertFalse(lines.all.contains { $0.contains(marker) }, marker)
            for task in try fetch(TaskItem.self) { XCTAssertFalse(task.notes.contains(marker) || task.title.contains(marker), marker) }
        }
        XCTAssertNil(UserDefaults.standard.dictionaryRepresentation().values.first { "\($0)".contains(secret) }, "not in settings")
    }

    // MARK: Rule 12: nothing twice

    func testRule12_TwiceInARowTheSecondBringsNothing() async throws {
        try await run(plan(account()))
        let counts = (try fetch(TaskItem.self).count, try fetch(Project.self).count, try fetch(TaskLabel.self).count, try fetch(SavedFilter.self).count)
        let second = try plan(account())
        XCTAssertEqual(second.taskCount, 0)
        XCTAssertEqual(second.account?.alreadyBrought, 55, "52 tasks and 3 checklist lines, by their Todoist ids")
        XCTAssertEqual(second.alreadyHereCount, 55)
        XCTAssertEqual(second.filtersAlreadyHere, 6)
        XCTAssertEqual(second.labelsToMake, [])
        XCTAssertEqual(second.groupsToMake, [])
        XCTAssertFalse(second.hasWork, "the card's button says Nothing new to import")
        XCTAssertEqual(TodoistImportCard.confirmTitle(second), "Nothing new to import")
        XCTAssertEqual((try fetch(TaskItem.self).count, try fetch(Project.self).count, try fetch(TaskLabel.self).count,
                        try fetch(SavedFilter.self).count) == counts, true)
    }

    func testRule12_AgainLaterOnlyWhatIsNewEvenWhereHeRenamedMovedOrCompleted() async throws {
        try await run(plan(account()))
        // Since: he renamed Work to Job and the label Focus to Deep work, moved one task, completed another, deleted one.
        try XCTUnwrap(try fetch(Project.self).first { $0.name == "Work" }).name = "Job"
        try XCTUnwrap(try fetch(TaskLabel.self).first { $0.name == "Focus" }).name = "Deep work"
        try task("Plan the offsite").project = nil
        try task("Learn the new expense tool").title = "Learn the expense tool (renamed)"
        try task("Clean the windows").isCompleted = true
        context.delete(try task("Rice"))
        try context.save()
        // And Todoist has one task more, in Work, wearing Focus, and one more sub-task under Groceries.
        var later = try account()
        var new = TodoistAccount.Item(id: "w-99", projectID: "p-work", content: "New since the first import")
        new.labels = ["Focus"]
        new.childOrder = 99
        var newChild = TodoistAccount.Item(id: "k-99", projectID: "p-kitchen", content: "Butter")
        newChild.parentID = "k-01"
        newChild.childOrder = 9
        later.items += [new, newChild]
        let third = try plan(later)
        XCTAssertEqual(third.tasks.map(\.title), ["Butter", "New since the first import"])
        XCTAssertEqual(third.tasks.last?.groupName, "Job", "the Group it went to before, renamed since")
        XCTAssertEqual(third.tasks.last?.labels, ["Deep work"], "the label it made before, renamed since")
        XCTAssertTrue(third.tasks.first?.notes.contains("Under: Groceries") == true, "new under what came before: a task of its own")
        XCTAssertEqual(third.groupsToMake, [])
        try await run(third)
        XCTAssertEqual(try fetch(Project.self).filter { $0.name == "Work" }.count, 0, "no Work made again")
        XCTAssertNil(try fetch(TaskItem.self).first { $0.title == "Rice" }, "what he deleted is not brought back")
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title == "Plan the offsite" }.count, 1)
    }

    // MARK: Rule 13: undo

    func testRule13_UndoTakesBackEverythingTheRunMadeAndNothingElse() async throws {
        let mine = TaskItem(title: "My own task")
        context.insert(mine)
        let myFilter = SavedFilter(name: "Mine before", query: "p1")
        context.insert(myFilter)
        try context.save()
        let receipt = try await run(plan(account()))
        // After the import: something of his own in a Group the import made, and one filter edited.
        let kitchen = try XCTUnwrap(try fetch(Project.self).first { $0.name == "Kitchen" })
        context.insert(TaskItem(title: "Added later", project: kitchen))
        let urgent = try XCTUnwrap(try fetch(SavedFilter.self).first { $0.name == "Urgent work" })
        urgent.query = "p1"
        urgent.updatedAt = urgent.createdAt.addingTimeInterval(60)
        try context.save()

        let undone = try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        XCTAssertEqual(undone, TodoistImporter.Undone(tasks: 52, groups: 10, labels: 9, kept: 1, filters: 5, filtersKept: 1))
        XCTAssertEqual(Set(try fetch(TaskItem.self).map(\.title)), ["My own task", "Added later"])
        XCTAssertEqual(try fetch(Project.self).map(\.name), ["Kitchen"])
        XCTAssertEqual(Set(try fetch(SavedFilter.self).map(\.name)), ["Mine before", "Urgent work"])
        XCTAssertEqual(try fetch(TaskLabel.self).map(\.id), [Flipboard.labelID], "Flipboard's own label stays")
        XCTAssertNil(TodoistImporter.loadReceipt(at: receiptURL))
        // The run's ids are forgotten, but for what stays here (round 2): the Group holding his task, the filter he edited.
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(ledger.tasks, [:])
        XCTAssertEqual(Array(ledger.labels.keys), ["flipboard"],
                       "the Flipboard's own label is in no receipt: it stays, and stays known (round 3: Undo forgets what the receipt names)")
        XCTAssertEqual(Array(ledger.groups.keys), ["p-kitchen"])
        XCTAssertEqual(Array(ledger.filters.keys), ["f-2"])
        XCTAssertEqual(TodoistImportModel.undoneMessage(undone),
                       "Removed 52 tasks, 10 Groups, 9 labels, 5 filters from the last import. 1 Group or label that now holds something of yours stayed. 1 filter you edited since stayed.")
        // And it can come in again, into the Kitchen Group that stayed; the filter he edited is not brought again.
        let again = try plan(account())
        XCTAssertEqual(again.taskCount, 52)
        XCTAssertEqual(again.filtersAlreadyHere, 1)
        XCTAssertFalse(again.groupsToMake.contains("Kitchen"))
    }

    func testRule13_UndoForgetsOnlyItsOwnRunsIds() async throws {
        var first = try account()
        first.items = first.items.filter { $0.projectID == "p-reading" }
        try await run(plan(first))
        let second = try await run(plan(account()))
        try TodoistImporter.undo(second, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(Set(ledger.tasks.keys), ["r-01", "r-02", "r-03", "r-04", "r-05"], "the first run's ids stay")
        XCTAssertEqual(try fetch(TaskItem.self).count, 5)
    }

    // MARK: Rule 14: the write path stays the reviewed one

    func testRule14_TheBackupRunsBeforeTheFirstRecord() async throws {
        var tasksAtBackup = -1
        var groupsAtBackup = -1
        try await run(plan(account()), backup: { context in
            tasksAtBackup = try context.fetch(FetchDescriptor<TaskItem>()).count
            groupsAtBackup = try context.fetch(FetchDescriptor<Project>()).count
        })
        XCTAssertEqual(tasksAtBackup, 0)
        XCTAssertEqual(groupsAtBackup, 0)
        struct Refused: Error {}
        let fresh = ModelContainerFactory.preview()
        context = fresh.mainContext
        try? FileManager.default.removeItem(at: ledgerURL)
        try? FileManager.default.removeItem(at: receiptURL)
        do {
            try await run(plan(account()), backup: { _ in throw Refused() })
            XCTFail("a failed backup stops the import")
        } catch is Refused {}
        XCTAssertEqual(try fetch(TaskItem.self).count + (try fetch(Project.self).count) + (try fetch(SavedFilter.self).count), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path), "no ids remembered")
        XCTAssertFalse(FileManager.default.fileExists(atPath: receiptURL.path), "no receipt")
        _ = fresh
    }

    func testRule14_AStopPartWayLeavesUndoAndTheIdsOfWhatWasSavedOnly() async throws {
        var big = TodoistAccount()
        big.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true)]
        big.items = (1...120).map { n in
            var item = TodoistAccount.Item(id: "t\(n)", projectID: "inbox", content: "Task number \(n)")
            item.childOrder = n
            return item
        }
        big.filters = [TodoistAccount.Filter(id: "f", name: "Urgent", query: "p1")]
        struct DiskFull: Error {}
        var saves = 0
        do {
            try await run(plan(big), save: { context in
                saves += 1
                if saves == 2 { throw DiskFull() }
                try context.save()
            })
            XCTFail("the second batch's save fails")
        } catch let stopped as TodoistImporter.Stopped {
            XCTAssertEqual(stopped.written, 50)
        }
        XCTAssertEqual(try fetch(TaskItem.self).count, 50)
        XCTAssertEqual(try fetch(SavedFilter.self).count, 0, "the filters come at the end: none saved")
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(ledger.tasks.count, 50, "only what was saved is remembered")
        XCTAssertEqual(ledger.filters, [:])
        let receipt = try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertEqual(receipt.taskIDs.count, 50)
        // The next connection brings the other seventy and the filter, nothing twice.
        let next = try plan(big)
        XCTAssertEqual(next.taskCount, 70)
        XCTAssertEqual(next.filters.count, 1)
        // Undo of the stopped run takes its fifty back and forgets their ids.
        XCTAssertEqual(try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL).tasks, 50)
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL), TodoistImportLedger())
    }

    func testAnImportFromTheFilesTouchesNoRecordOfIds() async throws {
        let plan = TodoistMapping.plan(try TodoistFiles.projects(from: TodoistFixture.files),
                                       existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL))
        try await run(plan)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledgerURL.path))
    }

    // MARK: Rules 6 and 9: the colours are HITList's

    func testEveryColourInTheTableIsOneOfThePalettes() {
        let palette = Set(Color.palette.map(\.hex))
        for (name, hex) in TodoistColors.table { XCTAssertTrue(palette.contains(hex), "\(name) → \(hex)") }
        XCTAssertEqual(Set(TodoistColors.table.values).count, palette.count, "every colour of the palette is someone's nearest")
    }

    // MARK: Rule 2 and 3, in the card's model

    private struct Reader: TodoistAccountReading {
        var result: Result<TodoistAccount, TodoistAPIError>
        func readAccount(token: String) async throws -> TodoistAccount { try result.get() }
    }

    /// Round 2 (B3): the model with harmless closures and temporary files; what it asked for is counted.
    private var backups = 0
    private var reschedules = 0
    private func model(_ reader: Reader) -> TodoistImportModel {
        TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: reader,
                           backup: { [unowned self] _ in backups += 1 },
                           reschedule: { [unowned self] _ in reschedules += 1 },
                           isInMemory: { false })
    }

    func testTheModelForgetsTheTokenOnceReadAndSaysWhyInPlainWords() async throws {
        let failing = model(Reader(result: .failure(.wrongToken)))
        failing.openToken()
        failing.token = "secret-token-value"
        await failing.connect(context: context)
        XCTAssertEqual(failing.tokenError, TodoistAPIError.wrongToken.errorDescription)
        XCTAssertEqual(failing.phase, .idle)
        XCTAssertNil(failing.plan)
        XCTAssertEqual(failing.token, "secret-token-value", "kept in the field to try again while the card is open")
        failing.closeToken()
        XCTAssertEqual(failing.token, "", "the card closed: forgotten")

        let model = model(Reader(result: .success(try account())))
        model.openToken()
        model.token = "secret-token-value"
        await model.connect(context: context)
        XCTAssertEqual(model.token, "", "read once, then forgotten")
        XCTAssertFalse(model.showToken)
        XCTAssertEqual(model.phase, .preview)
        XCTAssertEqual(model.plan?.taskCount, 52)
        await model.run(context: context)
        XCTAssertEqual(model.message, "Imported 52 tasks, 11 Groups, 9 labels, 6 filters from Todoist.")
        XCTAssertNotNil(model.receipt)
        XCTAssertEqual(backups, 1, "the backup it was given, not the app's")
        for _ in 0..<20 where reschedules == 0 { await Task.yield() }
        XCTAssertEqual(reschedules, 1, "the reminders' planning it was given, not the app's")
        XCTAssertFalse((model.message ?? "").contains("secret"))
        XCTAssertEqual(TodoistImportModel.readError(CancellationError()), "The read stopped before Todoist answered.")
        struct Odd: Error {}
        XCTAssertEqual(TodoistImportModel.readError(Odd()), "HITList could not plan what Todoist sent. Nothing was written.")
    }
}

/// Brief 187, round 2: the data reviewer's tests (`TodoistReview187DataTests`, its commit eff549f3), each adapted to the
/// supervisor's ruling where the ruling chose otherwise, and a test for each ruling the review had none for. Every file
/// is in a temporary folder and every closure the model takes is harmless: on the Mac the test host is the real app.
@MainActor
final class TodoistRound2ImportTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var folder: URL!
    private var receiptURL: URL!
    private var ledgerURL: URL!
    private let now = Date()

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-rev187-\(UUID().uuidString)")
        receiptURL = folder.appending(path: "receipts/receipt.json")
        ledgerURL = folder.appending(path: "ids.json")
        try FileManager.default.createDirectory(at: receiptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: receiptURL.deletingLastPathComponent().path)
        try? FileManager.default.removeItem(at: folder)
        container = nil
        context = nil
    }

    private func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }
    private func account() throws -> TodoistAccount { try TodoistAccountFixture.account(now: now) }
    private func plan(_ account: TodoistAccount, ledger: URL? = nil) throws -> TodoistPlan {
        TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledger ?? ledgerURL), now: now)
    }
    @discardableResult
    private func run(_ plan: TodoistPlan, ledger: URL? = nil, at date: Date? = nil,
                     save: (ModelContext) throws -> Void = { try $0.save() },
                     progress: (Int) -> Void = { _ in }) async throws -> TodoistImporter.Receipt {
        try await TodoistImporter.run(plan, in: context, now: date ?? now, backup: { _ in }, receiptURL: receiptURL,
                                      ledgerURL: ledger ?? ledgerURL, save: save, progress: progress)
    }
    private func undo(_ receipt: TodoistImporter.Receipt) throws -> TodoistImporter.Undone {
        try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
    }
    private func task(_ title: String) throws -> TaskItem {
        try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == title }, "no task \(title)")
    }
    private func withNewItem(_ id: String, in project: String, _ content: String) throws -> TodoistAccount {
        var later = try account()
        var item = TodoistAccount.Item(id: id, projectID: project, content: content)
        item.childOrder = 99
        later.items.append(item)
        return later
    }

    private struct Reader: TodoistAccountReading {
        var account: TodoistAccount
        func readAccount(token: String) async throws -> TodoistAccount { account }
    }
    private var backups = 0
    private var reschedules = 0
    private var inMemory = false
    private func model() throws -> TodoistImportModel {
        TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: Reader(account: try account()),
                           backup: { [unowned self] _ in backups += 1 },
                           reschedule: { [unowned self] _ in reschedules += 1 },
                           isInMemory: { [unowned self] in inMemory })
    }
    private func connected() async throws -> TodoistImportModel {
        let model = try model()
        model.openToken()
        model.token = "a stand-in token"
        await model.connect(context: context)
        XCTAssertEqual(model.phase, .preview)
        return model
    }

    // MARK: A1: Undo goes back one import at a time

    /// F1, as ruled: a second connection never takes away the Undo of the first.
    func testF1_UndoGoesBackOneImportAtATime() async throws {
        let first = try await run(plan(account()))
        let second = try await run(plan(withNewItem("w-99", in: "p-work", "New since the first import")), at: now.addingTimeInterval(86_400))
        XCTAssertEqual(second.taskIDs.count, 1)
        XCTAssertEqual(TodoistImporter.loadReceipts(at: receiptURL), [first, second])
        let undoneSecond = try undo(try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL)))
        XCTAssertEqual(undoneSecond.tasks, 1)
        XCTAssertEqual(TodoistImporter.loadReceipt(at: receiptURL), first, "the run before becomes the last")
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.parent == nil }.count, first.taskIDs.count)
        let undoneFirst = try undo(try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL)))
        XCTAssertEqual(undoneFirst.tasks, first.taskIDs.count)
        XCTAssertEqual(try fetch(TaskItem.self).count, 0)
        XCTAssertNil(TodoistImporter.loadReceipt(at: receiptURL))
        let left = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertTrue(left.tasks.isEmpty && left.filters.isEmpty && left.groups.isEmpty)
        XCTAssertEqual(Array(left.labels.keys), ["flipboard"], "the Flipboard's own label is in no receipt: it stays, and stays known")
    }

    func testTheUndoRowAndQuestionNameTheRunAndWhatGoesAndStays() async throws {
        let model = try await connected()
        await model.run(context: context)
        let first = try XCTUnwrap(model.receipt)
        XCTAssertTrue(model.undoSubtitle.hasPrefix(first.date.formatted(date: .abbreviated, time: .shortened) + ": 52 tasks"), model.undoSubtitle)
        let again = try await connected()
        XCTAssertEqual(again.plan?.taskCount, 0, "nothing new")
        let later = TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL,
                                       reader: Reader(account: try withNewItem("w-99", in: "p-work", "New since")),
                                       backup: { _ in }, reschedule: { _ in }, isInMemory: { false })
        later.openToken()
        later.token = "a stand-in token"
        await later.connect(context: context)
        await later.run(context: context)
        XCTAssertEqual(later.receipts.count, 2)
        XCTAssertTrue(later.undoSubtitle.hasSuffix(": 1 task. Then the import before it"), later.undoSubtitle)
        XCTAssertTrue(later.undoQuestion.contains("Its tasks go, even ones completed or changed since. A task holding a checklist line you added stays, and so does a Group or label that holds something of yours."), later.undoQuestion)
        XCTAssertTrue(later.undoQuestion.hasSuffix("Earlier imports stay; Undo takes them back one at a time." + TodoistImportModel.undoWaitSentence + TodoistImportModel.undoBackupSentence))
        later.undo(context: context)
        XCTAssertEqual(later.receipt, first, "after it, the run before is the last")
        later.undo(context: context)
        XCTAssertNil(later.receipt)
        XCTAssertEqual(try fetch(TaskItem.self).count, 0)
    }

    /// The backup before an import has a name of its own, which neither the day's backup nor a second import replaces,
    /// and the daily rotation never takes away.
    func testTheBackupBeforeAnImportHasANameOfItsOwn() throws {
        let backups = folder.appending(path: "backups")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9, minute: 5, second: 7))!
        let daily = try LocalBackup.write(Data("before".utf8), in: backups, now: morning)
        let kept = try TodoistImportBackup.keep(daily, at: morning)
        XCTAssertEqual(kept.lastPathComponent, "HITList before Todoist import 2026-12-02 09-05-07.json")
        // The day's ordinary backup later, and a second import that day.
        let afternoon = morning.addingTimeInterval(5 * 3600)
        let laterDaily = try LocalBackup.write(Data("after".utf8), in: backups, now: afternoon)
        try TodoistImportBackup.keep(laterDaily, at: afternoon)
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "before", "the day's backup did not replace it")
        XCTAssertEqual(TodoistImportBackup.kept(in: backups).map(\.lastPathComponent),
                       ["HITList before Todoist import 2026-12-02 09-05-07.json", "HITList before Todoist import 2026-12-02 14-05-07.json"])
        for day in 1...20 { try LocalBackup.write(Data("day".utf8), in: backups, now: afternoon.addingTimeInterval(Double(day) * 86_400)) }
        XCTAssertEqual(LocalBackup.backups(in: backups).count, LocalBackup.keep)
        XCTAssertEqual(TodoistImportBackup.kept(in: backups).count, 2, "never rotated away")
    }

    // MARK: A2: Undo keeps a task holding a line of his

    /// F5, as ruled: the imported task holding his line stays, counted as kept, with its lines.
    func testF5_UndoKeepsATaskHoldingHisOwnChecklistLine() async throws {
        let receipt = try await run(plan(account()))
        let report = try task("Finish the quarterly report")
        let mine = try TaskActions.addSubtask("Ask Sam for the slides", to: report, in: context)
        let myID = mine.id, reportID = report.id
        let undone = try undo(receipt)
        XCTAssertEqual(undone.tasksKept, 1)
        XCTAssertEqual(undone.tasks, receipt.taskIDs.count - 1)
        XCTAssertNotNil(try fetch(TaskItem.self).first { $0.id == myID }, "his own line stays")
        XCTAssertNotNil(try fetch(TaskItem.self).first { $0.id == reportID }, "and the task holding it")
        XCTAssertTrue(TodoistImportModel.undoneMessage(undone).contains("1 task holding a checklist line you added stayed."))
        // It stays known, so the next connection does not bring it again.
        XCTAssertEqual(try plan(account()).tasks.map(\.title).filter { $0 == "Finish the quarterly report" }, [])
    }

    // MARK: B1: a second device

    /// F3, as ruled: no record here and tasks already here by title: the preview says so in one line.
    func testF3_ASecondDeviceIsWarnedInOneLineThatCannotBeMissed() async throws {
        try await run(plan(account()))
        try task("Clean the windows").isCompleted = true
        try context.save()
        let onPhone = try plan(account(), ledger: folder.appending(path: "other-device-ids.json"))
        let line = try XCTUnwrap(onPhone.secondDeviceWarning)
        XCTAssertTrue(line.hasPrefix("This device has not imported from Todoist before, yet 51 of the 52 tasks it would bring are already here."), line)
        XCTAssertTrue(line.contains("importing here adds again whatever was renamed, moved or completed there since: import on one device."))
        XCTAssertNil(try plan(account()).secondDeviceWarning, "the device that imported has its record")
    }

    /// The plan is made again at the press of Import; one that differs shows the preview again and writes nothing.
    func testImportPlansAgainAtThePressAndWritesNothingWhenTheStoreChanged() async throws {
        let model = try await connected()
        let shown = try XCTUnwrap(model.plan)
        // Another device's sync brings a task of the same title into the same Group while the preview is open.
        let work = Project(name: "Work")
        context.insert(work)
        context.insert(TaskItem(title: "Standup", project: work))
        try context.save()
        await model.run(context: context)
        XCTAssertEqual(model.phase, .preview)
        XCTAssertEqual(model.previewNote, "Your tasks changed since this preview was made: 1 task it would have brought is here now. It is shown again as it is now, and nothing was written: look it over and press Import again.")
        XCTAssertNotEqual(model.plan, shown)
        XCTAssertEqual(model.plan?.taskCount, shown.taskCount - 1)
        XCTAssertNil(model.receipt, "nothing written")
        XCTAssertEqual(backups, 0, "not even the backup")
        XCTAssertEqual(try fetch(TaskItem.self).count, 1)
        await model.run(context: context)
        XCTAssertEqual(model.receipt?.taskIDs.count, shown.taskCount - 1, "the second press imports what it showed")
    }

    // MARK: B2: the record of ids maps Todoist ids to HITList ids

    /// F2, as ruled: what was deleted here since is counted apart, and still not brought.
    func testF2_WhatIsNoLongerHereIsCountedApartAndNotBroughtAgain() async throws {
        try await run(plan(account()))
        let all = try fetch(TaskItem.self).filter { $0.parent == nil }
        let lines = try fetch(TaskItem.self).count - all.count
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(ledger.tasks["w-01"]?.id, try task("Standup").id, "Todoist id to HITList id")
        for task in all { context.delete(task) }
        try context.save()
        let again = try plan(account())
        XCTAssertEqual(again.alreadyHereCount, 0)
        XCTAssertEqual(again.deletedHereCount, all.count + lines, "tasks and checklist lines, by their Todoist ids")
        XCTAssertEqual(again.taskCount, 0, "not brought again")
        XCTAssertTrue(again.leftBehindText.contains("Brought before and deleted here since, not brought again: \(all.count + lines)"))
    }

    func testARecordWrittenByTheFirstRoundStillReads() throws {
        let run = UUID()
        let old = #"{"tasks":{"w-01":"\#(run.uuidString)"},"filters":{"f-1":"\#(run.uuidString)"},"groups":{},"labels":{}}"#
        try Data(old.utf8).write(to: ledgerURL)
        let ledger = TodoistImportLedger.load(at: ledgerURL)
        XCTAssertEqual(ledger.tasks["w-01"], .init(run: run, id: nil))
        XCTAssertEqual(try ledger.brought(in: context).taskIDs, ["w-01"], "an id with no place counts as here")
    }

    // MARK: C1: the in-memory fallback

    /// F6, as ruled: nothing is read, imported or undone there, and one sentence says why; its files are not the
    /// real store's either.
    func testF6_InTheInMemoryFallbackNothingIsReadImportedOrUndone() async throws {
        let real = TodoistImporter.receiptURL, realLedger = TodoistImportLedger.url
        ModelContainerFactory.isRunningInMemory = true
        XCTAssertNotEqual(TodoistImporter.receiptURL, real)
        XCTAssertNotEqual(TodoistImportLedger.url, realLedger)
        ModelContainerFactory.isRunningInMemory = false

        let receipt = try await run(plan(account()))
        let model = try model()
        inMemory = true
        model.openToken()
        XCTAssertFalse(model.showToken)
        XCTAssertEqual(model.message, TodoistImportModel.inMemorySentence)
        model.token = "a stand-in token"
        await model.connect(context: context)
        XCTAssertNil(model.plan, "nothing read")
        XCTAssertEqual(model.tokenError, TodoistImportModel.inMemorySentence)
        XCTAssertEqual(model.token, "")
        model.load(TodoistFixture.files, context: context)
        XCTAssertNil(model.plan)
        model.undo(context: context)
        XCTAssertEqual(model.receipt, receipt, "nothing undone")
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.parent == nil }.count, receipt.taskIDs.count)
    }

    // MARK: C2: a run stamps only the Groups it made

    /// F1b.
    func testF1b_UndoingASecondRunLeavesTheFirstRunsGroupsKnown() async throws {
        try await run(plan(account()))
        try XCTUnwrap(try fetch(Project.self).first { $0.name == "Work" }).name = "Job"
        try context.save()
        let second = try await run(plan(withNewItem("r-99", in: "p-reading", "A new book")))
        try undo(second)
        XCTAssertNotNil(TodoistImportLedger.load(at: ledgerURL).groups["p-work"], "the first run's Group for Work is known")
        let third = try plan(withNewItem("w-99", in: "p-work", "New in Work"))
        XCTAssertEqual(third.groupsToMake, [])
        XCTAssertEqual(third.tasks.first { $0.todoistID == "w-99" }?.groupName, "Job")
    }

    // MARK: C3: the receipt names a batch before the store saves it

    /// F4, as ruled: a receipt that cannot be written stops the batch before the store saves it; the receipt on disk
    /// still undoes the earlier import exactly, and no saved task is in no receipt.
    func testF4_AReceiptThatCannotBeWrittenStopsTheBatchBeforeItIsSaved() async throws {
        var small = try account()
        small.items = small.items.filter { $0.projectID == "p-reading" }
        let first = try await run(plan(small))
        var big = TodoistAccount()
        big.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true)]
        big.items = (1...60).map { n in
            var item = TodoistAccount.Item(id: "t\(n)", projectID: "inbox", content: "Task number \(n)")
            item.childOrder = n
            return item
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: receiptURL.deletingLastPathComponent().path)
        var stoppedAfter = -1
        do { try await run(plan(big)) } catch let stopped as TodoistImporter.Stopped { stoppedAfter = stopped.written }
        XCTAssertEqual(stoppedAfter, 0)
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.title.hasPrefix("Task number") }.count, 0, "nothing saved in no receipt")
        XCTAssertEqual(TodoistImporter.loadReceipt(at: receiptURL), first)
    }

    /// A save that fails after the receipt named its batch: the batch is taken back and the receipt keeps only what
    /// was saved; Undo passes over ids it does not find.
    func testAFailedSaveLeavesTheReceiptNamingOnlyWhatWasSaved() async throws {
        var big = TodoistAccount()
        big.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true)]
        big.items = (1...120).map { n in
            var item = TodoistAccount.Item(id: "t\(n)", projectID: "inbox", content: "Task number \(n)")
            item.childOrder = n
            return item
        }
        struct Full: Error {}
        var saves = 0
        do {
            try await run(plan(big), save: { context in
                saves += 1
                if saves == 2 { throw Full() }
                try context.save()
            })
        } catch let stopped as TodoistImporter.Stopped { XCTAssertEqual(stopped.written, 50) }
        let receipt = try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertEqual(receipt.taskIDs.count, 50)
        XCTAssertEqual(try undo(receipt).tasks, 50)
        var ghost = receipt
        ghost.taskIDs = [UUID()]
        XCTAssertEqual(try undo(ghost).tasks, 0, "an id it does not find is passed over")
    }

    // MARK: C4: one import at a time

    func testOneImportAtATime() async throws {
        var big = TodoistAccount()
        big.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true)]
        big.items = (1...120).map { n in
            var item = TodoistAccount.Item(id: "t\(n)", projectID: "inbox", content: "Task number \(n)")
            item.childOrder = n
            return item
        }
        let bigPlan = try plan(big)
        var started = false
        let receiptURL = self.receiptURL!, ledgerURL = self.ledgerURL!, context = self.context!, now = self.now
        let first = Task { @MainActor in
            try await TodoistImporter.run(bigPlan, in: context, now: now, backup: { _ in }, receiptURL: receiptURL,
                                          ledgerURL: ledgerURL, progress: { _ in started = true })
        }
        while !started { await Task.yield() }
        do {
            _ = try await run(plan(account()))
            XCTFail("a second import ran beside the first")
        } catch is TodoistImporter.Busy {}
        let pending = try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertThrowsError(try undo(pending), "Undo waits too") { XCTAssertTrue($0 is TodoistImporter.Busy) }
        let made = try await first.value
        XCTAssertEqual(made.taskIDs.count, 120)

        // The model: a second press while one runs is refused, and the ways in take no press.
        let model = try await connected()
        let one = Task { @MainActor in await model.run(context: context) }
        while !model.isBusy { await Task.yield() }
        await model.run(context: context)
        model.openToken()
        XCTAssertFalse(model.showToken)
        await one.value
        XCTAssertEqual(TodoistImporter.loadReceipts(at: receiptURL).count, 2, "one import from the model, not two")
    }

    // MARK: C6: the reviewer's two guard tests

    func testGuard_AnExistingGroupKeepsItsColourAndPlace() async throws {
        let mine = Project(name: "work", colorHex: "#123456", sortOrder: 0)
        context.insert(mine)
        try context.save()
        try await run(plan(account()))
        XCTAssertEqual(mine.name, "work")
        XCTAssertEqual(mine.colorHex, "#123456")
        XCTAssertEqual(mine.sortOrder, 0)
        XCTAssertEqual(try task("Standup").project?.id, mine.id)
    }

    func testGuard_UndoDeletesEveryRowWhereTheEngineSeesIt() async throws {
        let receipt = try await run(plan(account()))
        var seen = Set<UUID>()
        let token = NotificationCenter.default.addObserver(forName: ModelContext.willSave, object: context, queue: nil) { note in
            guard let saving = note.object as? ModelContext else { return }
            MainActor.assumeIsolated {
                for case let task as TaskItem in saving.deletedModelsArray { seen.insert(task.id) }
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        try undo(receipt)
        XCTAssertTrue(Set(receipt.taskIDs).isSubset(of: seen), "\(Set(receipt.taskIDs).subtracting(seen).count) deletions the engine never saw")
    }

    // MARK: D: names, and the copy button

    func testTwoProjectsOfOneNameShareOneGroupAndAnInboxThatIsNotTheInboxIsNamedApart() async throws {
        var account = TodoistAccount()
        account.user = TodoistAccount.User(id: "me", inboxProjectID: "inbox")
        account.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true),
                            TodoistAccount.Project(id: "fake", name: "Inbox", childOrder: 1),
                            TodoistAccount.Project(id: "w1", name: "Work", childOrder: 2),
                            TodoistAccount.Project(id: "w2", name: "Work", childOrder: 3)]
        account.items = [TodoistAccount.Item(id: "a", projectID: "w1", content: "First work"),
                         TodoistAccount.Item(id: "b", projectID: "w2", content: "Second work"),
                         TodoistAccount.Item(id: "c", projectID: "fake", content: "In the other Inbox")]
        let planned = try plan(account)
        XCTAssertEqual(TodoistImportCard.destination(planned.projects[3].destination), "Joins the Group Work above")
        try await run(planned)
        XCTAssertEqual(Set(try fetch(Project.self).map(\.name)), ["Inbox (Todoist)", "Work"])
        XCTAssertEqual(try task("First work").project?.id, try task("Second work").project?.id)
        XCTAssertEqual(try task("In the other Inbox").project?.name, "Inbox (Todoist)")
        XCTAssertEqual(TodoistImportModel.copyCaption,
                       "Copies task titles, filter names and queries, project names and counts, as plain text. Never the token.")
    }

    // MARK: Fixture (item 23)

    func testTheFixturesNewShapesComeThrough() async throws {
        let planned = try plan(account())
        XCTAssertEqual(planned.projects.filter { $0.depth == 0 }.map(\.name), ["Inbox", "Home", "Work", "Side Project", "Reading list", "Errands", "Launch"],
                       "Reading list before Errands by order_key; the workspace's project after his own")
        XCTAssertNil(planned.tasks.first { $0.title == "Sort the old shelf" }, "a task in an archived section stays in Todoist")
        XCTAssertEqual(planned.account?.inArchivedSections, 1)
        XCTAssertEqual(planned.filters.first { $0.name == "Launch this week" }?.query, "#Launch & 7 days")
        XCTAssertEqual(planned.tasks.first { $0.title == "Draft the launch checklist" }?.groupName, "Launch")
    }
}

/// Data review of brief 187, second look: the new machinery, tried as hard as the first time.
@MainActor
final class TodoistReview187Round2DataTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var folder: URL!
    private var receiptURL: URL!
    private var ledgerURL: URL!
    private let now = Date()

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-rev187b-\(UUID().uuidString)")
        receiptURL = folder.appending(path: "receipts/receipt.json")
        ledgerURL = folder.appending(path: "ids.json")
        try FileManager.default.createDirectory(at: receiptURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: receiptURL.deletingLastPathComponent().path)
        try? FileManager.default.removeItem(at: folder)
        container = nil
        context = nil
    }

    private func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }
    private func account() throws -> TodoistAccount { try TodoistAccountFixture.account(now: now) }
    private func plan(_ account: TodoistAccount) throws -> TodoistPlan {
        TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL), now: now)
    }
    @discardableResult
    private func run(_ plan: TodoistPlan, save: (ModelContext) throws -> Void = { try $0.save() }) async throws -> TodoistImporter.Receipt {
        try await TodoistImporter.run(plan, in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL, save: save)
    }
    private func undo(_ receipt: TodoistImporter.Receipt) throws -> TodoistImporter.Undone {
        try TodoistImporter.undo(receipt, in: context, receiptURL: receiptURL, ledgerURL: ledgerURL)
    }
    private func many(_ count: Int) -> TodoistAccount {
        var big = TodoistAccount()
        big.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true)]
        big.items = (1...count).map { n in
            var item = TodoistAccount.Item(id: "t\(n)", projectID: "inbox", content: "Task number \(n)")
            item.childOrder = n
            return item
        }
        return big
    }

    /// The process dies after a batch's receipt is written and before the store saves it: the receipt names fifty
    /// tasks that are nowhere. Undo of it removes nothing of the run before; the next connection brings what is missing
    /// once; nothing is stranded or doubled; the runs undo one at a time back to an empty store.
    func testR2_ACrashBetweenTheReceiptAndTheSaveStrandsAndDoublesNothing() async throws {
        let first = try await run(plan(many(20)))
        let receipts = receiptURL.deletingLastPathComponent().path
        var saves = 0
        struct Died: Error {}
        do {
            // The second batch: its receipt is on disk, then the process "dies": the store never saves, and the
            // receipt cannot be put right afterwards (the folder is locked, as it would be by a dead process).
            try await run(plan(many(120)), save: { context in
                saves += 1
                if saves == 2 {
                    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: receipts)
                    throw Died()
                }
                try context.save()
            })
        } catch is TodoistImporter.Stopped {}
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: receipts)
        let list = TodoistImporter.loadReceipts(at: receiptURL)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.last?.taskIDs.count, 50 + 50, "the dead batch is named and nowhere")
        let inStore = Set(try fetch(TaskItem.self).map(\.id))
        XCTAssertTrue(inStore.isSubset(of: Set(list.flatMap { $0.taskIDs + $0.checklistIDs })), "a saved task in no receipt")
        // Connected again: the fifty that died come, nothing twice (the second run's plan was t21 to t120).
        let again = try plan(many(120))
        XCTAssertEqual(again.taskCount, 50)
        let third = try await run(again)
        XCTAssertEqual(Set(try fetch(TaskItem.self).map(\.title)).count, try fetch(TaskItem.self).count, "nothing doubled")
        XCTAssertEqual(try fetch(TaskItem.self).count, 120)
        // Undo, three times, back to nothing; each takes exactly its own run's saved tasks.
        XCTAssertEqual(try undo(third).tasks, 50)
        XCTAssertEqual(try undo(try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))).tasks, 50, "the 50 of the second run that were saved")
        XCTAssertEqual(try undo(try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))), TodoistImporter.Undone(tasks: first.taskIDs.count))
        XCTAssertEqual(try fetch(TaskItem.self).count, 0)
        XCTAssertNil(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL), TodoistImportLedger())
    }

    /// A run that stops part way in the middle of the list, then a third: three undos, in order, take back exactly
    /// each run's tasks.
    func testR2_AStopInTheMiddleOfTheListUndoesInOrder() async throws {
        let first = try await run(plan(account()))
        struct Full: Error {}
        var saves = 0
        var later = try account()
        for n in 1...120 {
            var item = TodoistAccount.Item(id: "n\(n)", projectID: "p-reading", content: "Book \(n)")
            item.childOrder = 100 + n
            later.items.append(item)
        }
        do {
            try await run(plan(later), save: { context in
                saves += 1
                if saves == 2 { throw Full() }
                try context.save()
            })
        } catch is TodoistImporter.Stopped {}
        XCTAssertEqual(TodoistImporter.loadReceipts(at: receiptURL).map(\.taskIDs.count), [first.taskIDs.count, 50])
        let third = try await run(plan(later))
        XCTAssertEqual(third.taskIDs.count, 70)
        XCTAssertEqual(try undo(third).tasks, 70)
        XCTAssertEqual(try undo(try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))).tasks, 50)
        XCTAssertEqual(try fetch(TaskItem.self).filter { $0.parent == nil }.count, first.taskIDs.count)
        XCTAssertEqual(try undo(try XCTUnwrap(TodoistImporter.loadReceipt(at: receiptURL))).tasks, first.taskIDs.count)
        XCTAssertEqual(try fetch(TaskItem.self).count, 0)
    }

    /// What Undo keeps stays known: the next connection does not bring it again, and its Group is still its Group.
    func testR2_WhatUndoKeptIsNotBroughtAgain() async throws {
        let receipt = try await run(plan(account()))
        let report = try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == "Finish the quarterly report" })
        try TaskActions.addSubtask("Ask Sam for the slides", to: report, in: context)
        let undone = try undo(receipt)
        XCTAssertEqual(undone.tasksKept, 1)
        let again = try plan(account())
        XCTAssertNil(again.tasks.first { $0.title == "Finish the quarterly report" }, "brought again beside the one kept")
        XCTAssertEqual(again.tasks.first { $0.todoistID == "w-02" }?.groupName, "Work")
        XCTAssertFalse(again.groupsToMake.contains("Work"), "the kept Group made again")
    }

    /// He leaves Settings while a long import runs and comes back to it before it ends: the page's new model reads the
    /// receipt as it is on disk then (the first batches). After the import, "Undo last import" offers that copy; Undo
    /// removes its fifty, finds no such receipt on disk to take off the list, and forgets every id of the run, the
    /// seventy still here included. The next connection brings those seventy again beside themselves.
    func testR2_UndoOfAReceiptReadPartWayForgetsWhatIsStillHere() async throws {
        var readMidway: TodoistImporter.Receipt?
        let receiptURL = self.receiptURL!
        try await TodoistImporter.run(plan(many(120)), in: context, now: now, backup: { _ in }, receiptURL: receiptURL,
                                      ledgerURL: ledgerURL, progress: { done in
            if done == 50 { readMidway = TodoistImporter.loadReceipt(at: receiptURL) } // the page opened again here
        })
        let offered = try XCTUnwrap(readMidway)
        XCTAssertEqual(offered.taskIDs.count, 50)
        // The page's model holds that copy; Undo last import takes it (`TodoistImportModel.undo` passes `receipt`).
        let undone = try undo(offered)
        XCTAssertEqual(undone.tasks, 50)
        XCTAssertEqual(try fetch(TaskItem.self).count, 70)
        XCTAssertEqual(TodoistImporter.loadReceipts(at: receiptURL).count, 1, "the whole run is still on the list")
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL).tasks.count, 70, "the seventy still here are forgotten")
        // He keeps the rest, and works: one renamed, one completed. Connected again, both come in a second time.
        try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == "Task number 51" }).title = "Task 51, renamed"
        try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == "Task number 52" }).isCompleted = true
        try context.save()
        let again = try plan(many(120))
        XCTAssertEqual(again.tasks.filter { ["t51", "t52"].contains($0.todoistID ?? "") }.count, 0, "brought again beside themselves")
    }

    /// The first device he imports on, with one task of his own typed before (or left by an earlier import from the
    /// files) whose title and Group match Todoist's: the preview tells him another device may have imported.
    func testR2_TheSecondDeviceLineOnTheFirstDevice() throws {
        context.insert(TaskItem(title: "Call the dentist"))
        try context.save()
        let first = try plan(account())
        XCTAssertNil(first.secondDeviceWarning, "shown on the first device: \(first.secondDeviceWarning ?? "")")
    }
}

/// Brief 187, round 3: the rulings on the second looks that live in the app. Every file is in a temporary folder and
/// every closure the model takes is harmless.
@MainActor
final class TodoistRound3ImportTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var folder: URL!
    private var receiptURL: URL!
    private var ledgerURL: URL!
    private let now = Date()

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
        folder = FileManager.default.temporaryDirectory.appending(path: "todoist-r3-\(UUID().uuidString)")
        receiptURL = folder.appending(path: "receipt.json")
        ledgerURL = folder.appending(path: "ids.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        container = nil
        context = nil
    }

    private func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }
    private func account() throws -> TodoistAccount { try TodoistAccountFixture.account(now: now) }
    private func plan(_ account: TodoistAccount) throws -> TodoistPlan {
        TodoistAccountMapping.plan(account, existing: try TodoistImporter.existing(in: context, ledgerURL: ledgerURL), now: now)
    }
    @discardableResult
    private func run(_ plan: TodoistPlan, progress: (Int) -> Void = { _ in }) async throws -> TodoistImporter.Receipt {
        try await TodoistImporter.run(plan, in: context, now: now, backup: { _ in }, receiptURL: receiptURL, ledgerURL: ledgerURL,
                                      progress: progress)
    }

    private struct Reader: TodoistAccountReading {
        var account: TodoistAccount
        func readAccount(token: String) async throws -> TodoistAccount { account }
    }
    private func model(_ account: TodoistAccount? = nil, clock: @escaping () -> Date = { Date() }) throws -> TodoistImportModel {
        TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: Reader(account: try account ?? self.account()),
                           backup: { _ in }, reschedule: { _ in }, isInMemory: { false }, clock: clock)
    }
    private func many(_ count: Int) -> TodoistAccount {
        var big = TodoistAccount()
        big.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true)]
        big.items = (1...count).map { n in
            var item = TodoistAccount.Item(id: "t\(n)", projectID: "inbox", content: "Task number \(n)")
            item.childOrder = n
            return item
        }
        return big
    }

    // MARK: Ruling 6: Undo acts on what is on disk

    /// A page that read the receipts part way through an import (it was opened again then) refuses to undo its copy,
    /// reads the list again, and the next press undoes the whole run.
    func testAPageHoldingAPartWayReceiptRefusesAndReadsTheListAgain() async throws {
        var page: TodoistImportModel?
        try await run(plan(many(120)), progress: { [unowned self] done in
            if done == 50, page == nil { page = try? self.model() } // the page opened again here
        })
        let stale = try XCTUnwrap(page)
        XCTAssertEqual(stale.receipt?.taskIDs.count, 50, "what it read part way")
        stale.undo(context: context)
        XCTAssertEqual(stale.message, TodoistImportModel.changedReceiptSentence)
        XCTAssertEqual(try fetch(TaskItem.self).count, 120, "nothing undone")
        XCTAssertEqual(stale.receipt?.taskIDs.count, 120, "the list as it is on disk")
        stale.undo(context: context)
        XCTAssertEqual(try fetch(TaskItem.self).count, 0)
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL), TodoistImportLedger())
    }

    func testThePageReadsTheReceiptsAgainWhenItAppears() async throws {
        let page = try model()
        XCTAssertNil(page.receipt)
        try await run(plan(many(3)))
        page.reloadReceipts()
        XCTAssertEqual(page.receipt?.taskIDs.count, 3)
    }

    // MARK: Ruling 7: the named backup, on a folder of the test's own

    func testTheBackupBeforeAnImportIsKeptUnderItsOwnNameInTheFolderGiven() throws {
        context.insert(TaskItem(title: "Something to back up"))
        try context.save()
        let backups = folder.appending(path: "Backups")
        let suite = "todoist-r3-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let at = Date(timeIntervalSince1970: 1_796_220_000)
        let kept = try XCTUnwrap(try TodoistImportBackup.take(context: context, directory: backups, owns: true, defaults: defaults, now: at))
        XCTAssertEqual(kept.deletingLastPathComponent().standardizedFileURL, backups.standardizedFileURL)
        XCTAssertEqual(kept.lastPathComponent, TodoistImportBackup.name(for: at))
        XCTAssertEqual(TodoistImportBackup.kept(in: backups), [kept])
        XCTAssertEqual(LocalBackup.backups(in: backups).count, 1, "today's backup beside it")
        XCTAssertTrue(try String(contentsOf: kept, encoding: .utf8).contains("Something to back up"))
        // A launch that does not own the device's backups takes none.
        let other = folder.appending(path: "Other")
        XCTAssertNil(try TodoistImportBackup.take(context: context, directory: other, owns: false, defaults: defaults, now: at))
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
    }

    // MARK: Ruling 9: the clock is frozen at the preview

    func testTheClockIsFrozenAtThePreview() async throws {
        var moment = Date()
        let csv = "TYPE,CONTENT,DESCRIPTION,PRIORITY,INDENT,AUTHOR,RESPONSIBLE,DATE,DATE_LANG,TIMEZONE\r\n"
            + "task,Soon,,1,1,Someone (1),,in 2 hours,en,\r\ntask,Later,,1,1,Someone (1),,in 30 minutes,en,\r\n"
        let model = try model(clock: { moment })
        model.load([TodoistFiles.File(name: "Inbox [1].csv", data: Data(csv.utf8))], context: context)
        let shown = try XCTUnwrap(model.plan)
        moment = moment.addingTimeInterval(90) // Import pressed a minute and a half later
        await model.run(context: context)
        XCTAssertNil(model.previewNote, "the same plan: imported")
        XCTAssertEqual(model.receipt?.taskIDs.count, 2)
        XCTAssertEqual(Set(try fetch(TaskItem.self).compactMap(\.dueDate)), Set(shown.tasks.compactMap(\.due)), "the preview's dates")
    }

    func testWhatChangedIsSaidWhenItIsKnown() throws {
        let shown = try plan(many(2))
        let fewer = try plan(many(1))
        XCTAssertEqual(TodoistImportModel.changedSentence(shown: shown, now: fewer),
                       "Your tasks changed since this preview was made: 1 task it would have brought is here now. It is shown again as it is now, and nothing was written: look it over and press Import again.")
        XCTAssertTrue(TodoistImportModel.changedSentence(shown: fewer, now: shown).contains("1 task more would come now"))
        var withAGroup = many(2)
        withAGroup.projects.append(TodoistAccount.Project(id: "w", name: "Work", childOrder: 1))
        let other = try plan(withAGroup)
        XCTAssertEqual(other.taskCount, shown.taskCount)
        XCTAssertTrue(TodoistImportModel.changedSentence(shown: shown, now: other).hasPrefix("Your tasks, Groups, labels or filters changed"))
        XCTAssertFalse(TodoistImportModel.changedSentence(shown: shown, now: other).contains("device"), "no guess at why")
    }

    // MARK: Ruling 10: Undo's button counts what will go

    func testUndosButtonCountsWhatWillGo() async throws {
        let page = try model()
        page.openToken()
        page.token = "a stand-in token"
        await page.connect(context: context)
        await page.run(context: context)
        XCTAssertEqual(page.undoButtonTitle(context: context), "Remove 52 tasks")
        let report = try XCTUnwrap(try fetch(TaskItem.self).first { $0.title == "Finish the quarterly report" })
        try TaskActions.addSubtask("Ask Sam for the slides", to: report, in: context)
        XCTAssertEqual(page.undoButtonTitle(context: context), "Remove 51 tasks", "the one holding his line stays")
        for task in try fetch(TaskItem.self) where task.parent == nil && task.id != report.id { context.delete(task) }
        try context.save()
        XCTAssertEqual(page.undoButtonTitle(context: context), "Undo this import", "none will go")
    }

    // MARK: Ruling 8: the plain line on the first device

    func testOneMatchingTaskIsAPlainLineWithItsTitle() throws {
        context.insert(TaskItem(title: "Call the dentist"))
        try context.save()
        let first = try plan(account())
        XCTAssertNil(first.secondDeviceWarning)
        XCTAssertEqual(first.skippedByTitleLine,
                       "1 task already here under the same title and Group is skipped. If another of your devices already imported, connect there instead.")
        XCTAssertEqual(first.skipped.map(\.title), ["Call the dentist"])
    }
}
