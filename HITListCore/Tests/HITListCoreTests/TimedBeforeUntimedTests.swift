import XCTest
@testable import HITListCore

/// Brief 194 (George, 2026-12-02): "Timed tasks should have slight list priority over untimed tasks, e.g. a recurring
/// task at 1pm today with p3 should appear above other untimed tasks on the same day/on the Today page. Same goes for
/// tasks within other priority groups." Priority still leads; inside one priority, days in order; inside one priority
/// and one day, the tasks with a time first, by time, then the day's tasks without one; then the order they were added
/// in and the title. Undated last. The filters' due-then-priority order: inside a day, the timed tasks by time, then
/// the untimed ones by priority.
final class TimedBeforeUntimedTests: XCTestCase {
    private let cal = Fixed.calendar
    /// Wednesday 2026-10-21 14:30 UTC.
    private let now = Fixed.now

    private func titles<T: FilterableTask>(_ tasks: [T]) -> [String] { tasks.map(\.filterTitle) }

    /// Created a minute apart, in the order given: the tiebreak after the day.
    private func added(_ index: Int) -> Date { Fixed.date(2026, 10, 1, 9, index) }

    // MARK: - His example

    /// A p3 task repeating daily at 13:00 and three untimed p3 tasks of today (added before it), beside today's p2 and
    /// p4 tasks: the 13:00 task is above every untimed p3 task of today and below today's p2 tasks.
    private var example: [PlainTask] {
        [
            PlainTask(title: "Untimed p3 a", priority: 3, dueDate: Fixed.date(2026, 10, 21), createdDate: added(0)),
            PlainTask(title: "Untimed p3 b", priority: 3, dueDate: Fixed.date(2026, 10, 21), createdDate: added(1)),
            PlainTask(title: "Untimed p4", priority: 4, dueDate: Fixed.date(2026, 10, 21), createdDate: added(2)),
            PlainTask(title: "Untimed p3 c", priority: 3, dueDate: Fixed.date(2026, 10, 21), createdDate: added(3)),
            PlainTask(title: "Daily at 13:00 p3", priority: 3, dueDate: Fixed.date(2026, 10, 21, 13), hasDueTime: true,
                      isRecurring: true, createdDate: added(4)),
            PlainTask(title: "Untimed p2", priority: 2, dueDate: Fixed.date(2026, 10, 21), createdDate: added(5)),
            PlainTask(title: "p2 at 18:00", priority: 2, dueDate: Fixed.date(2026, 10, 21, 18), hasDueTime: true,
                      createdDate: added(6)),
            PlainTask(title: "p4 at 07:00", priority: 4, dueDate: Fixed.date(2026, 10, 21, 7), hasDueTime: true,
                      createdDate: added(7)),
        ]
    }

    private let exampleOrder = ["p2 at 18:00", "Untimed p2",
                                "Daily at 13:00 p3", "Untimed p3 a", "Untimed p3 b", "Untimed p3 c",
                                "p4 at 07:00", "Untimed p4"]

    func testHisExampleOnToday() {
        let list = TaskOrdering.today(example, now: now, calendar: cal)
        XCTAssertEqual(titles(list.today), exampleOrder)
        XCTAssertEqual(titles(TaskOrdering.today(example.reversed(), now: now, calendar: cal).today), exampleOrder,
                       "whatever order the store gives them in")
        // Today sorted by Group: one Group's section keeps the same order.
        let grouped = GroupedOrdering.today(example, by: .group, groupOrder: [String](), now: now, calendar: cal)
        XCTAssertEqual(grouped.today.map { titles($0.tasks) }, [exampleOrder])
        let flat = GroupedOrdering.today(example, by: .priority, groupOrder: [String](), now: now, calendar: cal)
        XCTAssertEqual(flat.today.map { titles($0.tasks) }, [exampleOrder])
    }

    func testHisExampleInTheInbox() {
        XCTAssertEqual(titles(TaskOrdering.inbox(example, now: now, calendar: cal)), exampleOrder)
        for sort in ListSort.inbox {
            let sections = GroupedOrdering.sections(example, by: sort, groupOrder: [String](), now: now, calendar: cal)
            XCTAssertEqual(sections.map { titles($0.tasks) }, [exampleOrder], sort.rawValue)
        }
    }

    func testHisExampleInUpcomingsDayAndTheWidget() {
        let days = UpcomingDays.days(example, now: now, dayCount: 3, calendar: cal)
        XCTAssertEqual(days.map { titles($0.tasks) }, [exampleOrder])
        // Search lists open tasks in the same order.
        let found = TaskOrdering.search(example, text: "p", now: now, calendar: cal)
        XCTAssertEqual(titles(found), exampleOrder)
    }

    // MARK: - Rule 1: priority leads, then the day, then timed before untimed

    /// An untimed task due yesterday is still above a timed one due today; a later day's timed task is below today's
    /// untimed ones; undated last.
    func testTheDayStillComesBeforeTheTime() {
        let tasks = [
            PlainTask(title: "undated", priority: 3, createdDate: added(0)),
            PlainTask(title: "tomorrow 08:00", priority: 3, dueDate: Fixed.date(2026, 10, 22, 8), hasDueTime: true,
                      createdDate: added(1)),
            PlainTask(title: "today untimed", priority: 3, dueDate: Fixed.date(2026, 10, 21), createdDate: added(2)),
            PlainTask(title: "today 17:00", priority: 3, dueDate: Fixed.date(2026, 10, 21, 17), hasDueTime: true,
                      createdDate: added(3)),
            PlainTask(title: "yesterday untimed", priority: 3, dueDate: Fixed.date(2026, 10, 20), createdDate: added(4)),
            PlainTask(title: "today 09:00", priority: 3, dueDate: Fixed.date(2026, 10, 21, 9), hasDueTime: true,
                      createdDate: added(5)),
            PlainTask(title: "yesterday 23:00", priority: 3, dueDate: Fixed.date(2026, 10, 20, 23), hasDueTime: true,
                      createdDate: added(6)),
        ]
        let order = ["yesterday 23:00", "yesterday untimed", "today 09:00", "today 17:00", "today untimed",
                     "tomorrow 08:00", "undated"]
        XCTAssertEqual(titles(TaskOrdering.sorted(tasks, now: now, calendar: cal)), order)
        XCTAssertEqual(titles(tasks.sorted { TaskOrdering.priorityThenDue($0, $1, calendar: cal) }), order)
        // Today: the overdue block and the day's.
        let today = TaskOrdering.today(tasks, now: now, calendar: cal)
        XCTAssertEqual(titles(today.overdue), ["yesterday 23:00", "yesterday untimed"])
        XCTAssertEqual(titles(today.today), ["today 09:00", "today 17:00", "today untimed"])
    }

    /// The filters' order (a Group's, a label's, a saved filter's day sections): the day first; inside it the timed
    /// tasks by time (a shared moment by priority), then the untimed ones by priority; undated last, by priority.
    func testTheFiltersOrderPutsADaysTimedTasksFirstThenItsUntimedOnesByPriority() {
        let tasks = [
            PlainTask(title: "undated p1", priority: 1, createdDate: added(0)),
            PlainTask(title: "undated p4", priority: 4, createdDate: added(1)),
            PlainTask(title: "today untimed p4", priority: 4, dueDate: Fixed.date(2026, 10, 21), createdDate: added(2)),
            PlainTask(title: "today untimed p1", priority: 1, dueDate: Fixed.date(2026, 10, 21), createdDate: added(3)),
            PlainTask(title: "today 17:00 p1", priority: 1, dueDate: Fixed.date(2026, 10, 21, 17), hasDueTime: true,
                      createdDate: added(4)),
            PlainTask(title: "today 09:00 p4", priority: 4, dueDate: Fixed.date(2026, 10, 21, 9), hasDueTime: true,
                      createdDate: added(5)),
            PlainTask(title: "today 09:00 p2", priority: 2, dueDate: Fixed.date(2026, 10, 21, 9), hasDueTime: true,
                      createdDate: added(6)),
            PlainTask(title: "yesterday untimed p4", priority: 4, dueDate: Fixed.date(2026, 10, 20), createdDate: added(7)),
            PlainTask(title: "tomorrow 06:00 p1", priority: 1, dueDate: Fixed.date(2026, 10, 22, 6), hasDueTime: true,
                      createdDate: added(8)),
            PlainTask(title: "today untimed p2", priority: 2, dueDate: Fixed.date(2026, 10, 21), createdDate: added(9)),
        ]
        let order = ["yesterday untimed p4",
                     "today 09:00 p2", "today 09:00 p4", "today 17:00 p1",
                     "today untimed p1", "today untimed p2", "today untimed p4",
                     "tomorrow 06:00 p1",
                     "undated p1", "undated p4"]
        XCTAssertEqual(titles(FilterQuery.defaultSort(tasks, now: now, calendar: cal)), order)
        XCTAssertEqual(titles(FilterQuery.defaultSort(tasks.reversed(), now: now, calendar: cal)), order)
        XCTAssertEqual(titles(tasks.sorted { TaskOrdering.dueThenPriority($0, $1, calendar: cal) }), order)
        XCTAssertEqual(titles(try FilterQuery("all", calendar: cal, now: now).apply(to: tasks, now: now, calendar: cal)),
                       order, "a saved filter's list")
    }

    // MARK: - Rule 2: a day is a day in the device's calendar

    /// A timed task at 23:59 is still before that day's untimed tasks, and an untimed task is never pushed into the next
    /// day's rows: across New York's two clock changes of 2026 and in Tokyo, with the day stored as its anchor (10:00
    /// UTC) or as an older build's local midnight.
    func testADayIsTheDevicesDayAcrossAClockChangeAndInTwoZones() {
        let zones = ["America/New_York", "Asia/Tokyo"].map { id -> Calendar in
            var c = Calendar(identifier: .gregorian)
            c.timeZone = TimeZone(identifier: id)!
            return c
        }
        // Nov 1 (New York falls back: a 25-hour day), Mar 8 (springs forward: 23 hours), and an ordinary day.
        let days = [DayAnchor.Day(year: 2026, month: 11, day: 1), DayAnchor.Day(year: 2026, month: 3, day: 8),
                    DayAnchor.Day(year: 2026, month: 10, day: 21)]
        for zone in zones {
            for day in days {
                let id = "\(zone.timeZone.identifier) \(day)"
                func at(_ hour: Int, _ minute: Int, plus days: Int = 0) -> Date {
                    let start = DayAnchor.start(of: day, calendar: zone)
                    let base = zone.date(byAdding: .day, value: days, to: start)!
                    return zone.date(bySettingHour: hour, minute: minute, second: 0, of: base)!
                }
                let next = zone.date(byAdding: .day, value: 1, to: DayAnchor.start(of: day, calendar: zone))!
                let nextDay = DayAnchor.localDay(of: next, calendar: zone)
                let tasks = [
                    PlainTask(title: "next day untimed", priority: 3, dueDate: DayAnchor.anchor(of: nextDay),
                              createdDate: added(0)),
                    PlainTask(title: "next day 00:00", priority: 3, dueDate: at(0, 0, plus: 1), hasDueTime: true,
                              createdDate: added(1)),
                    PlainTask(title: "untimed (anchor)", priority: 3, dueDate: DayAnchor.anchor(of: day),
                              createdDate: added(2)),
                    PlainTask(title: "untimed (old midnight)", priority: 3, dueDate: DayAnchor.start(of: day, calendar: zone),
                              createdDate: added(3)),
                    PlainTask(title: "23:59", priority: 3, dueDate: at(23, 59), hasDueTime: true, createdDate: added(4)),
                    PlainTask(title: "01:30", priority: 3, dueDate: at(1, 30), hasDueTime: true, createdDate: added(5)),
                    PlainTask(title: "00:00", priority: 3, dueDate: DayAnchor.start(of: day, calendar: zone), hasDueTime: true,
                              createdDate: added(6)),
                ]
                let order = ["00:00", "01:30", "23:59", "untimed (anchor)", "untimed (old midnight)",
                             "next day 00:00", "next day untimed"]
                let noon = at(12, 0)
                XCTAssertEqual(titles(TaskOrdering.sorted(tasks, now: noon, calendar: zone)), order, id)
                XCTAssertEqual(titles(tasks.sorted { TaskOrdering.priorityThenDue($0, $1, calendar: zone) }), order, id)
                XCTAssertEqual(titles(FilterQuery.defaultSort(tasks, now: noon, calendar: zone)), order, id)
                XCTAssertEqual(titles(TaskOrdering.today(tasks, now: noon, calendar: zone).today),
                               ["00:00", "01:30", "23:59", "untimed (anchor)", "untimed (old midnight)"], id)
                let upcoming = UpcomingDays.days(tasks, now: noon, dayCount: 2, calendar: zone)
                XCTAssertEqual(upcoming.map { titles($0.tasks) },
                               [["00:00", "01:30", "23:59", "untimed (anchor)", "untimed (old midnight)"],
                                ["next day 00:00", "next day untimed"]], id)
                let sections = GroupedOrdering.sections(tasks, by: .date, groupOrder: [String](), now: noon, calendar: zone)
                XCTAssertEqual(sections.map { titles($0.tasks) },
                               [["00:00", "01:30", "23:59", "untimed (anchor)", "untimed (old midnight)"],
                                ["next day 00:00", "next day untimed"]], id)
            }
        }
    }

    /// The second 01:30 of the night the clocks go back is after the first, and both are before the day's untimed tasks.
    func testTheRepeatedHourOfAFallBackNightKeepsItsOrder() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let first = newYork.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 1, minute: 30))!
        let second = first.addingTimeInterval(3_600)
        XCTAssertEqual(newYork.component(.hour, from: second), 1, "the clock reads 01:30 twice")
        let day = DayAnchor.Day(year: 2026, month: 11, day: 1)
        let tasks = [
            PlainTask(title: "untimed", dueDate: DayAnchor.anchor(of: day), createdDate: added(0)),
            PlainTask(title: "second 01:30", dueDate: second, hasDueTime: true, createdDate: added(1)),
            PlainTask(title: "first 01:30", dueDate: first, hasDueTime: true, createdDate: added(2)),
        ]
        let noon = newYork.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12))!
        XCTAssertEqual(titles(TaskOrdering.sorted(tasks, now: noon, calendar: newYork)), ["first 01:30", "second 01:30", "untimed"])
        XCTAssertEqual(titles(FilterQuery.defaultSort(tasks, now: noon, calendar: newYork)),
                       ["first 01:30", "second 01:30", "untimed"])
    }

    // MARK: - Rule 3: a red switch listed as today's

    /// A switch listed as today's is listed without a time (its row shows the switch's glyph and no time), even one
    /// that has a time on the Flipboard: it sorts as one of today's untimed tasks of its priority, after that
    /// priority's timed tasks of today, among the untimed ones by when it was added.
    func testASwitchListedAsTodaysSortsAsOneOfTodaysUntimedTasks() {
        let meds = PlainTask(title: "Switch at 09:00", priority: 3, dueDate: Fixed.date(2026, 10, 21, 9), hasDueTime: true,
                             labelNames: ["flipboard"], isRecurring: true, createdDate: added(1), switchOptedIn: true)
        let water = PlainTask(title: "Switch untimed, days late", priority: 3, dueDate: Fixed.date(2026, 10, 18),
                              labelNames: ["flipboard"], isRecurring: true, createdDate: added(3), switchOptedIn: true)
        XCTAssertEqual(FlipboardSwitch.listing(for: meds, now: now, calendar: cal), .today)
        XCTAssertEqual(FlipboardSwitch.listing(for: water, now: now, calendar: cal), .today)
        let tasks = [
            meds, water,
            PlainTask(title: "untimed p3", priority: 3, dueDate: Fixed.date(2026, 10, 21), createdDate: added(2)),
            PlainTask(title: "p3 at 20:00", priority: 3, dueDate: Fixed.date(2026, 10, 21, 20), hasDueTime: true,
                      createdDate: added(4)),
            PlainTask(title: "untimed p2", priority: 2, dueDate: Fixed.date(2026, 10, 21), createdDate: added(5)),
        ]
        let order = ["untimed p2", "p3 at 20:00", "Switch at 09:00", "untimed p3", "Switch untimed, days late"]
        XCTAssertEqual(titles(TaskOrdering.today(tasks, now: now, calendar: cal).today), order)
        XCTAssertEqual(titles(TaskOrdering.inbox(tasks, now: now, calendar: cal)), order)
        XCTAssertEqual(titles(FilterQuery.defaultSort(tasks, now: now, calendar: cal)),
                       ["p3 at 20:00", "untimed p2", "Switch at 09:00", "untimed p3", "Switch untimed, days late"])
        // Listed without a time: never overdue by its time on the Flipboard.
        XCTAssertFalse(FlipboardSwitch.listed(meds, now: now, calendar: cal).filterHasDueTime)
    }

    // MARK: - Rule 5: each task's place read once, and the same as the pairwise rule

    /// `FilterQuery.defaultSort` reads each task's place once too; its order is `TaskOrdering.dueThenPriority`'s
    /// exactly, on lists made to tie every way.
    func testTheFiltersSortIsTheDueThenPriorityOrderExactly() {
        var seed: UInt64 = 0xD1B54A32D192ED03
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        let names = ["apple", "Apple", "banana", "Mango", "mango", ""]
        for round in 0..<60 {
            var tasks: [PlainTask] = []
            for index in 0..<(5 + next(120)) {
                let day = Fixed.date(2026, 10, 15 + next(12))
                let due: Date? = next(4) == 0 ? nil : (next(2) == 0 ? day : day.addingTimeInterval(Double(next(24)) * 3_600))
                var task = PlainTask(title: names[next(names.count)] + (next(3) == 0 ? "" : " \(index % 4)"),
                                     priority: 1 + next(4), dueDate: due)
                task.filterHasDueTime = due != nil && next(2) == 0
                task.filterCreatedDate = next(6) == 0 ? nil : Fixed.date(2026, 9, 1 + next(5))
                if next(9) == 0 {
                    task.filterIsRecurring = true
                    task.filterLabelNames = ["Flipboard"]
                    task.filterSwitchOptedIn = next(2) == 0
                }
                tasks.append(task)
            }
            let byComparator = tasks.map { FlipboardSwitch.listed($0, now: now, calendar: cal) }
                .sorted { TaskOrdering.dueThenPriority($0, $1, calendar: cal) }
                .map(\.base)
            let byKeys = FilterQuery.defaultSort(tasks, now: now, calendar: cal)
            XCTAssertEqual(byKeys.map(\.filterTitle), byComparator.map(\.filterTitle), "round \(round)")
            XCTAssertEqual(byKeys.map(\.filterDueDate), byComparator.map(\.filterDueDate), "round \(round)")
            XCTAssertEqual(byKeys.map(\.filterPriority), byComparator.map(\.filterPriority), "round \(round)")
        }
    }

    /// The place itself: undated last; the day first; a time before no time; the earlier time first.
    func testADuePlaceComparesTheDayThenTimedBeforeUntimedThenTheTime() {
        let today = Fixed.date(2026, 10, 21)
        func place(_ due: Date?, timed: Bool) -> TaskOrdering.DuePlace {
            TaskOrdering.DuePlace(due: due, hasTime: timed, calendar: cal)
        }
        let late = place(Fixed.date(2026, 10, 21, 23, 59), timed: true)
        let untimed = place(today, timed: false)
        let tomorrowMidnight = place(Fixed.date(2026, 10, 22), timed: true)
        let undated = place(nil, timed: false)
        XCTAssertLessThan(place(Fixed.date(2026, 10, 21, 9), timed: true), late)
        XCTAssertLessThan(late, untimed)
        XCTAssertLessThan(untimed, tomorrowMidnight)
        XCTAssertLessThan(tomorrowMidnight, undated)
        XCTAssertEqual(untimed, place(Fixed.date(2026, 10, 21, 10), timed: false), "a day with no time is the day, whatever hour it is stored at")
        XCTAssertFalse(undated < undated)
        XCTAssertFalse(untimed < untimed)
    }
}
