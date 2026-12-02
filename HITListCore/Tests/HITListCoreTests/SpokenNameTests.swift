import XCTest
@testable import HITListCore

/// What a name is (brief 195, item 5): an ordinal or a number word is a date, a priority, a span or a time only where it
/// cannot be part of a name or a count. Each of these stays as it is: no date, no time, no priority, no repeat, every
/// word in the title, at four times of day near a year's end, typed and said to the ring.
final class SpokenNameTests: XCTestCase {
    static let moments = [(7, 0), (13, 0), (18, 30), (23, 50)].map { Fixed.date(2026, 12, 31, $0.0, $0.1) }
        + [Fixed.date(2027, 2, 28, 13, 0)]

    /// The brief's list, and its neighbours. "May the fourth party" is no date: "May the 4th party" is not read either
    /// (a day is read after a month's name, never after "the"); "May fourth party" is May 4, as "May 4th party" is.
    static let names = [
        "First Republic statement", "Third Street parking", "Fifth Avenue errand", "the third man", "Twentieth Century Fox box set",
        "second opinion appointment", "first aid kit", "p one hundred test", "the first of many", "one on one with Sam",
        "May the fourth party", "the second coming", "Watch the third man", "Buy first aid kit", "Call April first thing",
        "Ask June first about the car", "Tell August second thoughts", "Plan the first June meeting", "Book the second May trip",
        "we march first to the park", "Sam may second the motion", "Call Jan first thing", "Walk December Third Street",
        "Fix the p one bug", "Buy the P one bug spray", "Two weeks notice letter", "Pack for two weeks", "From now on floss",
        "Two hours from Boston", "Four people for dinner", "One twenty page report", "Four fifty cent stamps",
        "Three fifty for parking", "Five o'clock shadow trim", "Four o'clock flowers",
        "Twenty-first birthday party", "Thirtieth birthday plans", "Second floor bathroom", "First things first",
        "Mow the lawn first", "Sell the second car", "Come in first place", "Check every second",
    ]

    func testNamesStay() {
        for now in Self.moments {
            let p = QuickAddParser(now: now, calendar: Fixed.calendar, knownProjects: ["Work"], knownLabels: ["errand"])
            for line in Self.names {
                for text in [line, SpokenTask.text(from: "Task, \(line).") ?? ""] {
                    let r = p.parse(text)
                    XCTAssertEqual(r.title, text, text)
                    XCTAssertNil(r.dueDate, text)
                    XCTAssertNil(r.recurrence, text)
                    XCTAssertEqual(r.priority, .p4, text)
                    XCTAssertTrue(r.tokens.isEmpty, text)
                }
            }
        }
    }

    /// Where the rule misses a real date, a priority or a time, it misses it (a wrong date is worse than one missed):
    /// listed in the brief's report.
    func testTheMisses() {
        let p = QuickAddParser(now: Fixed.date(2026, 12, 1, 9, 0), calendar: Fixed.calendar)
        for (line, kept) in [("the twentieth, call mom", "the twentieth,"), ("Call mom on the fifth", "on the fifth"),
                             ("Call mom the twentieth of December", "the twentieth of December"),
                             ("Call mom December the twentieth", "December the twentieth"), ("Ask June first", "June first"),
                             ("Dentist June first", "June first"), ("Nine o'clock standup", "Nine o'clock"),
                             ("Four thirty call the bank", "Four thirty"), ("Four-thirty tomorrow call the bank", "Four-thirty"),
                             ("P one call mom", "P one")] {
            let r = p.parse(line)
            XCTAssertTrue(r.title.contains(kept), line)
            XCTAssertFalse(r.hasDueTime, line)
            XCTAssertEqual(r.priority, .p4, line)
            XCTAssertFalse(r.tokens.contains { $0.text.contains(kept) || kept.contains($0.text) }, line)
        }
    }
}
