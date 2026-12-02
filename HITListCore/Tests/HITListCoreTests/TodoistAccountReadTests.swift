import XCTest
@testable import HITListCore

/// Brief 187, rule 3: Todoist's sync answer read leniently. Unknown fields are passed over, a missing optional field is
/// not an error, an entry that will not decode is counted by kind and does not stop the rest, and only an answer that is
/// not Todoist's is refused. The user object's token and e-mail address are never read.
final class TodoistAccountReadTests: XCTestCase {
    static let minimal = #"{"sync_token":"x","full_sync":true,"projects":[{"id":"p1","name":"Inbox","inbox_project":true}],"items":[]}"#

    func testAMinimalAnswerReads() throws {
        let account = try TodoistAccount.read(sync: Data(Self.minimal.utf8))
        XCTAssertEqual(account.projects.map(\.name), ["Inbox"])
        XCTAssertTrue(account.projects[0].isInbox)
        XCTAssertTrue(account.items.isEmpty)
        XCTAssertEqual(account.unread, [:])
    }

    func testUnknownFieldsArePassedOverAndMissingOptionalOnesAreNoError() throws {
        let json = #"""
        {"projects":[{"id":"p1","name":"Work","brand_new_field":{"nested":[1,2]},"color":"blue"}],
         "items":[{"id":"i1","project_id":"p1","content":"Ship it","something_new":true}],
         "a_new_resource":[{"x":1}]}
        """#
        let account = try TodoistAccount.read(sync: Data(json.utf8))
        let item = try XCTUnwrap(account.items.first)
        XCTAssertEqual(item.content, "Ship it")
        XCTAssertEqual(item.priority, 1, "no priority sent: Todoist's 1, p4")
        XCTAssertNil(item.due)
        XCTAssertNil(item.parentID)
        XCTAssertEqual(item.labels, [])
        XCTAssertFalse(item.checked)
        XCTAssertEqual(account.projects.first?.color, "blue")
    }

    func testAnEntryThatWillNotDecodeIsCountedByKindAndTheRestAreRead() throws {
        let json = #"""
        {"projects":[{"id":"p1","name":"Work"},{"name":"no id"}],
         "items":[{"id":"i1","project_id":"p1","content":"Good"},{"id":"i2","project_id":"p1"},"not an object",
                  {"id":"i3","project_id":"p1","content":"Also good"}],
         "reminders":[{"id":"r1","item_id":"i1","type":"relative","minute_offset":30},{"id":"r2"},{"type":"absolute"}],
         "notes":[{"id":"n1","item_id":"i1","content":"A comment"}]}
        """#
        let account = try TodoistAccount.read(sync: Data(json.utf8))
        XCTAssertEqual(account.items.map(\.content), ["Good", "Also good"])
        XCTAssertEqual(account.projects.count, 1)
        XCTAssertEqual(account.reminders.count, 1)
        XCTAssertEqual(account.unread, ["projects": 1, "tasks": 2, "reminders": 2])
        XCTAssertEqual(account.unreadLines, ["1 project could not be read", "2 tasks could not be read",
                                             "2 reminders could not be read"])
        XCTAssertEqual(account.comments.map(\.content), ["A comment"])
    }

    func testAnAnswerThatIsNotTodoistsIsRefused() {
        for body in ["<html>Bad gateway</html>", "[]", #"{"error":"Invalid token"}"#, #"{"projects":[]}"#,
                     #"{"projects":{},"items":[]}"#, ""] {
            XCTAssertThrowsError(try TodoistAccount.read(sync: Data(body.utf8)), body) { error in
                XCTAssertEqual(error as? TodoistAccount.ReadError, .notTodoist, body)
            }
        }
    }

    func testIdsAndNumbersWrittenEitherWayAreRead() throws {
        let json = #"""
        {"projects":[{"id":2203306141,"name":"Old ids","child_order":"3","is_archived":0}],
         "items":[{"id":"i1","project_id":2203306141,"content":"T","priority":"4","checked":0,"labels":["a"]}]}
        """#
        let account = try TodoistAccount.read(sync: Data(json.utf8))
        XCTAssertEqual(account.projects.first?.id, "2203306141")
        XCTAssertEqual(account.projects.first?.childOrder, 3)
        XCTAssertEqual(account.items.first?.projectID, "2203306141")
        XCTAssertEqual(account.items.first?.priority, 4)
    }

    func testEveryDocumentedShapeIsRead() throws {
        let json = #"""
        {"user":{"id":"u1","inbox_project_id":"p0","auto_reminder":30,"tz_info":{"timezone":"Europe/Madrid","hours":1},
                 "token":"0123456789abcdef-SECRET-TOKEN","email":"someone@example.com","full_name":"Someone"},
         "projects":[{"id":"p0","name":"Inbox","inbox_project":true,"child_order":0},
                     {"id":"p1","name":"Work","color":"berry_red","parent_id":null,"child_order":1,"order_key":"a1"},
                     {"id":"p2","name":"Old","is_archived":true}],
         "sections":[{"id":"s1","name":"Meetings","project_id":"p1","section_order":2,"is_archived":false}],
         "items":[{"id":"i1","project_id":"p1","section_id":"s1","parent_id":null,"content":"Plan","description":"Why",
                   "priority":4,"due":{"date":"2026-12-06T13:00:00.000000Z","timezone":"Europe/Madrid","string":"ev day at 2pm",
                   "lang":"en","is_recurring":true},"deadline":{"date":"2026-12-20","lang":"en"},
                   "duration":{"amount":45,"unit":"minute"},"labels":["Focus"],"child_order":2,"order_key":"a2",
                   "responsible_uid":"u2","checked":false,"is_deleted":false}],
         "labels":[{"id":"l1","name":"Focus","color":"teal","item_order":1,"order_key":"a","is_deleted":false,"is_favorite":true}],
         "filters":[{"id":"f1","name":"Today's","query":"today & p1","color":"red","item_order":1,"is_deleted":false}],
         "reminders":[{"id":"r1","item_id":"i1","type":"absolute","due":{"date":"2026-12-05T09:00:00.000000Z","is_recurring":false},
                       "minute_offset":180,"is_urgent":true,"is_deleted":false}],
         "reminders_location":[{"id":"r2","item_id":"i1","type":"location","name":"Office","loc_lat":"1","loc_long":"2",
                                "loc_trigger":"on_enter","radius":100,"is_deleted":false}],
         "notes":[{"id":"n1","item_id":"i1","content":"See file","posted_at":"2026-11-12T10:00:00.000000Z",
                   "file_attachment":{"file_name":"plan.pdf","file_url":"https://example.com/plan.pdf","file_type":"application/pdf"}}],
         "project_notes":[{"id":"pn1","project_id":"p1","content":"About the project"}],
         "collaborators":[{"id":"u2","full_name":"Alex","email":"alex@example.com"}],
         "completed_info":[{"project_id":"p1","completed_items":12,"archived_sections":0},{"section_id":"s1","completed_items":3},
                           {"item_id":"i1","completed_items":1}]}
        """#
        let account = try TodoistAccount.read(sync: Data(json.utf8))
        XCTAssertEqual(account.user, TodoistAccount.User(id: "u1", inboxProjectID: "p0", autoReminder: 30, timeZone: "Europe/Madrid"))
        let item = try XCTUnwrap(account.items.first)
        XCTAssertEqual(item.due, TodoistAccount.Due(date: "2026-12-06T13:00:00.000000Z", timezone: "Europe/Madrid",
                                                    string: "ev day at 2pm", lang: "en", isRecurring: true))
        XCTAssertEqual(item.deadline, "2026-12-20")
        XCTAssertEqual(item.durationAmount, 45)
        XCTAssertEqual(item.durationUnit, "minute")
        XCTAssertEqual(item.sectionID, "s1")
        XCTAssertEqual(item.responsibleUID, "u2")
        XCTAssertEqual(account.reminders.map(\.kind), [.absolute, .location])
        XCTAssertEqual(account.reminders.first?.isUrgent, true)
        XCTAssertEqual(account.reminders.last?.name, "Office")
        XCTAssertEqual(account.comments.first?.fileName, "plan.pdf")
        XCTAssertEqual(account.comments.first?.fileURL, "https://example.com/plan.pdf")
        XCTAssertEqual(account.projectCommentCount, 1)
        XCTAssertEqual(account.collaborators, [TodoistAccount.Collaborator(id: "u2", name: "Alex")])
        XCTAssertEqual(account.completedCount, 12, "the project's count, not its section's or task's again")
        XCTAssertEqual(account.archivedProjects, ["p2": "Old"])
        XCTAssertEqual(account.filters.first?.query, "today & p1")
        XCTAssertEqual(account.labels.first?.color, "teal")
        XCTAssertEqual(account.sections.first?.order, 2)
        // The token and the e-mail address are nowhere in what was read.
        let everything = String(describing: account)
        XCTAssertFalse(everything.contains("SECRET-TOKEN"))
        XCTAssertFalse(everything.contains("someone@example.com"))
        XCTAssertFalse(everything.contains("alex@example.com"))
    }

    func testTheArchivedListingIsAddedPageByPage() throws {
        var account = try TodoistAccount.read(sync: Data(Self.minimal.utf8))
        let cursor = try account.addArchived(page: Data(#"{"results":[{"id":"a1","name":"Old house"},{"id":"a2"}],"next_cursor":"abc.def"}"#.utf8))
        XCTAssertEqual(cursor, "abc.def")
        XCTAssertNil(try account.addArchived(page: Data(#"{"results":[{"id":"a3","name":"2019"}],"next_cursor":null}"#.utf8)))
        XCTAssertEqual(account.archivedProjects, ["a1": "Old house", "a3": "2019"])
        XCTAssertThrowsError(try account.addArchived(page: Data("[]".utf8)))
    }

    func testARecurringFlagNotSentIsReadFromTheWords() throws {
        let json = #"""
        {"projects":[{"id":"p","name":"P"}],"items":[
          {"id":"a","project_id":"p","content":"A","due":{"date":"2026-12-01","string":"every day"}},
          {"id":"b","project_id":"p","content":"B","due":{"date":"2026-12-01","string":"Dec 1"}}]}
        """#
        let account = try TodoistAccount.read(sync: Data(json.utf8))
        XCTAssertEqual(account.items.map { $0.due?.isRecurring }, [true, false])
    }
}
