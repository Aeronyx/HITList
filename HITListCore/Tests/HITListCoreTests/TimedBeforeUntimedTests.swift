import XCTest
@testable import HITListCore

/// Brief 194 (George, 2026-12-02): "Timed tasks should have slight list priority over untimed tasks, e.g. a recurring
/// task at 1pm today with p3 should appear above other untimed tasks on the same day/on the Today page. Same goes for
/// tasks within other priority groups." Priority still leads; inside one priority, days in order; inside one priority
/// and one day, the tasks with a time first, by time, then the day's tasks without one; then the order they were added
/// in and the title. Undated last. The filters' due-then-priority order (the supervisor's ruling on round 1): the day
/// first, then the day's tasks exactly as on Today.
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

    /// The filters' order (a Group's, a label's, a saved filter's day sections): the day first; inside it as on Today,
    /// by priority, then the tasks with a time by time before those without (the supervisor's ruling on round 1: a p4
    /// task at 09:00 stays below the day's p2 tasks); undated last, by priority.
    func testTheFiltersOrderTakesADayByPriorityThenTimedBeforeUntimed() {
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
                     "today 17:00 p1", "today untimed p1",
                     "today 09:00 p2", "today untimed p2",
                     "today 09:00 p4", "today untimed p4",
                     "tomorrow 06:00 p1",
                     "undated p1", "undated p4"]
        XCTAssertEqual(titles(FilterQuery.defaultSort(tasks, now: now, calendar: cal)), order)
        XCTAssertEqual(titles(FilterQuery.defaultSort(tasks.reversed(), now: now, calendar: cal)), order)
        XCTAssertEqual(titles(tasks.sorted { TaskOrdering.dueThenPriority($0, $1, calendar: cal) }), order)
        XCTAssertEqual(titles(try FilterQuery("all", calendar: cal, now: now).apply(to: tasks, now: now, calendar: cal)),
                       order, "a saved filter's list")
    }

    /// A filter that matches today reads in the Today screen's order: the same tasks through `TaskOrdering.today` and
    /// through "today", "#Home & today" and a Group, the same order.
    func testATodayFilterReadsAsTheTodayScreen() throws {
        let tasks = example.map { task -> PlainTask in
            var task = task
            task.filterProjectName = "Home"
            return task
        }
        let screen = titles(TaskOrdering.today(tasks, now: now, calendar: cal).today)
        XCTAssertEqual(screen, exampleOrder)
        for source in ["today", "#Home & today", "#Home", "7 days", "today | overdue"] {
            XCTAssertEqual(titles(try FilterQuery(source, calendar: cal, now: now).apply(to: tasks, now: now, calendar: cal)),
                           screen, source)
        }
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
        XCTAssertEqual(titles(FilterQuery.defaultSort(tasks, now: now, calendar: cal)), order, "the filters' order: one day")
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

    /// Brief 194's review: both keyed sorts read each day's start once (`DayStarts`), and are the pairwise rules exactly,
    /// in twelve zones (UTC-12 to UTC+14, Santiago and Lord Howe), on lists made to tie every way around clock
    /// changes: anchors, local midnights, 00:00 and 23:59, one minute shared, undated, switches, no creation date.
    func testTheKeyedSortsAreThePairwiseRulesInTwelveZones() {
        let zones = ["Etc/GMT+12", "Pacific/Pago_Pago", "America/Los_Angeles", "America/New_York", "UTC", "Asia/Kathmandu",
                     "Asia/Tokyo", "Pacific/Tongatapu", "Pacific/Kiritimati", "America/Santiago", "Australia/Lord_Howe",
                     "Europe/London"]
        var seed: UInt64 = 0x5DEECE66D
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        let days = [DayAnchor.Day(year: 2026, month: 11, day: 1), DayAnchor.Day(year: 2026, month: 11, day: 2),
                    DayAnchor.Day(year: 2026, month: 3, day: 8), DayAnchor.Day(year: 2026, month: 4, day: 5),
                    DayAnchor.Day(year: 2026, month: 9, day: 6), DayAnchor.Day(year: 2026, month: 12, day: 2)]
        let names = ["a", "A", "b", "", "z", "Zed"]
        for id in zones {
            var zone = Calendar(identifier: .gregorian)
            zone.timeZone = TimeZone(identifier: id)!
            for round in 0..<6 {
                var tasks: [PlainTask] = []
                for index in 0..<(20 + next(150)) {
                    let day = days[next(days.count)]
                    let start = DayAnchor.start(of: day, calendar: zone)
                    var due: Date?
                    var timed = false
                    switch next(8) {
                    case 0: due = nil
                    case 1: due = DayAnchor.anchor(of: day)
                    case 2: due = start
                    case 3: due = start; timed = true
                    case 4: due = zone.date(byAdding: .minute, value: 1439, to: start); timed = true
                    case 5: due = start.addingTimeInterval(13 * 3600); timed = true
                    default: due = start.addingTimeInterval(Double(next(48)) * 1800); timed = next(2) == 0
                    }
                    var task = PlainTask(title: names[next(names.count)] + (next(2) == 0 ? "" : "\(index % 3)"),
                                         priority: 1 + next(4), dueDate: due, hasDueTime: timed)
                    task.filterCreatedDate = next(5) == 0 ? nil : Date(timeIntervalSince1970: 1_700_000_000 + Double(next(20)) * 60)
                    if next(10) == 0 {
                        task.filterIsRecurring = true
                        task.filterLabelNames = ["Flipboard"]
                        task.filterSwitchOptedIn = next(2) == 0
                    }
                    tasks.append(task)
                }
                let now = DayAnchor.start(of: days[next(days.count)], calendar: zone).addingTimeInterval(12 * 3600)
                let listed = tasks.map { FlipboardSwitch.listed($0, now: now, calendar: zone) }
                let label = "\(id) round \(round)"
                func key(_ list: [PlainTask]) -> [String] {
                    list.map { "\($0.filterTitle)|\($0.filterPriority)|\(String(describing: $0.filterDueDate))|\($0.filterHasDueTime)" }
                }
                XCTAssertEqual(key(TaskOrdering.sorted(tasks, now: now, calendar: zone)),
                               key(listed.sorted { TaskOrdering.priorityThenDue($0, $1, calendar: zone) }.map(\.base)), label)
                XCTAssertEqual(key(FilterQuery.defaultSort(tasks, now: now, calendar: zone)),
                               key(listed.sorted { TaskOrdering.dueThenPriority($0, $1, calendar: zone) }.map(\.base)), label)
            }
        }
    }

    // MARK: - A day is filed and sorted as the same day (brief 194's review)

    /// Where the clocks jump at midnight the day starts at 01:00 (America/Santiago on 2026-09-06, America/Havana on
    /// 2026-03-08): tomorrow's tasks are tomorrow's in Upcoming's days and in the Date sort, not today's.
    func testAMidnightClockChangeFilesTomorrowAsTomorrow() {
        for (id, y, m, d) in [("America/Santiago", 2026, 9, 6), ("America/Havana", 2026, 3, 8)] {
            var zone = Calendar(identifier: .gregorian)
            zone.timeZone = TimeZone(identifier: id)!
            let now = zone.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
            let today = zone.startOfDay(for: now)
            XCTAssertEqual(zone.component(.hour, from: today), 1, "\(id): the day starts at 01:00")
            let tomorrow = DayAnchor.start(of: DayAnchor.Day(year: y, month: m, day: d + 1), calendar: zone)
            let tasks = [
                PlainTask(title: "tomorrow untimed", dueDate: DayAnchor.anchor(of: DayAnchor.Day(year: y, month: m, day: d + 1)),
                          createdDate: added(0)),
                PlainTask(title: "tomorrow 00:30", dueDate: tomorrow.addingTimeInterval(1800), hasDueTime: true,
                          createdDate: added(1)),
                PlainTask(title: "today untimed", dueDate: DayAnchor.anchor(of: DayAnchor.Day(year: y, month: m, day: d)),
                          createdDate: added(2)),
                PlainTask(title: "today 18:00", dueDate: today.addingTimeInterval(17 * 3600), hasDueTime: true,
                          createdDate: added(3)),
            ]
            let upcoming = UpcomingDays.days(tasks, now: now, dayCount: 3, calendar: zone)
            XCTAssertEqual(upcoming.map(\.date), [today, tomorrow], id)
            XCTAssertEqual(upcoming.map { titles($0.tasks) }, [["today 18:00", "today untimed"],
                                                               ["tomorrow 00:30", "tomorrow untimed"]], id)
            let sections = GroupedOrdering.sections(tasks, by: .date, groupOrder: [String](), now: now, calendar: zone)
            XCTAssertEqual(sections.map(\.key), [.due(.today), .due(.tomorrow)], id)
            XCTAssertEqual(sections.map { titles($0.tasks) }, [["today 18:00", "today untimed"],
                                                               ["tomorrow 00:30", "tomorrow untimed"]], id)
            XCTAssertEqual(DueSection(due: tomorrow, now: now, calendar: zone), .tomorrow, id)
            XCTAssertEqual(UpcomingDays.days(from: now, to: tomorrow, calendar: zone), 1, id)
            XCTAssertEqual(UpcomingDays.start(ofDay: 1, after: now, calendar: zone), tomorrow, id)
        }
    }

    /// In every served zone, around every clock change of 2026 and 2027 the stored form knows: a task is sorted as the
    /// day it is filed under. Each of Upcoming's days holds only tasks whose place is that day, and each Date-sort
    /// section only tasks of its day.
    func testATaskIsSortedAsTheDayItIsFiledUnderInEveryServedZone() {
        var seed: UInt64 = 0xA5A5A5A5
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        for zone in DayAnchorReviewTests.served {
            for (y, m, d) in [(2026, 3, 8), (2026, 3, 29), (2026, 4, 5), (2026, 9, 6), (2026, 9, 27), (2026, 10, 4),
                              (2026, 10, 25), (2026, 11, 1), (2026, 12, 2)] {
                let now = DayAnchor.start(of: DayAnchor.Day(year: y, month: m, day: d), calendar: zone)
                    .addingTimeInterval(12 * 3600)
                var tasks: [PlainTask] = []
                for index in 0..<60 {
                    let day = DayAnchor.Day(year: y, month: m, day: d - 2 + next(10))
                    let start = DayAnchor.start(of: day, calendar: zone)
                    let due: Date
                    let timed = next(2) == 0
                    switch next(4) {
                    case 0: due = DayAnchor.anchor(of: day)
                    case 1: due = start
                    case 2: due = zone.date(byAdding: .minute, value: 1439, to: start)!
                    default: due = start.addingTimeInterval(Double(next(46)) * 1800)
                    }
                    tasks.append(PlainTask(title: "t\(index)", priority: 1 + next(4), dueDate: due,
                                           hasDueTime: timed && next(4) != 0))
                }
                let id = "\(zone.timeZone.identifier) \(y)-\(m)-\(d)"
                for day in UpcomingDays.days(tasks, now: now, dayCount: 8, calendar: zone) {
                    XCTAssertEqual(Set(day.tasks.map { TaskOrdering.DuePlace($0, calendar: zone).day }), [day.date], id)
                }
                for section in GroupedOrdering.sections(tasks, by: .date, groupOrder: [String](), now: now, calendar: zone) {
                    let places = Set(section.tasks.map { TaskOrdering.DuePlace($0, calendar: zone).day! })
                    guard case .due(let due) = section.key else { continue }
                    let ahead = places.map { UpcomingDays.days(from: now, to: $0, calendar: zone) }
                    switch due {
                    case .today: XCTAssertEqual(Set(ahead), [0], id)
                    case .tomorrow: XCTAssertEqual(Set(ahead), [1], id)
                    case .day(let start): XCTAssertEqual(places, [start], id)
                    case .overdue: XCTAssertTrue(ahead.allSatisfy { $0 < 0 }, id)
                    case .later: XCTAssertTrue(ahead.allSatisfy { $0 > 6 }, id)
                    case .noDate: XCTFail(id)
                    }
                }
            }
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
