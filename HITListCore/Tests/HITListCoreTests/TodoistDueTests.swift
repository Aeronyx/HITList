import XCTest
@testable import HITListCore

/// Brief 187, rule 5: a due date is Todoist's date, exactly. The clock is `Fixed` (Wednesday 2026-10-21 14:30 UTC)
/// unless a test sets a zone of its own.
final class TodoistDueTests: XCTestCase {
    func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    func reader(_ zone: String = "UTC", now: Date = Fixed.now) -> TodoistDateReader {
        TodoistDateReader(now: now, calendar: calendar(zone))
    }

    func read(_ due: TodoistAccount.Due, _ zone: String = "UTC") throws -> TodoistDueReading {
        try XCTUnwrap(TodoistDue.read(due, reader: reader(zone)))
    }

    func testTheThreeFormsTheDocsGive() {
        XCTAssertEqual(TodoistDue.parse("2016-12-01"), .day(.init(year: 2016, month: 12, day: 1)))
        XCTAssertEqual(TodoistDue.parse("2016-12-01T12:00:00.000000"), .floating(.init(year: 2016, month: 12, day: 1), hour: 12, minute: 0, second: 0))
        XCTAssertEqual(TodoistDue.parse("2018-10-14T10:00:00"), .floating(.init(year: 2018, month: 10, day: 14), hour: 10, minute: 0, second: 0))
        XCTAssertEqual(TodoistDue.parse("2016-12-06T13:00:00.000000Z"), .moment(Date(timeIntervalSince1970: 1_481_029_200)))
        XCTAssertEqual(TodoistDue.parse("2016-12-06T14:00:00+01:00"), .moment(Date(timeIntervalSince1970: 1_481_029_200)))
        XCTAssertNil(TodoistDue.parse("2016-12-0T12:00:00.000000"), "the docs' own typo is not a date")
        XCTAssertNil(TodoistDue.parse("2026-02-30"))
        XCTAssertNil(TodoistDue.parse("tomorrow"))
        XCTAssertNil(TodoistDue.parse("2026-11-20T25:00:00"))
    }

    func testADayAloneIsAnAllDayTaskOnThatDayInEveryZone() throws {
        for zone in ["UTC", "America/Los_Angeles", "Asia/Tokyo", "Pacific/Chatham"] {
            let reading = try read(.init(date: "2026-11-20", string: "Nov 20"), zone)
            XCTAssertFalse(reading.hasTime, zone)
            XCTAssertEqual(DayAnchor.localDay(of: reading.due, calendar: calendar(zone)), .init(year: 2026, month: 11, day: 20), zone)
            XCTAssertEqual(reading.due, DayAnchor.start(of: .init(year: 2026, month: 11, day: 20), calendar: calendar(zone)),
                           "\(zone): as TaskActions.create makes one, this zone's start of the day (the save anchors it)")
            XCTAssertNil(reading.recurrence)
        }
    }

    func testAFloatingTimeIsThatWallClockTimeHere() throws {
        let ny = try read(.init(date: "2026-11-20T09:30:00.000000", string: "Nov 20 9:30am"), "America/New_York")
        XCTAssertTrue(ny.hasTime)
        XCTAssertEqual(calendar("America/New_York").dateComponents([.year, .month, .day, .hour, .minute], from: ny.due),
                       DateComponents(year: 2026, month: 11, day: 20, hour: 9, minute: 30))
        let tokyo = try read(.init(date: "2026-11-20T09:30:00.000000"), "Asia/Tokyo")
        XCTAssertEqual(calendar("Asia/Tokyo").dateComponents([.hour, .minute], from: tokyo.due), DateComponents(hour: 9, minute: 30))
    }

    /// Hard date 2: a timed task fixed to a zone other than the device's, read with the device in two different zones,
    /// on both sides of a daylight-saving change (Europe left summer time on 25 Oct 2026, the United States on 1 Nov).
    func testATimeWithAZoneIsThatMomentWhereverTheDeviceIsAcrossADaylightSavingChange() throws {
        // 31 Oct 2026, 14:00 in Madrid (CET, UTC+1, after Europe's change) = 13:00 UTC.
        let before = TodoistAccount.Due(date: "2026-10-31T13:00:00.000000Z", timezone: "Europe/Madrid", string: "Oct 31 2pm")
        // 2 Nov 2026, 14:00 in Madrid = 13:00 UTC, after the United States' change.
        let after = TodoistAccount.Due(date: "2026-11-02T13:00:00.000000Z", timezone: "Europe/Madrid", string: "Nov 2 2pm")
        let moment1 = Date(timeIntervalSince1970: 1_793_451_600) // 2026-10-31 13:00 UTC
        let moment2 = Date(timeIntervalSince1970: 1_793_624_400) // 2026-11-02 13:00 UTC
        for zone in ["America/New_York", "America/Los_Angeles"] {
            let a = try read(before, zone), b = try read(after, zone)
            XCTAssertEqual(a.due, moment1, zone)
            XCTAssertEqual(b.due, moment2, zone)
            XCTAssertTrue(a.hasTime && b.hasTime)
        }
        // On the devices' clocks: New York shows 09:00 (EDT) then 08:00 (EST); Los Angeles 06:00 (PDT) then 05:00 (PST).
        let ny = calendar("America/New_York"), la = calendar("America/Los_Angeles")
        XCTAssertEqual(ny.component(.hour, from: try read(before, "America/New_York").due), 9)
        XCTAssertEqual(ny.component(.hour, from: try read(after, "America/New_York").due), 8)
        XCTAssertEqual(la.component(.hour, from: try read(before, "America/Los_Angeles").due), 6)
        XCTAssertEqual(la.component(.hour, from: try read(after, "America/Los_Angeles").due), 5)
        // A floating time across the same change stays 9:00 on each device's own clock.
        for zone in ["America/New_York", "America/Los_Angeles"] {
            for date in ["2026-10-31T09:00:00", "2026-11-02T09:00:00"] {
                XCTAssertEqual(calendar(zone).component(.hour, from: try read(.init(date: date), zone).due), 9, "\(zone) \(date)")
            }
        }
    }

    func testARepeatFixedToAnotherZoneSaysSoAndRepeatsAtTheDevicesClock() throws {
        let due = TodoistAccount.Due(date: "2026-10-24T12:00:00.000000Z", timezone: "Europe/Madrid", string: "every day at 2pm",
                                     lang: "en", isRecurring: true)
        let ny = try read(due, "America/New_York")
        XCTAssertEqual(ny.recurrence, .daily)
        XCTAssertEqual(ny.recurrence?.time, .init(hour: 8, minute: 0), "12:00 UTC is 08:00 in New York in October")
        XCTAssertTrue(ny.repeatsInAnotherZone)
        XCTAssertEqual(ny.notes, ["Todoist repeated it at 14:00 Europe/Madrid time."])
        let madrid = try read(due, "Europe/Madrid")
        XCTAssertFalse(madrid.repeatsInAnotherZone)
        XCTAssertEqual(madrid.recurrence?.time, .init(hour: 14, minute: 0))
        XCTAssertEqual(madrid.notes, [])
    }

    /// Hard date 1: a repeating task due on a day its words would not give from today. Today is Wednesday 21 Oct; the
    /// words "every monday" would give Monday 26 Oct, and Todoist has it on Tuesday 27 Oct (one occurrence postponed).
    func testARepeatKeepsTodoistsDateAndItsRuleWhereTheWordsWouldGiveAnotherDay() throws {
        let postponed = try read(.init(date: "2026-10-27", string: "every monday", lang: "en", isRecurring: true))
        assertDate(postponed.due, 2026, 10, 27)
        XCTAssertFalse(postponed.hasTime)
        XCTAssertEqual(postponed.recurrence, RecurrenceRule(frequency: .weekly, weekdays: [2]))
        // Completing it goes to the next Monday, as Todoist would.
        assertDate(postponed.recurrence?.nextOccurrence(after: postponed.due, calendar: Fixed.calendar), 2026, 11, 2)

        let fortnight = try read(.init(date: "2026-11-03", string: "every 2 weeks", lang: "en", isRecurring: true))
        assertDate(fortnight.due, 2026, 11, 3)
        XCTAssertEqual(fortnight.recurrence, RecurrenceRule(frequency: .weekly, interval: 2))
    }

    func testAMonthlyRepeatReturnsToTodoistsDayNotTodays() throws {
        // Overdue stays overdue: the 15th of this month, a week ago.
        let monthly = try read(.init(date: "2026-10-15", string: "every month", lang: "en", isRecurring: true))
        assertDate(monthly.due, 2026, 10, 15)
        XCTAssertEqual(monthly.recurrence?.anchorDay, 15, "the day Todoist has it on, not today's 21st")
        let timed = try read(.init(date: "2026-10-31T18:00:00", string: "every month at 6pm", lang: "en", isRecurring: true))
        XCTAssertEqual(timed.recurrence?.anchorDay, 31)
        XCTAssertEqual(timed.recurrence?.time, .init(hour: 18, minute: 0))
        assertDate(timed.recurrence?.nextOccurrence(after: timed.due, calendar: Fixed.calendar), 2026, 11, 30, 18)
    }

    /// Read on 31 Oct, the words "every month" alone would anchor to the 31st; Todoist has the task on 30 Nov, so it
    /// returns to the 30th (Dec 30), not the 31st.
    func testAMonthlyRepeatReadAtAMonthsEndStillTakesTodoistsDay() throws {
        let reader = TodoistDateReader(now: Fixed.date(2026, 10, 31, 12), calendar: Fixed.calendar)
        let reading = try XCTUnwrap(TodoistDue.read(.init(date: "2026-11-30", string: "every month", lang: "en", isRecurring: true),
                                                    reader: reader))
        XCTAssertEqual(reading.recurrence?.anchorDay, 30)
        assertDate(reading.recurrence?.nextOccurrence(after: reading.due, calendar: Fixed.calendar), 2026, 12, 30)
    }

    func testOverdueStaysOverdue() throws {
        let old = try read(.init(date: "2025-03-01", string: "1 Mar 2025"))
        assertDate(old.due, 2025, 3, 1)
        let timed = try read(.init(date: "2026-10-20T08:00:00"))
        assertDate(timed.due, 2026, 10, 20, 8)
    }

    func testRepeatWordsItCannotReadComeInOnTheDateNotRepeating() throws {
        let odd = try read(.init(date: "2026-10-23", string: "every other workday", lang: "en", isRecurring: true))
        assertDate(odd.due, 2026, 10, 23)
        XCTAssertNil(odd.recurrence)
        XCTAssertEqual(odd.unreadRepeat, "every other workday")
        let german = try read(.init(date: "2026-10-23T09:00:00", string: "jeden Tag um 9", lang: "de", isRecurring: true))
        assertDate(german.due, 2026, 10, 23, 9)
        XCTAssertNil(german.recurrence, "every repeat in a language other than English")
        XCTAssertEqual(german.unreadRepeat, "jeden Tag um 9")
    }

    func testEveryBangAndUntilKeepTheirNotes() throws {
        let fromDone = try read(.init(date: "2026-10-24", string: "every! 3 days", lang: "en", isRecurring: true))
        XCTAssertEqual(fromDone.recurrence, RecurrenceRule(frequency: .daily, interval: 3))
        XCTAssertEqual(fromDone.notes, ["Todoist repeated it from the day it was completed (every! 3 days)."])
        let until = try read(.init(date: "2026-10-22", string: "every day until Dec 31", lang: "en", isRecurring: true))
        XCTAssertEqual(until.recurrence, .daily)
        XCTAssertEqual(until.notes, ["Todoist stopped the repeat: until Dec 31."])
    }

    func testADeadlineIsADay() {
        XCTAssertEqual(TodoistDue.deadline("2026-12-20", calendar: Fixed.calendar), Fixed.date(2026, 12, 20))
        XCTAssertNil(TodoistDue.deadline("2026-12-20T10:00:00", calendar: Fixed.calendar), "deadlines have no time")
        XCTAssertNil(TodoistDue.deadline("soon", calendar: Fixed.calendar))
    }
}
