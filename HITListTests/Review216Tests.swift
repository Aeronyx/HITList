import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// The review of brief 216: what "Ask HITList" still gets wrong, one test for each, worst first. Every test here failed
/// on the builder's branch (af042b4f). None asks for particular words where several would do.
/// The clock is Wednesday 2026-11-04 10:00 on this device, as in `ClaudeAskTests`.
@MainActor
final class Review216Tests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: ClaudeSettings!
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var created = 0

    private static let calendar = Calendar.current
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    override func setUp() async throws {
        suiteName = "Review216Tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        settings.isAllowed = true
        settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        container = ModelContainerFactory.preview()
        created = 0
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        settings = nil
        container = nil
    }

    // MARK: The bench

    private func handler(_ rule: ClaudeAccessRule) -> ClaudeToolHandler {
        ClaudeToolHandler(context: context, rule: rule, now: Self.now, calendar: Self.calendar, weekStart: 2)
    }

    private func ask(_ text: String?) -> String {
        ClaudeAsk(settings: settings) { [unowned self] rule in handler(rule) }.answer(text)
    }

    private func day(_ offset: Int, hour: Int? = nil) -> Date {
        let start = Self.calendar.date(byAdding: .day, value: offset, to: Self.calendar.startOfDay(for: Self.now))!
        return hour.map { Self.calendar.date(bySettingHour: $0, minute: 0, second: 0, of: start)! } ?? start
    }

    @discardableResult
    private func insert(_ title: String, _ labels: [String] = [], due: Date? = nil, timed: Bool = false, group: String? = nil,
                        priority: Int = 4, repeats: RecurrenceRule? = nil, notes: String = "", under parent: TaskItem? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, notes: notes, priority: priority, dueDate: due, hasDueTime: timed,
                            project: try group.map { try TaskActions.findOrCreateProject(named: $0, in: context) },
                            labels: try labels.map { try TaskActions.findOrCreateLabel(named: $0, in: context) }, recurrence: repeats)
        created += 1
        task.createdAt = Self.now.addingTimeInterval(Double(created) * 60 - 1_000_000)
        context.insert(task)
        task.parent = parent
        try context.save()
        return task
    }

    private func titles() throws -> [String] { try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted() }

    // MARK: The wrong task

    /// A title is looked for without its emoji and marks, and without "my" or "the", before anything asks whether the
    /// task of that very title is there and done. So the same request twice (Duet waits 45 seconds and may ask again)
    /// does the task and then another one.
    func testATitleAskedForTwiceNeverCompletesAnotherTask() throws {
        for (title, other) in [("📞 Mom", "🎁 Mom"), ("Study C#", "Study C++"), ("Pay $50", "Pay €50"), ("My taxes", "Taxes")] {
            let asked = try insert(title), left = try insert(other)
            _ = ask("done \(title)")
            XCTAssertTrue(asked.isCompleted, title)
            let again = ask("done \(title)")
            XCTAssertFalse(left.isCompleted, "“done \(title)” a second time completed “\(other)”: \(again)")
        }
    }

    /// The same with no second request: the task asked for is @private, and one Claude sees is completed in its place.
    /// A likeness is to be offered, never taken (`ClaudeAskMatch`).
    func testATitleClaudeCannotSeeNeverCompletesAnotherTask() throws {
        try insert("📞 Mom", ["private"])
        let gift = try insert("🎁 Mom")
        let answer = ask("done 📞 Mom")
        XCTAssertFalse(gift.isCompleted, answer)
    }

    /// "Pay invoice (number)" is what a reply shows of every invoice. The one on today's list was ticked in HITList
    /// since; next week's is completed for it, and the answer reads as if it were the right one.
    func testAMaskedTitleNeverCompletesAnotherTask() throws {
        let listed = try insert("Pay invoice 1042", due: day(0)), next = try insert("Pay invoice 1043", due: day(7))
        XCTAssertTrue(ask("today").contains("1. Pay invoice (number)"))
        TaskActions.toggleCompletion(listed, in: context, now: Self.now, calendar: Self.calendar)
        let answer = ask("done Pay invoice (number)")
        XCTAssertFalse(next.isCompleted, answer)
    }

    /// Asked again after it was done, "rename A to B" is read at another "to" and renames a task nobody named.
    func testARenameAskedTwiceRenamesNoOtherTask() throws {
        try insert("Drive to Boston")
        let other = try insert("Drive")
        for _ in 1...2 { _ = ask("rename Drive to Boston to Drive to Salem") }
        XCTAssertEqual(other.title, "Drive")
    }

    /// Quotes say "this is the title" everywhere else; here a number in them is still a place in the last list.
    func testANumberInQuotesIsATitle() throws {
        try insert("5", due: day(0), priority: 1)
        let others = try ["Pay rent", "Call Ingrid", "Fetch parcel", "Cancel the flat"].map { try insert($0, due: day(0)) }
        _ = ask("today")
        let done = ask("done \"5\"")
        XCTAssertEqual(others.filter(\.isCompleted).map(\.title), [], done)
        let renamed = ask("rename “5” to “Watch 5”")
        XCTAssertFalse(others.contains { $0.title == "Watch 5" }, renamed)
    }

    /// "A number asked for twice must not do a repeating task's next one too": a charger's date stays where it is until
    /// it is full, so the second request counts a second flip.
    func testOneNumberFlipsAChargerOnce() throws {
        let gym = try insert("Go to the gym", ["flipboard"], due: day(0), repeats: .weekly)
        gym.flipTarget = 3
        _ = ask("find gym")
        for _ in 1...2 { _ = ask("done 1") }
        XCTAssertEqual(gym.flipCount, 1)
    }

    // MARK: The wrong words written

    /// Two requests in one: the lines are put together and all of the second becomes the first task's title.
    func testASecondLineIsNotWrittenIntoATitle() throws {
        try insert("Buy milk")
        try insert("Call Sam")
        let answer = ask("rename Buy milk to Buy oat milk\nrename Call Sam to Call Samuel")
        for title in try titles() {
            XCTAssertTrue(["Buy milk", "Buy oat milk", "Call Sam", "Call Samuel"].contains(title), "“\(title)”: \(answer)")
        }
    }

    /// Several tasks, one to a line, without a dash before each: the first is added, the others become its description,
    /// and the answer says only "Added ‘Buy milk’". Either they are tasks, or nothing is added, or the answer says where
    /// they went.
    func testTasksOnTheirOwnLinesAreNotLostInADescription() throws {
        for text in ["add Buy milk\nadd Buy eggs", "add Buy milk\nBuy eggs", "add\nBuy milk\nBuy eggs"] {
            container = ModelContainerFactory.preview()
            let answer = ask(text), made = try titles()
            XCTAssertTrue(made == ["Buy eggs", "Buy milk"] || made.isEmpty || answer.localizedCaseInsensitiveContains("description")
                || answer.contains("Buy eggs"), "\(text.debugDescription) made \(made) and said: \(answer)")
        }
    }

    /// A question is no task. "Remind me" opens both.
    func testAQuestionThatOpensWithRemindMeAddsNothing() throws {
        for text in ["remind me what's due today", "Remind me what I have to do today", "remind me what's on my list"] {
            let answer = ask(text)
            XCTAssertEqual(try titles(), [], "\(text): \(answer)")
            container = ModelContainerFactory.preview()
        }
    }

    /// "add "Buy milk" to my list" is read; as it is mostly said, without the quotes or with the curly ones a Mac types,
    /// the words around the title become the title's: "Buy milk to my list", "Buy milk to", "“Buy milk”".
    func testTheWordsAroundATitleAreNotTheTitles() throws {
        for text in ["add Buy milk to my list", "add Buy milk to my to-do list", "Can you add Buy milk to HITList", "add Buy milk to #Home",
                     "add “Buy milk” tomorrow at 5pm"] {
            _ = ask(text)
            XCTAssertEqual(try titles(), ["Buy milk"], text)
            container = ModelContainerFactory.preview()
        }
    }

    /// The Inbox is where a task without a Group is; "#Inbox" is a filter everywhere. Added with it, a task goes into a
    /// new Group called "Inbox", which the Inbox doesn't show, and the answer says nothing of a Group.
    func testInboxIsNotMadeAGroup() throws {
        let answer = ask("add Buy milk #Inbox")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), [], answer)
        XCTAssertTrue(ask("inbox").contains("Buy milk"), answer)
    }

    /// On the card "#Shared" is Shared Tasks, which the people in it see. From here it makes a private Group called
    /// "Shared", says "#Shared", and from then on the card's own "#Shared" goes there too (`SharedTasksGroup.resolve`).
    func testSharedIsNotMadeAPrivateGroup() throws {
        for text in ["add Buy wine #Shared", "add Buy wine #\"Shared Tasks\""] {
            let answer = ask(text), groups = try context.fetch(FetchDescriptor<Project>()).map(\.name)
            XCTAssertFalse(groups.contains(where: SharedTasksGroup.isNamed), "\(groups): \(answer)")
            container = ModelContainerFactory.preview()
        }
    }

    /// "Pay invoice #1042" is the task "Pay invoice" in a new Group called "1042", and the answer, which masks the name,
    /// can only say "#(number)".
    func testAnInvoicesNumberIsNotMadeAGroup() throws {
        let answer = ask("add Pay invoice #1042 tomorrow")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), [], answer)
        XCTAssertTrue(try titles().contains { $0.contains("1042") }, answer)
    }

    /// "(number)" stands for words Claude never saw. A rename that would write it is refused; an add writes it, and the
    /// answer is the very one a real number gets, so nobody learns that the number is lost.
    func testAMaskIsNotAddedAsATitle() throws {
        let answer = ask("add Ring the vet on (number) tomorrow")
        XCTAssertFalse(try titles().contains(where: ClaudeAskMask.holdsAMask), answer)
    }

    /// A move has no Undo, so the answer says where the task was. It doesn't say that the repeat or the reminder went
    /// with the date.
    func testAMoveSaysWhatElseItTookAway() throws {
        let fern = try insert("Water the fern", due: day(0), repeats: .daily)
        let undated = ask("move Water the fern to no date")
        XCTAssertTrue(fern.recurrence != nil || undated.contains("every day"), undated)
        let call = try insert("Call Ingrid", due: day(0, hour: 17), timed: true)
        call.reminderOffsetMinutes = 30
        let moved = ask("move Call Ingrid to friday")
        XCTAssertTrue(call.reminderOffsetMinutes != nil || moved.contains("reminder"), moved)
    }

    /// The Group and the priority in it are read, dropped, and not spoken of.
    func testAMoveSaysWhatItLeftOut() throws {
        let milk = try insert("Buy milk")
        let answer = ask("move Buy milk to friday #Home p1")
        let didItAll = milk.dueDate != nil && milk.project?.name == "Home" && milk.priority == 1
        XCTAssertTrue(didItAll || milk.dueDate == nil || answer.contains("Home"), answer)
    }

    // MARK: Hidden tasks

    /// Two devices can nest a sub-task under a sub-task, until the next tidying (`Deduplicator.repairSubtasks`). The rule
    /// looks one step up: what is two below a @private task is listed, and names the hidden one between them.
    func testNothingTwoBelowAPrivateTaskIsSeen() throws {
        let surprise = try insert("Surprise for Maud", ["private"])
        let hall = try insert("Book the hall", under: surprise)
        let deposit = try insert("Pay the deposit", under: hall)
        XCTAssertEqual(ask("find hall"), "No open task matches.")
        XCTAssertEqual(ask("find deposit"), "No open task matches.")
        let connector = handler(settings.rule).call(ClaudeTools.getTask, ["id": .string(deposit.id.uuidString)])
        XCTAssertTrue(connector.isError, connector.text)
    }

    /// In "Only tasks with @claude" a task asked to be @private is given @claude as well, so Claude goes on seeing it.
    func testATaskAddedAsPrivateIsNotSharedInTheOtherMode() throws {
        settings.rule = ClaudeAccessRule(mode: .onlyShared)
        let answer = ask("add Diary @private")
        XCTAssertEqual(ask("find diary"), "No open task matches.", answer)
    }

    // MARK: Answers that are not so

    /// "show overdue tasks" and "list overdue tasks" are lists; "find overdue tasks" looks for a title with the word
    /// "overdue" in it and says there is none.
    func testFindNeverSaysThereAreNoneWhenThereAre() throws {
        try insert("Pay rent", due: day(-1), group: "Flat", priority: 1)
        try insert("Fetch parcel", due: day(1))
        try insert("Renew passport", group: "Travel")
        for (text, title) in [("find overdue tasks", "Pay rent"), ("find tasks due tomorrow", "Fetch parcel"), ("search for p1 tasks", "Pay rent"),
                              ("find tasks in #Flat", "Pay rent"), ("find tasks containing passport", "Renew passport"),
                              ("find passport?", "Renew passport"), ("show tasks about passport", "Renew passport")] {
            let answer = ask(text)
            XCTAssertTrue(answer.contains(title), "\(text): \(answer)")
        }
    }

    /// "done #1" is the first of the list; "show #1" is a filter for a Group called 1, which says there are no tasks and
    /// takes the list away.
    func testShowTakesTheNumbersDoneTakes() throws {
        let parcel = try insert("Fetch parcel", due: day(0))
        _ = ask("today")
        let shown = ask("show #1")
        XCTAssertTrue(shown.contains("Fetch parcel"), shown)
        let done = ask("done #1")
        XCTAssertTrue(parcel.isCompleted, done)
    }

    /// The late ones are counted among the 200 tasks a list keeps, beside a count of all of them.
    func testTheLateOnesAreCountedAmongAll() throws {
        for index in 1...230 {
            context.insert(TaskItem(title: "Old errand \(index)", dueDate: day(-1)))
        }
        try context.save()
        let header = ask("today").prefix { $0 != "\n" }
        XCTAssertEqual(header, "Today, Wed Nov 4: 230 tasks, 230 overdue.")
    }

    // MARK: Settings

    /// "With Claude integration off, HITList tells Claude nothing." A shortcut made with one of HITList's other actions
    /// goes on telling it everything, @private too: they follow neither the choice, as the Duet group says, nor the switch.
    func testTheSwitchIsNotSaidToStopWhatItDoesNot() {
        let footer = ClaudeIntegration.accessFooter(rule: ClaudeAccessRule(), mac: true)
        XCTAssertFalse(footer.contains("HITList tells Claude nothing"), footer)
    }
}
