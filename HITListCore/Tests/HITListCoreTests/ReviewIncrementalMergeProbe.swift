import XCTest
@testable import HITListCore

/// Reviewer's probe (round 38, brief 187, API review, second look): the incremental read after the full one, merged by
/// id (`TodoistAccount.merge(newer:)`), against what the documentation says changes cascade to:
///   sync/sections.md: "Delete a section and all its child tasks."; "Archive a section and all its child tasks."
///   sync/tasks.md: "Delete a task and all its sub-tasks."; item_complete "Completes a task and its sub-tasks and moves
///   them to the archive."
///   sync/projects.md: "Delete an existing project and all its descendants."; "Archive a project and its descendants."
///   sync/overview.md: `full_sync` "Whether the response contains all data (a full synchronization) or just the
///   incremental updates since the last sync."
/// The documentation does not say whether an incremental answer lists each cascaded child itself; each test below gives
/// only the object the person acted on, which is what a lean answer would carry.
final class ReviewIncrementalMergeProbe: XCTestCase {
    typealias A = TodoistAccount
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!

    static let full = #"""
    {"sync_token":"first","full_sync":true,
     "projects":[{"id":"inbox","name":"Inbox","inbox_project":true,"child_order":0},
                 {"id":"work","name":"Work","child_order":1,"order_key":"a1"},
                 {"id":"home","name":"Home","child_order":2,"order_key":"a2"}],
     "sections":[{"id":"sec","name":"Meetings","project_id":"work","section_order":1,"order_key":"a1","is_archived":false,"is_deleted":false}],
     "items":[{"id":"parent","project_id":"work","content":"Parent","priority":1,"labels":[],"checked":false,"is_deleted":false,"child_order":1,"order_key":"a1"},
              {"id":"child","project_id":"work","parent_id":"parent","content":"Child with a date","priority":1,"labels":[],"checked":false,"is_deleted":false,"child_order":1,"order_key":"a1","due":{"date":"2026-12-05","timezone":null,"string":"Dec 5","lang":"en","is_recurring":false}},
              {"id":"insec","project_id":"work","section_id":"sec","content":"In the section","priority":1,"labels":[],"checked":false,"is_deleted":false,"child_order":1,"order_key":"a1"},
              {"id":"home1","project_id":"home","content":"At home","priority":1,"labels":[],"checked":false,"is_deleted":false,"child_order":1,"order_key":"a1"},
              {"id":"plain","project_id":"inbox","content":"Plain","priority":1,"labels":[],"checked":false,"is_deleted":false,"child_order":1,"order_key":"a1"}]}
    """#

    func titles(after newer: String) throws -> [String] {
        var account = try A.read(sync: Data(Self.full.utf8))
        account.merge(newer: try A.read(sync: Data(newer.utf8), incremental: true))
        return TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Self.now, calendar: Self.calendar).tasks.map(\.title).sorted()
    }

    /// "Delete a section and all its child tasks."
    func testASectionDeletedBetweenTheReadsTakesItsTasks() throws {
        let titles = try titles(after: #"{"sync_token":"second","full_sync":false,"sections":[{"id":"sec","name":"Meetings","project_id":"work","is_archived":false,"is_deleted":true}]}"#)
        XCTAssertFalse(titles.contains("In the section"), "\(titles)")
    }

    /// "Delete a task and all its sub-tasks."
    func testATaskDeletedBetweenTheReadsTakesItsSubTasks() throws {
        let titles = try titles(after: #"{"sync_token":"second","full_sync":false,"items":[{"id":"parent","project_id":"work","content":"Parent","is_deleted":true}]}"#)
        XCTAssertFalse(titles.contains("Child with a date"), "\(titles)")
    }

    /// item_complete: "Completes a task and its sub-tasks and moves them to the archive."
    func testATaskCompletedBetweenTheReadsTakesItsSubTasks() throws {
        let titles = try titles(after: #"{"sync_token":"second","full_sync":false,"items":[{"id":"parent","project_id":"work","content":"Parent","checked":true}]}"#)
        XCTAssertFalse(titles.contains("Child with a date"), "\(titles)")
    }

    /// A deleted object answered with its id and the flag alone (the documentation does not promise the whole object).
    func testADeletionAnsweredWithItsIdAloneStillTakesTheTask() throws {
        let titles = try titles(after: #"{"sync_token":"second","full_sync":false,"items":[{"id":"plain","is_deleted":true}]}"#)
        XCTAssertFalse(titles.contains("Plain"), "\(titles)")
    }

    /// overview.md: `full_sync` says whether "the response contains all data". A second answer that is a full one
    /// replaces the first: what it leaves out is gone from Todoist.
    func testASecondAnswerThatIsAFullSyncReplacesTheFirst() throws {
        let titles = try titles(after: #"""
        {"sync_token":"second","full_sync":true,
         "projects":[{"id":"inbox","name":"Inbox","inbox_project":true},{"id":"work","name":"Work"},{"id":"home","name":"Home"}],
         "items":[{"id":"home1","project_id":"home","content":"At home","priority":1,"labels":[],"checked":false,"is_deleted":false}]}
        """#)
        XCTAssertEqual(titles, ["At home"])
    }

    /// Archived and deleted projects between the reads: their tasks stay out (these pass: the planner already skips them).
    func testAProjectArchivedOrDeletedBetweenTheReadsTakesItsTasks() throws {
        let archived = try titles(after: #"{"sync_token":"second","full_sync":false,"projects":[{"id":"home","name":"Home","is_archived":true}]}"#)
        XCTAssertFalse(archived.contains("At home"))
        let deleted = try titles(after: #"{"sync_token":"second","full_sync":false,"projects":[{"id":"home","name":"Home","is_deleted":true}]}"#)
        XCTAssertFalse(deleted.contains("At home"))
    }

    /// Moved to another project and re-parented between the reads (these pass: the newer object replaces the older).
    func testMovedAndReparentedBetweenTheReads() throws {
        var account = try A.read(sync: Data(Self.full.utf8))
        account.merge(newer: try A.read(sync: Data(#"""
        {"sync_token":"second","full_sync":false,
         "items":[{"id":"home1","project_id":"work","content":"At home","priority":1,"labels":[],"checked":false,"is_deleted":false},
                  {"id":"plain","project_id":"work","parent_id":"parent","content":"Plain","priority":1,"labels":[],"checked":false,"is_deleted":false}]}
        """#.utf8), incremental: true))
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(plan.tasks.first { $0.title == "At home" }?.groupName, "Work")
        XCTAssertTrue(plan.tasks.first { $0.title == "Parent" }?.checklist.contains("Plain") == true)
    }
}
