import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 183's rules that need no screen: which swipe asks, the row menu's Reschedule, and what a move does.
/// `RowSwipeUITests` drives the same on the iPhone simulator.
@MainActor
final class RowSwipeAndCalendarTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        Self.kept.append(container)
        container = nil
        context = nil
    }

    /// Views hosted elsewhere in the run may keep a query on a container; keep them alive (as `UpcomingBoardTests`).
    private static var kept: [ModelContainer] = []

    private func task(_ title: String, due: Date? = nil, hasTime: Bool = false) -> TaskItem {
        let task = TaskItem(title: title)
        task.dueDate = due
        task.hasDueTime = hasTime
        context.insert(task)
        try? context.save()
        return task
    }

    // MARK: The question on a swipe

    /// Carried through, a swipe's Delete asks even with Confirm before deleting off; a tap on the button keeps the
    /// setting in charge (it deletes at once with it off, asks with it on).
    func testACarriedThroughSwipeAsksWhateverTheSettingSays() {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "RowSwipeAndCalendarTests")!)
        popouts.asksBeforeDeleting = { false }
        let doomed = task("Carried through")
        var deleted = 0

        popouts.requestDelete(doomed, asking: true) { deleted += 1 }
        XCTAssertEqual(deleted, 0, "nothing goes before the answer")
        XCTAssertEqual(popouts.pendingDelete?.title, "Carried through", "the one question every delete asks")
        popouts.cancelPendingDelete()
        XCTAssertEqual(deleted, 0, "Cancel keeps it")

        popouts.requestDelete(doomed, asking: true) { deleted += 1 }
        popouts.confirmPendingDelete()
        XCTAssertEqual(deleted, 1, "and it goes on the yes")

        popouts.requestDelete(doomed) { deleted += 1 }
        XCTAssertNil(popouts.pendingDelete, "a tap with the setting off asks nothing")
        XCTAssertEqual(deleted, 2, "and deletes at once")

        popouts.requestDelete(title: "Shared one", asking: true) { deleted += 1 }
        XCTAssertEqual(popouts.pendingDelete?.title, "Shared one", "a shared task's swipe asks too")
        popouts.cancelPendingDelete()

        popouts.asksBeforeDeleting = { true }
        popouts.requestDelete(doomed) { deleted += 1 }
        XCTAssertNotNil(popouts.pendingDelete, "with the setting on, a tap asks, as before")
        popouts.cancelPendingDelete()
        XCTAssertEqual(deleted, 2)
    }

    /// Carried through or tapped: a finger on the row still down, or lifted under `window` before the action ran.
    func testCarriedThroughIsTheRowsFingerJustLifted() {
        let now = Date()
        XCTAssertTrue(RowSwipeTouch.carriedThrough(isDown: true, lastLift: nil, now: now), "the finger still down")
        XCTAssertTrue(RowSwipeTouch.carriedThrough(isDown: false, lastLift: now.addingTimeInterval(-0.2), now: now),
                      "the action as the row finishes sliding")
        XCTAssertFalse(RowSwipeTouch.carriedThrough(isDown: false, lastLift: now.addingTimeInterval(-1.5), now: now),
                       "a tap on the button, well after the row's finger lifted")
        XCTAssertFalse(RowSwipeTouch.carriedThrough(isDown: false, lastLift: now.addingTimeInterval(-RowSwipeTouch.window), now: now),
                       "the window's end is a tap")
        XCTAssertFalse(RowSwipeTouch.carriedThrough(isDown: false, lastLift: nil, now: now),
                       "no finger at all (VoiceOver's action) is a tap")
        XCTAssertLessThanOrEqual(RowSwipeTouch.window, 0.5, "short enough that a tap on the revealed button is not taken for a swipe")
    }

    // MARK: Reschedule ends in a calendar

    /// One Reschedule for every task row: Today, Tomorrow, Next Week, Pick Date…, in that order, never Remove Date.
    func testRescheduleEndsInPickDate() {
        XCTAssertEqual(TaskRescheduling.menuChoices.map(\.title), ["Today", "Tomorrow", "Next Week", "Pick Date…"])
        XCTAssertFalse(TaskRescheduling.menuChoices.map(\.title).contains("Remove Date"))
        XCTAssertEqual(TaskRescheduling.menuChoices.last?.symbol, "calendar")
    }

    // MARK: What moving does

    /// The swipe's Tomorrow is the menu's: the start of tomorrow; a timed task keeps its time.
    func testTomorrowKeepsTheTime() throws {
        let cal = Calendar.current
        let now = Date()
        let tomorrow = TaskRescheduling.QuickDate.tomorrow.date(now: now)
        XCTAssertEqual(tomorrow, cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)))

        let timed = task("Timed", due: cal.date(bySettingHour: 18, minute: 30, second: 0, of: now), hasTime: true)
        TaskActions.reschedule(timed, to: tomorrow, in: context)
        let due = try XCTUnwrap(timed.dueDate)
        XCTAssertEqual(cal.startOfDay(for: due), tomorrow)
        XCTAssertEqual(cal.component(.hour, from: due), 18)
        XCTAssertEqual(cal.component(.minute, from: due), 30)
    }

    /// One rule for every row's move (brief 183, item 5): `TaskActions.reschedule` saves, and a save is what plans the
    /// reminders again (`NotificationScheduler.triggers`), so no row calls the scheduler itself. A move leaves the task's
    /// own reminder moment alone, as the editor's date does; `settleReminder` is a roll-over's, not a move's.
    func testAMovesSaveIsWhatPlansTheRemindersAgain() {
        XCTAssertTrue(NotificationScheduler.triggers.contains { $0.name == ModelContext.didSave },
                      "a local save replans the reminders")
        let cal = Calendar.current
        let reminder = Date().addingTimeInterval(3600)
        let moving = task("Moving", due: cal.startOfDay(for: Date()))
        moving.reminderDate = reminder
        try? context.save()
        let saved = expectation(forNotification: ModelContext.didSave, object: nil)
        TaskActions.reschedule(moving, to: TaskRescheduling.QuickDate.tomorrow.date(now: Date()), in: context)
        wait(for: [saved], timeout: 2)
        XCTAssertEqual(moving.reminderDate, reminder, "its own reminder moment stays")
    }
}
