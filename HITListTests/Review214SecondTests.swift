import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// The reviewer of brief 214, second reading: the fix for A1 (`TaskActions.settleReminder` turns a repeat's cleared
/// moment into an offset). Each test asserts what a person should get; a failure is a finding.
@MainActor
final class Review214SecondTests: XCTestCase {
    private let cal = Calendar.current
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let off = NotificationScheduler.Settings(remindersOn: true, everyTimedTask: false)

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func tomorrow(_ hour: Int, _ minute: Int = 0) -> Date {
        let day = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func pills(moment: Date) throws -> TaskItem {
        let task = TaskItem(title: "Pills", dueDate: tomorrow(21), hasDueTime: true)
        task.recurrence = RecurrenceRule.daily.encoded
        task.reminderDate = moment
        context.insert(task)
        try context.save()
        return task
    }

    /// "Pills every day 9pm", and at 7 PM the person taps "In 1 hour" on the Reminder card (or types "!1h", or says
    /// "remind me in an hour"): a one-off moment at 8 PM (brief 48: a "from now" reminder goes off once). It rings at 8;
    /// they take the pills and complete the task at 8:30. The moment lies on the occurrence's day before its time, so
    /// `settleReminder` keeps it as an offset of 60: "Pills" now rings at 8 PM every day, a reminder nobody set.
    func testAFromNowReminderOnARepeatStillGoesOffOnce() throws {
        let task = try pills(moment: tomorrow(20))
        TaskActions.toggleCompletion(task, in: context, now: tomorrow(20, 30), calendar: cal)
        XCTAssertNil(task.reminderDate)
        XCTAssertNil(task.reminderOffsetMinutes, "a one-off \"in 1 hour\" must not become a daily \"1 hour before\"")
        let fires = NotificationScheduler.reminderPlan(tasks: [NotificationPlan.Item(task, now: tomorrow(20, 30))],
                                                       settings: off, now: tomorrow(20, 30), calendar: cal).requests
        XCTAssertEqual(fires.map(\.triggerDate), [], "the next occurrence rings nothing it was not given")
    }

    /// Undo of the completion puts back the date, the rule and the moment (`RollOver`), but not the offset the
    /// completion wrote: "Standup every day 9am !8:45am" completed and undone has both the 8:45 moment and a 15-minute
    /// offset it never had. Move it to 10 AM afterwards and it rings at 8:45 and at 9:45.
    func testUndoPutsTheTaskBackAsItWas() throws {
        let task = TaskItem(title: "Standup", dueDate: tomorrow(9), hasDueTime: true)
        task.recurrence = RecurrenceRule.daily.encoded
        task.reminderDate = tomorrow(8, 45)
        context.insert(task)
        try context.save()
        let rollOver = TaskActions.RollOver(task)
        TaskActions.toggleCompletion(task, in: context, now: tomorrow(9, 10), calendar: cal)
        TaskActions.undo(rollOver, on: task, in: context)
        XCTAssertEqual(task.reminderDate, tomorrow(8, 45))
        XCTAssertNil(task.reminderOffsetMinutes, "Undo must leave no offset the person never set")
    }
}
