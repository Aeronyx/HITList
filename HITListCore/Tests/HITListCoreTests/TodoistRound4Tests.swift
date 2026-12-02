import XCTest
@testable import HITListCore

/// Brief 187, the last touches after the reviewers' third looks: the second-device warning's thresholds and the plain
/// line's clause (data review T1), only a bare hour takes the date's half of the day, and a part of the day with an hour.
final class TodoistRound4Tests: XCTestCase {
    typealias A = TodoistAccount

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!

    func reading(_ words: String, _ date: String) throws -> TodoistDueReading {
        let reader = TodoistDateReader(now: Self.now, calendar: Self.calendar)
        return try XCTUnwrap(TodoistDue.read(.init(date: date, string: words, lang: "en", isRecurring: true), reader: reader), words)
    }

    /// `count` tasks in Work, `open` of them already here by title and Group; `record`: this device imported before.
    func plan(count: Int, open: Int, record: Bool = false) -> TodoistPlan {
        var a = A()
        a.projects = [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "work", name: "Work", childOrder: 1)]
        a.items = (1...count).map { n in
            var item = A.Item(id: "t\(n)", projectID: "work", content: "Task \(n)")
            item.childOrder = n
            return item
        }
        let here = (0..<open).map { TodoistExisting.OpenTask(title: "Task \($0 + 1)", groupName: "Work") }
        let brought = record ? TodoistExisting.Brought(taskIDs: ["elsewhere"]) : TodoistExisting.Brought()
        return TodoistAccountMapping.plan(a, existing: TodoistExisting(groupNames: ["Work"], openTasks: here, brought: brought),
                                          now: Self.now, calendar: Self.calendar)
    }

    // MARK: Data review T1: the warning by either threshold, never "more here than would come"

    func testTheWarningShowsAtTenOrAtThreeThatAreHalfTheAccount() {
        XCTAssertNotNil(plan(count: 40, open: 10).secondDeviceWarning, "ten here, thirty to come")
        XCTAssertNotNil(plan(count: 6, open: 3).secondDeviceWarning, "three, half of the account")
        XCTAssertNil(plan(count: 7, open: 3).secondDeviceWarning, "three, less than half")
        XCTAssertNil(plan(count: 3, open: 2).secondDeviceWarning, "two of his own on a first device: the plain line only")
        XCTAssertNil(plan(count: 50, open: 1).secondDeviceWarning)
        XCTAssertNil(plan(count: 40, open: 20, record: true).secondDeviceWarning, "this device imported before")
    }

    func testThePlainLineSaysWhereToConnectWhenThereIsNoRecord() {
        XCTAssertEqual(plan(count: 5, open: 1).skippedByTitleLine,
                       "1 task already here under the same title and Group is skipped. If another of your devices already imported, connect there instead.")
        XCTAssertEqual(plan(count: 5, open: 2, record: true).skippedByTitleLine,
                       "2 tasks already here under the same title and Group are skipped.", "this device imported before: no clause")
    }

    // MARK: API review: only a bare hour takes the date's half of the day

    func testWordsThatSayWhichHalfKeepTheirTimeWhenTheDateIsTwelveHoursOff() throws {
        let rows: [(String, String, Int, Int)] = [
            ("every day at 9am", "2026-12-02T21:00:00", 9, 0),
            ("every day at 9 pm", "2026-12-03T09:00:00", 21, 0),
            ("every day at 19", "2026-12-03T07:00:00", 19, 0),
            ("every day at 07:00", "2026-12-03T19:00:00", 7, 0),
            ("every day at noon", "2026-12-03T00:00:00", 12, 0),
            ("every day at midnight", "2026-12-03T12:00:00", 0, 0),
            ("every day at 7 in the evening", "2026-12-03T07:00:00", 19, 0),
        ]
        for (words, date, hour, minute) in rows {
            let r = try reading(words, date)
            XCTAssertEqual(r.recurrence?.time, .init(hour: hour, minute: minute), "\(words) @ \(date): moved by hand")
            XCTAssertEqual(r.notes, [], words)
        }
        // A bare hour still takes Todoist's half.
        XCTAssertEqual(try reading("every day at 7", "2026-12-03T19:00:00").recurrence?.time, .init(hour: 19, minute: 0))
        XCTAssertEqual(try reading("every day at 12", "2026-12-03T00:00:00").recurrence?.time, .init(hour: 0, minute: 0))
    }

    // MARK: API review: a part of the day with an hour, and "every!" with a part of the day

    func testAPartOfTheDayWithAnHourIsThatHourInItsHalf() throws {
        for words in ["every monday evening at 6", "every monday at 6 in the evening", "every monday at 6 evening"] {
            let r = try reading(words, "2026-12-07T18:00:00")
            XCTAssertEqual(r.recurrence?.time, .init(hour: 18, minute: 0), words)
            XCTAssertEqual(r.recurrence?.weekdays, [2], words)
            XCTAssertEqual(r.notes, [], words)
        }
        XCTAssertEqual(try reading("every day at 6:30 in the morning", "2026-12-03T06:30:00").recurrence?.time, .init(hour: 6, minute: 30))
        XCTAssertEqual(try reading("every day at 3 in the afternoon", "2026-12-03T15:00:00").recurrence?.time, .init(hour: 15, minute: 0))
        XCTAssertEqual(try reading("every day at 11 at night", "2026-12-03T23:00:00").recurrence?.time, .init(hour: 23, minute: 0))
    }

    func testEveryBangMorningIsReadAgain() throws {
        let r = try reading("every! morning", "2026-12-03T09:00:00")
        XCTAssertEqual(r.recurrence?.frequency, .daily)
        XCTAssertEqual(r.recurrence?.time, .init(hour: 9, minute: 0))
        XCTAssertTrue(r.fromCompletion)
        XCTAssertEqual(r.notes, ["Todoist repeated it from the day it was completed (every! morning)."])
        XCTAssertEqual(try reading("every! evening", "2026-12-02T19:00:00").recurrence?.time, .init(hour: 19, minute: 0))
    }
}
