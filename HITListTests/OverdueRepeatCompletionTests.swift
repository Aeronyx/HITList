import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 208 (George, 2026-12-02: "Yes, please do Todoist's way of putting the repeating task on the next future date"):
/// completing an overdue repeating task puts it on the first occurrence after today (no time) or after now (a time),
/// through `TaskActions.toggleCompletion` and every road that ends there. Core's `OverdueRepeatTests` holds the rule
/// itself; here it is the app's: the brief's table on a stored task in New York and Auckland, Undo, the task's own
/// reminder moment and an offset reminder, each road that completes a task, and a Flipboard switch, whose date is its own.
///
/// The roads that read the real clock and `Calendar.current` (the lists' tap, a notification's Complete, Siri) are given a
/// daily task three days overdue, which 0.9.21 put on today and this build puts on tomorrow, whatever the hour.
@MainActor
final class OverdueRepeatCompletionTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
    }

    override func tearDown() async throws {
        container = nil
    }

    static let newYork = calendar("America/New_York", firstWeekday: 1)
    static let auckland = calendar("Pacific/Auckland", firstWeekday: 2)

    static func calendar(_ id: String, firstWeekday: Int) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: id)!
        c.firstWeekday = firstWeekday
        return c
    }

    static func at(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @discardableResult
    private func task(_ title: String = "Water plants", due: Date, hasTime: Bool, rule: RecurrenceRule) throws -> TaskItem {
        let task = TaskItem(title: title, dueDate: due, hasDueTime: hasTime, recurrence: rule)
        context.insert(task)
        try context.save()
        return task
    }

    // MARK: - The brief's table, on a stored task

    typealias Moment = (Int, Int, Int, Int, Int)

    func testTheBriefsTableThroughToggleCompletion() throws {
        let at9 = RecurrenceRule.daily.withTime(hour: 9, minute: 0)
        let rows: [(String, RecurrenceRule, Bool, Moment, Moment, Moment)] = [
            ("1 every day", .daily, false, (2026, 11, 30, 0, 0), (2026, 12, 2, 10, 0), (2026, 12, 3, 0, 0)),
            ("2 every day at 9am, done at 10", at9, true, (2026, 12, 1, 9, 0), (2026, 12, 2, 10, 0), (2026, 12, 3, 9, 0)),
            ("3 every day at 9am, done at 8", at9, true, (2026, 12, 1, 9, 0), (2026, 12, 2, 8, 0), (2026, 12, 2, 9, 0)),
            ("4 every monday", RecurrenceRule(frequency: .weekly, weekdays: [2]), false, (2026, 11, 30, 0, 0),
             (2026, 12, 7, 8, 0), (2026, 12, 14, 0, 0)),
            ("5 every weekday", .weekdays, false, (2026, 12, 4, 0, 0), (2026, 12, 7, 10, 0), (2026, 12, 8, 0, 0)),
            ("6 every 2 weeks", RecurrenceRule(frequency: .weekly, interval: 2), false, (2026, 11, 18, 0, 0),
             (2026, 12, 2, 10, 0), (2026, 12, 16, 0, 0)),
            ("7 every weekday at 9", RecurrenceRule.weekdays.withTime(hour: 9, minute: 0), true, (2026, 11, 27, 9, 0),
             (2026, 12, 2, 10, 0), (2026, 12, 3, 9, 0)),
            ("DST every day at 9am", at9, true, (2026, 10, 31, 9, 0), (2026, 11, 2, 10, 0), (2026, 11, 3, 9, 0)),
        ]
        for cal in [Self.newYork, Self.auckland] {
            for (name, rule, hasTime, from, done, expected) in rows {
                let stores: [(String, Date)] = hasTime
                    ? [("moment", Self.at(cal, from.0, from.1, from.2, from.3, from.4))]
                    : [("anchor", DayAnchor.anchor(of: DayAnchor.Day(year: from.0, month: from.1, day: from.2))),
                       ("local midnight", Self.at(cal, from.0, from.1, from.2))]
                for (form, stored) in stores {
                    let t = try task(name, due: stored, hasTime: hasTime, rule: rule)
                    TaskActions.toggleCompletion(t, in: context, now: Self.at(cal, done.0, done.1, done.2, done.3, done.4),
                                                 calendar: cal)
                    let label = "row \(name), \(cal.timeZone.identifier), \(form)"
                    XCTAssertEqual(t.dueDate, Self.at(cal, expected.0, expected.1, expected.2, expected.3, expected.4), label)
                    XCTAssertFalse(t.isCompleted, label)
                    XCTAssertEqual(t.hasDueTime, hasTime, label)
                }
            }
        }
    }

    // MARK: - Undo (item 4)

    /// Undo after a skip puts back the date, the rule as it was stored, the reminder moment and the ticks.
    func testUndoAfterASkipPutsBackExactlyWhatWasThere() throws {
        let cal = Self.newYork
        let due = Self.at(cal, 2026, 12, 1, 9)
        let moment = Self.at(cal, 2026, 12, 2, 20)
        let t = try task(due: due, hasTime: true, rule: .daily)  // a rule written without its time, as up to 0.4.0
        t.reminderDate = moment
        let ticked = try TaskActions.addSubtask("Fill the can", to: t, in: context)
        let open = try TaskActions.addSubtask("Check the ferns", to: t, in: context)
        let tickedAt = Self.at(cal, 2026, 12, 1, 18)
        ticked.isCompleted = true
        ticked.completedAt = tickedAt
        try context.save()

        let record = Flipboard.completion(for: t)
        TaskActions.toggleCompletion(t, in: context, now: Self.at(cal, 2026, 12, 2, 10), calendar: cal)
        XCTAssertEqual(t.dueDate, Self.at(cal, 2026, 12, 3, 9), "the next future 9:00")
        XCTAssertEqual(t.recurrence, "daily;1;;;09:00")
        XCTAssertNil(t.reminderDate, "tonight's moment was for the occurrence that was skipped")
        XCTAssertFalse(ticked.isCompleted, "the next occurrence starts with its checklist open")

        XCTAssertTrue(Flipboard.undo(record, on: t, in: context))
        XCTAssertEqual(t.dueDate, due)
        XCTAssertEqual(t.recurrence, "daily;1")
        XCTAssertEqual(t.reminderDate, moment)
        XCTAssertTrue(ticked.isCompleted)
        XCTAssertEqual(ticked.completedAt, tickedAt)
        XCTAssertFalse(open.isCompleted)
        XCTAssertFalse(t.isCompleted)
    }

    // MARK: - The reminder follows (item 5)

    /// A moment of its own between the old date and the new one goes: it would ring for an occurrence that was skipped.
    /// (0.9.21 kept it: the task came back due today, and tonight's 18:00 rang for it.)
    func testAMomentBetweenTheOldDateAndTheNewGoes() throws {
        let cal = Self.newYork
        let t = try task(due: Self.at(cal, 2026, 11, 30), hasTime: false, rule: .daily)
        t.reminderDate = Self.at(cal, 2026, 12, 2, 18)
        TaskActions.toggleCompletion(t, in: context, now: Self.at(cal, 2026, 12, 2, 10), calendar: cal)
        XCTAssertEqual(t.dueDate, Self.at(cal, 2026, 12, 3))
        XCTAssertNil(t.reminderDate)

        let timed = try task(due: Self.at(cal, 2026, 12, 1, 9), hasTime: true, rule: RecurrenceRule.daily.withTime(hour: 9, minute: 0))
        timed.reminderDate = Self.at(cal, 2026, 12, 2, 20)
        TaskActions.toggleCompletion(timed, in: context, now: Self.at(cal, 2026, 12, 2, 10), calendar: cal)
        XCTAssertEqual(timed.dueDate, Self.at(cal, 2026, 12, 3, 9))
        XCTAssertNil(timed.reminderDate)
    }

    /// A moment on or after the new occurrence's day stays for it; one before a time still ahead today stays too (row 3,
    /// as in 0.9.21); one already past goes.
    func testAMomentForTheNewOccurrenceStays() throws {
        let cal = Self.newYork
        let t = try task(due: Self.at(cal, 2026, 11, 30), hasTime: false, rule: .daily)
        t.reminderDate = Self.at(cal, 2026, 12, 3, 7)
        TaskActions.toggleCompletion(t, in: context, now: Self.at(cal, 2026, 12, 2, 10), calendar: cal)
        XCTAssertEqual(t.dueDate, Self.at(cal, 2026, 12, 3))
        XCTAssertEqual(t.reminderDate, Self.at(cal, 2026, 12, 3, 7))

        let early = try task(due: Self.at(cal, 2026, 12, 1, 9), hasTime: true, rule: RecurrenceRule.daily.withTime(hour: 9, minute: 0))
        early.reminderDate = Self.at(cal, 2026, 12, 2, 8, 30)
        TaskActions.toggleCompletion(early, in: context, now: Self.at(cal, 2026, 12, 2, 8), calendar: cal)
        XCTAssertEqual(early.dueDate, Self.at(cal, 2026, 12, 2, 9))
        XCTAssertEqual(early.reminderDate, Self.at(cal, 2026, 12, 2, 8, 30))

        let past = try task(due: Self.at(cal, 2026, 12, 1, 9), hasTime: true, rule: RecurrenceRule.daily.withTime(hour: 9, minute: 0))
        past.reminderDate = Self.at(cal, 2026, 12, 2, 9, 30)
        TaskActions.toggleCompletion(past, in: context, now: Self.at(cal, 2026, 12, 2, 10), calendar: cal)
        XCTAssertNil(past.reminderDate)
    }

    /// An offset reminder is the task's to keep: the plan puts it before the new occurrence, and nothing at the skipped
    /// one's.
    func testAnOffsetReminderIsPlannedForTheNewOccurrence() throws {
        let cal = Self.newYork
        let t = try task(due: Self.at(cal, 2026, 12, 1, 9), hasTime: true, rule: RecurrenceRule.daily.withTime(hour: 9, minute: 0))
        t.reminderOffsetMinutes = 30
        let now = Self.at(cal, 2026, 12, 2, 10)
        TaskActions.toggleCompletion(t, in: context, now: now, calendar: cal)
        XCTAssertEqual(t.reminderOffsetMinutes, 30)
        let plan = NotificationPlan.make(tasks: [NotificationPlan.Item(t, now: now, calendar: cal)], now: now, calendar: cal)
        let mine = plan.requests.filter { $0.taskID == t.id }
        XCTAssertEqual(mine.map(\.triggerDate), [Self.at(cal, 2026, 12, 3, 8, 30)], "\(mine.map(\.kind))")
    }

    // MARK: - Every road (item 4)

    private var current: Calendar { Calendar.current }

    /// A daily task due three days ago, no time: 0.9.21's roll gave today; the next future date is tomorrow.
    private func threeDaysOverdue(_ title: String) throws -> TaskItem {
        let due = current.date(byAdding: .day, value: -3, to: current.startOfDay(for: Date()))!
        return try task(title, due: due, hasTime: false, rule: .daily)
    }

    private var tomorrow: Date { current.date(byAdding: .day, value: 1, to: current.startOfDay(for: Date()))! }

    /// The lists' tap (Today, Inbox, Upcoming, a Group, Browse, Search, the iPhone's and the Duo's rows) comes through
    /// `Flipboard.completeRow` or straight to `toggleCompletion`; the card's Complete (`PopoutController.complete`) calls
    /// `toggleCompletion` too. The widget's check is `WidgetCompletionTests`' (through the center, as of the tap).
    func testTheListsTapLandsOnTheNextFutureDate() throws {
        let tapped = try threeDaysOverdue("Tapped")
        TaskActions.toggleCompletion(tapped, in: context)
        XCTAssertEqual(tapped.dueDate, tomorrow)

        let row = try threeDaysOverdue("Row")
        Flipboard.completeRow(row, in: context)
        XCTAssertEqual(row.dueDate, tomorrow)
    }

    /// A notification's Complete, on a due-time reminder and on a reminder moment of its own.
    func testANotificationsCompleteLandsOnTheNextFutureDate() throws {
        let due = try threeDaysOverdue("Reminded at its time")
        XCTAssertTrue(NotificationResponder.complete(due, remindedDue: due.dueDate, in: context))
        XCTAssertEqual(due.dueDate, tomorrow)

        let own = try threeDaysOverdue("Reminded at a moment")
        let moment = Date().addingTimeInterval(-600)
        own.reminderDate = moment
        try context.save()
        XCTAssertTrue(NotificationResponder.complete(own, remindedAt: moment, in: context))
        XCTAssertEqual(own.dueDate, tomorrow)
        XCTAssertNil(own.reminderDate)
    }

    /// Siri's and Shortcuts' Complete (`CompleteTaskIntent` → `IntentActions.complete`).
    func testSiriAndShortcutsCompleteLandsOnTheNextFutureDate() throws {
        let t = try threeDaysOverdue("Said")
        let dialog = try IntentActions.complete(t.id, in: context, now: Date())
        XCTAssertEqual(t.dueDate, tomorrow)
        XCTAssertTrue(dialog.hasPrefix("Done. ‘Said’ is next due tomorrow"), dialog)
    }

    /// Claude's `complete_task`, on the handler's own clock and calendar.
    func testClaudesCompleteTaskLandsOnTheNextFutureDate() throws {
        let cal = Self.newYork
        let t = try task("Asked", due: DayAnchor.anchor(of: DayAnchor.Day(year: 2026, month: 11, day: 30)), hasTime: false,
                         rule: .daily)
        var completed: [CompletedTask] = []
        let handler = ClaudeToolHandler(context: context, rule: ClaudeAccessRule(mode: .allExceptHidden),
                                        now: Self.at(cal, 2026, 12, 2, 10), calendar: cal, weekStart: 1,
                                        didComplete: { completed.append($0) })
        let result = handler.call(ClaudeTools.completeTask, ["id": .string(t.id.uuidString)])
        XCTAssertFalse(result.isError, result.text)
        XCTAssertEqual(t.dueDate, Self.at(cal, 2026, 12, 3))
        let json = try XCTUnwrap(try? JSONValue.decode(Data(result.text.utf8)))
        XCTAssertEqual(json["next_due"], "2026-12-03")
        XCTAssertEqual(completed.first?.rollOver.map { $0.dueDate }, DayAnchor.anchor(of: DayAnchor.Day(year: 2026, month: 11, day: 30)))
    }

    /// No sub-task closes its parent: ticking the last one leaves an overdue repeating parent where it is.
    func testTickingTheLastSubtaskLeavesAnOverdueParentAlone() throws {
        let parent = try threeDaysOverdue("Parent")
        let date = parent.dueDate
        let sub = try TaskActions.addSubtask("Only step", to: parent, in: context)
        TaskActions.toggleCompletion(sub, in: context)
        XCTAssertTrue(sub.isCompleted)
        XCTAssertEqual(parent.dueDate, date)
        XCTAssertFalse(parent.isCompleted)
    }

    // MARK: - A Flipboard switch has its own rule (item 6)

    /// A switch flipped three days overdue lands where its own rule puts it (`Flipboard.dueAfterFlip`: the interval from
    /// today), whatever the roll-over it goes through gives.
    func testAnOverdueSwitchLandsWhereItsOwnRulePutsIt() throws {
        let rule = RecurrenceRule(frequency: .daily, interval: 3)
        let flip = try Flipboard.createSwitch(title: "Shave", rule: rule, in: context)
        flip.dueDate = current.date(byAdding: .day, value: -3, to: current.startOfDay(for: Date()))
        try context.save()
        let now = Date()
        let expected = Flipboard.dueAfterFlip(due: flip.dueDate, rule: rule, now: now)
        Flipboard.flip(flip, in: context, now: now)
        XCTAssertEqual(flip.dueDate, expected)
        XCTAssertEqual(flip.dueDate, current.date(byAdding: .day, value: 3, to: current.startOfDay(for: now)))
    }
}
