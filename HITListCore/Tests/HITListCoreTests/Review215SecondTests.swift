import XCTest
@testable import HITListCore

/// The second reading of brief 215's review (the builder's fixes at 3f5117f7). Each test asserts what a person meant,
/// or a miss where the meaning is unclear; on 3f5117f7 every one FAILS, and each failure is a finding. The clock: Friday
/// 4 Dec 2026, 09:00, New York.
final class Review215SecondTests: XCTestCase {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    static let friday = date(2026, 12, 4, 9, 0)

    static func parse(_ text: String) -> QuickAddResult {
        QuickAddParser(now: friday, calendar: calendar).parse(text)
    }

    /// "in the morning" after an ordinal count is a time of day, not a place: the ordinal reads as its digits do.
    func testAnOrdinalCountBeforeInTheMorningReadsAsItsDigits() {
        for (said, typed) in [("Water plants every third day in the morning", "Water plants every 3 days in the morning"),
                              ("Take meds every second day in the evening", "Take meds every 2 days in the evening"),
                              ("Gym every third day in the afternoon at 4", "Gym every 3 days in the afternoon at 4"),
                              ("Call every second week in the evening", "Call every 2 weeks in the evening")] {
            let s = Self.parse(said), t = Self.parse(typed)
            XCTAssertEqual(s.recurrence, t.recurrence, said)
            XCTAssertEqual(s.dueDate, t.dueDate, said)
        }
    }

    /// A number before the span that is not part of its count ("Table for 2", "at 9", "Gate 4") must not leave the
    /// weekday alone, a week or two early: the span, or no date.
    func testANumberThatIsNotTheCountDoesNotLeaveTheWeekdayAlone() {
        for (text, meant) in [("Table for 2 a week from Friday", Self.date(2026, 12, 18)),
                              ("Dinner for 6 two weeks from Saturday", Self.date(2026, 12, 19)),
                              ("Gate 4 a week from Friday", Self.date(2026, 12, 18)),
                              ("Call Sam tomorrow at 9 2 weeks from Friday", Self.date(2026, 12, 25, 9))] {
            let r = Self.parse(text)
            guard let due = r.dueDate else { continue }
            XCTAssertEqual(due, meant, "\(text): read as \(due)")
        }
    }

    /// A finished reminder code before the span ("!1d") owns no number after it: the span reads as it does after the code.
    func testAReminderCodeBeforeTheSpanDoesNotRefuseIt() {
        let before = Self.parse("Call Sam !1d 2 weeks from Friday"), after = Self.parse("Call Sam 2 weeks from Friday !1d")
        XCTAssertEqual(before.dueDate, after.dueDate)
    }

    /// "every second month starting in March" names March: not every two months from today.
    func testAnOrdinalCountStartingInAMonthIsNotFromToday() {
        let r = Self.parse("Change filter every second month starting in March")
        XCTAssertNotEqual(r.dueDate, Self.date(2026, 12, 4), "read as from today: \(String(describing: r.recurrence))")
    }

    /// "for" before the count, typed and said alike (the ruling refuses it in digits; words from today still read).
    func testForBeforeASpanFromTodayTypedAndSaidAlike() {
        for (typed, said) in [("Leave for 2 weeks from today", "Leave for two weeks from today"),
                              ("Antibiotics for 10 days from today", "Antibiotics for ten days from today")] {
            // B4 is not changed (the supervisor's ruling): typed in digits, "for" refuses the span and the title reads as
            // 0.9.22 reads it (today, the later day); said in words, 0.9.22's own reading of "from today" stands (in N).
            XCTAssertEqual(Self.parse(typed).dueDate, Self.date(2026, 12, 4), typed)
            XCTAssertNotEqual(Self.parse(said).dueDate, Self.date(2026, 12, 4), said)
        }
    }
}
