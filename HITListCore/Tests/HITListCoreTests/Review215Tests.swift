import XCTest
@testable import HITListCore

/// The review of brief 215: titles a person would type or say that the branch reads to a wrong date or repeat where
/// 0.9.22 read the day they meant or left the words. Each test asserts the safe reading (the day meant, or the words
/// left as words: a date missed is better than a wrong one). On the branch as reviewed (184dfb68) these FAIL: each
/// failure is a finding of the review. The clock: Friday 4 Dec 2026, 09:00, New York.
final class Review215Tests: XCTestCase {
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

    // MARK: A: an ordinal count before "of" or "in" names a place, not a count

    /// "the second week of the month" is a week of each month: the branch reads every 2 weeks from today (0.9.22: words).
    func testAnOrdinalWeekOfTheMonthIsNotEveryNWeeks() {
        for text in ["Book club every second week of the month", "Inventory every third week of the month",
                     "Pay sitter every second week of each month", "Order tree every second week of December"] {
            let r = Self.parse(text)
            XCTAssertFalse(r.recurrence?.frequency == .weekly && (r.recurrence?.interval ?? 1) > 1,
                           "\(text): read as every \(r.recurrence?.interval ?? 0) weeks from today")
        }
    }

    /// "every second year in March" is every other March: the branch reads every 2 years from today, 4 Dec.
    func testAnOrdinalYearInAMonthIsNotEveryNYearsFromToday() {
        let r = Self.parse("Renew passport every second year in March")
        XCTAssertFalse(r.recurrence?.frequency == .yearly && r.dueDate == Self.date(2026, 12, 4),
                       "read as every 2 years from today: \(String(describing: r.recurrence))")
    }

    /// "every third month of the year" (a quarter's last month): the branch reads every 3 months from today.
    func testAnOrdinalMonthOfTheYearIsNotEveryNMonthsFromToday() {
        let r = Self.parse("Estimated taxes every third month of the year")
        XCTAssertFalse(r.recurrence?.frequency == .monthly && r.dueDate == Self.date(2026, 12, 4),
                       "read as every 3 months from today: \(String(describing: r.recurrence))")
    }

    // MARK: A: a span that is how long, not how far

    /// "a day from Monday off" is Monday off: 0.9.22 read Monday, the branch Tuesday.
    func testADayFromAWeekdayOffIsThatWeekday() {
        for (text, weekday) in [("Take a day from Friday off", 6), ("Ask for a day from Monday off", 2),
                                ("Steal a day from Sunday for chores", 1)] {
            let r = Self.parse(text)
            guard let due = r.dueDate else { continue } // words left: a miss, not a wrong date
            XCTAssertEqual(Self.calendar.component(.weekday, from: due), weekday, "\(text): read as \(due)")
        }
    }

    /// "for 10 days from Monday" starts on Monday: 0.9.22 read Monday, the branch Monday plus 10 days.
    func testForASpanFromAWeekdayStartsOnThatWeekday() {
        for (text, weekday) in [("Antibiotics for 10 days from Monday", 2), ("Physical therapy for 6 weeks from Monday", 2)] {
            let r = Self.parse(text)
            guard let due = r.dueDate else { continue }
            XCTAssertEqual(Self.calendar.component(.weekday, from: due), weekday, "\(text): read as \(due)")
            XCTAssertLessThanOrEqual(due, Self.date(2026, 12, 7), "\(text): read as \(due)")
        }
    }

    // MARK: B: typed and said alike (brief 195's guards on the count)

    /// "two or three days from today" said is refused by brief 195's guards; typed in digits the branch reads the far
    /// end of the range, "3 days from today", and leaves "2 or" in the title.
    func testARangeInDigitsReadsAsTheRangeInWords() {
        for (typed, said) in [("Call Sam 2 or 3 days from today", "Call Sam two or three days from today"),
                              ("Call Sam 1 or 2 weeks from Friday", "Call Sam one or two weeks from Friday")] {
            let t = Self.parse(typed), s = Self.parse(said)
            XCTAssertEqual(t.dueDate, s.dueDate, "\(typed) vs \(said)")
        }
    }
}
