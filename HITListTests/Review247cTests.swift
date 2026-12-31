import XCTest
import SwiftData
import SQLite3
import HITListCore
@testable import HITList

/// The review 1.0.3 went out without, its last part (brief 247c): what Siri, a card that adds and the popouts do to a person's tasks.
/// Each test failed on 1.0.3.
@MainActor
final class Review247cTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var folder: URL?
    /// Wednesday 2026-11-04 10:00 local time.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    override func setUp() async throws { container = ModelContainerFactory.preview() }

    override func tearDown() async throws {
        container = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    @discardableResult
    private func insert(_ title: String, notes: String = "", due: Date? = nil, hasTime: Bool = false, repeats: RecurrenceRule? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, notes: notes, dueDate: due, hasDueTime: hasTime, recurrence: repeats)
        context.insert(task)
        try context.save()
        return task
    }

    private func meant(_ words: String) throws -> [String] { try IntentActions.tasksMeant(by: words, in: context, now: now).map(\.title) }

    // MARK: Siri: which task

    /// "Mark tea as done": the only task with those letters in it is not that one, and Siri asks only where there are two.
    func testATaskIsMeantByItsWordsAndNotByLettersInTheMiddleOfOne() throws {
        try insert("Call the team")
        try insert("Steam the shirts")
        XCTAssertEqual(try meant("tea"), [])
        try insert("Buy green tea")
        XCTAssertEqual(try meant("tea"), ["Buy green tea"])
    }

    /// "Mark dentist as done", with no such task: one that only mentions it in its description is another task.
    func testATaskIsNotMeantByItsDescription() throws {
        try insert("Call mom", notes: "after the dentist")
        XCTAssertEqual(try meant("dentist"), [])
    }

    /// "Buy milk" was done yesterday; only "Buy milk and eggs" is open. "Mark buy milk as done" may mean either: Siri asks where there are two.
    func testATaskDoneAWhileAgoIsNotTakenForAnotherThatIsOpen() throws {
        let done = try insert("Buy milk")
        (done.isCompleted, done.completedAt) = (true, now.addingTimeInterval(-86_400))
        try insert("Buy milk and eggs")
        XCTAssertEqual(Set(try meant("buy milk")), ["Buy milk", "Buy milk and eggs"])
        try insert("Buy milk")
        XCTAssertEqual(try meant("buy milk"), ["Buy milk"], "open, and called just that")
    }

    /// "Add milk to my list": to the Inbox, not to the one Group with a list in its name.
    func testMyListIsNoGroup() throws {
        _ = try TaskActions.findOrCreateProject(named: "Reading list", in: context)
        try context.save()
        var meant = try IntentActions.groupsMeant(by: "my list", in: context)
        XCTAssertEqual(meant.groups.map(\.name), [])
        XCTAssertTrue(meant.inbox)
        _ = try TaskActions.findOrCreateProject(named: "List", in: context)
        try context.save()
        meant = try IntentActions.groupsMeant(by: "my list", in: context)
        XCTAssertEqual(meant.groups.map(\.name), ["List"], "unless a Group is called that")
    }

    /// "Add milk to my art list": not to Party.
    func testAGroupIsNotMeantByLettersInTheMiddleOfAWord() throws {
        for name in ["Party", "Household"] { _ = try TaskActions.findOrCreateProject(named: name, in: context) }
        try context.save()
        XCTAssertEqual(try IntentActions.groupsMeant(by: "art", in: context).groups.map(\.name), [])
        XCTAssertEqual(try IntentActions.groupsMeant(by: "my old list", in: context).groups.map(\.name), [])
    }

    // MARK: Siri: said twice

    /// "Mark water the plants as done", and again, because nobody heard the answer: once.
    func testARepeatingTaskSaidToBeDoneTwiceIsDoneOnce() throws {
        let today = Calendar.current.startOfDay(for: now), tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        let plants = try insert("Water the plants", due: today, repeats: .daily)
        func done(_ seconds: TimeInterval) throws -> String {
            try IntentActions.changeTask(plants.id, SiriRequest(isCompleted: true), in: context, now: now.addingTimeInterval(seconds))
        }
        XCTAssertEqual(try done(0), "Done. ‘Water the plants’ is next due tomorrow.")
        XCTAssertEqual(try done(20), "‘Water the plants’ is already done. It’s next due tomorrow.")
        XCTAssertTrue(Calendar.current.isDate(try XCTUnwrap(plants.dueDate), inSameDayAs: tomorrow))
        XCTAssertFalse(try done(600).contains("already"), "asked for later it is another day's")
    }

    /// "Mark water the plants as done", then "mark it as not done": Siri said that it is "still open", and today's was gone.
    func testARepeatingTaskSaidToBeNotDoneAfterAllIsDueAgain() throws {
        let today = Calendar.current.startOfDay(for: now), plants = try insert("Water the plants", due: today, repeats: .daily)
        try TaskActions.addSubtask("Balcony", to: plants, in: context)
        plants.subtasks?.first?.isCompleted = true
        try context.save()
        let before = try XCTUnwrap(plants.dueDate)
        func change(_ isCompleted: Bool) throws -> String {
            try IntentActions.changeTask(plants.id, SiriRequest(isCompleted: isCompleted), in: context, now: now)
        }
        _ = try change(true)
        XCTAssertNotEqual(plants.dueDate, before)
        XCTAssertEqual(try change(false), "‘Water the plants’ is open again, due today.")
        XCTAssertEqual(plants.dueDate, before)
        XCTAssertEqual(plants.subtasks?.first?.isCompleted, true, "its ticks too, as with Undo")
        XCTAssertEqual(try change(false), "‘Water the plants’ is open, and next due today.", "what is so, where there is nothing to bring back")
        XCTAssertEqual(try change(true), "Done. ‘Water the plants’ is next due tomorrow.", "and done again it is done")
    }

    // MARK: Siri: a note

    /// "Add a note to Trip: ID." Siri says "with your note", and it has to be there.
    func testANoteWhoseLettersAreThereAlreadyIsAddedAllTheSame() throws {
        let trip = try insert("Trip", notes: "Bring ID card")
        XCTAssertEqual(try IntentActions.changeTask(trip.id, SiriRequest(note: "ID"), in: context, now: now), "Changed ‘Trip’: with your note.")
        XCTAssertEqual(trip.notes, "Bring ID card\nID")
    }

    /// The other way round: a description that happens to be in the new words stays.
    func testANewNoteTakesNoDescriptionsPlace() throws {
        let gate = try insert("Pick up the key", notes: "12")
        _ = try IntentActions.changeTask(gate.id, SiriRequest(note: "Flat 112, ring twice"), in: context, now: now)
        XCTAssertEqual(gate.notes, "12\nFlat 112, ring twice")
    }

    // MARK: A save that fails

    /// A store in a file that refuses every new task, as a full disk does.
    private func openOnAFullDisk() throws -> () throws -> Void {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Review247c-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        let file = folder.appending(path: "HITList.store")
        container = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        try insert("Kept")
        func sql(_ words: String) throws {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, words, nil, nil, nil), SQLITE_OK, words)
        }
        try sql("create trigger no_insert before insert on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;")
        return { try sql("drop trigger no_insert;") }
    }

    /// "HITList couldn't save that": said again once there is room, it is one task and not two. What the person changed before it, which no
    /// save has taken either, is not lost over it.
    func testATaskThatCouldNotBeSavedIsNotAddedTwice() throws {
        let makeRoom = try openOnAFullDisk(), card = QuickAddDraft(context: .inbox, text: "Eggs #Groceries")
        let kept = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        kept.title = "Kept, and renamed"
        XCTAssertThrowsError(try IntentActions.addSpokenTask("Buy milk #Groceries", group: nil, in: context, now: now))
        XCTAssertThrowsError(try SeveralTasks.add([card], parser: QuickAddParser(now: now), groups: [], in: context))
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title), ["Kept, and renamed"])
        try makeRoom()
        try IntentActions.addSpokenTask("Buy milk #Groceries", group: nil, in: context, now: now)
        _ = try SeveralTasks.add([card], parser: QuickAddParser(now: now), groups: [], in: context)
        XCTAssertFalse(context.hasChanges)
        let anew = ModelContext(container)
        XCTAssertEqual(try anew.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted(), ["Buy milk", "Eggs", "Kept, and renamed"])
        XCTAssertEqual(try anew.fetch(FetchDescriptor<Project>()).map { "\($0.name) \($0.tasks?.count ?? 0)" }, ["Groceries 2"])
    }

    // MARK: The check on the Lock Screen while iCloud does not answer

    /// A task that repeats every day, checked off on its card two days running, with no word from iCloud in between.
    func testTheNextDaysCheckCountsWhileICloudDoesNotAnswer() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Review247c-\(UUID().uuidString)")
        self.folder = folder
        let nine = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
        let meds = try insert("Take meds", due: nine, hasTime: true, repeats: .daily)
        var clock = nine, shown: [WidgetSnapshot.Pending] = []
        let outbox = WidgetOutbox(folder: folder.appending(path: "taps"))
        let center = WidgetCompletionCenter(outbox: outbox, ledgerURL: folder.appending(path: "ledger.json"), container: container,
                                            sync: WidgetCompletionTests.FakeSync(), storeIsReal: { true }, clock: { clock },
                                            snapshot: { shown = $0 }, log: { _, _ in })
        for days in 1...2 {
            let due = try XCTUnwrap(meds.dueDate)
            clock = due.addingTimeInterval(60)
            try outbox.record(XCTUnwrap(WidgetCompletionIntent(taskID: meds.id, due: due, hasTime: true, action: .complete, widget: "lock screen")
                .request(at: clock)))
            center.drain()
            XCTAssertEqual(meds.dueDate, Calendar.current.date(byAdding: .day, value: days, to: nine), "day \(days)")
            XCTAssertEqual(shown.map(\.task.id), [meds.id], "one row of it on the widgets, not two")
        }
    }
}
