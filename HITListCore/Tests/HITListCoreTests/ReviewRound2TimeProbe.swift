import XCTest
@testable import HITListCore

/// Reviewer's failing tests (round 38, brief 187, API review, second look) for round 2's "a repeat's time is its words'
/// time". Todoist's `date` is how Todoist itself read the words for this occurrence (due-dates.md: "For recurring dates,
/// the date of the current iteration"); quick add's guess at a bare hour ("at 4": 16:00 here) is not Todoist's.
final class ReviewRound2TimeProbe: XCTestCase {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!

    func reading(_ words: String, _ date: String) throws -> TodoistDueReading {
        let reader = TodoistDateReader(now: Self.now, calendar: Self.calendar)
        return try XCTUnwrap(TodoistDue.read(.init(date: date, string: words, lang: "en", isRecurring: true), reader: reader))
    }

    /// A bare hour (no am/pm, no 24-hour form) that Todoist put in the other half of the day than quick add would:
    /// the repeat must stay at Todoist's hour. Only a clock that differs otherwise is an occurrence moved by hand.
    func testABareHourFollowsTodoistsOwnReadingOfIt() throws {
        let rows: [(String, String, Int, Int)] = [
            ("every day at 4", "2026-12-03T04:00:00", 4, 0),
            ("every day at 7", "2026-12-03T19:00:00", 19, 0),
            ("every mon at 6", "2026-12-07T06:00:00", 6, 0),
            ("every day at 1", "2026-12-03T01:00:00", 1, 0),
            ("every day at 5:30", "2026-12-03T05:30:00", 5, 30),
            ("every day at 11", "2026-12-03T23:00:00", 23, 0),
        ]
        for (words, date, hour, minute) in rows {
            let r = try reading(words, date)
            XCTAssertEqual(r.recurrence?.time, RecurrenceRule.TimeOfDay(hour: hour, minute: minute), "\(words) @ \(date)")
        }
    }

    /// The moved occurrence of round 1's finding still keeps the words' time (this passes today; it must go on passing).
    func testAnOccurrenceMovedByHandStillKeepsTheWordsTime() throws {
        XCTAssertEqual(try reading("every day at 9am", "2026-12-02T14:00:00").recurrence?.time, .init(hour: 9, minute: 0))
        XCTAssertEqual(try reading("every day at 9", "2026-12-02T14:00:00").recurrence?.time, .init(hour: 9, minute: 0))
    }

    /// help (introduction to due dates): "in the morning: At 9 AM", "in the afternoon: At noon", "in the evening: At 7
    /// PM", "tom night: Tomorrow at 10 PM". "every morning" has a time; its notes must not say Todoist gave only this
    /// occurrence one.
    func testEveryMorningAndEveningHaveTheirTimeAndNoFalseNote() throws {
        for (words, date) in [("every morning", "2026-12-03T09:00:00"), ("every evening", "2026-12-02T19:00:00")] {
            let r = try reading(words, date)
            XCTAssertFalse(r.notes.joined().contains("only this occurrence"), "\(words): \(r.notes)")
            XCTAssertFalse(r.timeDiffers, words)
        }
    }
}
