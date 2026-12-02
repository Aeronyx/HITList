import XCTest
@testable import HITListCore

/// Brief 187, round 3: the supervisor's rulings on the second looks that live in core and that the reviewers' own probes
/// (`ReviewRound2TimeProbe`, `ReviewIncrementalMergeProbe`, `TodoistReview187Round2Tests`) do not already hold.
final class TodoistRound3Tests: XCTestCase {
    typealias A = TodoistAccount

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

    // MARK: Ruling 1: a bare hour takes Todoist's half of the day

    func testABareHourInAFixedZoneTakesTheDatesHalfThere() throws {
        // "every day at 7" in Madrid, read by Todoist as 19:00 there (18:00Z in December): 13:00 in New York.
        let due = A.Due(date: "2026-12-03T18:00:00.000000Z", timezone: "Europe/Madrid", string: "every day at 7", lang: "en", isRecurring: true)
        let r = try XCTUnwrap(TodoistDue.read(due, reader: TodoistDateReader(now: Self.now, calendar: Self.calendar)))
        XCTAssertEqual(r.recurrence?.time, .init(hour: 13, minute: 0))
        XCTAssertEqual(r.notes, ["Todoist repeated it at 19:00 Europe/Madrid time."])
    }

    func testAClockMovedByOtherThanTwelveHoursIsStillAMoveByHand() throws {
        let moved = try reading("every day at 7", "2026-12-03T20:00:00")
        XCTAssertEqual(moved.recurrence?.time, .init(hour: 7, minute: 0), "20:00 is not 7 on a twelve-hour face: moved by hand")
        let minutes = try reading("every day at 7", "2026-12-03T19:30:00")
        XCTAssertEqual(minutes.recurrence?.time, .init(hour: 7, minute: 0), "another minute: moved by hand")
    }

    // MARK: Ruling 2: the parts of the day at Todoist's documented hours

    func testThePartsOfTheDayRepeatAtTheirHoursWithNoNote() throws {
        for (words, date, hour) in [("every morning", "2026-12-03T09:00:00", 9), ("every afternoon", "2026-12-02T12:00:00", 12),
                                    ("every evening", "2026-12-02T19:00:00", 19), ("every night", "2026-12-02T22:00:00", 22),
                                    ("every monday evening", "2026-12-07T19:00:00", 19)] {
            let r = try reading(words, date)
            XCTAssertEqual(r.recurrence?.time, .init(hour: hour, minute: 0), words)
            XCTAssertEqual(r.notes, [], words)
            XCTAssertFalse(r.timeDiffers, words)
        }
        XCTAssertEqual(try reading("every monday evening", "2026-12-07T19:00:00").recurrence?.weekdays, [2])
        // A moved occurrence keeps the part of the day's own hour.
        XCTAssertEqual(try reading("every morning", "2026-12-03T11:00:00").recurrence?.time, .init(hour: 9, minute: 0))
    }

    // MARK: Ruling 5: Valentine's Day with its apostrophe

    func testValentinesDayWithItsApostropheIsRead() throws {
        for words in ["every Valentine's Day", "every valentine’s day", "every valentines day"] {
            XCTAssertEqual(try reading(words, "2027-02-14").recurrence?.place, .date(month: 2, day: 14), words)
        }
    }

    // MARK: Ruling 3: what Todoist takes with a thing stays out, and is counted

    func testTasksTakenWithTheirParentOrSectionAreCountedAndSaid() throws {
        let account = try A.read(sync: Data(#"""
        {"projects":[{"id":"inbox","name":"Inbox","inbox_project":true},{"id":"w","name":"Work","child_order":1}],
         "sections":[{"id":"gone","name":"Old","project_id":"w","is_deleted":true}],
         "items":[{"id":"p","project_id":"w","content":"Done parent","checked":true},
                  {"id":"c","project_id":"w","parent_id":"p","content":"Its child"},
                  {"id":"g","project_id":"w","parent_id":"c","content":"Its grandchild"},
                  {"id":"s","project_id":"w","section_id":"gone","content":"In the deleted section"},
                  {"id":"k","project_id":"w","content":"Kept"}]}
        """#.utf8))
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(plan.tasks.map(\.title), ["Kept"])
        XCTAssertEqual(plan.account?.goneWithParentOrSection, 3)
        XCTAssertTrue(plan.accountNotes.contains("3 tasks whose parent task was completed or deleted, or whose section was deleted, in Todoist stay there with them."), "\(plan.accountNotes)")
        XCTAssertTrue(plan.leftBehindText.contains("Tasks whose parent or section went in Todoist, left there: 3"))
    }

    // MARK: Ruling 4: removals answered with an id alone

    func testARemovalWithItsIdAloneIsNotUnreadAndTakesItsSection() throws {
        var account = try A.read(sync: Data(#"""
        {"sync_token":"a","projects":[{"id":"inbox","name":"Inbox","inbox_project":true},{"id":"w","name":"Work","child_order":1}],
         "sections":[{"id":"sec","name":"Meetings","project_id":"w"}],
         "items":[{"id":"x","project_id":"w","section_id":"sec","content":"In the section"},
                  {"id":"y","project_id":"w","content":"Plain"}]}
        """#.utf8))
        let newer = try A.read(sync: Data(#"{"sync_token":"b","full_sync":false,"sections":[{"id":"sec","is_deleted":true}],"items":[{"id":"y","checked":true}]}"#.utf8),
                               incremental: true)
        XCTAssertEqual(newer.unread, [:], "a removal is not something that could not be read")
        XCTAssertEqual(newer.removedSectionIDs, ["sec"])
        XCTAssertEqual(newer.removedItemIDs, ["y"])
        account.merge(newer: newer)
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(plan.tasks.map(\.title), [])
        XCTAssertEqual(plan.account?.unreadLines, [])
    }

    // MARK: Ruling 5: Today's own order is named

    func testTodaysOwnOrderIsNamedAmongWhatDoesNotComeAcross() throws {
        let account = try A.read(sync: Data(#"""
        {"projects":[{"id":"inbox","name":"Inbox","inbox_project":true}],
         "items":[{"id":"a","project_id":"inbox","content":"Ordered in Today","day_order":2},
                  {"id":"b","project_id":"inbox","content":"Not","day_order":-1}]}
        """#.utf8))
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(plan.account?.dayOrdered, 1)
        XCTAssertTrue(plan.accountNotes.contains("Todoist’s own order for Today does not come across."))
        XCTAssertTrue(plan.leftBehindText.contains("Todoist’s order for Today, not carried: 1 tasks"))
    }
}
