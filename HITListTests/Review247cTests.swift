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
}
