import XCTest
import AppIntents
import SwiftData
import HITListCore
@testable import HITList

/// "Ask HITList" (brief 216) against an in-memory store: each verb under both rules, and nothing of a hidden task in any
/// answer. The clock is Wednesday 2026-11-04 10:00 on this device.
@MainActor
final class ClaudeAskTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: ClaudeSettings!
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var logged: [(message: String, fields: [String: String])] = []
    private var completed: [CompletedTask] = []
    private var writes = 0
    private var now = ClaudeAskTests.ten

    private static let calendar = Calendar.current
    private static let ten = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    private static let allBut = ClaudeAccessRule(mode: .allExceptHidden)
    private static let onlyShared = ClaudeAccessRule(mode: .onlyShared)

    override func setUp() async throws {
        suiteName = "ClaudeAskTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        settings = ClaudeSettings(defaults: defaults, storeSuffix: nil)
        settings.isAllowed = true
        settings.rule = Self.allBut
        container = ModelContainerFactory.preview()
        logged = []; completed = []; writes = 0; now = Self.ten
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        settings = nil
        container = nil
        IntentStore.reset()
    }

    // MARK: The bench

    private func day(_ offset: Int, hour: Int? = nil, minute: Int = 0) -> Date {
        let start = Self.calendar.date(byAdding: .day, value: offset, to: Self.calendar.startOfDay(for: Self.ten))!
        return hour.map { Self.calendar.date(bySettingHour: $0, minute: minute, second: 0, of: start)! } ?? start
    }

    private func ask(_ text: String?) -> String {
        ClaudeAsk(settings: settings) { [unowned self] rule in handler(rule, in: context) }.answer(text)
    }

    private func handler(_ rule: ClaudeAccessRule, in context: ModelContext) -> ClaudeToolHandler {
        ClaudeToolHandler(context: context, rule: rule, now: now, calendar: Self.calendar, weekStart: 2,
                          log: { [unowned self] in logged.append(($0, $1)) },
                          didWrite: { [unowned self] in writes += 1 },
                          didComplete: { [unowned self] in completed.append($0) })
    }

    private var created = 0

    /// A task; labels and a Group by name. Each is a minute newer than the one before.
    @discardableResult
    private func insert(_ title: String, _ labels: [String] = [], due: Date? = nil, timed: Bool = false, group: String? = nil,
                        priority: Int = 4, repeats: RecurrenceRule? = nil, notes: String = "", done: Bool = false,
                        under parent: TaskItem? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, notes: notes, priority: priority, dueDate: due, hasDueTime: timed,
                            project: try group.map { try TaskActions.findOrCreateProject(named: $0, in: context) },
                            labels: try labels.map { try TaskActions.findOrCreateLabel(named: $0, in: context) }, recurrence: repeats)
        created += 1
        task.createdAt = Self.ten.addingTimeInterval(Double(created) * 60 - 1_000_000)
        task.isCompleted = done
        task.completedAt = done ? day(-1) : nil
        context.insert(task)
        task.parent = parent
        try context.save()
        return task
    }

    private func title(_ task: TaskItem) -> String { task.title }

    // MARK: Off

    func testOffSaysSoAndTouchesNothing() throws {
        settings.isAllowed = false
        let before = defaults.persistentDomain(forName: suiteName)
        let ask = ClaudeAsk(settings: settings) { _ in
            XCTFail("the store is not even opened")
            throw IntentFailure.appNotReady
        }
        for text in [nil, "today", "add Buy bread", "done 1", "more"] { XCTAssertEqual(ask.answer(text), ClaudeAskReply.off) }
        XCTAssertEqual(defaults.persistentDomain(forName: suiteName) as NSDictionary?, before as NSDictionary?, "nothing is kept")
        XCTAssertFalse(ClaudeSettings(defaults: UserDefaults(suiteName: suiteName + "-new")!, storeSuffix: nil).isAllowed,
                       "off until the person turns it on, on the iPhone as on the Mac")
    }

    func testSwitchingOffForgetsTheLastListAndWhatWasDone() throws {
        try insert("Fetch parcel", due: day(0))
        try insert("Counsellor notes")
        _ = ask("today")
        _ = ask("done Counsellor notes")
        XCTAssertNotNil(settings.lastList)
        XCTAssertEqual(settings.lastWrites.count, 1)
        let kept = defaults.persistentDomain(forName: suiteName)?.values.compactMap { ($0 as? Data).map { String(decoding: $0, as: UTF8.self) } } ?? []
        XCTAssertFalse(kept.joined().localizedCaseInsensitiveContains("counsellor"), "never a task's words: \(kept)")
        settings.isAllowed = false
        XCTAssertNil(settings.lastList)
        XCTAssertTrue(settings.lastWrites.isEmpty)
        settings.isAllowed = true
        XCTAssertTrue(ask("done 1").hasPrefix("There is no list from the last hour"))
    }

    func testTheRuleIsReadAtEachRequest() throws {
        let plain = try insert("Fetch parcel", due: day(0))
        try insert("Call Ingrid", ["claude"], due: day(0))
        XCTAssertTrue(ask("today").contains("1. Fetch parcel"))
        settings.rule = Self.onlyShared
        XCTAssertTrue(ask("done 1").hasPrefix("There is no list from the last hour"), "a list given under another rule is none")
        XCTAssertFalse(plain.isCompleted)
        XCTAssertEqual(ask("today"), "Today, Wed Nov 4: 1 task with @claude.\n1. Call Ingrid (no time)")
    }

    func testAStoreThatIsNotThereIsSaidInWords() {
        let ask = ClaudeAsk(settings: settings) { _ in throw IntentFailure.notSaving }
        XCTAssertEqual(ask.answer("today"), String(localized: IntentFailure.notSaving.localizedStringResource))
    }

    // MARK: Lists

    func testHelpHasTodaysListAndNumbersMeanIt() throws {
        let task = try insert("Fetch parcel", due: day(0))
        for text in [nil, "", "help"] {
            let answer = ask(text)
            XCTAssertTrue(answer.contains("add Buy milk tomorrow 5pm #Home"), answer)
            XCTAssertTrue(answer.hasSuffix("\n\nToday, Wed Nov 4: 1 task.\n1. Fetch parcel (no time)"), answer)
        }
        XCTAssertEqual(ask("done 1"), "Done: ‘Fetch parcel’.")
        XCTAssertTrue(task.isCompleted)
    }

    func testTheNamedListsAreTheAppsScreens() throws {
        try insert("Pay rent", due: day(-1), group: "Flat")
        try insert("Fetch parcel", due: day(0, hour: 17), timed: true)
        try insert("Call Ingrid", due: day(0), priority: 1)
        try insert("Train to Oslo", due: day(2, hour: 9, minute: 5), timed: true, group: "Travel")
        try insert("Loose thought")
        try insert("Note in a Group", group: "Travel")
        try insert("Done today", due: day(0), done: true)
        XCTAssertEqual(ask("today"), """
            Today, Wed Nov 4: 3 tasks, 1 overdue.
            1. Pay rent (overdue since Tue Nov 3, #Flat)
            2. Call Ingrid (p1, no time)
            3. Fetch parcel (at 5:00 PM)
            """)
        XCTAssertEqual(ask("overdue"), "Overdue: 1 task.\n1. Pay rent (overdue since Tue Nov 3, #Flat)")
        XCTAssertEqual(ask("upcoming"), """
            Upcoming: 3 tasks.
            1. Call Ingrid (p1, Wed Nov 4)
            2. Fetch parcel (Wed Nov 4 at 5:00 PM)
            3. Train to Oslo (Fri Nov 6 at 9:05 AM, #Travel)
            """)
        let inbox = ask("inbox")
        XCTAssertTrue(inbox.hasPrefix("Inbox: 5 tasks.\n"), "every dated task and the loose ones, as the Inbox shows them")
        XCTAssertFalse(inbox.contains("Note in a Group"))
    }

    func testAFilterIsTheConnectorsOwn() throws {
        try insert("Pay rent", due: day(-1), group: "Flat", priority: 1)
        try insert("Paint the hall", group: "Flat")
        try insert("Old bill", group: "Flat", done: true)
        XCTAssertEqual(ask("p1 & #Flat"), "That filter: 1 task.\n1. Pay rent (p1, overdue since Tue Nov 3, #Flat)")
        XCTAssertEqual(ask("show #Flat").split(separator: "\n").count, 3)
        XCTAssertEqual(ask("completed"), "That filter: 1 task.\n1. Old bill (done Tue Nov 3, #Flat)")
        XCTAssertTrue(ask("p1 & (").hasPrefix("That filter doesn’t read."))
        XCTAssertEqual(ask("#Nowhere"), "That filter: no tasks.")
    }

    func testFindLooksThroughTitlesDescriptionsAndSubtasks() throws {
        let trip = try insert("Trip to Oslo", due: day(9))
        try insert("Renew passport", under: trip)
        try insert("Call the embassy", notes: "About the passport")
        try insert("Collect passport photos", done: true)
        XCTAssertEqual(ask("find passport"), """
            2 open tasks match, and 1 completed one.
            1. Renew passport (no date, in ‘Trip to Oslo’)
            2. Call the embassy (no date)
            """)
        XCTAssertEqual(ask("find my passport photos"), "No open task matches, but 1 completed one does.")
        XCTAssertEqual(ask("find plumber"), "No open task matches.")
        XCTAssertTrue(ask("embassy").hasPrefix("1 open task matches."), "free words are looked for")
        XCTAssertTrue(ask("sing me a song").contains("add Buy milk tomorrow 5pm #Home"), "and when nothing matches, what can be asked")
    }

    func testMoreGoesOnUnderTheSameNumbers() throws {
        let tasks = try (1...70).map { try insert("Sort the photographs of year \($0) into albums", due: day(1)) }
        let first = ask("upcoming")
        let shown = try XCTUnwrap(settings.lastList?.shown)
        XCTAssertTrue(first.hasSuffix("\n\(70 - shown) more: ask more."), first)
        XCTAssertTrue(ask("done \(shown + 1)").hasPrefix("The last list ended at \(shown)."), "never one that was not given")
        let second = ask("more")
        XCTAssertTrue(second.hasPrefix("The same list, from \(shown + 1):\n\(shown + 1). Sort the photographs of year \(shown + 1) into"), second)
        XCTAssertEqual(ask("done \(shown + 1)"), "Done: ‘Sort the photographs of year \(shown + 1) into albums’.")
        XCTAssertEqual(ask("done 1"), "Done: ‘Sort the photographs of year 1 into albums’.", "the first page's numbers still count")
        XCTAssertEqual(tasks.filter(\.isCompleted).map(title), ["Sort the photographs of year 1 into albums",
                                                               "Sort the photographs of year \(shown + 1) into albums"])
        while !ask("more").hasPrefix("That was the whole list.") { XCTAssertLessThanOrEqual(settings.lastList?.shown ?? 0, 70) }
        XCTAssertEqual(settings.lastList?.shown, 70)
        now = now.addingTimeInterval(3_700)
        XCTAssertTrue(ask("more").hasPrefix("There is no list from the last hour to go on with."))
    }

    // MARK: Add

    func testAddIsTheConnectorsOwnAdd() throws {
        XCTAssertEqual(ask("add Fetch parcel tomorrow 5pm p2 #Errands @post"),
                       "Added ‘Fetch parcel’ (p2, Thu Nov 5 at 5:00 PM, #Errands, @post). #Errands and @post are new, or were out of Claude’s sight until now.")
        XCTAssertEqual(ask("add Send it back #Errands @post"), "Added ‘Send it back’ (no date, #Errands, @post).", "seen now")
        TaskActions.delete(try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first { $0.title == "Send it back" }), in: context)
        writes = 1; logged.removeLast()
        let task = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertEqual(task.dueDate, day(1, hour: 17))
        XCTAssertEqual(task.project?.name, "Errands")
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(logged.map(\.message), ["Claude added a task"])
        XCTAssertFalse(logged.description.contains("parcel"), "never a task's words in the log")

        XCTAssertEqual(ask("add Ring Ingrid\ndescription:\nAbout the boat\nand the key"),
                       "Added ‘Ring Ingrid’ (no date).\nDescription:\nAbout the boat\nand the key")
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).first { $0.title == "Ring Ingrid" }?.notes, "About the boat\nand the key")
        XCTAssertTrue(ask("add tomorrow p1").hasPrefix("That is only a date"))
        XCTAssertTrue(ask("add\n- One\n- Two").hasPrefix("One task at a time"))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 2)
    }

    func testWhatIsAddedKeepsClaudesLabelInTheOtherMode() throws {
        settings.rule = Self.onlyShared
        XCTAssertEqual(ask("add Draft the letter @home"),
                       "Added ‘Draft the letter’ (no date, @claude @home). @home is new, or was out of Claude’s sight until now.")
        XCTAssertEqual(ask("find letter"), "1 open task matches.\n1. Draft the letter (no date, @home)", "so it still sees it")
    }

    func testAddingAHiddenTaskSaysItIsTheLastOfIt() throws {
        XCTAssertEqual(ask("add Diary @private"),
                       "Added ‘Diary’ (no date, @private). It carries @private, so Claude can’t see it from now on.")
        XCTAssertEqual(ask("find diary"), "No open task matches.")
        settings.rule = Self.onlyShared
        XCTAssertEqual(ask("add Journal @private"),
                       "Added ‘Journal’ (no date, @private). It carries @private, so Claude can’t see it from now on.", "and is not given @claude")
        XCTAssertEqual(ask("find journal"), "No open task matches.")
    }

    /// A call is one request. What stands on another line is never written into a title or a description that did not ask
    /// for it, whichever verb comes first.
    func testSeveralLinesChangeNothing() throws {
        let milk = try insert("Buy milk"), sam = try insert("Call Sam")
        for text in ["add Buy bread\nBuy eggs", "add Buy bread\nnote: rye\nadd Buy eggs", "done Buy milk\ndone Call Sam",
                     "move Buy milk to friday\nmove Call Sam to friday", "rename Buy milk to Buy oat milk\nnote: two", "today\ndone Buy milk"] {
            let answer = ask(text)
            XCTAssertTrue(answer.hasPrefix("One "), "\(text): \(answer)")
        }
        XCTAssertEqual(writes, 0)
        XCTAssertFalse(milk.isCompleted || sam.isCompleted)
        XCTAssertEqual(ask("add Buy bread\nnote: rye"), "Added ‘Buy bread’ (no date).\nDescription:\nrye")
    }

    /// Shared Tasks is seen by the people in it and "#Inbox" is no Group: neither is made one, from here or by Claude Desktop.
    func testTheInboxAndSharedTasksAreNoGroups() throws {
        for text in ["add Buy wine #Shared", "add Buy wine #Shared Tasks tomorrow", "add Buy wine to #\"Shared Tasks\""] {
            XCTAssertEqual(ask(text), "Shared tasks can’t be added from here: add this one in HITList. Nothing was added.", text)
        }
        XCTAssertEqual(ask("add Buy milk #inbox tomorrow"), "Added ‘Buy milk’ (Thu Nov 5).")
        let milk = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertNil(milk.project)
        let id = JSONValue.string(milk.id.uuidString), connector = handler(Self.allBut, in: context)
        for name in ["Shared", "#Shared Tasks"] {
            XCTAssertTrue(connector.call(ClaudeTools.updateTask, ["id": id, "group": .string(name)]).isError, name)
        }
        XCTAssertFalse(connector.call(ClaudeTools.updateTask, ["id": id, "group": "Inbox"]).isError)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), [])
        // A Group of the person's own by that name keeps it.
        try insert("Pay the club", group: "Shared")
        XCTAssertEqual(ask("add Buy wine #Shared"), "Added ‘Buy wine’ (no date, #Shared).")
    }

    /// "#1042" is a number in the title, but where Claude sees a Group of that name.
    func testANumberIsNoGroupUnlessThereIsOne() throws {
        XCTAssertEqual(ask("add Pay invoice #1042, tomorrow #Work"),
                       "Added ‘Pay invoice (number)’ (Thu Nov 5, #Work). #Work is new, or was out of Claude’s sight until now.")
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title), ["Pay invoice #1042"])
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).map(\.name), ["Work"])
        try insert("Renew the insurance", group: "2027")
        XCTAssertEqual(ask("add Plan the garden #2027"), "Added ‘Plan the garden’ (no date, #2027).")
    }

    // MARK: Done

    func testDoneOffersUndoAndLogsWithoutTheTitle() throws {
        let task = try insert("Fetch parcel", due: day(0))
        let sub = try insert("Bring the slip", under: task)
        XCTAssertEqual(ask("done fetch PARCEL"), "Done: ‘Fetch parcel’.")
        XCTAssertTrue(task.isCompleted)
        XCTAssertTrue(sub.isCompleted, "with its open sub-tasks, as in the app")
        XCTAssertEqual(completed.map(\.title), ["Fetch parcel"])
        XCTAssertEqual(completed.first?.revert, .uncomplete)
        XCTAssertEqual(logged.first?.fields, ["tool": "complete_task", "task": task.id.uuidString])
        XCTAssertEqual(ask("done Fetch parcel"), "‘Fetch parcel’ is already done. Nothing changed.")
        XCTAssertEqual(completed.count, 1)
        task.isCompleted = false
        XCTAssertEqual(ask("done Fetch parcel"), "Done: ‘Fetch parcel’.", "put back by Undo, it is there to be done")
    }

    /// A title is done once. Within the hour another task of that very title is offered, not taken: whoever completed the
    /// first one, and whatever is asked for next.
    func testATitleDoneWithinTheHourIsNeverTakenForAnotherTask() throws {
        let first = try insert("Buy milk", due: day(0)), next = try insert("Buy milk", due: day(7))
        _ = ask("today")
        XCTAssertEqual(ask("done 1"), "Done: ‘Buy milk’.")
        // Why is not said: the one that was done may be hidden since, and then it would be told.
        let offer = """
            Nothing changed. To be sure it is the right task, ask with its number, %@ for example:
            1. Buy milk (Wed Nov 11)
            """
        XCTAssertEqual(ask("done Buy milk"), String(format: offer, "done 1"))
        XCTAssertEqual(ask("move buy milk. to friday"), String(format: offer, "move 1 to friday 5pm"))
        XCTAssertEqual(ask("rename Buy milk to Buy oat milk"), String(format: offer, "rename 1 to Buy oat milk"))
        XCTAssertFalse(next.isCompleted)
        XCTAssertTrue(ask("show Buy milk").hasPrefix("‘Buy milk’ (Wed Nov 11)"), "looking does no harm")

        // The same when it was ticked in HITList.
        settings.lastWrites = []
        first.completedAt = now.addingTimeInterval(-600)
        XCTAssertEqual(ask("done Buy milk"), String(format: offer, "done 1"))
        XCTAssertEqual(ask("done 1"), "Done: ‘Buy milk’.", "chosen by its number, it is meant")
        XCTAssertTrue(next.isCompleted)

        // An hour on it is another day's milk.
        let later = try insert("Buy milk")
        now = now.addingTimeInterval(3_700)
        XCTAssertEqual(ask("done Buy milk"), "Done: ‘Buy milk’.")
        XCTAssertTrue(later.isCompleted)
    }

    /// Hidden since it was done, it is a title that never was, near titles included. Another task of that title is still not
    /// taken for it, and the words are the ones two tasks Claude sees would get.
    func testWhatWasDoneAndIsHiddenSinceIsNeitherNamedNorTakenForAnother() throws {
        let done = try insert("Surprise for Maud", due: day(0))
        XCTAssertEqual(ask("done Surprise for Maud"), "Done: ‘Surprise for Maud’.")
        done.labels = [try TaskActions.findOrCreateLabel(named: "private", in: context)]
        XCTAssertEqual(ask("done Surprise for Maud"), ask("done Zebra crossing"))
        try insert("Wrap the surprise for Maud")
        XCTAssertTrue(ask("done Surprise for Maud").hasPrefix("No open task has that title, so nothing changed. These come close."))
        let other = try insert("Surprise for Maud", due: day(3)), offer = ask("done Surprise for Maud")
        XCTAssertEqual(offer, "Nothing changed. To be sure it is the right task, ask with its number, done 1 for example:\n1. Surprise for Maud (Sat Nov 7)")
        XCTAssertFalse(other.isCompleted)
        try insert("Surprise for Maud", due: day(4))
        XCTAssertEqual(ask("done Surprise for Maud").split(separator: "\n").first, offer.split(separator: "\n").first, "the same words for two")
    }

    func testDoneOnASubtask() throws {
        let trip = try insert("Trip to Oslo")
        let sub = try insert("Renew passport", under: trip)
        XCTAssertEqual(ask("complete Renew passport"), "Done: ‘Renew passport’.")
        XCTAssertTrue(sub.isCompleted)
        XCTAssertFalse(trip.isCompleted)
    }

    func testTwoTasksOfOneTitleChangeNoneAndAreToldApart() throws {
        let first = try insert("Water the fern", due: day(1)), second = try insert("Water the fern", group: "Office")
        XCTAssertEqual(ask("done Water the fern"), """
            Nothing changed. To be sure it is the right task, ask with its number, done 1 for example:
            1. Water the fern (Thu Nov 5)
            2. Water the fern (no date, #Office)
            """)
        XCTAssertTrue(ask("move Water the fern to friday").hasPrefix("Nothing changed. To be sure it is the right task, ask with its number, move 1 to friday 5pm"))
        XCTAssertTrue(ask("rename Water the fern to Water it").hasPrefix("Nothing changed. To be sure it is the right task, ask with its number, rename 1 to"))
        XCTAssertTrue(ask("show Water the fern").hasPrefix("2 tasks have that title. Ask with a number, show 1 for example:"))
        XCTAssertFalse(first.isCompleted || second.isCompleted)
        XCTAssertEqual(first.title, second.title)
        XCTAssertEqual(ask("done 2"), "Done: ‘Water the fern’.", "the numbers are the list just given")
        XCTAssertTrue(second.isCompleted)
        XCTAssertFalse(first.isCompleted)
        XCTAssertTrue(ask("done Water the fern").contains("1. Water the fern (Thu Nov 5)"), "and not the one that is left")
        XCTAssertFalse(first.isCompleted)
    }

    func testALikeTitleIsOfferedAndNotCompleted() throws {
        let task = try insert("Call the plumber about the tap")
        XCTAssertEqual(ask("done plumber"), """
            No open task has that title, so nothing changed. These come close. Ask with a number, done 1 for example:
            1. Call the plumber about the tap (no date)
            """)
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(writes, 0)
        XCTAssertTrue(ask("show plumber").hasPrefix("‘Call the plumber about the tap’ (no date)"), "looking does no harm")
        XCTAssertEqual(ask("done 1"), "Done: ‘Call the plumber about the tap’.")
    }

    /// Titles are masked, reworded and cut in a reply, and Claude can only hand that form back. It may be several tasks', so
    /// none is changed by it: the task it is most like is offered first, by number.
    func testATitleAsAReplyShowsItIsOfferedAndNotTaken() throws {
        let capitals = try insert("PAY THE RENT")
        XCTAssertEqual(ask("done Pay The Rent"), "Done: ‘Pay The Rent’.", "only its capitals differ")
        XCTAssertTrue(capitals.isCompleted)
        try insert("Pack")
        let trip = try insert("Pack for 2026-12-26")
        XCTAssertTrue(ask("inbox").contains("Pack for 26 Dec 2026 (no date)"))
        XCTAssertEqual(ask("done Pack for 26 Dec 2026"), """
            No open task has that title, so nothing changed. These come close. Ask with a number, done 1 for example:
            1. Pack for 26 Dec 2026 (no date)
            2. Pack (no date)
            """)
        XCTAssertEqual(ask("done 1"), "Done: ‘Pack for 26 Dec 2026’.")
        XCTAssertTrue(trip.isCompleted)

        let phone = try insert("Ring the vet on 555-0134"), long = try insert(String(repeating: "Read the long report ", count: 12))
        for verb in ["done %", "move % to friday"] {
            let answer = ask(verb.replacingOccurrences(of: "%", with: "Ring the vet on (number)"))
            XCTAssertTrue(answer.contains("by its number in the list. Nothing changed. These may be it."), answer)
            XCTAssertTrue(answer.hasSuffix("\n1. Ring the vet on (number) (no date)"), answer)
        }
        XCTAssertTrue(ask("done (link)").hasSuffix("by its number in the list. Nothing changed."), "with nothing left of it to look for")
        XCTAssertFalse(phone.isCompleted)
        XCTAssertNil(phone.dueDate)
        let shown = try XCTUnwrap(ask("find report").split(separator: "\n").last?.dropFirst(3).components(separatedBy: " (no date)").first)
        XCTAssertTrue(shown.hasSuffix("…"))
        XCTAssertTrue(ask("done " + shown).hasPrefix("No open task has that title, so nothing changed. These come close."), shown)
        XCTAssertFalse(long.isCompleted)
        XCTAssertTrue(ask("find 26 Dec 2026").contains("completed") || ask("find vet on").contains("Ring the vet"), "found by it all the same")
    }

    /// Each of these is on no task; each comes close to one.
    func testWordsAroundATitleOrAMarkInItAreNotIgnored() throws {
        let titles = ["Taxes", "Study C++", "Café", "Dentist", "Buy milk"]
        for title in titles { try insert(title) }
        for title in ["My taxes", "Study C#", "Cafe", "the dentist", "task Buy milk", "Buy milk 🥛"] {
            let answer = ask("done \(title)")
            XCTAssertTrue(answer.hasPrefix("No open task has that title, so nothing changed. These come close."), "\(title): \(answer)")
        }
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(ask("done the task “buy milk”."), "Done: ‘Buy milk’.", "in quotes the title is its own")
    }

    // MARK: Numbers

    func testAStaleNumberIsRefused() throws {
        let task = try insert("Fetch parcel", due: day(0))
        XCTAssertTrue(ask("done 1").hasPrefix("There is no list from the last hour, so a number means nothing now. Nothing changed."))
        _ = ask("today")
        now = now.addingTimeInterval(3_601)
        XCTAssertTrue(ask("done 1").hasPrefix("There is no list from the last hour"))
        XCTAssertFalse(task.isCompleted)
        XCTAssertNil(settings.lastList, "and it is kept no longer")
        now = Self.ten
        _ = ask("today")
        XCTAssertEqual(ask("done 7"), "The last list ended at 1. Nothing changed.")
        _ = ask("overdue")
        XCTAssertEqual(ask("done 1"), "The last list was empty. Nothing changed.", "the last list, not the one before it")
        _ = ask("today")
        XCTAssertEqual(ask("find zebra"), "No open task matches.")
        XCTAssertEqual(ask("done 1"), "The last list was empty. Nothing changed.", "a search that found nothing is the last list too")
        XCTAssertFalse(task.isCompleted)
    }

    /// By its id: whatever was added, renamed or done since, 1 is the task that was 1.
    func testANumberMeansTheTaskThatWasListed() throws {
        let first = try insert("Fetch parcel", due: day(0)), second = try insert("Call Ingrid", due: day(0))
        _ = ask("today")
        first.title = "Fetch both parcels"
        try insert("Something urgent", due: day(0), priority: 1)
        XCTAssertEqual(ask("done 2"), "Done: ‘Call Ingrid’.")
        XCTAssertTrue(second.isCompleted)
        for text in ["done 2", "move 2 to friday", "rename 2 to Call Maud"] {
            XCTAssertEqual(ask(text), "‘Call Ingrid’ is already done. Nothing changed.", text)
        }
        XCTAssertEqual(second.dueDate, day(0))
        XCTAssertEqual(ask("show 2"), "‘Call Ingrid’ (done Wed Nov 4)")
        XCTAssertEqual(ask("done 1 and 3"), "One task at a time: done 1, then done 2. Nothing changed.")
        XCTAssertEqual(ask("done number 1"), "Done: ‘Fetch both parcels’.")
    }

    /// Hidden since the list, or deleted: the same words.
    func testANumberWhoseTaskIsHiddenSinceIsGone() throws {
        let hidden = try insert("Fetch parcel", due: day(0)), deleted = try insert("Call Ingrid", due: day(0))
        _ = ask("today")
        hidden.labels = [try TaskActions.findOrCreateLabel(named: "private", in: context)]
        TaskActions.delete(deleted, in: context)
        XCTAssertEqual(ask("done 1"), ask("done 2"))
        XCTAssertEqual(ask("done 1"), "The task with that number is no longer there. Nothing changed. Ask for the list again.")
        XCTAssertEqual(ask("show 1"), ask("show 2"))
        XCTAssertFalse(hidden.isCompleted)
    }

    func testATitleThatLooksLikeANumbersWords() throws {
        try insert("Fetch parcel", due: day(0))
        let titled = try insert("Task 1")
        _ = ask("today")
        XCTAssertEqual(ask("done task 1"), "Done: ‘Task 1’.", "a whole title comes before “the first of the list”")
        XCTAssertTrue(titled.isCompleted)
        XCTAssertEqual(ask("done task 1"), "‘Task 1’ is already done. Nothing changed.", "and the first of the list is not taken for it")
        let book = try insert("1984")
        XCTAssertEqual(ask("done 1984"), "Done: ‘1984’.", "no list is that long")
        XCTAssertTrue(book.isCompleted)
    }

    // MARK: Repeats and switches

    func testARepeatingTaskMovesOnOnceByItsNumber() throws {
        let task = try insert("Water the fern", due: day(0), repeats: .daily)
        _ = ask("today")
        XCTAssertEqual(ask("done 1"), "Done for now: ‘Water the fern’ is next Thu Nov 5.")
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(completed.first?.revert, .restoreDueDate(day(0)))
        XCTAssertNotNil(completed.first?.rollOver, "Undo puts the whole of it back")
        // Duet waits 45 seconds and may ask again: tomorrow's is not done with it, by number, by title or from a new list.
        let again = "‘Water the fern’ was done from here less than an hour ago and is next Thu Nov 5. Nothing changed."
        XCTAssertEqual(ask("done 1"), again)
        XCTAssertEqual(ask("done Water the fern"), again)
        _ = ask("find fern")
        XCTAssertEqual(ask("done 1"), again)
        XCTAssertEqual(task.dueDate.map { Self.calendar.isDate($0, inSameDayAs: day(1)) }, true)
        // Put back by Undo, it may be done again; an hour on, the next one too.
        task.dueDate = day(0)
        XCTAssertEqual(ask("done Water the fern"), "Done for now: ‘Water the fern’ is next Thu Nov 5.")
        now = now.addingTimeInterval(3_700)
        XCTAssertEqual(ask("done Water the fern"), "Done for now: ‘Water the fern’ is next Fri Nov 6.")
    }

    /// Ticked in HITList since the list was given: the number meant today's.
    func testANumberOfARepeatingTaskThatMovedOnIsRefused() throws {
        let task = try insert("Water the fern", due: day(0), repeats: .daily)
        _ = ask("today")
        TaskActions.toggleCompletion(task, in: context, now: now, calendar: Self.calendar)
        XCTAssertEqual(ask("done 1"), "‘Water the fern’ has moved on since that list and is next Thu Nov 5. Nothing changed. To do it again, ask by its title.")
        XCTAssertEqual(writes, 0)
    }

    func testASwitchFlipsAsOnTheFlipboard() throws {
        let shave = try insert("Shave", ["flipboard"], due: day(-1), repeats: RecurrenceRule(frequency: .daily, interval: 3))
        XCTAssertEqual(ask("today"), "Today, Wed Nov 4: no tasks.", "a switch is on the Flipboard, not in Today")
        XCTAssertEqual(ask("find shave"), "1 open task matches.\n1. Shave (Flipboard switch, due, @flipboard, every 3 days)")
        XCTAssertEqual(ask("done Shave"), "Flipped ‘Shave’: done until Sat Nov 7.")
        XCTAssertFalse(shave.isCompleted)
        XCTAssertEqual(shave.dueDate, day(3), "the interval restarts from today")
        XCTAssertNotNil(completed.first?.flip, "Undo puts the switch back as it was")
        XCTAssertEqual(ask("done 1"), "‘Shave’ is already done until Sat Nov 7. Nothing changed.")
        shave.overdueBecomesTask = true
        shave.dueDate = day(-1)
        XCTAssertEqual(ask("today"), "Today, Wed Nov 4: 1 task.\n1. Shave (Flipboard switch, due, @flipboard, every 3 days)")
    }

    /// Rolled over like any other repeat, a switch never flipped was marked completed and left the Flipboard for good.
    func testASwitchNeverFlippedStaysASwitch() throws {
        let fresh = try insert("Descale the kettle", ["flipboard"], repeats: .monthly)
        XCTAssertEqual(ask("done Descale the kettle"), "Flipped ‘Descale the kettle’: done until Fri Dec 4.")
        XCTAssertFalse(fresh.isCompleted)
        XCTAssertTrue(Flipboard.isMember(fresh))
    }

    func testAChargerCountsOneFlip() throws {
        let gym = try insert("Go to the gym", ["flipboard"], due: day(0), repeats: .weekly)
        gym.flipTarget = 3
        XCTAssertEqual(ask("done Go to the gym"), "Flipped ‘Go to the gym’: 1 of 3.")
        XCTAssertEqual(ask("done Go to the gym"), "Flipped ‘Go to the gym’: 2 of 3.")
        XCTAssertTrue(ask("done Go to the gym").hasPrefix("Flipped ‘Go to the gym’: done until "))
        XCTAssertEqual(ask("done Go to the gym"), "‘Go to the gym’ is already done until Wed Nov 11. Nothing changed.")
        XCTAssertEqual(completed.count, 3)
    }

    /// One flip from one number, however often it is asked for; a new list has new numbers.
    func testANumberGivesAChargerOneFlip() throws {
        let gym = try insert("Go to the gym", ["flipboard"], due: day(0), repeats: .weekly)
        gym.flipTarget = 3
        _ = ask("find gym")
        XCTAssertEqual(ask("done 1"), "Flipped ‘Go to the gym’: 1 of 3.")
        for _ in 1...2 { XCTAssertEqual(ask("done 1"), "‘Go to the gym’ was flipped by that number already. Nothing changed. To flip it again, ask for the list again.") }
        _ = ask("find gym")
        XCTAssertEqual(ask("done 1"), "Flipped ‘Go to the gym’: 2 of 3.")
    }

    // MARK: Show, move, rename

    func testShowIsTheWholeOfATask() throws {
        let trip = try insert("Trip to Oslo", ["travel"], due: day(9), group: "Summer House", priority: 2, notes: "Two bags")
        try insert("Renew passport", done: true, under: trip)
        try insert("Pack", under: trip)
        XCTAssertEqual(ask("show trip to oslo"), """
            ‘Trip to Oslo’ (p2, Fri Nov 13, #"Summer House", @travel)
            Sub-tasks, 1 of 2 done:
            - Renew passport (done)
            - Pack (open)
            Description:
            Two bags
            """)
        _ = ask("upcoming")
        XCTAssertTrue(ask("show 1").hasPrefix("‘Trip to Oslo’ ("))
    }

    func testMoveIsTheConnectorsOwnUpdate() throws {
        let task = try insert("Fetch parcel", due: day(0))
        XCTAssertEqual(ask("move Fetch parcel to friday 5pm"), "Moved ‘Fetch parcel’ from Wed Nov 4 to Fri Nov 6 at 5:00 PM.")
        XCTAssertEqual(task.dueDate, day(2, hour: 17))
        XCTAssertEqual(logged.first?.fields["fields"], "due")
        XCTAssertEqual(ask("move Fetch parcel to no date"), "‘Fetch parcel’ has no date now. It was Fri Nov 6 at 5:00 PM.")
        XCTAssertTrue(ask("move Fetch parcel to the moon").hasPrefix("That date doesn’t read."))
        XCTAssertNil(task.dueDate)
        // A "to" of the title's own.
        let drive = try insert("Drive to Boston"), short = try insert("Drive")
        XCTAssertEqual(ask("move Drive to Boston to friday"), "Moved ‘Drive to Boston’ to Fri Nov 6. It had no date.")
        XCTAssertNotNil(drive.dueDate)
        XCTAssertNil(short.dueDate)
        _ = ask("find boston")
        XCTAssertEqual(ask("move 1 to every monday"), "Moved ‘Drive to Boston’ from Fri Nov 6 to Mon Nov 9, every Mon.")
        let trip = try insert("Trip to Oslo")
        try insert("Renew passport", under: trip)
        XCTAssertTrue(ask("move Renew passport to friday").hasPrefix("That is a sub-task"))
    }

    /// Asked twice, it says where the task is; and what a date phrase holds beside a date is not dropped in silence.
    func testAMoveIsOneDateAndOneMove() throws {
        let task = try insert("Fetch parcel", due: day(0), group: "Errands")
        XCTAssertEqual(ask("move Fetch parcel to friday 5pm"), "Moved ‘Fetch parcel’ from Wed Nov 4 to Fri Nov 6 at 5:00 PM.")
        XCTAssertEqual(ask("move Fetch parcel to friday 5pm"), "‘Fetch parcel’ is already on Fri Nov 6 at 5:00 PM. Nothing changed.")
        XCTAssertEqual(ask("move Fetch parcel to every monday"), "Moved ‘Fetch parcel’ from Fri Nov 6 at 5:00 PM to Mon Nov 9, every Mon.")
        XCTAssertEqual(ask("move Fetch parcel to every monday"), "‘Fetch parcel’ is already on Mon Nov 9, every Mon. Nothing changed.")
        XCTAssertEqual(writes, 2)
        for value in ["friday #Home", "friday p1", "tomorrow @post"] {
            XCTAssertTrue(ask("move Fetch parcel to \(value)").hasPrefix("A move changes a task’s date and nothing else"), value)
        }
        XCTAssertEqual(ask("move Fetch parcel to no date"), "‘Fetch parcel’ has no date now. It was Mon Nov 9. It no longer repeats every Mon.")
        XCTAssertEqual(ask("move Fetch parcel to no date"), "‘Fetch parcel’ has no date already. Nothing changed.")
        XCTAssertEqual(task.project?.name, "Errands")
        let id = JSONValue.string(task.id.uuidString)
        XCTAssertTrue(handler(Self.allBut, in: context).call(ClaudeTools.updateTask, ["id": id, "due": "friday p1"]).isError, "nor for Claude Desktop")
        XCTAssertNil(task.dueDate)
    }

    func testRenameSaysBothTitlesAndNeverWritesAMask() throws {
        let task = try insert("Fetch parcel")
        XCTAssertEqual(ask("rename Fetch parcel to Fetch both parcels"), "Renamed ‘Fetch parcel’ to ‘Fetch both parcels’.")
        XCTAssertEqual(task.title, "Fetch both parcels")
        let phone = try insert("Ring the vet on 555-0134")
        XCTAssertTrue(ask("rename Ring the vet on (number) to Ring the vet (number) now").contains("can only be changed in HITList"))
        XCTAssertEqual(phone.title, "Ring the vet on 555-0134")
    }

    /// "rename A to B" with a "to" in either can be read in more ways than one, and one of them may be a task nobody named.
    func testARenameThatReadsTwoWaysChangesNothing() throws {
        let bank = try insert("Go to the bank"), go = try insert("Go")
        let answer = ask("rename Go to the bank to Go to the post office")
        XCTAssertTrue(answer.hasPrefix("That can be read in more than one way, so nothing changed. Put the title in quotes: rename \""), answer)
        XCTAssertEqual([bank.title, go.title], ["Go to the bank", "Go"])
        XCTAssertEqual(ask("rename \"Go to the bank\" to \"Go to the post office\""), "Renamed ‘Go to the bank’ to ‘Go to the post office’.")
        _ = ask("find post")
        XCTAssertEqual(ask("rename 1 to \"Walk to the post office\""), "Renamed ‘Go to the post office’ to ‘Walk to the post office’.")
        XCTAssertEqual(go.title, "Go")
    }

    /// The old title is on nothing now. Asked for again it is told what became of it, and no other task answers to it.
    func testARenamedTaskIsToldByItsNewTitle() throws {
        let milk = try insert("Buy milk"), other = try insert("Milk")
        XCTAssertEqual(ask("rename Buy milk to Buy oat milk"), "Renamed ‘Buy milk’ to ‘Buy oat milk’.")
        XCTAssertEqual(ask("rename Buy milk to Buy oat milk"), "‘Buy oat milk’ has that title already. Nothing changed.")
        for text in ["done Buy milk", "move Buy milk to friday", "rename buy milk to Buy soy milk"] {
            XCTAssertEqual(ask(text), "That task is ‘Buy oat milk’ now. Nothing changed. Ask for it by that title.", text)
        }
        XCTAssertEqual(ask("rename Buy oat milk to Buy oat milk"), "‘Buy oat milk’ has that title already. Nothing changed.")
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(ask("done Buy oat milk"), "Done: ‘Buy oat milk’.")
        XCTAssertEqual(ask("done Buy milk"), "‘Buy oat milk’ is already done. Nothing changed.")
        XCTAssertTrue(milk.isCompleted)
        XCTAssertFalse(other.isCompleted)
        XCTAssertEqual(other.title, "Milk")
    }

    /// Asked politely, it is the request itself: dated, without the question's mark, for each verb.
    func testAPoliteQuestionDoesWhatItAsks() throws {
        XCTAssertEqual(ask("Can you remind me to call Sam tomorrow at 5pm?"), "Added ‘Call Sam’ (Thu Nov 5 at 5:00 PM, reminder at its time).")
        XCTAssertEqual(ask("Could you please add Buy milk tomorrow #Home?"),
                       "Added ‘Buy milk’ (Thu Nov 5, #Home). #Home is new, or was out of Claude’s sight until now.")
        XCTAssertEqual(ask("Can you move Buy milk to friday?"), "Moved ‘Buy milk’ from Thu Nov 5 to Fri Nov 6.")
        XCTAssertEqual(ask("Can you rename \"Buy milk\" to \"Buy oat milk\"?"), "Renamed ‘Buy milk’ to ‘Buy oat milk’.")
        XCTAssertEqual(ask("Would you mark Buy oat milk as done?"), "Done: ‘Buy oat milk’.")
        XCTAssertTrue(ask("Can you show me Call Sam?").hasPrefix("‘Call Sam’ ("))
        XCTAssertEqual(writes, 5)
        // Whether one may is a question, and nothing changes.
        for text in ["Can I move Call Sam to friday?", "May I rename Call Sam to Call Samuel?", "Can we mark Call Sam as done?", "Could I add Buy eggs?"] { _ = ask(text) }
        XCTAssertEqual(writes, 5)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted(), ["Buy oat milk", "Call Sam"])
    }

    // MARK: Finding

    /// Asked for with "find" or "show", a list is that list; with nothing in it, the words are looked for before anything is
    /// said to be missing.
    func testFindingReadsBothWays() throws {
        try insert("Return the overdue books")
        XCTAssertEqual(ask("find overdue"), "1 open task matches.\n1. Return the overdue books (no date)")
        XCTAssertEqual(ask("show overdue tasks"), "1 open task matches.\n1. Return the overdue books (no date)")
        try insert("Pay rent", due: day(-1))
        XCTAssertEqual(ask("find overdue tasks"), """
            Overdue: 1 task.
            1. Pay rent (overdue since Tue Nov 3)
            1 other open task has the words themselves: put them in quotes to find it.
            """)
        XCTAssertEqual(ask("find \"overdue\""), "1 open task matches.\n1. Return the overdue books (no date)")
        XCTAssertEqual(ask("find p1 tasks"), "That filter: no tasks.")
        XCTAssertEqual(ask("is Pay rent done?"), "1 open task matches.\n1. Pay rent (overdue since Tue Nov 3)")
        try insert("Pack for 2026-12-26")
        XCTAssertTrue(ask("find 26 Dec 2026").contains("1. Pack for 26 Dec 2026"), "by what a reply showed")
    }

    func testNothingDeletes() throws {
        let task = try insert("Fetch parcel")
        for text in ["delete Fetch parcel", "remove Fetch parcel", "undo", "reopen Fetch parcel"] {
            XCTAssertEqual(ask(text), "HITList never deletes, reopens or undoes from here: do that in HITList. Nothing changed.")
        }
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.id), [task.id])
        XCTAssertEqual(writes, 0)
    }

    // MARK: That very task or nothing

    /// The rule above all, put to the test by chance: a store full of titles that differ by an emoji, a mark, an accent or a
    /// word, some hidden, done or repeating; requests by title in every dress, each asked twice, while the person ticks,
    /// takes back and hides in between and the clock goes on. Whatever changes is one task, visible, of the title that was asked for,
    /// and the same request again changes nothing.
    func testARequestByTitleChangesThatVeryTaskOrNothing() throws {
        let titles = ["Mom", "📞 Mom", "🎁 Mom", "Mom!", "Mom?", "MOM", "Study C", "Study C#", "Study C++", "Pay $50", "Pay €50", "Taxes", "My taxes",
                      "The taxes", "Drive", "Drive to Boston", "Drive to Salem", "Go", "Go to the bank", "5", "Task 2", "2", "Pay invoice 1042",
                      "Pay invoice 1043", "Café", "Cafe", "Buy milk", "Buy milk.", "Buy oat milk", "Pack for 2026-12-26", "CALL SAM NOW", "Call Sam now"]
        /// Said here again on purpose, and simply: capitals, spaces and the marks at the ends are all that may differ.
        func said(_ title: String) -> String {
            title.lowercased().split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"“”'‘’ "))
        }
        var changes = 0, refusals = 0
        for (rule, seed) in [(Self.allBut, UInt64(1)), (Self.onlyShared, 2), (Self.allBut, 3)] {
            var chance = Chance(state: seed)
            settings.rule = rule
            settings.lastWrites = []
            container = ModelContainerFactory.preview()
            for title in titles + titles.shuffled(using: &chance).prefix(12) {
                var labels = rule.mode == .onlyShared ? ["claude"] : []
                if Int.random(in: 0..<5, using: &chance) == 0 { labels.append("private") }
                try insert(title, labels, due: day(Int.random(in: -2...9, using: &chance)), repeats: Int.random(in: 0..<6, using: &chance) == 0 ? .daily : nil,
                           done: Int.random(in: 0..<6, using: &chance) == 0)
            }
            func state() throws -> [UUID: [String]] {
                Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<TaskItem>()).map { task in
                    (task.id, [task.title, "\(task.isCompleted)", "\(String(describing: task.dueDate))", task.recurrence ?? ""])
                })
            }
            for step in 0..<TestDepth.of(50, whole: 160) {
                let asked = titles.randomElement(using: &chance)!, dress = Int.random(in: 0..<6, using: &chance)
                let shown = switch dress {
                case 0: "\"\(asked)\""
                case 1: "“\(asked)”"
                case 2: asked.uppercased()
                case 3: asked + "."
                case 4: "  " + asked.replacingOccurrences(of: " ", with: "  ")
                default: asked
                }
                let value = titles.randomElement(using: &chance)!
                let request = switch Int.random(in: 0..<5, using: &chance) {
                case 0: "move \(shown) to \(["friday", "tomorrow 5pm", "no date", "every monday"].randomElement(using: &chance)!)"
                case 1: "rename \(shown) to \(value)"
                case 2: "rename \(shown) to \"\(value)\""
                case 3: "mark \(shown) as done"
                default: "done \(shown)"
                }
                if Int.random(in: 0..<4, using: &chance) == 0 { _ = ask(["today", "inbox", "find mom", "find taxes"].randomElement(using: &chance)!) }
                let visible = Set(try handler(rule, in: context).visibleTasks().map(\.id)), before = try state()
                let answer = ask(request), after = try state(), changed = after.filter { before[$0.key] != $0.value }.map(\.key)
                XCTAssertLessThanOrEqual(changed.count, 1, "seed \(seed), step \(step): \(request): \(answer)")
                XCTAssertEqual(after.count, before.count)
                let isANumber = dress > 1 && ["2", "5", "Task 2"].contains(asked)
                for id in changed {
                    changes += 1
                    XCTAssertTrue(visible.contains(id), "seed \(seed), step \(step): a hidden task: \(request): \(answer)")
                    // "done 5" is the fifth of the list; in quotes it is a title.
                    guard !isANumber else { continue }
                    XCTAssertEqual(said(before[id]![0]), said(asked), "seed \(seed), step \(step): \(request): \(answer)")
                    XCTAssertFalse(answer.contains("othing changed"), "\(request): \(answer)")
                }
                if changed.isEmpty {
                    refusals += 1
                    XCTAssertTrue(answer.contains("othing changed"), "seed \(seed), step \(step): \(request): \(answer)")
                }
                let again = ask(request)
                XCTAssertEqual(try state(), after, "seed \(seed), step \(step), asked again: \(request): \(answer) Then: \(again)")
                // The person, meanwhile.
                if Int.random(in: 0..<5, using: &chance) == 0, let task = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).randomElement(using: &chance) {
                    TaskActions.toggleCompletion(task, in: context, now: now, calendar: Self.calendar)
                }
                if Int.random(in: 0..<9, using: &chance) == 0, let task = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).randomElement(using: &chance) {
                    // Hidden from here on, or no longer.
                    let isHidden = task.labelList.contains { $0.name == "private" }
                    task.labels = isHidden ? task.labelList.filter { $0.name != "private" } : task.labelList + [try TaskActions.findOrCreateLabel(named: "private", in: context)]
                    try context.save()
                }
                now = now.addingTimeInterval(Double(Int.random(in: 20...400, using: &chance)))
            }
        }
        XCTAssertGreaterThan(changes, TestDepth.of(20, whole: 60), "it does change things")
        XCTAssertGreaterThan(refusals, TestDepth.of(20, whole: 60))
    }

    /// Duet waits 45 seconds. Over a store grown to five thousand tasks the slowest answer, for a title that nobody has,
    /// takes about a second in a Debug build.
    func testAnswersAreQuickOverAGrownStore() throws {
        try TaskActions.seedGrownStore(.init(open: 600, completed: 4_400), in: context)
        let clock = ContinuousClock()
        for request in ["help", "find overdue tasks", "done Nothing like this at all", "done Pay invoice (number)", "move Nothing to friday", "show Nothing like it", "done 1"] {
            let took = clock.measure { _ = ask(request) }
            XCTAssertLessThan(took, .seconds(10), request)
            print("ANSWERED \(request): \(took)")
        }
    }

    // MARK: Hidden tasks

    /// What one task is made from, so that two stores can hold the same ones.
    private struct Seed {
        var title: String
        var labels: [String] = []
        var due: Date?
        var timed = false
        var group: String?
        var priority = 4
        var repeats: RecurrenceRule?
        var notes = ""
        var done = false
        var parent: String?
        let id = UUID()
    }

    /// Tasks of every kind, some of them hidden under each rule: by a label, by none, with a hidden parent, in a hidden
    /// Group, with the title of a visible one, completed, on the Flipboard, and private under a visible task.
    private lazy var seeds: [Seed] = [
        Seed(title: "Pay rent", labels: ["claude"], due: day(-1), group: "Flat", priority: 1),
        Seed(title: "Fetch parcel", labels: ["post"], due: day(0)),
        Seed(title: "Call Ingrid", labels: ["claude", "phone"], due: day(0, hour: 17), timed: true),
        Seed(title: "Water the fern", labels: ["claude"], due: day(0), repeats: .daily),
        Seed(title: "Trip to Oslo", labels: ["claude"], due: day(9), group: "Travel", notes: "Two bags"),
        Seed(title: "Renew passport", parent: "Trip to Oslo"),
        Seed(title: "Hide the ring", labels: ["private"], parent: "Trip to Oslo"),
        Seed(title: "Twin errand", labels: ["claude"], due: day(1)),
        Seed(title: "Twin errand", labels: ["private"], due: day(0), notes: "the other one"),
        Seed(title: "Counsellor notes", labels: ["private"], due: day(0), group: "Counselling", priority: 1, notes: "Pay rent late"),
        Seed(title: "Surprise for Maud", labels: ["private"], due: day(-2)),
        Seed(title: "Wrap the lamp", parent: "Surprise for Maud"),
        Seed(title: "Secret habit", labels: ["private", "flipboard"], due: day(-1), repeats: .daily),
        Seed(title: "Shave", labels: ["claude", "flipboard"], due: day(-1), repeats: RecurrenceRule(frequency: .daily, interval: 3)),
        Seed(title: "Old bill", labels: ["claude"], done: true),
        Seed(title: "Old scandal", labels: ["private"], done: true),
    ]

    /// A store of the seeds, or of only those Claude may see under `rule`: one where the hidden tasks never were.
    private func store(onlyWhatIsVisibleUnder rule: ClaudeAccessRule?) throws -> ModelContainer {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        var made: [String: TaskItem] = [:]
        for (index, seed) in seeds.enumerated() {
            if let rule {
                let parent = seeds.first { $0.title == seed.parent }
                let isVisible = rule.isVisible(seed, labelNames: \.labels) { $0.parent == nil ? nil : parent }
                guard isVisible else { continue }
            }
            let task = TaskItem(title: seed.title, notes: seed.notes, priority: seed.priority, dueDate: seed.due, hasDueTime: seed.timed,
                                project: try seed.group.map { try TaskActions.findOrCreateProject(named: $0, in: context) },
                                labels: try seed.labels.map { try TaskActions.findOrCreateLabel(named: $0, in: context) },
                                recurrence: seed.repeats)
            task.id = seed.id
            task.createdAt = Self.ten.addingTimeInterval(Double(index) * 60 - 1_000_000)
            task.isCompleted = seed.done
            task.completedAt = seed.done ? day(-1) : nil
            context.insert(task)
            task.parent = seed.parent.flatMap { made[$0] }
            if made[seed.title] == nil { made[seed.title] = task }
        }
        try context.save()
        return container
    }

    private static let everyKindOfRequest: [String?] = [
        nil, "help", "today", "overdue", "inbox", "upcoming", "all", "more", "completed", "#Counselling", "@private", "@flipboard",
        "no date", "p1", "today & p1", "recurring", "search: ring", "\"lamp\"", "completed & \"scandal\"", "#Counselling | p1",
        "find counsellor", "find ring", "find Surprise for Maud", "find rent", "find scandal", "find other", "habit", "Counsellor notes",
        "done Counsellor notes", "done counsellor", "complete Surprise for Maud", "done Wrap the lamp", "done Hide the ring",
        "done Secret habit", "done Old scandal", "done private", "show Counsellor notes", "show Surprise for Maud",
        "show Wrap the lamp", "show Hide the ring", "show Old scandal", "show Trip to Oslo", "show maud",
        "move Counsellor notes to friday", "move Surprise for Maud to tomorrow", "move Hide the ring to friday",
        "rename Counsellor notes to Something", "rename Secret habit to Something", "delete Counsellor notes",
        "inbox", "show 2", "done 3", "show Twin errand", "move Twin errand to friday", "rename Twin errand to Twin errands",
        "done Twin errands", "today", "done 1", "done Trip to Oslo", "done Shave", "add Buy bread tomorrow #Flat", "add Diary @private",
        "find diary", "all", "more", "help", "find overdue tasks", "show tasks about ring",
        "done Twin errand", "done Twin errand", "move Twin errand to monday", "done Water the fern", "done Water the fern",
        "rename Call Ingrid to Call Edith", "done Call Ingrid", "done Pay rent (number)", "done task 1", "show #1", "is Old scandal done?",
        "remind me what's due today", "add Hem the dress\nHide the ring", "find tasks without a date",
    ]
    /// These say a hidden Group's name themselves, so an answer may.
    private static let asksThatNameAHiddenGroup: [String?] = [
        "add Print the form #Counselling", "#Counselling", "find Counselling", "add Copy the form #Counselling", "done Print the form", "today", "all",
    ]

    /// The strongest form of the rule: with the hidden tasks in the store, every answer is letter for letter the one given
    /// where they never were. So none is listed, counted, named, matched, completed or hinted at.
    func testEveryAnswerIsTheOneGivenWhereTheHiddenTasksNeverWere() throws {
        for rule in [Self.allBut, Self.onlyShared] {
            settings.rule = rule
            settings.lastWrites = [] // two new stores, in which nothing was done yet
            let whole = try store(onlyWhatIsVisibleUnder: nil), without = try store(onlyWhatIsVisibleUnder: rule)
            let otherSuite = suiteName + "-without"
            let other = ClaudeSettings(defaults: UserDefaults(suiteName: otherSuite)!, storeSuffix: nil)
            defer { UserDefaults().removePersistentDomain(forName: otherSuite) }
            other.isAllowed = true
            other.rule = rule
            for request in Self.everyKindOfRequest + Self.asksThatNameAHiddenGroup {
                let answer = ClaudeAsk(settings: settings) { [unowned self] in handler($0, in: whole.mainContext) }.answer(request)
                let expected = ClaudeAsk(settings: other) { [unowned self] in handler($0, in: without.mainContext) }.answer(request)
                XCTAssertEqual(answer, expected, "\(rule.mode): \(request ?? "nil")")
            }
            // And nothing hidden was changed on the way, but for a sub-task completed with its task, as in the app.
            for seed in seeds where !rule.isVisible(seed, labelNames: \.labels, parent: { s in self.seeds.first { $0.title == s.parent } }) {
                let id = seed.id
                let task = try XCTUnwrap(whole.mainContext.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first)
                XCTAssertEqual(task.title, seed.title)
                XCTAssertEqual(task.dueDate, seed.due, seed.title)
                if seed.parent == nil { XCTAssertEqual(task.isCompleted, seed.done, seed.title) }
            }
        }
    }

    /// A hiding label of several words, as the label card and Todoist's import make it, is the one Settings keeps without its
    /// spaces: for every way Claude reads, from here, by the tools and by Copy for Claude, in both modes (brief 216, third
    /// round). A task that becomes another's sub-task is `TaskActions.makeSubtask`'s, which compares by capitals only.
    func testAHidingLabelOfSeveralWordsHidesFromEveryDoor() throws {
        for typed in ["Not for Claude", "notforclaude", "Nót for Claude"] {
            for mode in ClaudeAccessRule.Mode.allCases {
                container = ModelContainerFactory.preview()
                settings.rule = ClaudeAccessRule(mode: mode, hiddenLabel: typed)
                XCTAssertFalse(settings.rule.allows(labelNames: ["Not for Claude", "claude"]), "\(typed), as it is kept")
                let party = try insert("Plan the party", ["claude"], due: day(0))
                let ring = try insert("Buy the ring", ["Not for Claude", "claude"], due: day(0), group: "Surprises")
                let connector = handler(settings.rule, in: context)
                for text in [ask("today"), ask("find ring"), ask("done Buy the ring"), ask("#Surprises"), connector.call(ClaudeTools.listTasks, [:]).text,
                             connector.call(ClaudeTools.getTask, ["id": .string(ring.id.uuidString)]).text, connector.call(ClaudeTools.listGroups, [:]).text,
                             connector.call(ClaudeTools.listLabels, [:]).text, try ClaudeExport.text(from: context, rule: settings.rule)] {
                    for word in ["Buy the ring", "Surprises", "Not for Claude"] { XCTAssertFalse(text.contains(word), "\(typed), \(mode): \(word) in \(text.prefix(300))") }
                }
                XCTAssertFalse(ring.isCompleted)
                XCTAssertTrue(TaskActions.makeSubtask(ring, of: party, in: context, hiddenLabel: settings.rule.hiddenLabel))
                XCTAssertEqual(ring.labelList.map(\.name), ["Not for Claude"], "nested, it keeps the label that hides it, and only that")
                XCTAssertFalse(ask("show Plan the party").contains("Buy the ring"))
            }
        }
    }

    /// The sharing label too, and no second label is made of the same words.
    func testASharingLabelOfSeveralWordsIsOneLabel() throws {
        settings.rule = ClaudeAccessRule(mode: .onlyShared, sharedLabel: "For Claude")
        let idea = try insert("Shared idea", ["For Claude", "Two Words"], due: day(0))
        XCTAssertEqual(ask("today"), "Today, Wed Nov 4: 1 task with @ForClaude.\n1. Shared idea (no time, @\"Two Words\")")
        XCTAssertEqual(ask("add Draft the plan"), "Added ‘Draft the plan’ (no date, @\"For Claude\").")
        let changed = handler(settings.rule, in: context).call(ClaudeTools.updateTask, ["id": .string(idea.id.uuidString), "labels": ["Two Words", "home"]])
        XCTAssertFalse(changed.isError, changed.text)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskLabel>()).map(\.name).sorted(), ["For Claude", "Two Words", "home"])
        XCTAssertEqual(Set(idea.labelList.map(\.name)), ["For Claude", "Two Words", "home"])
        // How a label it sees no task of is spelled is not told.
        try insert("Counsellor notes", ["Mind Doctor", "private"])
        XCTAssertTrue(ask("add Ring back @minddoctor").contains("@minddoctor"))
    }

    /// The same for requests nobody thought of: verbs, filters, numbers and pieces of every title, visible and hidden,
    /// put together by chance, one after the other, so a list, its numbers and the changes before them count too.
    func testNoRequestPutTogetherByChanceTellsTheStoresApart() throws {
        let words = seeds.flatMap { $0.title.split(separator: " ").map(String.init) } + ["Counselling", "other", "late", "bags"]
        let verbs = ["done", "complete", "show", "find", "search for", "list", "mark", "what's", ""]
        let filters = ["today", "overdue", "inbox", "upcoming", "all", "more", "help", "completed", "p1", "recurring", "no date", "@private",
                       "@claude", "#Counselling", "#Travel", "has date & !@claude", "search: ", "\"", "(", "&", "|", "!"]
        for (rule, seed) in [(Self.allBut, UInt64(216)), (Self.onlyShared, UInt64(612))] {
            var chance = Chance(state: seed)
            settings.rule = rule
            settings.lastWrites = []
            let whole = try store(onlyWhatIsVisibleUnder: nil), without = try store(onlyWhatIsVisibleUnder: rule)
            let otherSuite = suiteName + "-chance"
            let other = ClaudeSettings(defaults: UserDefaults(suiteName: otherSuite)!, storeSuffix: nil)
            defer { UserDefaults().removePersistentDomain(forName: otherSuite) }
            other.isAllowed = true
            other.rule = rule
            var last = ""
            for step in 0..<TestDepth.of(80, whole: 250) {
                let title = seeds.randomElement(using: &chance)!.title, some = words.shuffled(using: &chance).prefix(Int.random(in: 1...3, using: &chance))
                let plain = switch Int.random(in: 0..<11, using: &chance) {
                case 8: "find " + filters.randomElement(using: &chance)! + " tasks"
                case 9: "add " + some.joined(separator: " ") + ["\nnote: ", "\n", " #Counselling\nnote: "].randomElement(using: &chance)! + title
                case 10: ["done", "show", "move", "rename"].randomElement(using: &chance)! + " \"\(title)\"" + ["", " to friday", " to \"\(title)\""].randomElement(using: &chance)!
                case 0: filters.randomElement(using: &chance)!
                case 1: filters.shuffled(using: &chance).prefix(3).joined(separator: " ")
                case 2: verbs.randomElement(using: &chance)! + " " + title
                case 3: verbs.randomElement(using: &chance)! + " " + some.joined(separator: " ")
                case 4: verbs.randomElement(using: &chance)! + " \(Int.random(in: 1...12, using: &chance))"
                case 5: "move \(title) to " + ["friday 5pm", "no date", "every monday", title].randomElement(using: &chance)!
                case 6: "rename \(title) to " + some.joined(separator: " ")
                default: "add " + some.joined(separator: " ") + [" tomorrow", " p1 friday", " #Counselling", ""].randomElement(using: &chance)!
                }
                // Duet may ask the same again.
                let request = step > 0 && Int.random(in: 0..<5, using: &chance) == 0 ? last : plain
                last = request
                let answer = ClaudeAsk(settings: settings) { [unowned self] in handler($0, in: whole.mainContext) }.answer(request)
                let expected = ClaudeAsk(settings: other) { [unowned self] in handler($0, in: without.mainContext) }.answer(request)
                XCTAssertEqual(answer, expected, "seed \(seed), step \(step), \(rule.mode): \(request)")
                XCTAssertLessThanOrEqual(answer.utf16.count, ClaudeAskReply.limit)
            }
        }
    }

    /// The same numbers every run.
    private struct Chance: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Every answer read through for the hidden titles, the hidden Group and what a hidden task's description says.
    func testNoAnswerHoldsAWordOfAHiddenTask() throws {
        let hidden: [(ClaudeAccessRule, [String])] = [
            (Self.allBut, ["Counsellor", "Counselling", "Surprise", "Maud", "Wrap the lamp", "Hide the ring", "Secret habit", "scandal",
                           "the other one", "rent late"]),
            (Self.onlyShared, ["Counsellor", "Counselling", "Surprise", "Maud", "Wrap the lamp", "Secret habit", "scandal", "Fetch parcel",
                               "@post", "the other one", "rent late"]),
        ]
        for (rule, words) in hidden {
            settings.rule = rule
            container = try store(onlyWhatIsVisibleUnder: nil)
            for request in Self.everyKindOfRequest {
                let answer = ask(request)
                for word in words {
                    XCTAssertFalse(answer.localizedCaseInsensitiveContains(word), "\(rule.mode), \(request ?? "nil"): “\(word)” in \(answer)")
                }
            }
        }
    }

    func testAHiddenTitleGetsTheWordsOfOneThatNeverWas() throws {
        container = try store(onlyWhatIsVisibleUnder: nil)
        for rule in [Self.allBut, Self.onlyShared] {
            settings.rule = rule
            for verb in ["done %", "complete %", "show %", "move % to friday", "rename % to Something", "find %"] {
                let never = ask(verb.replacingOccurrences(of: "%", with: "Zebra crossing"))
                for title in ["Counsellor notes", "Surprise for Maud", "Wrap the lamp", "Secret habit", "Old scandal"] {
                    XCTAssertEqual(ask(verb.replacingOccurrences(of: "%", with: title)), never, "\(rule.mode): \(verb), \(title)")
                }
            }
        }
        XCTAssertEqual(writes, 0)
        XCTAssertTrue(logged.isEmpty)
        XCTAssertTrue(completed.isEmpty)
    }

    /// One title, one of them hidden: the visible one is meant, and nothing says there is another.
    func testAHiddenTwinIsNoTwin() throws {
        let hidden = try insert("Twin errand", ["private"], due: day(0)), open = try insert("Twin errand", due: day(1))
        XCTAssertEqual(ask("done Twin errand"), "Done: ‘Twin errand’.")
        XCTAssertTrue(open.isCompleted)
        XCTAssertFalse(hidden.isCompleted)
        XCTAssertEqual(ask("done Twin errand"), "‘Twin errand’ is already done. Nothing changed.")
        XCTAssertFalse(hidden.isCompleted)
    }

    /// A private sub-task of a task Claude sees is in no list, no count and no answer; nor in the connector's (until brief
    /// 216, `get_task` named it).
    func testAPrivateSubtaskOfAVisibleTaskIsNeitherNamedNorCounted() throws {
        let trip = try insert("Trip to Oslo", due: day(0))
        try insert("Renew passport", under: trip)
        try insert("Hide the ring", ["private"], under: trip)
        XCTAssertEqual(ask("today"), "Today, Wed Nov 4: 1 task.\n1. Trip to Oslo (no time, sub-tasks 0 of 1 done)")
        XCTAssertEqual(ask("show Trip to Oslo"), "‘Trip to Oslo’ (Wed Nov 4)\nSub-tasks, 0 of 1 done:\n- Renew passport (open)")
        let result = handler(Self.allBut, in: context).call(ClaudeTools.getTask, ["id": .string(trip.id.uuidString)])
        XCTAssertTrue(result.text.contains("Renew passport"))
        XCTAssertFalse(result.text.contains("Hide the ring"), result.text)
        let list = handler(Self.allBut, in: context).call(ClaudeTools.listTasks, [:])
        XCTAssertTrue(list.text.contains("\"0 of 1\""), list.text)
        // In the other mode too: a sub-task follows its task, but for one that is @private itself.
        trip.labels = [try TaskActions.findOrCreateLabel(named: "claude", in: context)]
        let shared = handler(Self.onlyShared, in: context).call(ClaudeTools.getTask, ["id": .string(trip.id.uuidString)]).text
        XCTAssertTrue(shared.contains("Renew passport"))
        XCTAssertFalse(shared.contains("Hide the ring"), shared)
    }

    /// @private hides beside @claude and anywhere below, in both modes, from Claude Desktop as from here; and a task that is
    /// both is in no count, no export and no Group's name.
    func testPrivateHidesInBothModesWhateverElseATaskCarries() throws {
        let both = try insert("Counsellor notes", ["claude", "private"], due: day(0), group: "Counselling")
        let party = try insert("Plan the party", ["claude"], due: day(0))
        try insert("Hide the ring", ["private", "claude"], under: party)
        for rule in [Self.allBut, Self.onlyShared] {
            settings.rule = rule
            XCTAssertTrue(ask("today").hasSuffix("\n1. Plan the party (no time\(rule.mode == .onlyShared ? "" : ", @claude"))"), ask("today"))
            XCTAssertEqual(ask("done Counsellor notes"), ask("done Zebra crossing"))
            let connector = handler(rule, in: context)
            XCTAssertTrue(connector.call(ClaudeTools.getTask, ["id": .string(both.id.uuidString)]).isError)
            let everything = connector.call(ClaudeTools.listTasks, [:]).text + connector.call(ClaudeTools.listGroups, [:]).text
                + (try ClaudeExport.text(from: context, rule: rule))
            for word in ["Counsell", "Hide the ring"] { XCTAssertFalse(everything.contains(word), "\(rule.mode): \(word)") }
        }
        XCTAssertFalse(both.isCompleted)
    }

    /// Nothing is shared until a task is labelled, and an empty list says how, whatever else the store holds.
    func testAnEmptyShareSaysHowToShare() throws {
        settings.rule = Self.onlyShared
        let empty = ask("today")
        XCTAssertEqual(empty, "Today, Wed Nov 4: no tasks with @claude. In HITList, label a task @claude to share it with Claude.")
        try insert("Fetch parcel", due: day(0))
        XCTAssertEqual(ask("today"), empty, "nothing says there are others")
        try insert("Call Ingrid", ["claude"])
        XCTAssertEqual(ask("today"), "Today, Wed Nov 4: no tasks with @claude.")
    }

    /// Quick add knows every Group and label by name, as the connector's add always has, so a task goes where the person
    /// said even when every other task there is hidden. That one was made and that one was there out of Claude's sight are
    /// told in the same words. What can still tell them apart is the name's own capitals, and its second word when it is
    /// typed without quotes. Never what is in it.
    func testAddingToAGroupClaudeCannotSeeTellsOnlyThatItIsThere() throws {
        let adds = ["add Print the form #counselling @doctor", "add Measure up #Loft Works"]
        XCTAssertEqual(adds.map(ask), [
            "Added ‘Print the form’ (no date, #counselling, @doctor). #counselling and @doctor are new, or were out of Claude’s sight until now.",
            "Added ‘Measure up Works’ (no date, #Loft). #Loft is new, or was out of Claude’s sight until now.",
        ], "where there are none of these names")

        for task in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(task) }
        for group in try context.fetch(FetchDescriptor<Project>()) { context.delete(group) }
        for label in try context.fetch(FetchDescriptor<TaskLabel>()) { context.delete(label) }
        try insert("Counsellor notes", ["private", "Doctor"], group: "Counselling")
        try insert("Quote from the builder", ["private"], group: "Loft Works")
        XCTAssertEqual(ask("#Counselling"), "That filter: no tasks.")
        XCTAssertEqual(adds.map(ask), [
            "Added ‘Print the form’ (no date, #Counselling, @Doctor). #Counselling and @Doctor are new, or were out of Claude’s sight until now.",
            "Added ‘Measure up’ (no date, #\"Loft Works\"). #\"Loft Works\" is new, or was out of Claude’s sight until now.",
        ])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Project>()), 2)
        XCTAssertEqual(ask("#Counselling"), "That filter: 1 task.\n1. Print the form (no date, #Counselling, @Doctor)")
    }

    // MARK: What Duet would hide

    /// A store full of codes, links and passwords: every answer short, plain, and without one of them or an id.
    func testEveryAnswerIsShortPlainText() throws {
        let titles = ["Door code 482913", "wifi password is Tortuga88", "Ring the bank on +1 (555) 010-4477", "Read https://example.com/a?b=48291",
                      "Flight UA1182 to Oslo", "Return order 112-4583920-1234567", "Write to maud@example.com", "ISBN 978-0-14-032872-1"]
        for (index, title) in titles.enumerated() {
            try insert(title, due: day(index % 3), group: "Flat 48291", notes: "PIN: 4829\nhttps://example.com/\(index)")
        }
        for index in 1...60 { try insert("An ordinary task with a rather long title, number \(index) of many", due: day(index % 5)) }
        for request in ["help", "today", "inbox", "more", "more", "upcoming", "all", "find example", "show Door code 482913", "show wifi",
                        "done bank", "show 1", "#\"Flat 48291\"", "move Flight UA1182 to Oslo to friday", "done Door code 482913",
                        "add Ring 555-0134 about code 9917 tomorrow", "rename Write to maud@example.com to Mail maud@example.com"] {
            let answer = ask(request)
            XCTAssertLessThanOrEqual(answer.utf16.count, ClaudeAskReply.limit, request)
            for leak in ["4829", "Tortuga", "4477", "http", "example.com", "1182", "4583920", "032872", "0134", "9917"] {
                XCTAssertFalse(answer.contains(leak), "\(request): \(leak) in \(answer)")
            }
            XCTAssertNil(answer.firstMatch(of: #/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}/#), "no id: \(answer)")
            XCTAssertNil(answer.firstMatch(of: #/\d{5}/#), answer)
        }
    }

    // MARK: The action

    /// The action itself, as Shortcuts runs it: the app's store, its settings, text out.
    func testTheActionAnswersFromTheAppsStore() async throws {
        let app = ClaudeSettings()
        let was = (app.isAllowed, app.rule)
        defer { app.rule = was.1; app.isAllowed = was.0; app.lastList = nil; app.lastWrites = [] }
        IntentStore.register(container)
        let intent = AskHITListIntent()
        app.isAllowed = false
        var answer = try await intent.perform().value
        XCTAssertEqual(answer, ClaudeAskReply.off)
        app.isAllowed = true
        app.rule = Self.allBut
        answer = try await intent.perform().value
        XCTAssertTrue(answer?.contains("add Buy milk tomorrow 5pm #Home") == true, answer ?? "")
        intent.request = "add Fetch parcel"
        answer = try await intent.perform().value
        XCTAssertEqual(answer, "Added ‘Fetch parcel’ (no date).")
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title), ["Fetch parcel"])
        IntentStore.reset()
        answer = try await intent.perform().value
        XCTAssertEqual(answer, String(localized: IntentFailure.appNotReady.localizedStringResource))
        XCTAssertEqual(AskHITListIntent.supportedModes, .background, "never opens the app")
    }

    func testTheLogSaysItCameByTheShortcut() {
        XCTAssertEqual(ClaudeToolHandler.Door.shortcut.logFields, ["via": "claude", "by": "shortcut"])
        XCTAssertEqual(ClaudeToolHandler.Door.connector.logFields, ["via": "claude"], "as it always was")
    }

    /// The live handler's completion reaches the app's Undo toast.
    func testACompletionShowsTheUndoToast() throws {
        let task = try insert("Fetch parcel")
        let popouts = PopoutController(draftDefaults: defaults, center: .default)
        let ask = ClaudeAsk(settings: settings) { [unowned self] rule in .live(context: context, rule: rule, door: .shortcut) }
        XCTAssertEqual(ask.answer("done Fetch parcel"), "Done: ‘Fetch parcel’.")
        XCTAssertEqual(popouts.toast.completed.map(\.id), [task.id])
        popouts.undoCompletions(in: context)
        XCTAssertFalse(task.isCompleted)
    }
}
