import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Siri and Shortcuts (brief 46): the logic behind each App Intent, run against an in-memory container.
@MainActor
final class IntentsTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    /// Wednesday 2026-11-04 10:00 local time.
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        IntentStore.reset()
        container = nil
        context = nil
    }

    private func fetch<M: PersistentModel>(_ type: M.Type) throws -> [M] { try context.fetch(FetchDescriptor<M>()) }

    private func day(_ offset: Int, hour: Int? = nil, minute: Int = 0) -> Date {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        guard let hour else { return start }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)!
    }

    // MARK: Add Task

    func testAddTaskParsesLikeTheQuickAddCard() throws {
        let added = try IntentActions.addTask("Buy milk tom 5pm p1 #Home @errands", group: nil, in: context, now: now)
        let task = try XCTUnwrap(try fetch(TaskItem.self).first)
        XCTAssertEqual(added.id, task.id)
        XCTAssertEqual(task.title, "Buy milk")
        XCTAssertEqual(task.priority, 1)
        XCTAssertEqual(task.dueDate, day(1, hour: 17))
        XCTAssertTrue(task.hasDueTime)
        XCTAssertEqual(task.project?.name, "Home")
        XCTAssertEqual(task.labelList.map(\.name), ["errands"])
        XCTAssertFalse(context.hasChanges, "the task is saved, so CloudKit mirrors it")
    }

    func testAddTaskDialogNamesTheTaskAndItsDay() throws {
        let timed = try IntentActions.addTask("Buy milk tomorrow 5pm", group: nil, in: context, now: now)
        let time = day(1, hour: 17).formatted(.dateTime.hour().minute())
        XCTAssertEqual(timed.dialog, "Added ‘Buy milk’ for tomorrow \(time)")
        let today = try IntentActions.addTask("Call Sam today", group: nil, in: context, now: now)
        XCTAssertEqual(today.dialog, "Added ‘Call Sam’ for today")
        let undated = try IntentActions.addTask("Read a book", group: nil, in: context, now: now)
        XCTAssertEqual(undated.dialog, "Added ‘Read a book’")
    }

    /// "Remind me at 5 to call mom" is a task due at 5 PM, reminded at the time, and Siri says so (the review of brief
    /// 175, finding 4: it was an undated task, and the reply named no reminder).
    func testAddTaskDialogNamesTheReminder() throws {
        let spoken = try IntentActions.addTask("Remind me at 5 to call mom", group: nil, in: context, now: now)
        let task = try XCTUnwrap(IntentActions.task(id: spoken.id, in: context))
        XCTAssertEqual(task.title, "Call mom")
        XCTAssertEqual(task.dueDate, day(0, hour: 17))
        XCTAssertTrue(task.hasDueTime)
        XCTAssertEqual(task.reminderOffsetMinutes, 0)
        let five = day(0, hour: 17).formatted(.dateTime.hour().minute())
        XCTAssertEqual(spoken.dialog, "Added ‘Call mom’ for today \(five), reminding you at the time")

        let before = try IntentActions.addTask("Buy milk tomorrow 5pm remind me 30 minutes before", group: nil, in: context, now: now)
        XCTAssertEqual(before.dialog, "Added ‘Buy milk’ for tomorrow \(five), reminding you 30 minutes before")
        let fromNow = try IntentActions.addTask("Remind me in 15 minutes to put the kettle on", group: nil, in: context, now: now)
        let quarter = day(0, hour: 10, minute: 15).formatted(.dateTime.hour().minute())
        XCTAssertEqual(fromNow.dialog, "Added ‘Put the kettle on’, reminding you today \(quarter)")
    }

    func testAddTaskUnderstandsDictatedTimes() throws {
        // Siri writes "5 PM" and "5:30 p.m."; the card's parser must read both.
        try IntentActions.addTask("Buy milk tomorrow at 5 PM", group: nil, in: context, now: now)
        try IntentActions.addTask("Pick up Sam tomorrow at 5:30 p.m.", group: nil, in: context, now: now)
        let tasks = try fetch(TaskItem.self).sorted { $0.title < $1.title }
        XCTAssertEqual(tasks.map(\.title), ["Buy milk", "Pick up Sam"])
        XCTAssertEqual(tasks.map(\.dueDate), [day(1, hour: 17), day(1, hour: 17, minute: 30)])
        XCTAssertTrue(tasks.allSatisfy(\.hasDueTime))
    }

    func testAddTaskPutsTheTaskInTheChosenGroupUnlessTheTextNamesOne() throws {
        let home = Project(name: "Home")
        let work = Project(name: "Work")
        context.insert(home)
        context.insert(work)
        try context.save()

        try IntentActions.addTask("Fix the tap", group: home.id, in: context, now: now)
        try IntentActions.addTask("Send report #Work", group: home.id, in: context, now: now)
        let tasks = try fetch(TaskItem.self)
        XCTAssertEqual(tasks.first { $0.title == "Fix the tap" }?.project?.id, home.id)
        XCTAssertEqual(tasks.first { $0.title == "Send report" }?.project?.id, work.id, "a typed #Group wins, as on the card")
        XCTAssertEqual(try fetch(Project.self).count, 2)
    }

    /// Brief 189: "Hey Siri, Tars" → "What's the task?" → "Tars, call the dentist tomorrow at four". What Siri hands
    /// over is read as the ring's words are: the ring's word is never the title, and the hour said in words is the
    /// afternoon's, as on the card.
    func testSiriAnswerWithTheRingsWordBecomesTheTask() throws {
        let added = try IntentActions.addSpokenTask("Tars, call the dentist tomorrow at four.", group: nil, in: context, now: now)
        let task = try XCTUnwrap(IntentActions.task(id: added.id, in: context))
        XCTAssertEqual(task.title, "Call the dentist")
        XCTAssertEqual(task.dueDate, day(1, hour: 16))
        XCTAssertTrue(task.hasDueTime)
        let four = day(1, hour: 16).formatted(.dateTime.hour().minute())
        XCTAssertTrue(added.dialog.hasPrefix("Added ‘Call the dentist’ for tomorrow \(four)"), added.dialog)

        // Round 1 of the review: only "Tars", only with a mark; "Task" as 0.9.21 read it; Jarvis never.
        XCTAssertEqual(try IntentActions.addSpokenTask("Task buy milk", group: nil, in: context, now: now).title, "Task buy milk")
        XCTAssertEqual(try IntentActions.addSpokenTask("Task: buy milk", group: nil, in: context, now: now).title, "Buy milk")
        XCTAssertEqual(try IntentActions.addSpokenTask("Task force agenda", group: nil, in: context, now: now).title,
                       "Task force agenda")
        XCTAssertEqual(try IntentActions.addSpokenTask("Tars call the bank", group: nil, in: context, now: now).title,
                       "Tars call the bank", "no mark: the word stays")
        XCTAssertEqual(try IntentActions.addSpokenTask("Jarvis birthday present", group: nil, in: context, now: now).title,
                       "Jarvis birthday present")
    }

    /// The capital goes on after the parser has taken its words out (review of brief 189, finding 8), on the Siri road
    /// only: the ring's road (`addTask` without `capitalizingTitle`) is as it was.
    func testASiriTitleStartsWithACapitalAfterTheParser() throws {
        let spoken = try IntentActions.addSpokenTask("Tars, tomorrow call mom", group: nil, in: context, now: now)
        XCTAssertEqual(spoken.title, "Call mom")
        XCTAssertEqual(IntentActions.task(id: spoken.id, in: context)?.dueDate, day(1))
        XCTAssertEqual(try IntentActions.addSpokenTask("Tars, every Monday take out the trash", group: nil, in: context,
                                                       now: now).title, "Take out the trash")
        XCTAssertEqual(try IntentActions.addSpokenTask("Tars, tomorrow iPhone case", group: nil, in: context, now: now).title,
                       "iPhone case", "a word with capitals of its own")
        XCTAssertEqual(try IntentActions.addTask("Tomorrow call mom", group: nil, in: context, now: now).title, "call mom",
                       "the ring's road, unchanged here")
    }

    /// A Siri answer of only "Tars" is what 0.9.21 made of it: a task called "Tars".
    func testASiriAnswerOfOnlyTheRingsWordIsWhat0921Made() throws {
        XCTAssertEqual(try IntentActions.addSpokenTask("Tars.", group: nil, in: context, now: now).title, "Tars")
        XCTAssertThrowsError(try IntentActions.addSpokenTask("Task:", group: nil, in: context, now: now)) { error in
            XCTAssertEqual(error as? IntentFailure, .emptyTitle)
        }
    }

    /// Add Task's `perform` goes through the spoken road (review of brief 189, finding 7): the line that makes it live.
    func testAddTaskIntentReadsItsTextOnTheSpokenRoad() async throws {
        IntentStore.register(container)
        var intent = AddTaskIntent()
        intent.text = "Tars, tomorrow call the bank"
        _ = try await intent.perform()
        let tasks = try fetch(TaskItem.self)
        XCTAssertEqual(tasks.map(\.title), ["Call the bank"])
        XCTAssertEqual(tasks.first?.dueDate.map { Calendar.current.isDateInTomorrow($0) }, true)
    }


    func testAddTaskWithoutATitleAddsNothing() throws {
        XCTAssertThrowsError(try IntentActions.addTask("   p1 tomorrow ", group: nil, in: context, now: now)) { error in
            XCTAssertEqual(error as? IntentFailure, .emptyTitle)
        }
        XCTAssertTrue(try fetch(TaskItem.self).isEmpty)
    }

    func testAddTaskWithAGroupThatIsGoneSaysSo() throws {
        XCTAssertThrowsError(try IntentActions.addTask("Fix the tap", group: UUID(), in: context, now: now)) { error in
            XCTAssertEqual(error as? IntentFailure, .groupNotFound)
        }
        XCTAssertTrue(try fetch(TaskItem.self).isEmpty)
    }

    func testIntentsUseTheAppsOwnContainer() throws {
        XCTAssertThrowsError(try IntentStore.context()) { error in
            XCTAssertEqual(error as? IntentFailure, .appNotReady)
        }
        IntentStore.register(container)
        XCTAssertTrue(try IntentStore.context() === container.mainContext,
                      "one container per store: intents write through the app's main context")
    }

    /// Round 32 (brief 157, the data review's B10): on the in-memory fallback Siri said "Added" for a task gone at quit.
    /// Now every intent says, in plain words, that nothing would be saved.
    func testIntentsRefuseInPlainWordsOnTheInMemoryFallback() throws {
        IntentStore.register(container)
        XCTAssertThrowsError(try IntentStore.context(inMemory: true)) { error in
            XCTAssertEqual(error as? IntentFailure, .notSaving)
        }
        XCTAssertEqual(String(localized: IntentFailure.notSaving.localizedStringResource),
                       "HITList couldn’t open your tasks, so nothing would be saved. Open HITList to see why.")
        XCTAssertNoThrow(try IntentStore.context(inMemory: false))
    }

    func testGroupQueryListsAndFindsGroups() throws {
        let home = Project(name: "Home", sortOrder: 1)
        let work = Project(name: "Work", sortOrder: 0)
        context.insert(home)
        context.insert(work)
        try context.save()
        XCTAssertEqual(try IntentActions.groups(in: context).map(\.name), ["Work", "Home"])
        XCTAssertEqual(try IntentActions.groups(matching: "ho", in: context).map(\.name), ["Home"])
        XCTAssertEqual(try IntentActions.groups(ids: [home.id], in: context).map(\.name), ["Home"])
    }

    // MARK: Open screens

    func testOpenIntentsMapToTabsAndSidebarItems() {
        XCTAssertEqual(HITScreen.allCases.map(\.mobileTab), [.today, .inbox, .upcoming, .flipboard])
        XCTAssertEqual(HITScreen.allCases.map(\.sidebarItem), [.today, .inbox, .upcoming, .flipboard])
    }

    func testOpenRequestWaitsForAShellAndIsTakenOnce() async throws {
        let router = IntentRouter()
        XCTAssertNil(router.take())
        router.open(.inbox)
        XCTAssertEqual(router.request?.screen, .inbox, "kept until a shell appears (a cold launch from Siri)")
        let first = router.request
        router.open(.inbox)
        XCTAssertNotEqual(router.request, first, "opening the same screen again is a new request")
        XCTAssertEqual(router.take(), .inbox)
        XCTAssertNil(router.take())
        XCTAssertNil(router.request)
    }

    func testOpenScreenIntentSendsItsScreenToTheRouter() async throws {
        _ = try await OpenScreenIntent(.upcoming).perform()
        XCTAssertEqual(IntentRouter.shared.take(), .upcoming)
    }

    // MARK: Today's tasks

    @discardableResult
    private func insert(_ title: String, due: Date?, time: Bool = false, priority: Int = 4, done: Bool = false,
                        parent: TaskItem? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, priority: priority, dueDate: due, hasDueTime: time)
        task.isCompleted = done
        context.insert(task)
        task.parent = parent
        try context.save()
        return task
    }

    func testTodayListsOverdueFirstThenTodayInTheTodayScreensOrder() throws {
        try insert("Pay rent", due: day(-1))
        try insert("Buy milk", due: day(0, hour: 17), time: true)
        let urgent = try insert("Call Sam", due: day(0), priority: 1)
        try insert("Done already", due: day(0), done: true)
        try insert("Sub-task", due: day(0), parent: urgent)
        try insert("Tomorrow's", due: day(1))
        try insert("Someday", due: nil)

        let summary = try IntentActions.today(in: context, now: now)
        XCTAssertEqual(summary.lines.map(\.title), ["Pay rent", "Call Sam", "Buy milk"])
        XCTAssertEqual(summary.lines.map(\.isOverdue), [true, false, false])
        XCTAssertEqual(summary.lines.map(\.when), ["Yesterday", nil, DueFormatter.timeText(for: day(0, hour: 17))])
        XCTAssertEqual(summary.overdueCount, 1)
        XCTAssertEqual(summary.headline, "3 tasks today, 1 overdue.")
        XCTAssertEqual(summary.spoken,
                       "3 tasks today, 1 overdue: Pay rent from yesterday, Call Sam, and Buy milk at \(DueFormatter.timeText(for: day(0, hour: 17))).")
    }

    func testTodaySaysSoWhenNothingIsDue() throws {
        try insert("Tomorrow's", due: day(1))
        let summary = try IntentActions.today(in: context, now: now)
        XCTAssertTrue(summary.lines.isEmpty)
        XCTAssertEqual(summary.headline, "Nothing due today.")
        XCTAssertEqual(summary.spoken, "Nothing due today.")
    }

    func testTodaySpeaksFiveTitlesAndCountsTheRest() throws {
        for i in 1...7 { try insert("Task \(i)", due: day(0)) }
        let summary = try IntentActions.today(in: context, now: now)
        XCTAssertEqual(summary.headline, "7 tasks today.")
        XCTAssertTrue(summary.spoken.hasSuffix(", and 2 more."), summary.spoken)
        XCTAssertEqual(summary.spoken.components(separatedBy: "Task ").count - 1, 5)
    }

    // MARK: Complete Task

    func testCompleteTicksTheTaskAndItsOpenSubtasks() throws {
        let parent = try insert("Pack", due: day(0))
        let sub = try insert("Socks", due: nil, parent: parent)
        let dialog = try IntentActions.complete(parent.id, in: context, now: now)
        XCTAssertEqual(dialog, "Completed ‘Pack’.")
        XCTAssertTrue(parent.isCompleted)
        XCTAssertTrue(sub.isCompleted, "through TaskActions.toggleCompletion, which closes the checklist too")
        XCTAssertFalse(context.hasChanges)
    }

    func testCompleteMovesARepeatingTaskOn() throws {
        // The roll-over reads the real clock, so this one is set on the real today.
        let calendar = Calendar.current
        let realNow = Date()
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: realNow)!
        let tomorrowNine = calendar.date(byAdding: .day, value: 1, to: nine)!
        let task = try insert("Water plants", due: nine, time: true)
        task.recurrence = RecurrenceRule.daily.encoded
        try context.save()
        let dialog = try IntentActions.complete(task.id, in: context, now: realNow)
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(task.dueDate, tomorrowNine)
        XCTAssertEqual(dialog, "Done. ‘Water plants’ is next due tomorrow \(tomorrowNine.formatted(.dateTime.hour().minute())).")
    }

    func testCompleteNeverReopensADoneTask() throws {
        let task = try insert("Old", due: nil, done: true)
        XCTAssertEqual(try IntentActions.complete(task.id, in: context, now: now), "‘Old’ is already done.")
        XCTAssertTrue(task.isCompleted)
        XCTAssertThrowsError(try IntentActions.complete(UUID(), in: context, now: now)) { error in
            XCTAssertEqual(error as? IntentFailure, .taskNotFound)
        }
    }

    func testTaskSearchFindsOpenTopLevelTasksOnly() throws {
        let parent = try insert("Buy milk", due: nil)
        try insert("Buy oat milk", due: nil, parent: parent)
        try insert("Bought milk", due: nil, done: true)
        try insert("Buy bread", due: nil)
        XCTAssertEqual(try IntentActions.openTasks(matching: "milk", in: context).map(\.title), ["Buy milk"])
        XCTAssertEqual(Set(try IntentActions.openTasks(matching: "buy", in: context).map(\.title)), ["Buy milk", "Buy bread"])
        XCTAssertEqual(try IntentActions.tasks(ids: [parent.id], in: context).map(\.title), ["Buy milk"])
    }

    func testSuggestedTasksPutTodayFirst() throws {
        try insert("Later p1", due: day(5), priority: 1)
        try insert("Today", due: day(0))
        try insert("Overdue", due: day(-2))
        try insert("No date", due: nil)
        try insert("Done", due: day(0), done: true)
        let titles = try IntentActions.suggestedTasks(in: context, now: now).map(\.title)
        XCTAssertEqual(Array(titles.prefix(2)), ["Overdue", "Today"])
        XCTAssertEqual(Set(titles.dropFirst(2)), ["Later p1", "No date"])
    }

    func testTaskEntityDescribesItsDayAndGroup() throws {
        let home = Project(name: "Home")
        context.insert(home)
        let task = try insert("Fix the tap", due: day(1, hour: 17), time: true)
        task.project = home
        let entity = TaskEntity(task, now: now)
        XCTAssertEqual(entity.id, task.id)
        XCTAssertEqual(entity.title, "Fix the tap")
        XCTAssertEqual(entity.group, "Home")
        XCTAssertEqual(entity.detail, "\(DueFormatter.text(for: day(1, hour: 17), hasTime: true, now: now)) · Home")
        XCTAssertNil(TaskEntity(try insert("Plain", due: nil), now: now).detail)
    }

    // MARK: Completing from a widget (brief 81)

    private func widgetRow(due: Date?, hasTime: Bool) -> WidgetSnapshot.Task {
        WidgetSnapshot.Task(id: UUID(), title: "Call Sam", priority: 2, due: due, hasTime: hasTime, groupName: nil,
                            groupColorHex: nil, labelNames: [], isRecurring: false, createdAt: nil, isShared: false,
                            switchOptedIn: false, switchboardID: nil, clock: nil)
    }

    func testAWidgetTapCarriesWhatTheWidgetShowed() throws {
        // A due date with a fraction of a second: it must cross the processes exactly.
        let row = widgetRow(due: day(0, hour: 9, minute: 30).addingTimeInterval(0.123_456), hasTime: true)
        let intent = WidgetCompletionIntent(task: row, action: .flip, widget: "flipboard")
        let request = try XCTUnwrap(intent.request(at: now))
        XCTAssertEqual(request.taskID, row.id)
        XCTAssertEqual(request.action, .flip)
        XCTAssertEqual(request.seenDue, row.due)
        XCTAssertTrue(request.seenHasTime)
        XCTAssertEqual(request.widget, "flipboard")
        XCTAssertEqual(request.askedAt, now)
        XCTAssertTrue(request.recordedBy.hasPrefix(ProcessInfo.processInfo.processName), "says which process ran it")
        let undated = try XCTUnwrap(WidgetCompletionIntent(task: widgetRow(due: nil, hasTime: false), action: .complete,
                                                           widget: "today").request(at: now))
        XCTAssertNil(undated.seenDue)
        XCTAssertNotEqual(intent.request(at: now)?.id, request.id, "each delivery is a request of its own")
    }

    func testAWidgetTapThatNamesNoTaskIsRefused() {
        var intent = WidgetCompletionIntent(task: widgetRow(due: nil, hasTime: false), action: .complete, widget: "today")
        intent.taskID = "not a task"
        XCTAssertNil(intent.request(at: now))
        intent = WidgetCompletionIntent(task: widgetRow(due: nil, hasTime: false), action: .complete, widget: "today")
        intent.action = "delete"
        XCTAssertNil(intent.request(at: now))
    }

    func testTheAppWritesAWidgetTapDownBeforeAnythingElse() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "IntentsTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        WidgetIntentRoad.outboxOverride = WidgetOutbox(folder: folder)
        defer { WidgetIntentRoad.outboxOverride = nil }
        let handed = expectation(forNotification: .widgetTapRecorded, object: nil)
        let request = try XCTUnwrap(WidgetCompletionIntent(task: widgetRow(due: day(0), hasTime: false), action: .complete,
                                                           widget: "today").request(at: now))
        try await WidgetIntentRoad.deliver(request)
        XCTAssertEqual(WidgetOutbox(folder: folder).read().requests, [request])
        await fulfillment(of: [handed], timeout: 1)
    }

    func testHostedTestsNeverWriteTheRealOutbox() {
        WidgetIntentRoad.outboxOverride = nil
        XCTAssertNil(WidgetIntentRoad.outbox, "the test process is a Debug HITList in George's App Group")
    }
}
