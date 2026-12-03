import XCTest
@testable import HITListCore

/// No ordinal is read alone after any unmarked number word (brief 195, review round 2, finding 5), not only after
/// "twenty" and "thirty": "forty first July", "one hundred first January", "two thousand first January" and "twenty-
/// first October" (a hanging hyphen) are no July 1, January 1 or October 1.
final class SpokenDayNumberWordTests: XCTestCase {
    func testNoOrdinalAloneAfterANumberWord() {
        let p = QuickAddParser(now: Fixed.date(2026, 10, 21, 9, 0), calendar: Fixed.calendar)
        var lines = ["Call mom forty first July", "Call mom one hundred first January", "Call mom two thousand first January",
                     "Call mom twenty- first October", "Call mom thirty- first October", "Call mom a hundred and first May"]
        for tens in ["forty", "fifty", "sixty", "seventy", "eighty", "ninety"] {
            lines += ["Call mom \(tens) first July", "Call mom \(tens) second December", "Call mom December \(tens) fifth"]
        }
        for line in lines {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
        // A mark ends the number: "Room forty, first July" is July 1.
        assertDate(p.parse("Room forty, first July").dueDate, 2027, 7, 1)
    }
}
