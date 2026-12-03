import XCTest
@testable import HITListCore

/// An ordinal after "twenty" or "thirty" is never read alone (brief 195, review round 1, finding 2): "thirty first
/// September" cannot be, and was read as September 1; "twenty ninth February" in a year with no 29th was February 9.
final class SpokenDayTensTests: XCTestCase {
    func testAnOrdinalAfterTheTensIsNeverReadAlone() {
        for now in [Fixed.date(2026, 10, 21, 9, 0), Fixed.date(2027, 1, 30, 23, 50)] {
            let p = QuickAddParser(now: now, calendar: Fixed.calendar)
            for line in ["Rent due thirty first September", "Call mom thirty first November", "Call mom thirty first February",
                         "Call mom thirty second December", "Rent due on thirty first April", "Call mom twenty tenth May"] {
                let r = p.parse(line)
                XCTAssertNil(r.dueDate, line)
                XCTAssertNil(r.recurrence, line)
                XCTAssertEqual(r.title, line, line)
            }
            // "every month" is read as 0.9.21 reads it; "on the thirty second" is no day of it, nor is "second".
            let monthly = p.parse("Pay rent every month on the thirty second")
            XCTAssertEqual(monthly.recurrence?.frequency, .monthly)
            XCTAssertNil(monthly.recurrence?.place)
            XCTAssertEqual(monthly.title, "Pay rent on the thirty second")
        }
        // February 29th, said in words, reads as its digits do at every moment (the next 29th there is, or nothing when the
        // year after has none), never February 9.
        for now in [Fixed.date(2027, 1, 30, 9, 0), Fixed.date(2028, 1, 30, 9, 0), Fixed.date(2028, 3, 15, 9, 0)] {
            let p = QuickAddParser(now: now, calendar: Fixed.calendar)
            for (said, typed) in [("Call mom twenty ninth February", "Call mom 29th February"),
                                  ("Call mom February twenty ninth", "Call mom February 29th")] {
                let r = p.parse(said)
                XCTAssertEqual(r.dueDate, p.parse(typed).dueDate, "\(said) \(now)")
                XCTAssertNotEqual(r.dueDate.map { Fixed.calendar.component(.day, from: $0) }, 9, "\(said) \(now)")
            }
        }
    }
}
