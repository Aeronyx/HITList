import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 237 (round 44): "Add 7 tasks", the tasks it makes and the toast's Undo.
@MainActor
final class SeveralTasksTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<TaskLabel>()) { context.delete(model) }
        context.insert(Project(name: "Groceries", colorHex: "#5E81F4", sortOrder: 0))
        try context.save()
        suite = "several-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        container = nil
    }

    private let now = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 6, hour: 10))!
    private var parser: QuickAddParser { QuickAddParser(now: now, knownProjects: ["Groceries"], knownLabels: []) }

    private func question(_ text: String, card: QuickAddDraft = QuickAddDraft(context: .inbox), at range: NSRange? = nil) throws -> PastedQuestion {
        try XCTUnwrap(PastedQuestion(text, into: card, at: range ?? NSRange(location: (card.text as NSString).length, length: 0), parser: parser))
    }

    private func tasks() throws -> [TaskItem] { try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])) }

    private func add(_ question: PastedQuestion) throws -> (added: SeveralTasks, place: String?) {
        try SeveralTasks.add(question.drafts, parser: parser, groups: ["Groceries"], in: context, shared: SharedRows(store: { nil }))
    }

    func testEachLineIsReadAsIfItWereTyped() throws {
        let question = try question("- [ ] Milk tomorrow\n- [x] Eggs\n1. Call the bank next monday p1\n• Bread #Groceries\n\nTomorrow")
        XCTAssertEqual(question.add, "Add 4 tasks")
        XCTAssertEqual(question.first.map(\.title), ["Milk", "Call the bank", "Bread"])
        XCTAssertEqual(question.first.map { $0.due != nil }, [true, true, false], "with their days")
        XCTAssertEqual(question.rest, "and 1 more, 1 completed left out")
        let (added, place) = try add(question)
        XCTAssertNil(place, "not all in one place")
        let made = try tasks()
        XCTAssertEqual(made.map(\.title), ["Milk", "Call the bank", "Bread", "Tomorrow"], "a line of nothing but a date is a title")
        XCTAssertEqual(made.map(\.id), added.tasks)
        let day = Calendar.current.startOfDay(for: now)
        XCTAssertEqual(made[0].dueDate, Calendar.current.date(byAdding: .day, value: 1, to: day))
        XCTAssertEqual(made[1].dueDate, Calendar.current.date(byAdding: .day, value: 5, to: day))
        XCTAssertEqual(made[1].priority, 1)
        XCTAssertEqual(made[2].project?.name, "Groceries")
        XCTAssertNil(made[3].dueDate)
        XCTAssertEqual(PopoutController.addedMessage(.several(added), to: place), "Added 4 tasks")
    }

    /// The list the card is in, and what its chips wrote before the paste, count for every line; a line's own day wins.
    func testWhatTheCardHoldsCountsForEveryLine() throws {
        var card = QuickAddDraft(context: .day(now.addingTimeInterval(3 * 86_400)), text: "#Groceries p2 ")
        card.notes = "For the party"
        let question = try question("Milk\nEggs tomorrow\nBread", card: card)
        XCTAssertEqual(question.first.map(\.title), ["Milk", "Eggs", "Bread"])
        XCTAssertNil(question.rest)
        let (added, place) = try add(question)
        XCTAssertEqual(place, "Groceries")
        XCTAssertEqual(PopoutController.addedMessage(.several(added), to: place), "Added 3 tasks to Groceries")
        let made = try tasks(), day = Calendar.current.startOfDay(for: now)
        XCTAssertEqual(made.map { $0.dueDate.map { Calendar.current.dateComponents([.day], from: day, to: $0).day } }, [3, 1, 3])
        XCTAssertEqual(made.map(\.priority), [2, 2, 2])
        XCTAssertEqual(made.map(\.notes), Array(repeating: "For the party", count: 3))
    }

    func testLinesPastedInTheMiddleOfWords() throws {
        let question = try question("milk\neggs", card: QuickAddDraft(context: .inbox, text: "Buy all for Sam"), at: NSRange(location: 4, length: 3))
        XCTAssertEqual(question.first.map(\.title), ["Buy milk for Sam", "Buy eggs for Sam"], "over what was selected")
    }

    func testOneTaskBesideTickedOnes() throws {
        let question = try question("[x] Milk\n[ ] Eggs")
        XCTAssertEqual(question.add, "Add 1 task")
        XCTAssertEqual(question.rest, "1 completed left out")
        let (added, place) = try add(question)
        XCTAssertEqual(PopoutController.addedMessage(.several(added), to: place), "Added 1 task to Inbox")
    }

    func testAllWithOneSave() throws {
        var saves = 0
        let watch = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { _ in saves += 1 }
        defer { NotificationCenter.default.removeObserver(watch) }
        let text = (1...200).map { "- Task \($0) tomorrow #Groceries" }.joined(separator: "\n")
        let question = try question(text)
        let clock = ContinuousClock.now
        let (added, _) = try add(question)
        print("TIMED 200 lines in \(ContinuousClock.now - clock)")
        XCTAssertEqual(added.count, 200)
        XCTAssertEqual(saves, 1)
        XCTAssertEqual(try tasks().map(\.title), (1...200).map { "Task \($0)" }, "in the order they were pasted")
    }

    /// Undo takes back these tasks and nothing else, with the Group and the label that were made for them.
    func testUndoTakesBackExactlyThese() throws {
        let before = TaskItem(title: "Here before")
        context.insert(before)
        try context.save()
        let (added, place) = try add(question("Milk #Party @new\nEggs #Party\nBread #Groceries"))
        XCTAssertEqual(added.groups.count, 1)
        XCTAssertEqual(added.labels.count, 1)
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.showAdded(.several(added), to: place)
        popouts.open(.several(added), in: context)
        XCTAssertEqual(try tasks().map(\.title), ["Here before"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), ["Groceries"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskLabel>()).count, 0)
        XCTAssertFalse(context.hasChanges, "saved")
        XCTAssertFalse(popouts.state.isTaskOpen, "it opens no editor")
    }

    func testUndoLeavesAGroupThatIsUsedMeanwhileAndATaskThatWent() throws {
        let (added, _) = try add(question("Milk #Party\nEggs #Party"))
        let party = try XCTUnwrap(try context.fetch(FetchDescriptor<Project>()).first { $0.name == "Party" })
        context.insert(TaskItem(title: "Balloons", project: party))
        try TaskActions.task(withID: added.tasks[0], in: context).map { context.delete($0) }
        try context.save()
        added.takeBack(in: context, shared: SharedRows(store: { nil }))
        XCTAssertEqual(try tasks().map(\.title), ["Balloons"])
        XCTAssertEqual(try tasks().first?.project?.name, "Party")
    }

    /// Where one can't be added none is: Shared Tasks is off here, and the first line was a task already.
    func testAllOrNone() throws {
        let question = try question("Milk\nEggs #\"Shared Tasks\"\nBread #Party")
        XCTAssertThrowsError(try add(question))
        for when in ["at once", "after the next save"] {
            XCTAssertEqual(try tasks().count, 0, when)
            XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), ["Groceries"], when)
            try context.save()
        }
    }

    func testTheToastSaysUndo() async throws {
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter())
        popouts.soloLifetime = .seconds(30)
        popouts.showAdded(.several(SeveralTasks(tasks: [UUID(), UUID(), UUID(), UUID(), UUID(), UUID(), UUID()])), to: "Inbox")
        for _ in 0..<300 where popouts.addedToast == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(popouts.addedToast?.message, "Added 7 tasks to Inbox")
        XCTAssertEqual(popouts.addedToast?.undoes, true)
        XCTAssertEqual(popouts.addedToast?.shorter, "Added 7 tasks", "where the place has no room")
    }
}
