import XCTest
import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif
@testable import HITList

/// Brief 213, part 2 (George, 2026-12-03: "an small undo popup/button for task moves/completions would be good"): a move
/// of a task's date from outside its card shows "Moved to Tomorrow · Undo", and Undo puts back exactly what the move
/// changed, while it still applies.
@MainActor
final class MoveUndoTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private let calendar = Calendar.current
    private let now = Date()
    private var today: Date { calendar.startOfDay(for: now) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        Self.kept.append(container)
        container = nil
        context = nil
    }

    /// Views hosted in a test may keep a query on a container; keep them alive (as `RowSwipeAndCalendarTests`).
    private static var kept: [ModelContainer] = []

    private func controller(rows: SharedRows? = nil) -> PopoutController {
        PopoutController(draftDefaults: UserDefaults(suiteName: "MoveUndoTests-\(UUID())")!, center: NotificationCenter(),
                         sharedRows: rows ?? SharedRows(store: { nil }))
    }

    private func task(_ title: String, due: Date? = nil, hasTime: Bool = false) -> TaskItem {
        let task = TaskItem(title: title)
        task.dueDate = due
        task.hasDueTime = hasTime
        context.insert(task)
        try? context.save()
        return task
    }

    // MARK: Every stored field

    /// Every stored field of a task, by the schema's own names, the modification stamp (`updatedAt`) left out.
    private func stored(_ task: TaskItem) -> [String: String] {
        func text(_ date: Date?) -> String { date.map { "\($0.timeIntervalSinceReferenceDate)" } ?? "nil" }
        func text<T>(_ value: T?) -> String { value.map { "\($0)" } ?? "nil" }
        return [
            "id": task.id.uuidString, "title": task.title, "notes": task.notes, "priority": "\(task.priority)",
            "dueDate": text(task.dueDate), "hasDueTime": "\(task.hasDueTime)", "isCompleted": "\(task.isCompleted)",
            "completedAt": text(task.completedAt), "recurrence": text(task.recurrence), "sortOrder": "\(task.sortOrder)",
            "createdAt": text(task.createdAt), "project": text(task.project?.id),
            "labels": (task.labels ?? []).map(\.id.uuidString).sorted().joined(separator: ","),
            "reminderOffsetMinutes": text(task.reminderOffsetMinutes), "deadline": text(task.deadline),
            "locationName": text(task.locationName), "flipTarget": "\(task.flipTarget)", "flipCount": "\(task.flipCount)",
            "flipPeriodStart": text(task.flipPeriodStart), "parent": text(task.parent?.id),
            "subtasks": (task.subtasks ?? []).map(\.id.uuidString).sorted().joined(separator: ","),
            "reminderDate": text(task.reminderDate), "switchboard": text(task.switchboard?.id),
            "overdueBecomesTask": "\(task.overdueBecomesTask)",
        ]
    }

    /// The comparison covers the whole model: a field added later fails here until it is compared too.
    func testTheComparisonNamesEveryStoredField() throws {
        let entity = try XCTUnwrap(container.schema.entitiesByName["TaskItem"])
        let names = Set(entity.properties.map(\.name))
        XCTAssertEqual(Set(stored(task("Any")).keys), names.subtracting(["updatedAt"]))
    }

    /// Item 2: a move and its Undo, on a task with a time (and its own reminder offset), a repeating one (all day, and
    /// a timed one whose repeat takes the time on the move), one with a reminder of its own, one with no date, and a
    /// timed one whose date the calendar's No date removed: every stored field after the Undo is as before the move.
    func testUndoPutsBackEveryStoredField() throws {
        let timed = task("Timed", due: calendar.date(bySettingHour: 18, minute: 30, second: 0, of: today), hasTime: true)
        timed.reminderOffsetMinutes = 15
        let repeating = task("Repeating", due: today)
        repeating.recurrenceRule = .weekly
        let repeatingTimed = task("Repeating at nine", due: calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today),
                                  hasTime: true)
        repeatingTimed.recurrenceRule = .weekly // no time of its own yet: the move writes the task's into it
        let reminded = task("Reminded", due: today)
        reminded.reminderDate = now.addingTimeInterval(3600)
        let undated = task("Undated")
        let unscheduled = task("Date removed", due: calendar.date(bySettingHour: 7, minute: 45, second: 0, of: day(2)),
                               hasTime: true)
        unscheduled.reminderOffsetMinutes = 30
        try context.save()

        let cases: [(TaskItem, Date?)] = [(timed, day(1)), (repeating, day(1)), (repeatingTimed, day(3)),
                                          (reminded, TaskRescheduling.QuickDate.nextWeek.date(now: now)), (undated, day(1)),
                                          (unscheduled, nil)]
        let popouts = controller()
        for (task, target) in cases {
            let before = stored(task)
            let move = try XCTUnwrap(popouts.move(task, to: target, in: context, now: now), "\(task.title) moved")
            XCTAssertNotEqual(stored(task), before, "\(task.title): the move changed something")
            XCTAssertNotNil(popouts.moveToast, "\(task.title): the toast")
            XCTAssertEqual(move.id, task.id)
            if task === repeatingTimed {
                XCTAssertNotEqual(move.after.recurrence, move.before.recurrence, "the move wrote the task's time into its repeat")
            }
            popouts.undoMove(in: context)
            XCTAssertEqual(stored(task), before, "\(task.title): every stored field as before the move")
            XCTAssertNil(popouts.moveToast, "\(task.title): Undo takes the toast down")
            XCTAssertFalse(context.hasChanges, "\(task.title): the Undo is saved")
        }
        XCTAssertEqual(repeatingTimed.recurrence, RecurrenceRule.weekly.encoded, "the repeat without a time again")
    }

    /// The fields a move writes, read before and after (`TaskActions.MovedFields`): the date, whether it has a time, the
    /// reminder's offset (a move to no date takes it away) and the repeat's rule (its time follows the task's). The
    /// task's own reminder moment is not one of them: a move leaves it where it was, and so does the Undo.
    func testWhatAMoveWrites() throws {
        let reminded = task("Reminded", due: calendar.date(bySettingHour: 10, minute: 0, second: 0, of: today), hasTime: true)
        reminded.reminderDate = now.addingTimeInterval(7200)
        reminded.reminderOffsetMinutes = 10
        reminded.recurrenceRule = .weekly
        let at = reminded.reminderDate
        let move = try XCTUnwrap(TaskActions.move(reminded, to: nil, in: context))
        XCTAssertEqual(move.before.dueDate, calendar.date(bySettingHour: 10, minute: 0, second: 0, of: today))
        XCTAssertEqual(move.before.hasDueTime, true)
        XCTAssertEqual(move.before.reminderOffsetMinutes, 10)
        XCTAssertNil(move.after.dueDate)
        XCTAssertFalse(move.after.hasDueTime)
        XCTAssertNil(move.after.reminderOffsetMinutes)
        XCTAssertEqual(reminded.reminderDate, at, "its own reminder moment stays")
        XCTAssertTrue(TaskActions.undo(move, in: context))
        XCTAssertEqual(reminded.reminderDate, at)
        XCTAssertEqual(reminded.reminderOffsetMinutes, 10)
        XCTAssertTrue(reminded.hasDueTime)
    }

    // MARK: Item 3: one toast at a time

    /// A new move replaces the toast that shows, and only the newest can be undone; the same task moved twice goes back
    /// to where the second move found it.
    func testANewMoveReplacesTheToast() throws {
        let popouts = controller()
        let first = task("First", due: today)
        let second = task("Second", due: today)
        popouts.move(first, to: day(1), in: context, now: now)
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Tomorrow")
        popouts.move(second, to: day(7), in: context, now: now)
        XCTAssertEqual(popouts.moveToast?.moves.map(\.id), [second.id], "the second move's toast replaced the first's")
        popouts.undoMove(in: context)
        XCTAssertEqual(second.dueDate, today, "the second move undone")
        XCTAssertEqual(first.dueDate, day(1), "the first can no longer be undone from a toast")

        popouts.move(first, to: day(2), in: context, now: now)
        popouts.move(first, to: day(5), in: context, now: now)
        popouts.undoMove(in: context)
        XCTAssertEqual(first.dueDate, day(2), "back to where the second move found it")
        XCTAssertNil(popouts.moveToast)
    }

    /// A completion replaces a move's toast, and a move replaces a completion's (its completion is kept, only the Undo goes).
    func testACompletionAndAMoveReplaceEachOther() throws {
        let popouts = controller()
        let moved = task("Moved", due: today)
        let done = task("Done", due: today)
        popouts.move(moved, to: day(1), in: context, now: now)
        let generation = popouts.soloGeneration
        popouts.complete(done, in: context)
        XCTAssertNil(popouts.moveToast, "the completion's toast replaced the move's")
        XCTAssertTrue(popouts.toast.isVisible)

        popouts.move(moved, to: day(2), in: context, now: now)
        XCTAssertFalse(popouts.toast.isVisible, "the move's toast replaced the completion's")
        XCTAssertTrue(done.isCompleted, "without undoing the completion")
        XCTAssertGreaterThan(popouts.soloGeneration, generation, "the lists hear of it and put their own toast away")

        // A list's completion takes the move's toast down (`ListCompletionToast` calls this).
        popouts.dismissSoloToast()
        XCTAssertNil(popouts.moveToast)
        XCTAssertEqual(moved.dueDate, day(2), "a toast put away undoes nothing")
    }

    // MARK: Item 4: an Undo that no longer applies

    /// The task deleted, completed, or its date changed again by something else after the move: Undo does nothing and
    /// says nothing (the toast goes, no other toast comes).
    func testAnUndoThatNoLongerAppliesDoesNothing() throws {
        let popouts = controller()

        let deleted = task("Deleted meanwhile", due: today)
        popouts.move(deleted, to: day(1), in: context, now: now)
        TaskActions.delete(deleted, in: context)
        popouts.undoMove(in: context)
        XCTAssertNil(popouts.moveToast)
        XCTAssertFalse(popouts.toast.isVisible)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 0, "nothing comes back")

        let completed = task("Completed meanwhile", due: today)
        popouts.move(completed, to: day(1), in: context, now: now)
        TaskActions.toggleCompletion(completed, in: context)
        popouts.undoMove(in: context)
        XCTAssertEqual(completed.dueDate, day(1), "a completed task stays where it was moved")
        XCTAssertTrue(completed.isCompleted)

        let changed = task("Changed by its card", due: today)
        popouts.move(changed, to: day(1), in: context, now: now)
        TaskActions.reschedule(changed, to: day(4), in: context) // its card's date chip
        popouts.undoMove(in: context)
        XCTAssertEqual(changed.dueDate, day(4), "the card's date stays")

        let timeAdded = task("Time added by a sync", due: today)
        popouts.move(timeAdded, to: day(1), in: context, now: now)
        timeAdded.dueDate = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: day(1))
        timeAdded.hasDueTime = true
        try context.save()
        popouts.undoMove(in: context)
        XCTAssertEqual(timeAdded.dueDate, calendar.date(bySettingHour: 15, minute: 0, second: 0, of: day(1)))
        XCTAssertTrue(timeAdded.hasDueTime)

        let repeatChanged = task("Repeat changed", due: today)
        popouts.move(repeatChanged, to: day(1), in: context, now: now)
        repeatChanged.recurrenceRule = .daily
        try context.save()
        popouts.undoMove(in: context)
        XCTAssertEqual(repeatChanged.dueDate, day(1), "any field the move wrote, changed since: no Undo")
    }

    // MARK: Item 5: no move, no toast

    /// A Flipboard switch has no move from a row (brief 196): nothing moves and no toast. A move that changes nothing
    /// (Tomorrow on a task already due tomorrow) shows none either.
    func testNoMoveNoToast() throws {
        let popouts = controller()
        let red = try Flipboard.createSwitch(title: "Water plants", rule: .weekly, in: context)
        let due = red.dueDate
        XCTAssertNil(popouts.move(red, to: day(3), in: context, now: now))
        XCTAssertEqual(red.dueDate, due, "a switch stays")
        XCTAssertNil(popouts.moveToast)

        let tomorrow = task("Already tomorrow", due: day(1))
        XCTAssertNil(popouts.move(tomorrow, to: day(1), in: context, now: now))
        XCTAssertNil(popouts.moveToast)
        let timed = task("Already tomorrow at six", due: calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day(1)),
                         hasTime: true)
        XCTAssertNil(popouts.move(timed, to: day(1), in: context, now: now))
        XCTAssertNil(popouts.moveToast)
        let undated = task("No date")
        XCTAssertNil(popouts.move(undated, to: nil, in: context, now: now))
        XCTAssertNil(popouts.moveToast)

        // A drop that moves nothing (a switch, a task already on the day) shows nothing.
        popouts.showMoves(TaskRescheduling.drop([red.id.uuidString, tomorrow.id.uuidString], on: day(1),
                                                among: [red, tomorrow], now: now, in: context), now: now)
        XCTAssertNil(popouts.moveToast)
    }

    // MARK: Item 6: the card's own date controls

    /// ⌘← / ⌘→ and the card's "A day earlier / later" move the open task without a toast: the card shows the date.
    func testTheCardsDayShiftShowsNoToast() {
        let popouts = controller()
        let open = task("Open in its card", due: today)
        popouts.open(open)
        popouts.shiftDay(open, by: 1, in: context, now: now)
        XCTAssertEqual(open.dueDate, day(1))
        XCTAssertNil(popouts.moveToast)
    }

    // MARK: Item 1: the words, and every road

    /// The day as the row says it (`DueFormatter`): Today, Tomorrow, a weekday inside the coming week, otherwise the date.
    func testTheToastSaysTheDayAsTheRowDoes() {
        func words(_ day: Date?, _ count: Int = 1) -> String {
            PopoutController.moveMessage(to: day, count: count, now: now, calendar: calendar)
        }
        XCTAssertEqual(words(today), "Moved to Today")
        XCTAssertEqual(words(day(1)), "Moved to Tomorrow")
        XCTAssertEqual(words(day(3)), "Moved to " + day(3).formatted(.dateTime.weekday(.wide)))
        XCTAssertEqual(words(day(6)), "Moved to " + day(6).formatted(.dateTime.weekday(.wide)))
        XCTAssertEqual(words(day(9)), "Moved to " + DueFormatter.text(for: day(9), hasTime: false, now: now))
        XCTAssertEqual(words(calendar.date(bySettingHour: 18, minute: 30, second: 0, of: day(1))), "Moved to Tomorrow",
                       "the day, never its time")
        XCTAssertEqual(words(nil), "Removed the date")
        XCTAssertEqual(words(day(1), 3), "Moved 3 tasks to Tomorrow")
        XCTAssertEqual(words(nil, 2), "Removed 2 dates")
    }

    /// A drop on a day in Upcoming (its list's headers and strip, the board) and its Reschedule all: one toast for what
    /// moved, and its Undo puts each back.
    func testADropAndRescheduleAllShowTheToast() throws {
        let popouts = controller()
        let a = task("Dropped", due: today)
        let b = task("Dropped too", due: calendar.date(bySettingHour: 8, minute: 15, second: 0, of: today), hasTime: true)
        let moves = TaskRescheduling.drop([a.id.uuidString, b.id.uuidString], on: day(2), among: [a, b], now: now, in: context)
        popouts.showMoves(moves, now: now)
        XCTAssertEqual(popouts.moveToast?.message, "Moved 2 tasks to " + day(2).formatted(.dateTime.weekday(.wide)))
        popouts.undoMove(in: context)
        XCTAssertEqual(a.dueDate, today)
        XCTAssertEqual(b.dueDate, calendar.date(bySettingHour: 8, minute: 15, second: 0, of: today))

        let overdue = task("Overdue", due: day(-2))
        popouts.showMoves(TaskRescheduling.reschedule([overdue], to: today, in: context), now: now)
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Today")
        popouts.undoMove(in: context)
        XCTAssertEqual(overdue.dueDate, day(-2))
    }

    /// A shared task's move (`SharedRows.reschedule`) shows the same toast, and its Undo puts its date back in the shared
    /// store, unless it no longer applies.
    func testASharedTasksMoveShowsTheToast() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Trip")
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today)!
        let shared = try store.addTask(to: list.id, title: "Book the cabin", notes: "", priority: 4,
                                       due: SharedDue(date: nine, hasTime: true))
        let rows = SharedRows(store: { store })
        let popouts = controller(rows: rows)
        let row = try XCTUnwrap(rows.row(shared.id))
        try popouts.moveShared(row, to: day(1), now: now)
        XCTAssertEqual(popouts.moveToast?.message, "Moved to Tomorrow")
        XCTAssertEqual(rows.row(shared.id)?.task.due.value, SharedDue(date: nine.addingTimeInterval(86_400), hasTime: true))
        popouts.undoMove(in: context)
        XCTAssertEqual(rows.row(shared.id)?.task.due.value, SharedDue(date: nine, hasTime: true), "back where it was")

        // Completed meanwhile: the Undo does nothing.
        try popouts.moveShared(try XCTUnwrap(rows.row(shared.id)), to: day(2), now: now)
        try rows.setCompleted(true, try XCTUnwrap(rows.row(shared.id)))
        popouts.undoMove(in: context)
        XCTAssertEqual(rows.row(shared.id)?.task.due.value?.date, calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day(2)))

        // A dropped shared task's move, read around the drop.
        let other = try store.addTask(to: list.id, title: "Pack", notes: "", priority: 4, due: nil)
        let moves = popouts.sharedMoves(of: [other.id]) {
            _ = rows.drop([other.id.uuidString], on: day(3), now: now, calendar: calendar)
        }
        XCTAssertEqual(moves.map(\.id), [other.id])
        popouts.showMoves([], shared: moves, now: now)
        popouts.undoMove(in: context)
        XCTAssertNil(rows.row(other.id)?.task.due.value, "no date again")
    }

    /// An account switch drops the toast without undoing.
    func testAnAccountSwitchDropsTheToast() {
        let popouts = controller()
        let moved = task("Moved", due: today)
        popouts.move(moved, to: day(1), in: context, now: now)
        popouts.accountDidSwitch()
        XCTAssertNil(popouts.moveToast)
        XCTAssertEqual(moved.dueDate, day(1))
    }

    /// Add to Calendar's notice is drawn where a move's toast is: adding to the calendar puts every window's move toast
    /// away without undoing (the review's B3; `AddToCalendarButton.add` calls this). The other way round, `showMoves`
    /// dismisses the notice (`CalendarAdds.shared.dismiss()`), whose notice a test cannot raise without calendar access.
    func testAddToCalendarPutsTheMoveToastAway() {
        let one = controller(), two = controller()
        let a = task("Moved here", due: today), b = task("Moved in another window", due: today)
        one.move(a, to: day(1), in: context, now: now)
        two.move(b, to: day(1), in: context, now: now)
        PopoutController.dismissSoloToasts()
        XCTAssertNil(one.moveToast)
        XCTAssertNil(two.moveToast)
        XCTAssertEqual(a.dueDate, day(1), "nothing undone")
    }

    /// The toast goes by itself after the completion toast's lifetime, unless a newer move replaced it.
    func testTheToastGoesByItself() async throws {
        let popouts = controller()
        popouts.soloLifetime = .milliseconds(100)
        let moved = task("Moved", due: today)
        popouts.move(moved, to: day(1), in: context, now: now)
        // The second's own time is longer than the test: on a busy Mac a tenth of a second can take a whole one.
        popouts.soloLifetime = .seconds(60)
        popouts.move(moved, to: day(2), in: context, now: now)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNotNil(popouts.moveToast, "the first move's timer leaves the second's toast")
        popouts.soloLifetime = .milliseconds(100)
        popouts.move(moved, to: day(3), in: context, now: now)
        XCTAssertNotNil(popouts.moveToast)
        for _ in 0..<250 where popouts.moveToast != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(popouts.moveToast, "gone after its lifetime")
        XCTAssertEqual(moved.dueDate, day(3))
    }

    #if os(macOS)
    // MARK: The Mac: ⌘Z, and the list's own toast put away

    /// `PopoutHost` in a window (off every screen), a move's toast showing: ⌘Z undoes the move.
    func testCommandZUndoesTheMoveOnTheMac() throws {
        let popouts = controller()
        let moved = task("Moved on the Mac", due: today)
        let root = Color.clear.frame(width: 700, height: 500)
            .popoutHost(popouts, style: .panel)
            .environment(popouts)
            .modelContainer(container)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setFrame(NSRect(x: -4000, y: -4000, width: 700, height: 520), display: true)
        defer { window.close() }
        spin(0.3)
        popouts.move(moved, to: day(1), in: context, now: now)
        spin(0.6)
        let z = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, characters: "z",
                                               charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
        XCTAssertTrue(window.performKeyEquivalent(with: z), "⌘Z is the toast's")
        spin(0.3)
        XCTAssertEqual(moved.dueDate, today, "⌘Z undid the move")
        XCTAssertNil(popouts.moveToast)
    }

    /// A list's completion toast (`completionToast`) is put away, without undoing, when a move's toast shows; and a new
    /// completion in the list takes the move's toast down.
    func testAListsToastAndAMovesReplaceEachOther() throws {
        let popouts = controller()
        let model = ListToastModel()
        let moved = task("Moved", due: today)
        let root = ListToastProbe(model: model)
            .environment(popouts)
            .modelContainer(container)
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 500, height: 300), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        window.contentView = host
        spin(0.2)
        model.message = "Completed ‘Call mom’"
        spin(0.2)
        popouts.move(moved, to: day(1), in: context, now: now)
        spin(0.3)
        XCTAssertNil(model.message, "the list's toast was put away")
        XCTAssertEqual(model.undone, 0, "without undoing")
        XCTAssertNotNil(popouts.moveToast)

        model.message = "Completed ‘Water plants’"
        spin(0.3)
        XCTAssertNil(popouts.moveToast, "a completion in the list takes the move's toast down")
        XCTAssertEqual(moved.dueDate, day(1))
    }

    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    #endif
}

#if os(macOS)
@MainActor @Observable
private final class ListToastModel {
    var message: String?
    var undone = 0
}

/// A list as far as its toast goes: `completionToast` with the list's message.
private struct ListToastProbe: View {
    let model: ListToastModel

    var body: some View {
        Color.clear.frame(width: 500, height: 300)
            .completionToast(model.message, onUndo: { model.undone += 1; model.message = nil },
                             onDismiss: { model.message = nil })
    }
}
#endif
