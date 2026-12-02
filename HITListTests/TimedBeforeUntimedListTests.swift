import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 194 on real tasks typed into quick add: within one priority and one day, the tasks with a time come first, by
/// time, then the day's tasks without one, in every list (Today, the Inbox and its sorts, Upcoming and its Week layout,
/// a Group, Siri's list). His example first: a p3 task repeating daily at 13:00 above three untimed p3 tasks of today
/// added before it, and below today's p2 tasks.
@MainActor
final class TimedBeforeUntimedListTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.locale = Locale(identifier: "en_US")
        return c
    }()

    /// Wednesday, Dec 2 2026, 10:00 in New York.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))! }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        container = nil
        context = nil
    }

    /// Each line through quick add's parser and `TaskActions.create`, a minute apart in the order given.
    @discardableResult
    private func typed(_ lines: [String]) throws -> [TaskItem] {
        let parser = QuickAddParser(now: now, calendar: calendar)
        return try lines.enumerated().map { index, line in
            let task = try TaskActions.create(from: parser.parse(line), defaultProject: nil, defaultLabel: nil, in: context)
            task.createdAt = now.addingTimeInterval(Double(index - 60) * 60)
            return task
        }
    }

    private func all() throws -> [TaskItem] { try context.fetch(FetchDescriptor<TaskItem>()) }

    private let lines = [
        "Water the fern today p3 #Home",
        "Sort the mail today p3 #Home",
        "Call the plumber today p3 #Home",
        "Stretch every day today 1pm p3 #Home",
        "Send the invoice today 4pm p2 #Home",
        "Pick up the parcel today p2 #Home",
        "Read a chapter today #Home",
        "Walk today 7am #Home",
    ]

    /// Priority leads; inside it, timed by time, then untimed in the order added.
    private let byPriority = ["Send the invoice", "Pick up the parcel",
                              "Stretch", "Water the fern", "Sort the mail", "Call the plumber",
                              "Walk", "Read a chapter"]

    func testHisExampleOnTodayAndInTheInbox() throws {
        let tasks = try typed(lines)
        let stretch = try XCTUnwrap(tasks.first { $0.title == "Stretch" })
        XCTAssertTrue(stretch.hasDueTime && stretch.recurrenceRule != nil, "a daily task at 13:00")
        XCTAssertEqual(calendar.component(.hour, from: try XCTUnwrap(stretch.dueDate)), 13)

        let today = TaskOrdering.today(try all(), now: now, calendar: calendar)
        XCTAssertEqual(today.today.map(\.title), byPriority, "Today")
        XCTAssertEqual(TaskOrdering.inbox(try all(), now: now, calendar: calendar).map(\.title), byPriority, "the Inbox")

        // The screens' own rows (yours and shared ones as `TaskListRow`s), each sort of each list.
        let rows = ListRows.rows(own: try all(), shared: [SharedRow]())
        XCTAssertEqual(TaskOrdering.sorted(rows, now: now, calendar: calendar).map(\.filterTitle), byPriority)
        for sort in ListSort.inbox {
            let sections = GroupedOrdering.sections(rows, by: sort, groupOrder: [ListRowGroup](), now: now,
                                                    calendar: calendar) { $0.group }
            XCTAssertEqual(sections.flatMap { $0.tasks.map(\.filterTitle) }, byPriority, "the Inbox by \(sort.rawValue)")
        }
        for sort in ListSort.today {
            let split = GroupedOrdering.today(rows, by: sort, groupOrder: [ListRowGroup](), now: now,
                                              calendar: calendar) { $0.group }
            XCTAssertEqual(split.today.flatMap { $0.tasks.map(\.filterTitle) }, byPriority, "Today by \(sort.rawValue)")
        }
    }

    /// A Group's list (the filter's due-then-priority order): inside the day, the timed tasks by time, then the
    /// untimed ones by priority.
    func testAGroupsListPutsTheDaysTimedTasksFirst() throws {
        try typed(lines)
        let home = try FilterQuery("#Home", calendar: calendar, now: now).apply(to: try all(), now: now, calendar: calendar)
        XCTAssertEqual(home.map(\.title), ["Walk", "Stretch", "Send the invoice",
                                           "Pick up the parcel", "Water the fern", "Sort the mail", "Call the plumber",
                                           "Read a chapter"])
    }

    /// Upcoming's day, in its list and its Week layout's all-day band, and Siri's list of Today.
    func testUpcomingAndSiriReadTheSameRule() throws {
        try typed(lines + ["Dentist tomorrow 9am p3", "Buy stamps tomorrow p3"])
        let schedule = UpcomingSchedule(items: try all(), now: now, dayCount: 3, calendar: calendar)
        XCTAssertEqual(schedule.days[0].items.map(\.title), byPriority, "today in Upcoming")
        XCTAssertEqual(schedule.days[1].items.map(\.title), ["Dentist", "Buy stamps"], "tomorrow in Upcoming")
        let week = UpcomingWeekModel(items: try all(), days: [now], now: now, calendar: calendar)
        XCTAssertEqual(week.days.first?.allDay.map(\.title),
                       ["Pick up the parcel", "Water the fern", "Sort the mail", "Call the plumber", "Read a chapter"],
                       "the Week's all-day band keeps the list's order among the untimed")

        let siri = try IntentActions.today(in: context, now: now, calendar: calendar)
        XCTAssertEqual(siri.lines.map(\.title), byPriority, "Siri's list")
    }

    /// A completion that rolls a repeating timed task to tomorrow lands it among tomorrow's timed tasks; one that
    /// completes an untimed task keeps the rest in order.
    func testACompletedRepeatLandsWhereTheNewOrderPutsIt() throws {
        let tasks = try typed(lines + ["Buy stamps tomorrow p3", "Dentist tomorrow 3pm p3"])
        let stretch = try XCTUnwrap(tasks.first { $0.title == "Stretch" })
        TaskActions.toggleCompletion(stretch, in: context, now: now, calendar: calendar)
        XCTAssertFalse(stretch.isCompleted, "a repeat rolls over")
        let schedule = UpcomingSchedule(items: try all(), now: now, dayCount: 3, calendar: calendar)
        XCTAssertEqual(schedule.days[1].items.map(\.title), ["Stretch", "Dentist", "Buy stamps"])
        XCTAssertEqual(schedule.days[0].items.map(\.title), byPriority.filter { $0 != "Stretch" })
    }
}
