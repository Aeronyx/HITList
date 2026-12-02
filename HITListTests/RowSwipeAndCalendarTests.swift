import XCTest
import SwiftUI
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

    // MARK: The question on a swipe (round 38's ruling)

    /// A swipe's Delete always asks, whatever Settings → General → Confirm before deleting says, a task of yours and a
    /// shared one alike; Cancel keeps it, Delete removes it.
    func testASwipesDeleteAlwaysAsks() {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "RowSwipeAndCalendarTests")!)
        for setting in [false, true] {
            popouts.asksBeforeDeleting = { setting }
            let doomed = task("Swiped \(setting)")
            var deleted = 0
            popouts.requestSwipeDelete(doomed) { deleted += 1 }
            XCTAssertEqual(deleted, 0, "setting \(setting): nothing goes before the answer")
            XCTAssertEqual(popouts.pendingDelete?.title, "Swiped \(setting)", "setting \(setting): the one question")
            popouts.cancelPendingDelete()
            XCTAssertEqual(deleted, 0, "Cancel keeps it")
            popouts.requestSwipeDelete(doomed) { deleted += 1 }
            popouts.confirmPendingDelete()
            XCTAssertEqual(deleted, 1, "Delete removes it")

            popouts.requestSwipeDelete(title: "Shared one") { deleted += 1 }
            XCTAssertEqual(popouts.pendingDelete?.title, "Shared one", "setting \(setting): a shared task's swipe asks too")
            popouts.cancelPendingDelete()
            XCTAssertEqual(deleted, 1)
        }
    }

    /// The row menu's Delete follows the setting, as in 0.9.20: off, the task goes at once; on, it asks first.
    func testTheMenusDeleteFollowsTheSetting() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "RowSwipeAndCalendarTests")!)
        popouts.asksBeforeDeleting = { false }
        let quick = task("From the menu, setting off")
        var cleared = 0
        TaskRow.deleteFromMenu(quick, popouts: popouts, in: context) { cleared += 1 }
        XCTAssertNil(popouts.pendingDelete, "off: no question")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 0, "and the task is gone")
        XCTAssertEqual(cleared, 1, "the list's own tidy-up ran (Upcoming's selection)")

        popouts.asksBeforeDeleting = { true }
        let asked = task("From the menu, setting on")
        TaskRow.deleteFromMenu(asked, popouts: popouts, in: context) { cleared += 1 }
        XCTAssertEqual(popouts.pendingDelete?.title, "From the menu, setting on", "on: it asks")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 1, "nothing goes before the answer")
        popouts.confirmPendingDelete()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 0)
        XCTAssertEqual(cleared, 2)
    }

    #if os(macOS)
    // MARK: The row menu on the Mac, yours and a shared task's

    /// The right-click menu of a row, as the Mac builds it: top-level titles, and Reschedule's.
    private func menu<V: View>(of view: V) throws -> (top: [String], reschedule: [String]) {
        let host = NSHostingView(rootView: view.frame(width: 420).modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let point = NSPoint(x: 200, y: host.bounds.midY)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: host.convert(point, to: nil),
                                                     modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(host.menu(for: event), "the row has a menu")
        let top = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
        let reschedule = menu.items.first { $0.title == "Reschedule" }?.submenu?.items.map(\.title) ?? []
        return (top, reschedule)
    }

    /// Yours: Priority, Reschedule (Today, Tomorrow, Next Week, Pick Date…), Add to Calendar, Delete; no Remove Date.
    func testTheMacRowMenu() throws {
        let dated = task("Dated", due: Calendar.current.startOfDay(for: Date()))
        let own = try menu(of: TaskRow(task: dated, now: Date(), onToggleCompletion: {}))
        XCTAssertEqual(own.top, ["Priority", "Reschedule", "Add to Calendar", "—", "Delete"])
        XCTAssertEqual(own.reschedule, ["Today", "Tomorrow", "Next Week", "Pick Date…"])
    }

    /// A shared task you may write: the same Reschedule (no Add to Calendar there, as in 0.9.20).
    func testASharedRowCarriesTheSameReschedule() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Trip")
        let shared = try store.addTask(to: list.id, title: "Book the cabin", notes: "", priority: 4,
                                       due: SharedDue(date: Calendar.current.startOfDay(for: Date()), hasTime: false))
        let row = SharedRow(task: shared, list: try XCTUnwrap(store.list(list.id)))
        XCTAssertTrue(row.canWrite)
        let theirs = try menu(of: SharedTaskListRow(row: row, now: Date(), onToggleCompletion: {}))
        XCTAssertEqual(theirs.top, ["Priority", "Reschedule", "—", "Delete"])
        XCTAssertEqual(theirs.reschedule, ["Today", "Tomorrow", "Next Week", "Pick Date…"])
    }
    #endif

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
