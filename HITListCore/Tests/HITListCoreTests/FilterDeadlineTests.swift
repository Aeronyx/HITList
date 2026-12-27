import XCTest
@testable import HITListCore

/// Deadlines in the filter language (round 42). A task had one of its own since the import from Todoist, and a filter
/// answered that HITList has none; "no deadline" read as "no date".
/// Clock: Wednesday 2026-10-21 14:30 UTC.
final class FilterDeadlineTests: XCTestCase {
    private func task(_ title: String, due: Date? = nil, deadline: Date? = nil) -> PlainTask {
        PlainTask(title: title, dueDate: due, deadline: deadline)
    }

    private lazy var tasks = [
        task("passed", deadline: Fixed.date(2026, 10, 19)),
        task("today", deadline: DayAnchor.anchor(of: .init(year: 2026, month: 10, day: 21))),
        task("friday, due before it", due: Fixed.date(2026, 10, 21), deadline: DayAnchor.anchor(of: .init(year: 2026, month: 10, day: 23))),
        task("next month", deadline: Fixed.date(2026, 11, 15)),
        task("due today, no deadline", due: Fixed.date(2026, 10, 21)),
        task("neither"),
    ]

    private func titles(_ query: String, file: StaticString = #filePath, line: UInt = #line) -> Set<String> {
        do {
            return Set(try FilterQuery(query, calendar: Fixed.calendar, now: Fixed.now).apply(to: tasks, now: Fixed.now, calendar: Fixed.calendar).map(\.filterTitle))
        } catch {
            XCTFail("\(query): \(error)", file: file, line: line)
            return []
        }
    }

    func testADeadlineIsAskedForByItsDay() {
        XCTAssertEqual(titles("deadline: today"), ["today"])
        XCTAssertEqual(titles("deadline: friday"), ["friday, due before it"])
        XCTAssertEqual(titles("deadline: this week"), ["passed", "today", "friday, due before it"])
        XCTAssertEqual(titles("deadline: nov 15"), ["next month"])
        XCTAssertEqual(titles("deadline: november"), ["next month"])
        XCTAssertEqual(titles("Deadline Before: today"), ["passed"])
        XCTAssertEqual(titles("deadline before: +7 days"), ["passed", "today", "friday, due before it"])
        XCTAssertEqual(titles("deadline after: today"), ["friday, due before it", "next month"])
        XCTAssertEqual(titles("deadline: today..friday"), ["today", "friday, due before it"])
    }

    /// A deadline is no due date, and a due date no deadline.
    func testTheTwoAreApart() {
        XCTAssertEqual(titles("today"), ["friday, due before it", "due today, no deadline"])
        XCTAssertEqual(titles("overdue"), [])
        XCTAssertEqual(titles("no date"), ["passed", "today", "next month", "neither"])
        XCTAssertEqual(titles("no deadline"), ["due today, no deadline", "neither"], "it read as \"no date\"")
        XCTAssertEqual(titles("has deadline & no date"), ["passed", "today", "next month"])
        XCTAssertEqual(titles("!no deadline"), titles("has deadline"))
        XCTAssertEqual(titles("today | deadline before: tomorrow"), ["passed", "today", "friday, due before it", "due today, no deadline"])
    }

    /// The same day wherever it is asked: a deadline is stored as its day's anchor.
    func testItIsTheSameDayInEveryZone() throws {
        for zone in ["Pacific/Honolulu", "America/New_York", "Asia/Tokyo", "Pacific/Auckland"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12)))
            let eve = task("eve", deadline: DayAnchor.anchor(of: .init(year: 2026, month: 12, day: 24)))
            XCTAssertTrue(try FilterQuery("deadline: today", calendar: calendar, now: noon).matches(eve, now: noon, calendar: calendar), zone)
            XCTAssertFalse(try FilterQuery("deadline before: today | deadline after: today", calendar: calendar, now: noon).matches(eve, now: noon, calendar: calendar), zone)
        }
    }

    func testItIsSaidInWords() throws {
        func words(_ query: String) throws -> String { try FilterQuery(query).summary }
        XCTAssertEqual(try words("deadline: today"), "With a deadline today")
        XCTAssertEqual(try words("deadline before: friday | deadline: friday"), "With a deadline before friday or on friday")
        XCTAssertEqual(try words("p1 & no deadline"), "Priority 1, no deadline")
        XCTAssertEqual(try words("has deadline"), "With a deadline")
        XCTAssertEqual(try words("!deadline after: next week"), "Not with a deadline after next week")
    }

    func testWhatIsWrongIsSaid() {
        XCTAssertEqual(FilterQuery.validate("deadline")?.message, "Expected ':' after 'deadline'")
        XCTAssertEqual(FilterQuery.validate("deadline: soonish")?.message.hasPrefix("Can't understand the date"), true)
        XCTAssertEqual(FilterQuery.validate("no deadlin")?.message, "Unknown keyword 'no deadlin'. Did you mean 'no deadline'?")
        XCTAssertEqual(FilterQuery.validate("deadlne: today")?.message, "Unknown keyword 'deadlne'. Did you mean 'deadline'?")
    }

    /// Typed in Browse's field it is a question; the word alone, or among others, is a word.
    func testTheSearchFieldKnowsItForAFilter() {
        XCTAssertEqual(SearchIntent("deadline before: friday"), .query("deadline before: friday"))
        XCTAssertEqual(SearchIntent("no deadline"), .query("no deadline"))
        XCTAssertEqual(SearchIntent("deadline"), .text("deadline"))
        XCTAssertEqual(SearchIntent("grant deadline"), .text("grant deadline"))
    }

    func testTheEditorOffersIt() {
        func offered(_ text: String) -> [String] {
            AutocompleteEngine.filterSuggestions(text: text, cursor: text.count, projects: [], labels: [], limit: 30).map(\.replacement)
        }
        XCTAssertTrue(offered("dead").contains("deadline: "), "\(offered("dead"))")
        XCTAssertTrue(offered("no d").contains("no deadline "), "\(offered("no d"))")
        XCTAssertTrue(offered("deadline before: to").contains("today "), "\(offered("deadline before: to"))")
    }
}
