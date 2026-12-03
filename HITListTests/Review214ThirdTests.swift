import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// The reviewer of brief 214, third reading: a clock on a timed repeat saved as an offset (`RepeatClockReminder`), and the
/// one case `settleReminder` still converts. Each test asserts what a person should get; a failure is a finding.
@MainActor
final class Review214ThirdTests: XCTestCase {
    private let cal = Calendar.current
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let off = NotificationScheduler.Settings(remindersOn: true, everyTimedTask: false)

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func day(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let d = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date()))!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: d)!
    }

    private func create(_ text: String, at now: Date) throws -> TaskItem {
        let parser = QuickAddParser(now: now, calendar: cal, knownProjects: [], knownLabels: [])
        return try TaskActions.create(from: QuickAddDraft(context: .plain, text: text).result(parser),
                                      defaultProject: nil, defaultLabel: nil, in: context)
    }

    private func fires(_ task: TaskItem, at now: Date) -> [Date] {
        NotificationScheduler.reminderPlan(tasks: [NotificationPlan.Item(task, now: now)], settings: off, now: now,
                                           calendar: cal).requests.map(\.triggerDate)
    }

    /// Typed at 9:10, after today's 9 AM: the repeat starts tomorrow, and the clock is read on that day.
    func testAClockTypedAfterTodaysTimeIsReadOnTheRepeatsFirstDay() throws {
        let task = try create("Standup every day 9am !8:45am", at: day(1, 9, 10))
        XCTAssertEqual(task.dueDate, day(2, 9))
        XCTAssertEqual(task.reminderOffsetMinutes, 15)
        XCTAssertNil(task.reminderDate)
        XCTAssertEqual(fires(task, at: day(1, 9, 10)), [day(2, 8, 45)])
    }

    /// Typed at 8:50, before today's 9 AM but after 8:45: today's occurrence is inside its offset.
    func testAClockTypedInsideTheOffsetRingsAtOnceForToday() throws {
        let task = try create("Standup every day 9am !8:45am", at: day(1, 8, 50))
        XCTAssertEqual(task.dueDate, day(1, 9))
        XCTAssertEqual(task.reminderOffsetMinutes, 15)
        // As any offset typed inside its window ("!15mb" at 8:50): "in 10 min · Standup" now. Recorded, not judged.
        XCTAssertEqual(fires(task, at: day(1, 8, 50)), [day(1, 8, 50)])
    }

    /// "Pills every day 9pm !4pm" typed at 5 PM: today's 9 PM is still to come, but 4 PM has passed, so the clock is
    /// read as tomorrow 4 PM, another day than the due date: it stays a moment. It rings tomorrow at 4, once; the
    /// completion after that clears it, and every later day is silent (A1 again, for anything typed between the clock
    /// and the time).
    func testAClockAlreadyPastTodayOnARepeatStillRemindsEveryDay() throws {
        let task = try create("Pills every day 9pm !4pm", at: day(1, 17))
        XCTAssertEqual(task.dueDate, day(1, 21))
        XCTAssertEqual(task.reminderOffsetMinutes, 300, "the clock on the repeat is \"5 hours before\"")
        XCTAssertNil(task.reminderDate)
        TaskActions.toggleCompletion(task, in: context, now: day(1, 21, 5), calendar: cal)
        TaskActions.toggleCompletion(task, in: context, now: day(2, 21, 5), calendar: cal)
        XCTAssertEqual(fires(task, at: day(2, 21, 5)), [day(3, 16)], "still 4 PM on the third day")
    }

    /// Siri and the Stream ring: words said, through `IntentActions.addTask` and `TaskActions.create`.
    func testASpokenClockOnARepeatIsTheOffset() throws {
        let id = try IntentActions.addTask("Standup every day at 9am remind me at 8:45am", group: nil, in: context,
                                           now: day(1, 14)).id
        let task = try XCTUnwrap(NotificationResponder.task(id: id, in: context))
        XCTAssertEqual(task.dueDate, day(2, 9))
        XCTAssertEqual(task.reminderOffsetMinutes, 15)
        XCTAssertNil(task.reminderDate)
    }

    /// Snooze on a "from now" reminder at 8:00 on "Standup every day 9am" moves it to 9:00 and its seconds; completing
    /// the task after that keeps it as "at the time" (0) for every day after, because the moment is the occurrence's own
    /// minute. A one-off snooze becomes a daily ring.
    func testASnoozeLandingOnTheTasksMinuteStaysOneOff() throws {
        let task = TaskItem(title: "Standup", dueDate: day(1, 9), hasDueTime: true)
        task.recurrence = RecurrenceRule.daily.encoded
        task.reminderDate = day(1, 8)
        context.insert(task)
        try context.save()
        XCTAssertTrue(NotificationResponder.snooze(task, now: day(1, 8).addingTimeInterval(7), remindedAt: day(1, 8),
                                                   in: context))
        TaskActions.toggleCompletion(task, in: context, now: day(1, 9, 5), calendar: cal)
        XCTAssertNil(task.reminderOffsetMinutes, "a snooze is a one-off")
    }
}
