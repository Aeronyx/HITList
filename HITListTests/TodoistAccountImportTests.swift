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
        XCTAssertEqual(plan.projects.map(\.name), ["Inbox", "Home", "Kitchen", "Pantry", "Garden", "Work", "Work / Admin",
                                                   "Side Project", "Side Project / Admin", "Errands", "Reading list"])
        XCTAssertEqual(plan.taskCount, 51)
        XCTAssertEqual(plan.checklistLineCount, 3)
        XCTAssertEqual(plan.subtasksAsTasks, 2)
        XCTAssertEqual(plan.unreadDates.map(\.title), ["Someday, a sailing course"])
        XCTAssertEqual(Set(plan.unreadRepeats.map(\.title)), ["Take out the recycling", "Jeden Tag zehn Minuten üben"])
        XCTAssertEqual(plan.filters.map(\.name), ["Today and overdue", "Urgent work", "Waiting on others", "Next 7 days", "This week at work"])
        XCTAssertEqual(plan.filters.map(\.query), ["( today | overdue ) & ! @Waiting", "(#Work | #\"Work / Admin\") & ( p1 | p2 )",
                                                   "@Waiting & ! #Inbox", "7 days & ! recurring", "#Work & @\"This week\""])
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
        XCTAssertEqual(receipt.taskIDs.count, 51)
        XCTAssertEqual(receipt.checklistIDs.count, 3)
        XCTAssertEqual(receipt.groupIDs.count, 10)
        XCTAssertEqual(receipt.madeFilterIDs.count, 5)
        XCTAssertNotNil(receipt.runID)

        // Rule 6: Groups in Todoist's order, with the nearest palette colour.
        let groups = try fetch(Project.self).sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(groups.map(\.name), ["Home", "Kitchen", "Pantry", "Garden", "Work", "Work / Admin", "Side Project",
                                            "Side Project / Admin", "Errands", "Reading list"])
        typealias P = TodoistColors.Palette
        XCTAssertEqual(groups.map(\.colorHex), [P.green, P.orange, P.yellow, P.green, P.blue, P.purple, P.purple, P.brown, P.red, P.teal])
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
        XCTAssertEqual(second.account?.alreadyBrought, 54, "51 tasks and 3 checklist lines, by their Todoist ids")
        XCTAssertEqual(second.alreadyHereCount, 54)
        XCTAssertEqual(second.filtersAlreadyHere, 5)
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
        XCTAssertEqual(undone, TodoistImporter.Undone(tasks: 51, groups: 9, labels: 9, kept: 1, filters: 4, filtersKept: 1))
        XCTAssertEqual(Set(try fetch(TaskItem.self).map(\.title)), ["My own task", "Added later"])
        XCTAssertEqual(try fetch(Project.self).map(\.name), ["Kitchen"])
        XCTAssertEqual(Set(try fetch(SavedFilter.self).map(\.name)), ["Mine before", "Urgent work"])
        XCTAssertEqual(try fetch(TaskLabel.self).map(\.id), [Flipboard.labelID], "Flipboard's own label stays")
        XCTAssertNil(TodoistImporter.loadReceipt(at: receiptURL))
        XCTAssertEqual(TodoistImportLedger.load(at: ledgerURL), TodoistImportLedger(), "the run's ids are forgotten")
        XCTAssertEqual(TodoistImportModel.undoneMessage(undone),
                       "Removed 51 tasks, 9 Groups, 9 labels, 4 filters from the last import. 1 that now hold something of yours stayed. 1 filter you edited since stayed.")
        // And it can come in again.
        XCTAssertEqual(try plan(account()).taskCount, 51)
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

    func testTheModelForgetsTheTokenOnceReadAndSaysWhyInPlainWords() async throws {
        let failing = TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: Reader(result: .failure(.wrongToken)))
        failing.openToken()
        failing.token = "secret-token-value"
        await failing.connect(context: context)
        XCTAssertEqual(failing.tokenError, TodoistAPIError.wrongToken.errorDescription)
        XCTAssertEqual(failing.phase, .idle)
        XCTAssertNil(failing.plan)
        XCTAssertEqual(failing.token, "secret-token-value", "kept in the field to try again while the card is open")
        failing.closeToken()
        XCTAssertEqual(failing.token, "", "the card closed: forgotten")

        let model = TodoistImportModel(receiptURL: receiptURL, ledgerURL: ledgerURL, reader: Reader(result: .success(try account())))
        model.openToken()
        model.token = "secret-token-value"
        await model.connect(context: context)
        XCTAssertEqual(model.token, "", "read once, then forgotten")
        XCTAssertFalse(model.showToken)
        XCTAssertEqual(model.phase, .preview)
        XCTAssertEqual(model.plan?.taskCount, 51)
        await model.run(context: context)
        XCTAssertEqual(model.message, "Imported 51 tasks, 10 Groups, 9 labels, 5 filters from Todoist.")
        XCTAssertNotNil(model.receipt)
        XCTAssertFalse((model.message ?? "").contains("secret"))
        XCTAssertEqual(TodoistImportModel.readError(CancellationError()), "The read stopped before Todoist answered.")
        struct Odd: Error {}
        XCTAssertEqual(TodoistImportModel.readError(Odd()), "HITList could not plan what Todoist sent. Nothing was written.")
    }
}
