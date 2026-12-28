import XCTest
@testable import HITListCore

/// Round 42, from the second trial of Claude's tools: days without a year, days something was created on, and names that change.
/// Clock: Sunday 2026-12-27, 14:30 UTC.
final class FilterNamesAndYearsTests: XCTestCase {
    private let now = Fixed.date(2026, 12, 27, 14, 30)

    private func found(_ query: String, created: [Date], file: StaticString = #filePath, line: UInt = #line) -> [Int] {
        let tasks = created.enumerated().map { PlainTask(title: "\($0.offset)", createdDate: $0.element) }
        do {
            return try FilterQuery(query, calendar: Fixed.calendar, now: now).apply(to: tasks, now: now, calendar: Fixed.calendar).compactMap { Int($0.filterTitle) }.sorted()
        } catch {
            XCTFail("\(query): \(error)", file: file, line: line)
            return []
        }
    }

    /// Nothing is created on a day to come.
    func testADayOfCreationLooksBack() {
        let days = [Fixed.date(2026, 10, 31, 9), Fixed.date(2026, 11, 1, 9), Fixed.date(2026, 11, 30, 9), Fixed.date(2026, 12, 1, 9),
                    Fixed.date(2026, 12, 21, 9), Fixed.date(2026, 12, 27, 9)]
        XCTAssertEqual(found("created: november", created: days), [1, 2])
        XCTAssertEqual(found("created after: oct 31 & created before: dec 1", created: days), [1, 2])
        XCTAssertEqual(found("created: oct 31", created: days), [0])
        XCTAssertEqual(found("created: 10/31", created: days), [0])
        XCTAssertEqual(found("created: nov 1..nov 30", created: days), [1, 2])
        XCTAssertEqual(found("created: monday", created: days), [4], "the one gone by")
        XCTAssertEqual(found("created after: monday", created: days), [5])
        XCTAssertEqual(found("created: dec 27", created: days), [5], "today is not to come")
        XCTAssertEqual(found("created: december", created: days), [3, 4, 5])
        // With its year, or counted from today, it is what it says.
        XCTAssertEqual(found("created after: 2027-01-01", created: days), [])
        XCTAssertEqual(found("created before: nov 1 2026", created: days), [0])
        XCTAssertEqual(found("created after: -7 days", created: days), [4, 5])
    }

    func testADueDayWithoutItsYearIsTheNextAndCanBeTold() throws {
        func days(_ query: String) throws -> [String] {
            try FilterQuery(query, calendar: Fixed.calendar, now: now).daysWithoutAYear(now: now, calendar: Fixed.calendar).map { day in
                let parts = Fixed.calendar.dateComponents([.year, .month, .day], from: day.day)
                return "\(day.words) = \(parts.year!)-\(parts.month!)-\(parts.day!)"
            }
        }
        XCTAssertEqual(try days("overdue & due before: oct 27"), ["oct 27 = 2027-10-27"])
        XCTAssertEqual(try days("due after: dec 24 & (due before: jan 2 | #Work)"), ["dec 24 = 2027-12-24", "jan 2 = 2027-1-2"])
        XCTAssertEqual(try days("!deadline before: 1/20"), ["1/20 = 2027-1-20"])
        XCTAssertEqual(try days("october | oct 3..oct 5"), ["october = 2027-10-1", "oct 3 = 2027-10-3", "oct 5 = 2027-10-5"].map { $0.replacing("october", with: "October") })
        for query in ["today | overdue", "due before: oct 27 2026", "due before: 2026-10-27", "next monday", "7 days", "created: november", "due before: +4 hours", "saturday"] {
            XCTAssertEqual(try days(query), [], query)
        }
    }

    func testANameThatChangesChangesInTheQuery() {
        func renamed(_ query: String, _ what: FilterQuery.Named = .group, _ old: String = "Work", _ new: String = "Job") -> String {
            FilterQuery.renaming(what, old, to: new, in: query)
        }
        XCTAssertEqual(renamed("#Work & today"), "#Job & today")
        XCTAssertEqual(renamed("(#work | ##WORK) & !#\"Work\""), "(#Job | ##Job) & !#\"Work\"".replacing("#\"Work\"", with: "#Job"))
        XCTAssertEqual(renamed("#Workshop | #Work* | #Homework | @Work | \"Work\" | search: Work"), "#Workshop | #Work* | #Homework | @Work | \"Work\" | search: Work")
        XCTAssertEqual(renamed("today & #Work", .group, "Work", "Day job"), "today & #\"Day job\"")
        XCTAssertEqual(renamed("#\"Home Repairs\"  |  #Shopping\\ list", .group, "home repairs", "House"), "#House  |  #Shopping\\ list")
        XCTAssertEqual(renamed("#Shopping\\ list & p1", .group, "Shopping list", "Buy"), "#Buy & p1")
        XCTAssertEqual(renamed("@waiting | %Waiting | #waiting", .label, "waiting", "blocked"), "@blocked | %blocked | #waiting")
        XCTAssertEqual(renamed("#Work", .group, "Work", "The \"Big\" \\ one"), "#\"The \\\"Big\\\" \\\\ one\"")
        XCTAssertEqual(renamed("#Inbox & today", .group, "Inbox", "Box"), "#Inbox & today", "the Inbox is no Group")
        XCTAssertEqual(renamed("#Work & (", .group), "#Job & (", "its names can be read all the same")
        XCTAssertEqual(renamed("#Work & \"", .group), "#Work & \"", "and this not at all")
    }

    /// What was written finds the Group of the new name, whatever is in it.
    func testTheNewNameIsReadBack() throws {
        for name in ["Job", "Day job", "R&D", "50% (half)", "The \"Big\" one", "Back\\slash", "🏡 Home", "a|b", "Ünïcode-1", "x!"] {
            let query = try FilterQuery(FilterQuery.renaming(.group, "Work", to: name, in: "#Work & !today"))
            XCTAssertTrue(query.matches(PlainTask(title: "t", projectName: name)), name)
            XCTAssertFalse(query.matches(PlainTask(title: "t", projectName: "Work")), name)
        }
    }
}
