import XCTest
@testable import HITListCore

/// Brief 238: the dates and repeats Siri hands over become a task's own, or are refused by name.
@available(macOS 15, *)
final class SystemDatesTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()
    /// Wednesday 2026-11-04 10:00 in New York.
    private lazy var now = date(2026, 11, 4, 10)

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func due(_ parts: DateComponents, on day: Date? = nil) -> Date? {
        SystemDates.due(from: parts, on: day, now: now, calendar: calendar)?.date
    }

    // MARK: Dates

    func testADayIsADayAndNeverATime() throws {
        let day = try XCTUnwrap(SystemDates.due(from: DateComponents(year: 2026, month: 11, day: 6), now: now, calendar: calendar))
        XCTAssertEqual(day.date, date(2026, 11, 6))
        XCTAssertFalse(day.hasTime)
        // Told for another zone, it is still that day.
        let elsewhere = DateComponents(timeZone: TimeZone(identifier: "Asia/Tokyo"), year: 2026, month: 11, day: 6)
        XCTAssertEqual(due(elsewhere), date(2026, 11, 6))
    }

    func testAnHourMakesItATime() throws {
        let parts = DateComponents(year: 2026, month: 11, day: 6, hour: 17, minute: 30, second: 12)
        let time = try XCTUnwrap(SystemDates.due(from: parts, now: now, calendar: calendar))
        XCTAssertEqual(time.date, date(2026, 11, 6, 17, 30))
        XCTAssertTrue(time.hasTime)
        XCTAssertEqual(due(DateComponents(year: 2026, month: 11, day: 6, hour: 0)), date(2026, 11, 6), "midnight is a time too")
        let london = DateComponents(timeZone: TimeZone(identifier: "Europe/London"), year: 2026, month: 11, day: 6, hour: 17)
        XCTAssertEqual(due(london), date(2026, 11, 6, 12), "five in London")
    }

    func testAMissingPartIsTheNextToCome() {
        XCTAssertEqual(due(DateComponents(hour: 17)), date(2026, 11, 4, 17), "still ahead today")
        XCTAssertEqual(due(DateComponents(hour: 9)), date(2026, 11, 5, 9), "gone by: tomorrow")
        XCTAssertEqual(due(DateComponents(hour: 9), on: date(2026, 11, 20)), date(2026, 11, 20, 9), "a task keeps its day")
        XCTAssertEqual(due(DateComponents(weekday: 6)), date(2026, 11, 6), "Friday")
        XCTAssertEqual(due(DateComponents(weekday: 4)), date(2026, 11, 4), "today is a Wednesday")
        XCTAssertEqual(due(DateComponents(hour: 9, weekday: 4)), date(2026, 11, 11, 9), "nine has gone by: the next Wednesday")
        XCTAssertEqual(due(DateComponents(day: 3)), date(2026, 12, 3))
        XCTAssertEqual(due(DateComponents(month: 5, day: 4)), date(2027, 5, 4))
    }

    /// Said on 4 November: a Tuesday of this November is ahead, and not only one of next year's.
    func testAMonthThatHasBegunIsThisOne() {
        XCTAssertEqual(due(DateComponents(month: 11, weekday: 3)), date(2026, 11, 10))
        XCTAssertEqual(due(DateComponents(year: 2026, month: 11, weekday: 3)), date(2026, 11, 10))
        XCTAssertEqual(due(DateComponents(month: 11, hour: 9, weekday: 4)), date(2026, 11, 11, 9), "nine has gone by today")
        XCTAssertEqual(due(DateComponents(month: 11, weekday: 5, weekdayOrdinal: 4)), date(2026, 11, 26), "the fourth Thursday")
        XCTAssertEqual(due(DateComponents(month: 11, weekday: 2, weekdayOrdinal: 1)), date(2027, 11, 1), "the first Monday has gone by")
        XCTAssertEqual(due(DateComponents(month: 12, weekday: 3)), date(2026, 12, 1))
        XCTAssertEqual(due(DateComponents(month: 11)), date(2027, 11, 1), "“in November” alone is the next one")
    }

    func testWhatIsNoDateIsNone() {
        XCTAssertNil(due(DateComponents()))
        XCTAssertNil(due(DateComponents(minute: 30)))
        XCTAssertNil(due(DateComponents(year: 2026, month: 2, day: 30)))
        XCTAssertNil(due(DateComponents(year: 2026, month: 2, day: 3, hour: 25)))
        XCTAssertNotNil(due(DateComponents(year: 2026, month: 11, day: 6, weekday: 2)), "a weekday beside a whole date says nothing more")
    }

    func testATasksDateGoesBackAsItCame() {
        let day = SystemDates.parts(of: date(2026, 11, 6), hasTime: false, calendar: calendar)
        XCTAssertNil(day.hour)
        XCTAssertEqual([day.year, day.month, day.day], [2026, 11, 6])
        let time = SystemDates.parts(of: date(2026, 11, 6, 17, 30), hasTime: true, calendar: calendar)
        XCTAssertEqual(due(time), date(2026, 11, 6, 17, 30))
    }

    // MARK: Repeats

    private typealias System = Calendar.RecurrenceRule

    private func rule(_ system: System, due: Date? = nil) throws -> RecurrenceRule {
        try SystemDates.repeats(from: system, due: due, calendar: calendar).rule
    }

    func testTheRepeatsThereAre() throws {
        XCTAssertEqual(try rule(.daily(calendar: calendar)), .daily)
        XCTAssertEqual(try rule(.daily(calendar: calendar, interval: 3)), RecurrenceRule(frequency: .daily, interval: 3))
        XCTAssertEqual(try rule(.weekly(calendar: calendar)), .weekly)
        XCTAssertEqual(try rule(.weekly(calendar: calendar, interval: 2, weekdays: [.every(.tuesday), .every(.thursday)])),
                       RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [3, 5]))
        let working: [System.Weekday] = [.monday, .tuesday, .wednesday, .thursday, .friday].map { .every($0) }
        XCTAssertEqual(try rule(.weekly(calendar: calendar, weekdays: working)), .weekdays)
        XCTAssertEqual(try rule(.daily(calendar: calendar, weekdays: working)), .weekdays, "every day that is one of these")
        XCTAssertEqual(try rule(.monthly(calendar: calendar)), .monthly)
        XCTAssertEqual(try rule(.monthly(calendar: calendar, daysOfTheMonth: [15])), RecurrenceRule(frequency: .monthly, place: .day(15)))
        XCTAssertEqual(try rule(.monthly(calendar: calendar, daysOfTheMonth: [-1])), RecurrenceRule(frequency: .monthly, place: .lastDay))
        let second = RecurrenceRule(frequency: .monthly, place: .weekday(3, ordinal: 2))
        XCTAssertEqual(try rule(.monthly(calendar: calendar, weekdays: [.nth(2, .tuesday)])), second)
        XCTAssertEqual(try rule(.monthly(calendar: calendar, weekdays: [.every(.tuesday)], setPositions: [2])), second)
        XCTAssertEqual(try rule(.yearly(calendar: calendar, months: [5], daysOfTheMonth: [4])),
                       RecurrenceRule(frequency: .yearly, place: .date(month: 5, day: 4)))
        XCTAssertEqual(try rule(.yearly(calendar: calendar, months: [5]), due: date(2027, 5, 4)), .yearly)
    }

    func testTheTimeItNames() throws {
        XCTAssertNil(try SystemDates.repeats(from: .daily(calendar: calendar), calendar: calendar).time)
        XCTAssertEqual(try SystemDates.repeats(from: .daily(calendar: calendar, hours: [9], minutes: [30]), calendar: calendar).time,
                       RecurrenceRule.TimeOfDay(hour: 9, minute: 30))
        XCTAssertNoThrow(try rule(.daily(calendar: calendar, minutes: [30]), due: date(2026, 11, 6, 17, 30)))
    }

    /// Each is refused, not turned into the nearest one there is.
    func testTheRepeatsThereAreNot() {
        func why(_ system: System, due: Date? = nil) -> SystemDates.NoSuchRepeat? {
            do { _ = try rule(system, due: due); return nil } catch { return error as? SystemDates.NoSuchRepeat }
        }
        XCTAssertEqual(why(.daily(calendar: calendar, end: .afterOccurrences(10))), .ends)
        XCTAssertEqual(why(.weekly(calendar: calendar, end: .afterDate(date(2027, 6, 1)))), .ends)
        XCTAssertEqual(why(.hourly(calendar: calendar)), .withinADay)
        XCTAssertEqual(why(.minutely(calendar: calendar, interval: 30)), .withinADay)
        XCTAssertEqual(why(.daily(calendar: calendar, hours: [8, 20])), .withinADay, "twice a day")
        XCTAssertEqual(why(.monthly(calendar: calendar, daysOfTheMonth: [1, 15])), .shape)
        XCTAssertEqual(why(.monthly(calendar: calendar, daysOfTheMonth: [-2])), .shape)
        XCTAssertEqual(why(.monthly(calendar: calendar, months: [6, 7])), .shape)
        XCTAssertEqual(why(.yearly(calendar: calendar, months: [11], weekdays: [.nth(4, .thursday)])), .shape)
        XCTAssertEqual(why(.yearly(calendar: calendar, months: [2], daysOfTheMonth: [30])), .shape)
        XCTAssertEqual(why(.yearly(calendar: calendar, months: [5])), .shape, "in May, on no day anybody named")
        XCTAssertEqual(why(.daily(calendar: calendar, interval: 3, weekdays: [.every(.monday)])), .shape)
        XCTAssertEqual(why(.daily(calendar: calendar, interval: 5000)), .shape)
        XCTAssertEqual(why(.daily(calendar: calendar, minutes: [30])), .shape)
    }

    func testARepeatGoesBackAsItCame() throws {
        var timed = RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [1, 7])
        timed.time = .init(hour: 9, minute: 5)
        let rules: [RecurrenceRule] = [.daily, .weekdays, .monthly, .yearly, timed, RecurrenceRule(frequency: .monthly, place: .lastDay),
                                       RecurrenceRule(frequency: .monthly, interval: 3, place: .weekday(6, ordinal: -1)),
                                       RecurrenceRule(frequency: .yearly, place: .date(month: 2, day: 29))]
        for rule in rules {
            let back = try SystemDates.repeats(from: SystemDates.system(rule, calendar: calendar), calendar: calendar)
            XCTAssertEqual(back.rule, rule, rule.encoded)
            XCTAssertEqual(back.time, rule.time, rule.encoded)
        }
    }

    // MARK: A title whose date is taken out

    func testOnlyTheMarksAreReadInIt() {
        let parser = QuickAddParser(now: now, calendar: calendar, knownProjects: ["Home"])
        let read = parser.parseMarks(in: "Call May about Friday 5pm p1 #Home @errands every day")
        XCTAssertEqual(read.title, "Call May about Friday 5pm every day")
        XCTAssertEqual(read.priority, .p1)
        XCTAssertEqual(read.projectName, "Home")
        XCTAssertEqual(read.labelNames, ["errands"])
        XCTAssertNil(read.dueDate)
        XCTAssertNil(read.recurrence)
    }
}
