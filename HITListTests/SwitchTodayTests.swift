import SwiftData
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// Round 45. George: "Flipboard tasks with 'become task when overdue' checked should keep reassigning themselves to the next day at
/// midnight when they're still incomplete, as such they should never actually become 'overdue tasks', just tasks that are always due
/// 'today' until you complete them/flip the switch." A switch due three days ago, loose and on a daily and a weekly Switchboard, with
/// and without a time, asked of everything in the app that shows, counts, sorts, filters, speaks or sends a date, either side of the
/// next midnights and of the boards' resets. Its stored date never moves for it. (The rules themselves: core's `SwitchAlwaysTodayTests`.)
@MainActor
final class SwitchTodayTests: XCTestCase {
    private var w: ClaudeToolsWorld!
    private var context: ModelContext { w.context }
    private var cal: Calendar { w.calendar }

    override func setUp() async throws { w = ClaudeToolsWorld() }
    override func tearDown() async throws { w = nil }

    /// Due Sunday, on this Wednesday (`ClaudeToolsWorld.now`); the weekly board's week begins on a Monday, so Sunday is last week's.
    private func switches() throws -> [TaskItem] {
        let daily = try Flipboard.createSwitchboard(name: "Before Bed", overdueBecomesTask: true, in: context)
        let weekly = try Flipboard.createSwitchboard(name: "Weekend", cadence: .weekly, resetWeekday: 2, overdueBecomesTask: true, in: context)
        let made = try [nil, daily, weekly].flatMap { board in
            try [false, true].map { timed in
                let task = try Flipboard.createSwitch(title: "\(board?.name ?? "Loose")\(timed ? " at nine" : "")", rule: board === weekly ? .weekly : .daily,
                                                      time: timed ? PickerTime(hour: 21, minute: 0) : nil, board: board, overdueBecomesTask: board == nil,
                                                      in: context, now: w.day(-10, hour: 8))
                task.dueDate = w.day(-3, hour: timed ? 21 : 0)
                task.updatedAt = w.day(-9, hour: 8)
                return task
            }
        }
        try context.save()
        return made
    }

    /// This morning, the last minute of today, the first of tomorrow, just after the boards' reset, after nine tomorrow, and a week on.
    private var moments: [Date] {
        [w.now, w.day(0, hour: 23, minute: 59), w.day(1), w.day(1, hour: 0, minute: 1), w.day(1, hour: 4, minute: 1), w.day(1, hour: 21, minute: 1),
         w.day(8, hour: 12)]
    }

    private func today(_ now: Date, _ task: TaskItem) -> Date {
        task.hasDueTime ? cal.date(bySettingHour: 21, minute: 0, second: 0, of: now)! : cal.startOfDay(for: now)
    }

    func testTheListsAndUpcomingHaveItUnderTodayAndNowhereElse() throws {
        for task in try switches() {
            for now in moments {
                let when = "\(task.title) at \(now)", row = TaskListRow.own(task)
                XCTAssertEqual(TaskOrdering.todaySection(of: row, now: now, calendar: cal), .today, when)
                let shown = TaskRow(task: task, now: now, onToggleCompletion: {})
                XCTAssertTrue(shown.speechParts.isSwitch, when)
                XCTAssertNil(shown.speechParts.due, "the row shows the switch, and no date")
                XCTAssertFalse(shown.speechParts.overdue, when)

                let schedule = UpcomingSchedule(items: [row], now: now, dayCount: 7, calendar: cal)
                XCTAssertTrue(schedule.overdue.isEmpty, when)
                XCTAssertEqual(schedule.days.map(\.items.count), [1, 0, 0, 0, 0, 0, 0], when)
                XCTAssertEqual(UpcomingSchedule.counts(of: [row], now: now, calendar: cal), [cal.startOfDay(for: now): 1], when)
                let board = UpcomingBoardModel(items: [row], window: UpcomingWindow(), now: now, showOverdue: true, calendar: cal)
                XCTAssertFalse(board.columns.contains { $0.id == .overdue }, when)
                let week = UpcomingWeekModel(items: [row], days: (-2...4).map { cal.date(byAdding: .day, value: $0, to: cal.startOfDay(for: now))! },
                                             now: now, calendar: cal)
                XCTAssertTrue(week.overdue.isEmpty, when)
                XCTAssertEqual(week.days.map(\.items.count), [0, 0, 1, 0, 0, 0, 0], when)
                XCTAssertEqual(week.days[2].timed.map(\.minute), task.hasDueTime ? [21 * 60] : [], "at its time")
                let chip = WeekChip(entry: row, now: now, height: 28, onToggle: {}, onOpen: {})
                XCTAssertEqual(chip.speech.isSwitch, true, when)
                XCTAssertFalse(chip.speech.overdue, when)
            }
        }
    }

    func testTheEditorSaysToday() throws {
        for task in try switches() {
            for now in moments {
                let fields = EditorFields(task: task)
                let due = SwitchToday.editorDue(fields, of: task, now: now, calendar: cal)
                XCTAssertEqual(due.date, today(now, task), "\(task.title) at \(now)")
                XCTAssertFalse(due.colorsByTime, "today's color, never red")
                var typed = fields
                typed.dueDate = w.day(20)
                XCTAssertEqual(SwitchToday.editorDue(typed, of: task, now: now, calendar: cal).date, w.day(20), "a date being typed is itself")
            }
        }
        // A switch that never becomes a task keeps its own date.
        let quiet = try Flipboard.createSwitch(title: "Quiet", rule: .daily, in: context, now: w.day(-10))
        quiet.dueDate = w.day(-3)
        XCTAssertEqual(SwitchToday.editorDue(EditorFields(task: quiet), of: quiet, now: w.now, calendar: cal).date, w.day(-3))
    }

    // MARK: Counted

    func testTheBadgeAndTheMorningSummaryCountItAsTodaysEveryDay() throws {
        let tasks = try switches()
        for now in moments {
            let items = NotificationPlan.todayItems(own: tasks.map { NotificationPlan.Item($0, now: now, calendar: cal) }, shared: [])
            for later in moments where later >= now {
                XCTAssertEqual(items.map { $0.todaySection(now: later, calendar: cal) }, tasks.map { _ in .today }, "from \(now), at \(later)")
            }
            let badge = BadgePlan.make(tasks: items, now: now, includingOverdue: false, calendar: cal)
            XCTAssertEqual(badge, BadgePlan(count: tasks.count, changes: []), "at midnight too, with HITList closed")
            XCTAssertEqual(BadgePlan.make(tasks: items, now: now, includingOverdue: true, calendar: cal), badge)
            let summary = try XCTUnwrap(NotificationPlan.summaryRequest(tasks: items, at: 8 * 60, now: now, calendar: cal))
            XCTAssertTrue(summary.body.hasPrefix("6 tasks today · first: "), summary.body)
            XCTAssertFalse(summary.body.contains("overdue"))
        }
        XCTAssertEqual(try DataStats.count(in: context, now: w.now, calendar: cal).overdueTasks, 0)
        XCTAssertEqual(SidebarCountsModel.counts(tasks, labels: true, now: w.now).today, tasks.count)
    }

    // MARK: Sent

    /// At its time every day until it is flipped, and never as "Overdue".
    func testItsReminderComesAtItsTimeEachDay() throws {
        for task in try switches() where task.hasDueTime {
            for now in moments {
                let item = NotificationPlan.Item(task, now: now, calendar: cal)
                let sent = NotificationPlan.make(tasks: [item], now: now, calendar: cal).requests
                // A weekly board's time is on its own day of the week, and until its reset (4:00) a board's day is still the day before.
                let isWeekly = task.switchboard?.cadenceValue == .weekly
                let isBeforeTheReset = task.switchboard != nil && cal.component(.hour, from: now) < 4
                if !isWeekly, !isBeforeTheReset, now < today(now, task) {
                    XCTAssertEqual(sent.map(\.triggerDate), [today(now, task)], "\(task.title) at \(now)")
                }
                XCTAssertFalse(sent.contains { $0.body.contains("Overdue") }, "\(task.title) at \(now)")
            }
        }
    }

    /// Its Complete flips the switch it reminded of, though that has been due since Sunday; and not twice.
    func testCompleteOnThatReminderFlipsIt() throws {
        for task in try switches() where task.hasDueTime {
            let item = NotificationPlan.Item(task, now: Date(), calendar: .current)
            let at = try XCTUnwrap(item.dueDate)
            XCTAssertTrue(NotificationResponder.reminderIsCurrent(for: task, remindedDue: at), task.title)
            XCTAssertTrue(NotificationResponder.complete(task, remindedDue: at, in: context), task.title)
            XCTAssertEqual(Flipboard.side(of: task, now: Date()), .green, task.title)
            XCTAssertFalse(task.isCompleted, "a switch is flipped, never completed")
            let due = task.dueDate
            XCTAssertFalse(NotificationResponder.complete(task, remindedDue: at, in: context), "\(task.title): done already")
            XCTAssertEqual(task.dueDate, due)
        }
    }

    func testTheWidgetsHaveItUnderToday() throws {
        let tasks = try switches()
        let snapshot = try WidgetSnapshotBuilder.build(from: context, shared: [], themeID: "slate", weekStart: 2, now: w.now)
        for moment in [w.now] + WidgetContent.changes(snapshot, after: w.now, calendar: cal) {
            let today = WidgetContent.today(snapshot, at: moment, calendar: cal)
            XCTAssertEqual([today.overdue.count, today.today.count], [0, tasks.count], "\(moment)")
        }
    }

    // MARK: Told

    func testSiriShortcutsAndSpotlight() throws {
        let tasks = try switches()
        for now in moments {
            for task in tasks {
                let entity = TaskEntity(task, now: now)
                XCTAssertEqual(entity.dueDate, today(now, task), "\(task.title) at \(now)")
                XCTAssertEqual(entity.detail?.hasPrefix("Today"), true)
            }
            let summary = try IntentActions.today(in: context, now: now, calendar: cal)
            XCTAssertEqual(summary.headline, "6 tasks today.")
            XCTAssertFalse(summary.lines.contains(where: \.isOverdue))
        }
        for task in tasks {
            let indexed = TaskEntity(spotlight: task)
            XCTAssertNil(indexed.dueDate, "an index is not made anew at midnight")
            XCTAssertEqual(indexed.detail?.hasPrefix("Flipboard switch"), true)
            #if compiler(>=6.4)
            if #available(iOS 27, macOS 27, *) {
                let siri = SiriTaskEntity(task)
                XCTAssertEqual(siri.dueDate?.day, Calendar.current.component(.day, from: Date()), "today, on this device's own clock")
            }
            #endif
        }
        // Never flipped, so without a date: one of today's as well, once it becomes a task.
        let fresh = try Flipboard.createSwitch(title: "Never flipped", rule: .daily, overdueBecomesTask: true, in: context, now: w.now)
        fresh.dueDate = nil
        try context.save()
        XCTAssertTrue(try IntentActions.today(in: context, now: w.now, calendar: cal).lines.contains { $0.id == fresh.id })
    }

    func testClaudeIsToldToday() throws {
        let tasks = try switches()
        for now in moments {
            w.now = now
            XCTAssertEqual(w.call(ClaudeTools.findTasks, ["filter": "overdue"]).titles, [], "\(now)")
            XCTAssertEqual(w.call(ClaudeTools.findTasks, ["filter": "@flipboard & overdue"]).titles, [], "named too")
            let rows = w.call(ClaudeTools.findTasks, ["filter": "today"]).rows
            XCTAssertEqual(rows.count, tasks.count, "\(now)")
            for row in rows {
                let task = try XCTUnwrap(tasks.first { $0.title == row["title"]?.stringValue })
                let date = today(now, task)
                XCTAssertEqual(row["due"], .string(task.hasDueTime ? ClaudeDates.moment(date, calendar: cal) : ClaudeDates.day(date, calendar: cal)))
                XCTAssertNil(row["overdue"])
            }
            let counts = w.call(ClaudeTools.getOverview)["open_tasks"]
            XCTAssertEqual(counts?["overdue"], 0, "\(now)")
        }
    }

    // MARK: Kept, and flipped

    /// Nothing is written at midnight: every device would, every night, for nothing, and could undo a flip made on another.
    func testTheStoredDateNeverMoves() throws {
        let tasks = try switches(), before = tasks.map(\.dueDate), touched = tasks.map(\.updatedAt)
        for now in moments {
            _ = try IntentActions.today(in: context, now: now, calendar: cal)
            _ = tasks.map { NotificationPlan.Item($0, now: now, calendar: cal) }
            _ = try WidgetSnapshotBuilder.build(from: context, shared: [], themeID: "slate", weekStart: 2, now: now)
        }
        NotificationCenter.default.post(name: CalendarChange.didChange, object: nil, userInfo: [CalendarChange.reasonKey: "day changed"])
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(tasks.map(\.dueDate), before)
        XCTAssertEqual(tasks.map(\.updatedAt), touched)
    }

    /// Flipped late it counts for the day it is flipped, and comes back by its repeat from there; from the editor's check as from a list's.
    func testTheEditorsCheckFlipsItAndUndoPutsItBack() throws {
        for task in try switches() {
            let before = task.dueDate, popouts = PopoutController()
            popouts.complete(task, in: context)
            XCTAssertEqual(Flipboard.side(of: task, now: Date()), .green, task.title)
            XCTAssertEqual(FlipboardSwitch.listing(for: task, now: Date()), .hidden, "no task any more")
            if task.switchboard == nil {
                XCTAssertEqual(task.dueDate.map(Calendar.current.startOfDay), Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())))
            }
            popouts.undoCompletions(in: context)
            XCTAssertEqual(task.dueDate, before, task.title)
        }
    }
}
