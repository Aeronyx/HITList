import XCTest
@testable import HITListCore

/// Round 45; George: "tasks that are always due 'today' until you complete them/flip the switch". A switch that becomes a task when it is
/// overdue, due three days ago: loose, on a daily and on a weekly Switchboard, with and without a time. Asked every hour of five days
/// across four midnights and the boards' resets, no rule that lists, counts, sorts, filters or dates a task ever has it on another day.
final class SwitchAlwaysTodayTests: XCTestCase {
    private let cal = Fixed.calendar
    /// Sunday 2026-10-18, three days before `Fixed.now`.
    private let due = Fixed.date(2026, 10, 18)

    private struct Case {
        let name: String
        let task: PlainTask
        /// When it became a task.
        let since: Date
    }

    private func cases(optedIn: Bool = true) -> [Case] {
        let boards: [(String, SwitchboardSchedule?)] = [
            ("loose", nil), ("daily", SwitchboardSchedule(cadence: .daily)),
            // Sunday the 18th is in the week before the one of `Fixed.now` on the first, and in the same week on the second.
            ("weekly, from Monday", SwitchboardSchedule(cadence: .weekly, resetWeekday: 2)),
            ("weekly, from Friday", SwitchboardSchedule(cadence: .weekly, resetWeekday: 6)),
        ]
        return boards.flatMap { name, board in
            [false, true].map { timed in
                let at = timed ? due.addingTimeInterval(21 * 3600) : due
                let task = PlainTask(title: "\(name)\(timed ? ", 9 PM" : "")", dueDate: at, hasDueTime: timed, projectName: "Home",
                                     labelNames: ["flipboard"], isRecurring: true, switchOptedIn: optedIn, switchboard: board)
                // Without a time a board's switch is due from the reset that begins its day, or its week.
                let since = timed ? at : board.map { $0.period(containing: due.addingTimeInterval(5 * 3600), calendar: cal).start } ?? due
                return Case(name: task.filterTitle, task: task, since: since)
            }
        }
    }

    /// Every hour from the moment it became a task to five days on, and the minutes either side of each midnight and reset.
    private func moments(from since: Date) -> [Date] {
        let hours = (0...120).map { since.addingTimeInterval(Double($0) * 3600) }
        let edges = (0...5).flatMap { day -> [Date] in
            let midnight = cal.date(byAdding: .day, value: day, to: due)!
            return [midnight, midnight.addingTimeInterval(4 * 3600)].flatMap { [$0.addingTimeInterval(-60), $0, $0.addingTimeInterval(60)] }
        }
        return (hours + edges).filter { $0 >= since }
    }

    func testOnceATaskItIsOneOfTodaysAtEveryHourUntilItIsFlipped() throws {
        let filters = try ["today", "overdue", "due before: today", "no date", "@flipboard & overdue", "@flipboard & today", "yesterday",
                           "today | overdue", "-7 days..yesterday"].map { try FilterQuery($0, calendar: cal, now: Fixed.now) }
        for one in cases() {
            for now in moments(from: one.since) {
                let task = one.task, today = cal.startOfDay(for: now), when = "\(one.name) at \(now)"
                XCTAssertEqual(FlipboardSwitch.listing(for: task, now: now, calendar: cal), .today, when)
                XCTAssertEqual(FlipboardSwitch.listedDueDate(for: task, now: now, calendar: cal), today, when)
                let list = TaskOrdering.today([task], now: now, calendar: cal)
                XCTAssertEqual([list.overdue.count, list.today.count], [0, 1], when)
                XCTAssertTrue(TaskOrdering.isInInbox(task, now: now, calendar: cal), when)
                XCTAssertEqual(TaskOrdering.search([task], text: task.filterTitle, now: now, calendar: cal).count, 1, when)
                // The date it shows: today, at the time it has.
                let shown = try XCTUnwrap(FlipboardSwitch.shownDueDate(for: task, now: now, calendar: cal))
                XCTAssertEqual(shown, task.filterHasDueTime ? today.addingTimeInterval(21 * 3600) : today, when)
                // Its sections and Upcoming.
                let sections = GroupedOrdering.sections([task], by: .date, groupOrder: ["Home"], now: now, calendar: cal)
                XCTAssertEqual(sections.map(\.key), [.due(.today)], when)
                XCTAssertEqual(UpcomingDays.days([task], now: now, dayCount: 7, calendar: cal).map(\.date), [today], when)
                XCTAssertEqual(UpcomingDays.counts([task], now: now, calendar: cal), [today: 1], when)
            }
            // The filters, a few times a day: each parse knows its own now.
            for now in moments(from: one.since).enumerated().filter({ $0.offset % 9 == 0 }).map(\.element) {
                for (source, matches) in zip(filters.map(\.source), [true, false, false, false, false, true, false, true, false]) {
                    let query = try FilterQuery(source, calendar: cal, now: now)
                    XCTAssertEqual(query.matches(one.task, now: now, calendar: cal), matches, "\(source): \(one.name) at \(now)")
                    XCTAssertEqual(query.matches(one.task, now: now, calendar: cal, flipboardRule: false), matches, "\(source), for Claude: \(one.name) at \(now)")
                }
            }
        }
    }

    func testBeforeItsTimeItIsNoTaskAndTheOthersNeverAre() {
        for one in cases() {
            let before = one.since.addingTimeInterval(-60)
            XCTAssertEqual(FlipboardSwitch.listing(for: one.task, now: before, calendar: cal), .hidden, one.name)
        }
        for one in cases(optedIn: false) {
            for now in moments(from: one.since).enumerated().filter({ $0.offset % 7 == 0 }).map(\.element) {
                XCTAssertEqual(FlipboardSwitch.listing(for: one.task, now: now, calendar: cal), .hidden, one.name)
                XCTAssertEqual(FlipboardSwitch.shownDueDate(for: one.task, now: now, calendar: cal), one.task.filterDueDate, "as it is")
                XCTAssertTrue(UpcomingDays.days([one.task], now: now, dayCount: 7, calendar: cal).isEmpty)
            }
        }
    }

    /// Among today's tasks it is sorted as one of them.
    func testItSortsAmongTodaysTasks() {
        let now = Fixed.now
        for one in cases() {
            let late = PlainTask(title: "a late one", dueDate: Fixed.date(2026, 10, 20))
            let tomorrow = PlainTask(title: "tomorrow", dueDate: Fixed.date(2026, 10, 22))
            let sorted = TaskOrdering.sorted([tomorrow, one.task, late], now: now, calendar: cal).map(\.filterTitle)
            XCTAssertEqual(sorted, ["a late one", one.name, "tomorrow"])
            XCTAssertEqual(FilterQuery.defaultSort([tomorrow, one.task, late], now: now, calendar: cal).map(\.filterTitle), sorted)
        }
    }

    /// A flip made late counts for the day it is made: green for what its repeat or its board says from there.
    func testABoardsLateFlipIsDoneForThisPeriod() {
        let now = Fixed.now
        for one in cases() {
            guard let board = one.task.filterSwitchboard else { continue }
            var flipped = one.task
            flipped.filterDueDate = board.dueAfterFlip(due: one.task.filterDueDate, hasTime: one.task.filterHasDueTime, now: now, calendar: cal)
            XCTAssertEqual(FlipboardSwitch.listing(for: flipped, now: now, calendar: cal), .hidden, one.name)
            let next = board.period(containing: now, calendar: cal).end
            XCTAssertEqual(FlipboardSwitch.side(of: flipped, now: next.addingTimeInterval(-1), calendar: cal), .green, one.name)
            XCTAssertEqual(FlipboardSwitch.side(of: flipped, now: next, calendar: cal), .red, one.name)
        }
    }

    /// The widgets draw a day and a half ahead by themselves: the same at every step.
    func testTheWidgetsNeverHaveItOverdue() {
        for one in cases() {
            let clock = one.task.filterSwitchboard.map { WidgetSnapshot.Clock($0) }
            let task = WidgetSnapshot.Task(id: UUID(), title: one.name, priority: 4, due: one.task.filterDueDate, hasTime: one.task.filterHasDueTime,
                                           groupName: nil, groupColorHex: nil, labelNames: ["flipboard"], isRecurring: true, createdAt: due,
                                           isShared: false, switchOptedIn: true, switchboardID: nil, clock: clock)
            let snapshot = WidgetSnapshot(writtenAt: Fixed.now, themeID: "slate", weekStart: 2, tasks: [task], looseSwitchIDs: [], switchboards: [])
            for moment in [Fixed.now] + WidgetContent.changes(snapshot, after: Fixed.now, calendar: cal) {
                let today = WidgetContent.today(snapshot, at: moment, calendar: cal)
                XCTAssertEqual([today.overdue.count, today.today.count], [0, 1], "\(one.name) at \(moment)")
                let upcoming = WidgetContent.upcoming(snapshot, at: moment, calendar: cal)
                XCTAssertEqual(upcoming.days.map(\.date), [cal.startOfDay(for: moment)], "\(one.name) at \(moment)")
            }
        }
    }

    /// Where the clocks jump, and in every zone, today is that place's day.
    func testInOtherZonesAndAcrossAClockChange() {
        for zone in ["America/New_York", "Asia/Tokyo", "Pacific/Auckland", "America/Santiago"] {
            var there = Calendar(identifier: .gregorian)
            there.timeZone = TimeZone(identifier: zone)!
            // Santiago's clocks go forward at midnight into 2026-09-06, New York's back on 2026-11-01.
            for first in [DateComponents(year: 2026, month: 9, day: 4), DateComponents(year: 2026, month: 10, day: 30)] {
                let day = there.date(from: first)!
                for timed in [false, true] {
                    let at = timed ? there.date(bySettingHour: 21, minute: 0, second: 0, of: day)! : DayAnchor.anchor(of: DayAnchor.localDay(of: day, calendar: there))
                    for board in [nil, SwitchboardSchedule(cadence: .daily)] {
                        let task = PlainTask(title: "Floss", dueDate: at, hasDueTime: timed, labelNames: ["flipboard"], isRecurring: true,
                                             switchOptedIn: true, switchboard: board)
                        for hour in stride(from: 24.0, through: 96, by: 1) {
                            let now = day.addingTimeInterval(hour * 3600)
                            XCTAssertEqual(TaskOrdering.todaySection(of: task, now: now, calendar: there), .today, "\(zone) \(now) \(timed)")
                            let shown = FlipboardSwitch.shownDueDate(for: task, now: now, calendar: there)!
                            XCTAssertTrue(there.isDate(shown, inSameDayAs: now), "\(zone) \(now) \(timed)")
                        }
                    }
                }
            }
        }
    }
}
