import XCTest
@testable import HITListCore

/// A year said in words stops the reading (brief 195, review round 1, finding 3): "March third twenty twenty eight" was
/// March 3 of the coming year with "twenty twenty eight" left in the title. Reading the year is not this brief: the
/// day is not read where "twenty …" or "two thousand …" follows it.
final class SpokenDayYearTests: XCTestCase {
    func testAYearSaidInWordsStopsTheReading() {
        let p = QuickAddParser(now: Fixed.date(2026, 10, 21, 9, 0), calendar: Fixed.calendar)
        for line in ["Renew passport March third twenty twenty eight", "Wedding June twentieth two thousand twenty eight",
                     "Wedding on June twentieth two thousand and twenty eight", "Trip third March twenty twenty seven",
                     "Pay rent every March third twenty twenty eight", "Call mom December twenty first twenty twenty six"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertNil(r.recurrence, line)
            XCTAssertEqual(r.title, line, line)
        }
        // Every said form of the year (review round 2, finding 6): hyphenated, after "of" or "in".
        for line in ["Renew passport March third twenty-twenty-eight", "Renew passport March third of twenty twenty eight",
                     "Renew passport March third in twenty twenty eight", "Call mom December first of twenty twenty eight",
                     "Wedding on June twentieth of two thousand twenty eight", "Trip on March third in two thousand and twenty eight",
                     "Renew passport March third twenty-twenty eight", "Renew passport on March third, twenty twenty eight"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
        // A year in digits is read as 0.9.21 reads it.
        assertDate(p.parse("Renew passport March third 2028").dueDate, 2028, 3, 3)
        XCTAssertEqual(p.parse("Renew passport March third 2028").title, "Renew passport")
    }
}
