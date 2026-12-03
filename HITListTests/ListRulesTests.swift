import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Round-3 list rules on real `TaskItem`s: the Inbox rule (list, count, Process queue), Today's
/// sections and day header, and Browse search reaching completed tasks.
@MainActor
final class ListRulesTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.locale = Locale(identifier: "en_US")
        return c
    }()
    private let locale = Locale(identifier: "en_US")

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// Saturday, Oct 31 2026, 10:00.
    private var now: Date { date(2026, 10, 31, 10) }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        container = nil
        context = nil
    }

    @discardableResult
    private func task(_ title: String, due: Date? = nil, time: Bool = false, priority: Priority = .p4,
                      project: Project? = nil, notes: String = "", minutesAgo: Double = 0) -> TaskItem {
        let t = TaskItem(title: title, project: project)
        t.dueDate = due
        t.hasDueTime = time
        t.priorityValue = priority
        t.notes = notes
        t.createdAt = now.addingTimeInterval(-minutesAgo * 60)
        context.insert(t)
        return t
    }

    private func allTasks() throws -> [TaskItem] { try context.fetch(FetchDescriptor<TaskItem>()) }

    // MARK: - Inbox

    func testInboxHoldsDatedTasksFromGroupsButNotGroupNotes() throws {
        let work = Project(name: "Work")
        context.insert(work)
        let loose = task("loose", minutesAgo: 40)
        let datedInWork = task("dated in Work", due: date(2026, 11, 3), project: work, minutesAgo: 30)
        let noteInWork = task("note in Work", project: work, minutesAgo: 20)
        let done = task("done", due: date(2026, 10, 31), minutesAgo: 10)
        done.isCompleted = true
        try context.save()

        XCTAssertTrue(loose.isInInbox)
        XCTAssertTrue(datedInWork.isInInbox)
        XCTAssertFalse(noteInWork.isInInbox, "an undated task in a Group is a note")
        XCTAssertFalse(done.isInInbox)

        let tasks = try allTasks()
        XCTAssertEqual(tasks.filter(\.isInInbox).count, 2, "the Inbox count")
        XCTAssertEqual(InboxProcessQueue(reviewOf: tasks).remaining, [loose.id], "Review Inbox: only the unsorted")
        XCTAssertEqual(TaskOrdering.inbox(tasks).map(\.title), ["dated in Work", "loose"], "undated last")
    }

    func testRemovingTheDateOfAGroupTaskTakesItOutOfTheInbox() throws {
        let work = Project(name: "Work")
        context.insert(work)
        let t = task("call", due: date(2026, 11, 1), project: work)
        try context.save()
        XCTAssertTrue(t.isInInbox)

        TaskActions.reschedule(t, to: nil, in: context)
        XCTAssertFalse(t.isInInbox)
        XCTAssertFalse(t.needsReview, "a Group note is never reviewed")
    }

    // MARK: - Today

    func testTodaySectionsSortByPriorityThenTimeAndSkipUndated() throws {
        let home = Project(name: "Home")
        context.insert(home)
        task("overdue p4", due: date(2026, 10, 29))
        task("overdue p1", due: date(2026, 10, 30), priority: .p1)
        task("today 5pm p3", due: date(2026, 10, 31, 17), time: true, priority: .p3)
        task("today all day p3", due: date(2026, 10, 31), priority: .p3)
        task("today p1", due: date(2026, 10, 31, 20), time: true, priority: .p1)
        task("tomorrow", due: date(2026, 11, 1), priority: .p1)
        task("undated", priority: .p1)
        task("note", priority: .p1, project: home)
        try context.save()

        let list = TaskOrdering.today(try allTasks(), now: now, calendar: calendar)
        XCTAssertEqual(list.overdue.map(\.title), ["overdue p1", "overdue p4"])
        // Brief 194: inside one priority, the day's timed tasks before its untimed ones (it was all day first).
        XCTAssertEqual(list.today.map(\.title), ["today p1", "today 5pm p3", "today all day p3"])
    }

    /// A day reads one way in every list (brief 99): the date, then Today, Tomorrow or Yesterday when it is one, then
    /// the weekday; three letters only for a line that does not fit (`DayHeadingLine`).
    func testADayReadsOneWay() {
        func heading(_ day: Date, short: Bool = false) -> String {
            DueFormatter.dayHeading(for: day, now: now, shortWeekday: short, calendar: calendar, locale: locale)
        }
        XCTAssertEqual(heading(date(2026, 10, 31, 17)), "Oct 31 · Today · Saturday")
        XCTAssertEqual(heading(date(2026, 11, 1)), "Nov 1 · Tomorrow · Sunday")
        XCTAssertEqual(heading(date(2026, 10, 30)), "Oct 30 · Yesterday · Friday")
        XCTAssertEqual(heading(date(2026, 11, 3)), "Nov 3 · Tuesday")
        XCTAssertEqual(heading(date(2027, 1, 2)), "Jan 2, 2027 · Saturday")
        XCTAssertEqual(heading(date(2026, 10, 31), short: true), "Oct 31 · Today · Sat")
        XCTAssertEqual(heading(date(2027, 1, 2), short: true), "Jan 2, 2027 · Sat")
        // Today's header, a filter's and a Group's date sections, Upcoming's list and the Mac board all write it so.
        XCTAssertEqual(DueFormatter.sectionTitle(for: date(2026, 11, 3), now: now, style: .dated, calendar: calendar, locale: locale),
                       "Nov 3 · Tuesday")
        XCTAssertEqual(UpcomingFormat.header(for: date(2026, 11, 1), now: now, calendar: calendar, locale: locale),
                       "Nov 1 · Tomorrow · Sunday")
        // The widgets and the Duo's next days keep the short relative form ("Tomorrow"): they have the room for no more.
        XCTAssertEqual(DueFormatter.sectionTitle(for: date(2026, 11, 1), now: now, calendar: calendar, locale: locale), "Tomorrow")
    }

    func testTodayHeaderTitlesAndColours() {
        XCTAssertEqual(DueFormatter.sectionTitle(for: now, now: now, style: .dated, calendar: calendar, locale: locale),
                       "Oct 31 · Today · Saturday")
        XCTAssertEqual(DueFormatter.sectionTitle(for: date(2026, 10, 30), now: now, style: .dated, calendar: calendar, locale: locale),
                       "Overdue")
        XCTAssertEqual(DueFormatter.sectionTitle(for: now, now: now, calendar: calendar, locale: locale), "Today")
        XCTAssertEqual(DueFormatter.dayTitle(for: date(2027, 1, 2), now: now, calendar: calendar, locale: locale),
                       "Jan 2, 2027, Saturday", "the Today widget's header keeps its form")
        XCTAssertEqual(DueFormatter.sectionColor(for: date(2026, 10, 30), now: now, calendar: calendar), HITColor.dueOverdue)
        XCTAssertEqual(DueFormatter.sectionColor(for: date(2026, 10, 31, 23), now: now, calendar: calendar), HITColor.dueToday)
        XCTAssertEqual(DueFormatter.sectionColor(for: date(2026, 11, 1), now: now, calendar: calendar), Theme.secondaryText)
    }

    func testTimeTextForRowsUnderTheDayHeader() {
        // Foundation puts a narrow no-break space before "PM".
        let text = DueFormatter.timeText(for: date(2026, 10, 31, 17, 30), calendar: calendar, locale: locale)
        XCTAssertEqual(text.replacingOccurrences(of: "\u{202F}", with: " "), "5:30 PM")
    }

    // MARK: - Browse search

    /// Brief 212 changed this on purpose: every completed match was listed after the open ones; now the open ones, then
    /// at most three completed ones (title matches first, the most recently completed first), and the count of them all.
    func testBrowseSearchFindsCompletedTasksAndNotes() throws {
        for title in ["Renew passport", "Passport photos", "Old passport", "Passport form"] {
            let done = task(title)
            TaskActions.toggleCompletion(done, in: context, now: Date().addingTimeInterval(-Double(title.count) * 60))
        }
        let byNotes = task("Mail the form", notes: "passport copy")
        TaskActions.toggleCompletion(byNotes, in: context)
        task("Call the bank", notes: "passport fee")
        task("Buy milk")
        try context.save()

        let found = TaskOrdering.searchMatches(try allTasks(), text: "passport") { $0.completedAt }
        XCTAssertEqual(found.open.map(\.title), ["Call the bank"])
        XCTAssertEqual(found.completed.map(\.title), ["Old passport", "Passport form", "Renew passport"],
                       "three title matches, newest first; the newer notes match waits in Completed")
        XCTAssertEqual(found.completedCount, 5)
        XCTAssertTrue(found.completed.allSatisfy(\.isCompleted))
    }
}
