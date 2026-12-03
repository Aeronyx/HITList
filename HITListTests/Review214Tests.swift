import XCTest
import SwiftData
import UserNotifications
import HITListCore
@testable import HITList

/// The reviewer of brief 214: sequences that should hold under "only a task's own reminder reminds". Each test asserts
/// what a person should get; a failure is a finding.
@MainActor
final class Review214Tests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 15))!
    private let hour: TimeInterval = 3600
    private var containers: [ModelContainer] = []

    override func tearDown() async throws { containers = [] }

    private func store() -> ModelContext {
        let container = ModelContainerFactory.preview()
        containers.append(container)
        return container.mainContext
    }

    private typealias Settings = NotificationScheduler.Settings
    private let off = Settings(remindersOn: true, everyTimedTask: false)
    private let on = Settings(remindersOn: true, everyTimedTask: true)

    /// "Call mom 5pm !5pm" with Tasks with a time off rings once at 5 PM, as its own moment. Ten minutes later the person
    /// switches Tasks with a time on: the same moment must not ring a second time (round 37, brief 181: one moment, one
    /// banner). The moment the reminder request rang is recorded only under its reminder key, and the due-time candidate
    /// checks only the due key, so it goes out again now as "Overdue".
    func testAMomentRungAsItsOwnIsNotRungAgainWhenTasksWithATimeComesOn() {
        let five = now.addingTimeInterval(2 * hour)
        let mom = NotificationPlan.Item(id: UUID(), title: "Call mom", projectName: nil, priority: .p4, dueDate: five,
                                        hasDueTime: true, isCompleted: false, updatedAt: now.addingTimeInterval(-86_400),
                                        reminderOffsetMinutes: nil, reminderDate: five)
        let first = NotificationScheduler.reminderPlan(tasks: [mom], settings: off, now: now, calendar: calendar)
        XCTAssertEqual(first.requests.map(\.kind), [.reminder])
        // What performReschedule records after a pass.
        let ledger = Set(first.requests.compactMap(\.ledgerKey) + first.requests.flatMap(\.standsFor))
        let after = five.addingTimeInterval(600)
        let stillOff = NotificationScheduler.reminderPlan(tasks: [mom], settings: off, now: after, alreadyScheduled: ledger,
                                                          calendar: calendar)
        XCTAssertEqual(stillOff.requests, [], "nothing more while the switch stays off")
        let flipped = NotificationScheduler.reminderPlan(tasks: [mom], settings: on, now: after, alreadyScheduled: ledger,
                                                         calendar: calendar)
        XCTAssertEqual(flipped.requests.map(\.kind), [], "the 5 PM moment already rang: no second banner")
    }

    /// "Standup every day 9am !9am" with Tasks with a time off: the "!9am" is the task's own reminder and rings for the
    /// first occurrence. Completing it rolls the task to tomorrow 9 AM and clears the moment (it goes off once,
    /// `TaskActions.settleReminder`), and a time alone no longer reminds: tomorrow is silent, and so is every day after.
    /// On 0.9.22 (reminders on) the time kept reminding each day.
    func testARepeatsOwnReminderAtItsTimeKeepsRemindingAfterTheRollOver() throws {
        let context = store()
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let nine = cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)!
        let task = TaskItem(title: "Standup", dueDate: nine, hasDueTime: true)
        task.recurrence = RecurrenceRule.daily.encoded
        task.reminderDate = nine
        context.insert(task)
        try context.save()
        let before = NotificationScheduler.reminderPlan(tasks: [NotificationPlan.Item(task, now: nine.addingTimeInterval(-hour))],
                                                        settings: off, now: nine.addingTimeInterval(-hour), calendar: cal)
        XCTAssertEqual(before.requests.map(\.triggerDate), [nine], "the first occurrence rings at 9")

        let done = nine.addingTimeInterval(600)
        TaskActions.toggleCompletion(task, in: context, now: done, calendar: cal)
        let next = cal.date(byAdding: .day, value: 1, to: nine)!
        XCTAssertEqual(task.dueDate, next, "rolled on to the next 9 AM")
        let after = NotificationScheduler.reminderPlan(tasks: [NotificationPlan.Item(task, now: done)], settings: off,
                                                       now: done, calendar: cal)
        XCTAssertEqual(after.requests.map(\.triggerDate), [next],
                       "the repeat's own reminder should ring for the next occurrence too")
    }

    /// The Reminder card with Tasks with a time off and a Default reminder of 15 kept from when it was on (George's own
    /// path: the carry-over puts it on, he switches it off). The callers pass `Preferences.defaultReminderOffset` as it
    /// is stored, so the card shows "15 min" chosen for a timed task with no reminder of its own, and a tap on it sets
    /// nothing (`offsetToSet` takes it for the default), while the plan reads a default of 0 and nothing fires.
    func testTheCardOffersNoFalseDefaultWhileTasksWithATimeIsOff() {
        let key = Preferences.defaultReminderOffsetMinutes
        let saved = AppGroup.defaults.object(forKey: key)
        defer { AppGroup.defaults.set(saved, forKey: key) }
        AppGroup.defaults.set(15, forKey: key)
        let given = Preferences.defaultReminderOffset // what TaskPopout and QuickAddPopout hand the card

        let settings = Settings(remindersOn: true, everyTimedTask: false, defaultOffsetMinutes: given)
        XCTAssertEqual(settings.defaultOffsetMinutes, 0, "the plan reads no default while Tasks with a time is off")

        XCTAssertNotEqual(ReminderPickerCard.chosenOffset(own: nil, defaultMinutes: given), 15,
                          "the card must not show 15 min chosen when nothing will fire")
        XCTAssertEqual(ReminderPickerCard.offsetToSet(tapped: 15, own: nil, defaultMinutes: given), 15,
                       "a tap on 15 min must give the task a reminder of its own")
    }

    /// A new person (never chosen, never asked) whose only thing to remind is a Flipboard switch with a time ("Take meds
    /// 9pm" typed in its card). The supervisor's ruling: a switch's time is its reminder, and Settings' footer says "A
    /// Flipboard switch with a time reminds you at that time". But the first reminder's question counts only
    /// `reminderOffsetMinutes`/`reminderDate`, so nobody is ever asked and Reminders never comes on: the switch never rings.
    func testATimedSwitchCountsForTheFirstRemindersQuestion() throws {
        let context = store()
        let meds = try Flipboard.createSwitch(title: "Take meds", rule: .daily, in: context)
        meds.dueDate = Date().addingTimeInterval(3 * hour)
        meds.hasDueTime = true
        try context.save()
        XCTAssertTrue(NotificationScheduler.shouldAskAtFirstReminder(
            everChosen: false, alreadyAsked: false, authorization: .notDetermined,
            hasOwnReminder: NotificationScheduler.hasOwnReminder(in: context)),
            "a timed switch has a reminder of its own: the first reminder's question should be put")
    }
}
