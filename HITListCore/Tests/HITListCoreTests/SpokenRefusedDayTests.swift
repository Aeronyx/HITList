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
        "Renew passport March third twenty twenty eight at nine", "Dentist June fourth tomorrow", "Dentist June fourth in 2 hours",
        "Call mom June third two weeks from now", "Dentist June fourth at 9am tonight", "Dentist June fourth, remind me tomorrow",
    ]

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
