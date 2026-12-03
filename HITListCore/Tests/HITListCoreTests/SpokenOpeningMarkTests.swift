import XCTest
@testable import HITListCore

/// A mark after minutes that open a sentence makes them a time only where a day or a repeat stands elsewhere in the text
/// (brief 195, review round 1, finding 6), as o'clock already asks: "Three fifty, parking" is a price and "Nine eleven,
/// never forget" a date, not 15:50 and 09:11. So for a dash and for the end of the text.
final class SpokenOpeningMarkTests: XCTestCase {
    static let moments: [Date] = [Fixed.date(2026, 10, 21, 7, 0), Fixed.date(2026, 10, 21, 18, 30)]

    func testAMarkNeedsADayElsewhere() {
        for now in Self.moments {
            let p = QuickAddParser(now: now, calendar: Fixed.calendar)
            for line in ["Three fifty, parking", "One fifty, gas", "Twelve fifty, rent", "Nine eleven, never forget",
                         "Ten ten, birthday", "Ten fifteen, call Sam", "Twelve thirty - lunch with the team", "Seven fifteen",
                         "Lunch. Four thirty, call the bank"] {
                let r = p.parse(line)
                XCTAssertFalse(r.hasDueTime, line)
                XCTAssertEqual(r.title, line, line)
            }
            // With a day elsewhere, as "At 10:15, call Sam tomorrow" is.
            for (said, typed) in [("Ten fifteen, call Sam tomorrow", "At 10:15, call Sam tomorrow"),
                                  ("Twelve thirty - lunch with the team on Friday", "At 12:30 - lunch with the team on Friday"),
                                  ("Seven fifteen, stretch every day", "At 7:15, stretch every day"),
                                  ("Five thirty tomorrow pick up the kids", "At 5:30 tomorrow pick up the kids")] {
                SpokenHourTests().assertSameReading(p.parse(said), p.parse(typed), said: said, typed: typed, now: now)
            }
        }
    }
}
