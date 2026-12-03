import XCTest
@testable import HITListCore

/// Where a day said in words is refused, nothing else in the line is read as a date, a time or a repeat (brief 195,
/// review round 2, findings 1 and 2). A name month with no lead word ("dentist June fourth"), a rank noun after the
/// ordinal ("December twentieth birthday party") or a year said in words after it ("March third twenty twenty eight")
/// mean the sentence holds a date this build will not read: its time, span or repeat landed the task on today or
/// tomorrow, a wrong date. Now the task has no date at all (a miss). The priority, the Group, the labels and a
/// reminder's own words read as before; a reminder at a clock time stays a reminder and never becomes the due time.
final class SpokenRefusedDayTests: XCTestCase {
    static let moments: [Date] = [Fixed.date(2026, 10, 21, 7, 0), Fixed.date(2026, 10, 21, 23, 50), Fixed.date(2026, 12, 31, 13, 0)]

    func parser(_ now: Date) -> QuickAddParser {
        QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
    }

    /// The review's lines, and their kind: no date, no time, no repeat, every word in the title.
    static let refused = [
        "Dentist June fourth at nine", "Book flights May fifth at noon", "Call the bank August third at two",
        "Dentist April tenth at four thirty", "Call mom June third every week", "December twentieth birthday party at four",
        "Book a table December twentieth birthday dinner at seven", "December twentieth date night at eight",
        "March third quarter review at 10am", "December twentieth birthday party every year",
        "Renew passport March third twenty twenty eight at nine", "Dentist June fourth at 9am", "Call mom June third every day",
    ]

    /// Where the line holds a day of its own, it reads exactly as 0.9.21 read it (review round 2c): a refused spoken day
    /// stops only what would land on a default day. Each line with 0.9.21's reading: its title, its day, its time.
    func testADayOfTheLinesOwnReadsAs0921() {
        let now = Fixed.date(2026, 10, 21, 9, 0)
        let p = parser(now)
        let cases: [(line: String, title: String, due: Date, hasTime: Bool)] = [
            ("Call May first thing tomorrow", "Call May first thing", Fixed.date(2026, 10, 22), false),
            ("Remind me June first thing tomorrow", "Remind me June first thing", Fixed.date(2026, 10, 22), false),
            ("Remind me April first thing tomorrow", "Remind me April first thing", Fixed.date(2026, 10, 22), false),
            ("Call June second thing tomorrow at nine", "Call June second thing", Fixed.date(2026, 10, 22, 9, 0), true),
            ("Renew passport June twentieth next year", "Renew passport June twentieth", Fixed.date(2027, 1, 1), false),
            ("Dentist June fourth tomorrow", "Dentist June fourth", Fixed.date(2026, 10, 22), false),
            ("Dentist June fourth on Friday at nine", "Dentist June fourth", Fixed.date(2026, 10, 23, 9, 0), true),
            ("Dentist June fourth 11/5", "Dentist June fourth", Fixed.date(2026, 11, 5), false),
            ("Dentist June fourth in 3 days", "Dentist June fourth", Fixed.date(2026, 10, 24), false),
            ("Dentist December first time 4pm tomorrow", "Dentist December first time", Fixed.date(2026, 10, 22, 16, 0), true),
        ]
        for c in cases {
            let r = p.parse(c.line)
            XCTAssertEqual(r.title, c.title, c.line)
            XCTAssertEqual(r.dueDate, c.due, c.line)
            XCTAssertEqual(r.hasDueTime, c.hasTime, c.line)
        }
    }

    func testARefusedDayLeavesTheLineUndated() {
        for now in Self.moments {
            let p = parser(now)
            for line in Self.refused {
                let r = p.parse(line)
                XCTAssertNil(r.dueDate, line)
                XCTAssertFalse(r.hasDueTime, line)
                XCTAssertNil(r.recurrence, line)
                XCTAssertFalse(r.tokens.contains { [.date, .time, .recurrence].contains($0.kind) }, line)
                XCTAssertEqual(r.title, line, line)
            }
            // The ring's line.
            let ring = p.parse(SpokenTask.text(from: "Task, dentist June fourth at nine.") ?? "")
            XCTAssertNil(ring.dueDate)
            XCTAssertEqual(ring.title, "Dentist June fourth at nine")
        }
    }

    /// A repeat that names its day of the month is a day of the line's own too (review round 3): beside a refused spoken
    /// day it reads as 0.9.21 read it, in either order.
    func testARepeatThatNamesItsDayReadsAs0921() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        let repeats: [(words: String, place: RecurrenceRule.Place, interval: Int)] = [
            ("every month on the 5th", .day(5), 1), ("monthly on the 3rd", .day(3), 1), ("on the 15th of every month", .day(15), 1),
            ("every month on the last day", .lastDay, 1), ("every other month on the 5th", .day(5), 2),
            ("every quarter on the 15th", .day(15), 3),
        ]
        for refused in ["Help May third grade homework", "Dentist June fourth"] {
            for r in repeats {
                for line in ["\(refused) \(r.words)", "\(r.words.prefix(1).uppercased() + r.words.dropFirst()) \(refused.lowercased())"] {
                    let reading = p.parse(line)
                    XCTAssertEqual(reading.recurrence?.place, r.place, line)
                    XCTAssertEqual(reading.recurrence?.interval, r.interval, line)
                    XCTAssertNotNil(reading.dueDate, line)
                }
            }
        }
        // A repeat with no day of its own is still no day: "Call mom June third every week" stays undated.
        XCTAssertNil(p.parse("Call mom June third every week").recurrence)
    }

    /// The priority, the Group, the labels and a reminder's own words read as before; a reminder that leans on the task's
    /// time ("!30 minutes before") has none to lean on and stays words, as with no time typed; a reminder at a clock time
    /// stays the task's reminder and never its due time.
    func testWhatStillReads() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        let r = p.parse("Pay rent June fourth at 9am p2 #Work @errand")
        XCTAssertNil(r.dueDate)
        XCTAssertEqual(r.priority, .p2)
        XCTAssertEqual(r.projectName, "Work")
        XCTAssertEqual(r.labelNames, ["errand"])
        XCTAssertEqual(r.title, "Pay rent June fourth at 9am")
        let fromNow = p.parse("Call mom June third !15m")
        XCTAssertNil(fromNow.dueDate)
        XCTAssertEqual(fromNow.reminderFromNow, ReminderSpan(minutes: 15))
        let before = p.parse("Call mom June third at nine !30 minutes before")
        XCTAssertNil(before.dueDate)
        XCTAssertNil(before.reminderOffsetMinutes)
        let clock = p.parse("Call mom June third, remind me at 5pm")
        XCTAssertNil(clock.dueDate)
        XCTAssertFalse(clock.hasDueTime)
        XCTAssertEqual(clock.reminderClock, ReminderClock(hour: 17, minute: 0))
    }

    /// Where the day is read, the whole line is ("dentist on June fourth at nine"), and where the words are no day at all
    /// (no month: "Buy first aid kit tomorrow"; a name: "Walk December Third Street at noon", "Call Jan first thing
    /// tomorrow"), the rest reads as before.
    func testWhatIsNoRefusal() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        assertDate(p.parse("Dentist on June fourth at nine").dueDate, 2027, 6, 4, 9, 0)
        assertDate(p.parse("June fourth dentist at nine").dueDate, 2027, 6, 4, 9, 0)
        assertDate(p.parse("December twentieth cake prep at four").dueDate, 2026, 12, 20, 16, 0)
        assertDate(p.parse("Buy first aid kit tomorrow").dueDate, 2026, 10, 22)
        assertDate(p.parse("Walk December Third Street at noon").dueDate, 2026, 10, 21, 12, 0)
        assertDate(p.parse("Call Jan first thing tomorrow").dueDate, 2026, 10, 22)
        assertDate(p.parse("Third Street parking at noon").dueDate, 2026, 10, 21, 12, 0)
    }
}
