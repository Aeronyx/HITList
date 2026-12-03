import XCTest
@testable import HITListCore

/// Brief 195, review round 2, findings 3 and 4. Digits and times before a span's count do not join it: only an unmarked
/// number word does ("Dentist at 4pm two weeks from now" is in two weeks at 4 PM, as "at 4pm in 2 weeks" is). And no
/// span after "of": "a quarter of an hour from now" is no hour from now.
final class SpokenSpanRound2Tests: XCTestCase {
    func parser(_ now: Date) -> QuickAddParser { QuickAddParser(now: now, calendar: Fixed.calendar) }

    func testDigitsAndTimesBeforeTheCountDoNotJoinIt() {
        for now in [Fixed.date(2026, 10, 21, 7, 0), Fixed.date(2026, 10, 21, 18, 30)] {
            let p = parser(now)
            for (said, typed) in [("Dentist at 4pm two weeks from now", "Dentist at 4pm in 2 weeks"),
                                  ("Meeting at 10:30 two weeks from now", "Meeting at 10:30 in 2 weeks"),
                                  ("Call at 9am a week from today", "Call at 9am in a week"),
                                  ("Room 4 an hour from now", "Room 4 in an hour"),
                                  ("Fix the leak p1 two weeks from now", "Fix the leak p1 in 2 weeks")] {
                SpokenHourTests().assertSameReading(p.parse(said), p.parse(typed),
                                                    title: p.parse(typed).title, said: said, typed: typed, now: now)
            }
            // A number word still does, and a mark after it ends that number.
            XCTAssertNil(p.parse("Check the oven twenty five minutes from now").dueDate)
            XCTAssertNotNil(p.parse("Fix the leak p one, two weeks from now").dueDate)
        }
    }

    func testNoSpanAfterOf() {
        let p = parser(Fixed.date(2026, 10, 21, 9, 0))
        for line in ["Call back a quarter of an hour from now", "Call back three quarters of an hour from now",
                     "Call back the rest of a day from now"] {
            let r = p.parse(line)
            XCTAssertNil(r.dueDate, line)
            XCTAssertEqual(r.title, line, line)
        }
        XCTAssertEqual(QuickAddParser.spanCountOwners, ["in", "every", "of"])
    }
}
