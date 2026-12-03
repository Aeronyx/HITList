import XCTest
@testable import HITListCore

/// Minutes that open a sentence before a bare mark, a dash or the end of the text are no time, with or without a day
/// elsewhere (brief 195, review round 2, part 5): of the review's lines of that kind with a day elsewhere, more than
/// half were prices, flight and room numbers, addresses and dates said as numbers ("Four fifty, stamps tomorrow" was
/// 16:50). The day still reads; the minutes stay words. Before a day or a phrase they are a time, as before.
final class SpokenOpeningMarkTests: XCTestCase {
    static let moments: [Date] = [Fixed.date(2026, 10, 21, 7, 0), Fixed.date(2026, 10, 21, 18, 30)]

    func testAMarkAfterOpeningMinutesIsNoTime() {
        for now in Self.moments {
            let p = QuickAddParser(now: now, calendar: Fixed.calendar)
            for line in ["Three fifty, parking", "One fifty, gas", "Twelve fifty, rent", "Nine eleven, never forget",
                         "Ten ten, birthday", "Ten fifteen, call Sam", "Twelve thirty - lunch with the team", "Seven fifteen",
                         "Lunch. Four thirty, call the bank", "Four fifty, stamps tomorrow", "Seven forty seven, flight tomorrow",
                         "Two twenty two, room number, tomorrow", "Four twenty, Main Street, Friday", "Nine eleven, memorial on Friday",
                         "Ten fifteen, call Sam tomorrow", "Twelve thirty - lunch with the team on Friday", "Seven fifteen, stretch every day"] {
                let r = p.parse(line)
                XCTAssertFalse(r.hasDueTime, line)
                XCTAssertFalse(r.tokens.contains { $0.kind == .time }, line)
            }
            // The day still reads: "Ten fifteen, call Sam tomorrow" is tomorrow, with "Ten fifteen" in the title.
            let sam = p.parse("Ten fifteen, call Sam tomorrow")
            XCTAssertEqual(sam.title, "Ten fifteen, call Sam")
            XCTAssertNotNil(sam.dueDate)
            // Before a day or a phrase, a time.
            for (said, typed) in [("Five thirty tomorrow pick up the kids", "At 5:30 tomorrow pick up the kids"),
                                  ("Seven forty five p1 standup", "At 7:45 p1 standup")] {
                SpokenHourTests().assertSameReading(p.parse(said), p.parse(typed), said: said, typed: typed, now: now)
            }
        }
    }
}
