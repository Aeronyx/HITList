import XCTest
@testable import HITListCore

/// A span's count is read whole or not at all (brief 195, review round 1, finding 1): "twenty five minutes from now" was
/// due in 5 minutes with "twenty" left in the title. A count of two number words is read only where round 38's count
/// reader reads it whole ("forty five"); after another number, "and" after a number, "half", or a "!" word, the words
/// before "from now" are never a span of their own.
final class SpokenSpanCountTests: XCTestCase {
    static let moments: [Date] = [(2026, 10, 21), (2026, 12, 31)]
        .flatMap { day in [(7, 0), (23, 50)].map { Fixed.date(day.0, day.1, day.2, $0.0, $0.1) } }

    func parser(_ now: Date) -> QuickAddParser { QuickAddParser(now: now, calendar: Fixed.calendar) }

    /// Every count from twenty-one to ninety-nine, as two words and with a hyphen, and the hundreds: the reading is the
    /// whole count ("in 45 minutes") or nothing, never a part of it.
    static let compounds: [(words: String, value: Int)] = {
        let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
        let ones = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9]
        var all: [(String, Int)] = []
        for (t, tv) in tens { for (o, ov) in ones { all += [("\(t) \(o)", tv + ov), ("\(t)-\(o)", tv + ov)] } }
        all += [("a hundred and twenty", 120), ("one hundred twenty", 120), ("a hundred", 100), ("two hundred", 200),
                ("one hundred and five", 105), ("two and a half", 2), ("one or two", 2)]
        return all
    }()

    func testACountIsReadWholeOrNotAtAll() {
        for now in Self.moments {
            let p = parser(now)
            let minute = Fixed.calendar.dateInterval(of: .minute, for: now)!.start
            for (words, value) in Self.compounds {
                for unit in ["minutes", "hours", "days"] {
                    let line = "Check the oven \(words) \(unit) from now"
                    let r = p.parse(line)
                    if r.dueDate == nil {
                        XCTAssertEqual(r.title, line, line)
                        continue
                    }
                    // Read: only as the whole count, and the title keeps none of its words.
                    XCTAssertEqual(r.title, "Check the oven", line)
                    switch unit {
                    case "minutes": XCTAssertEqual(r.dueDate, minute.addingTimeInterval(Double(value * 60)), line)
                    case "hours": XCTAssertEqual(r.dueDate, minute.addingTimeInterval(Double(value * 3600)), line)
                    default: XCTAssertEqual(r.dueDate, Fixed.calendar.date(byAdding: .day, value: value, to: Fixed.calendar.startOfDay(for: now)), line)
                    }
                }
            }
        }
    }

    /// The review's lines: none is read by a part of its count.
    func testTheReviewsLines() {
        let now = Fixed.date(2026, 10, 21, 9, 0)
        let p = parser(now)
        for line in ["Check the oven twenty five minutes from now", "Call back twenty four hours from now",
                     "Call back forty eight hours from now", "Call back seventy two hours from now",
                     "Follow up twenty one days from now", "Follow up ninety nine days from now",
                     "Renew twenty five years from now", "Call back a hundred and twenty minutes from now",
                     "Call mom half a day from now"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
        // "forty five" is read whole, as round 38's counts are.
        let whole = p.parse("Check the oven forty five minutes from now")
        XCTAssertEqual(whole.dueDate, now.addingTimeInterval(45 * 60))
        XCTAssertEqual(whole.title, "Check the oven")
    }

    /// After a "!" word the words are the reminder's, never a due time of their own.
    func testAfterABangWord() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for line in ["Call mom !forty five minutes from now", "Call mom !half an hour from now", "Call mom !two hours from now"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertFalse(r.hasDueTime, line)
        }
    }

    func testTheListNamesEveryWord() {
        XCTAssertEqual(QuickAddParser.spanCountOwners, ["in", "every", "of"])
        XCTAssertEqual(QuickAddParser.spanJoins, ["and", "or"])
    }
}
