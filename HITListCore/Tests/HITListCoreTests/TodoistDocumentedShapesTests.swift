import XCTest
@testable import HITListCore

/// Brief 187, round 2 (item 23): Todoist's own documented example objects, verbatim (sync/tasks.md, sync/projects.md,
/// sync/sections.md, sync/labels.md, sync/filters.md, sync/reminders.md, sync/comments.md, sync/sharing.md, sync/user.md,
/// due-dates.md; JSON syntax mended), with the documented shapes the first fixture never had: `order_key` out of step
/// with `child_order`, a workspace project, an archived section, a workspace filter, a relative reminder carrying its
/// `due`, `timezone: null`. The API reviewer gathered them (`review-api/ReviewDocumentedShapes.json`); each assertion is
/// one of that review's findings. The clock is Wednesday 2 Dec 2026, 10:00 in New York.
final class TodoistDocumentedShapesTests: XCTestCase {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }
    static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!

    static let json = ##"""
{
  "full_sync": true,
  "full_sync_date_utc": "2026-12-02T14:50:00Z",
  "sync_token": "TnYUZEpuzf2FMA9qzyY3j4xky6dXiYejmSO85S5paZ_a9y1FI85mBbIWZGpW",
  "user": {
    "activated_user": false,
    "auto_reminder": 0,
    "business_account_id": "1",
    "daily_goal": 15,
    "date_format": 0,
    "days_off": [6, 7],
    "email": "me@example.com",
    "full_name": "Example User",
    "has_password": true,
    "id": "2671355",
    "inbox_project_id": "6X7fqH39MwjmwV4q",
    "is_premium": true,
    "lang": "en",
    "next_week": 1,
    "start_day": 1,
    "time_format": 0,
    "token": "0123456789abcdef0123456789abcdef01234567",
    "urgent_reminder_device": { "device_platform": "ios", "device_id": "12345678", "device_token": "a1b2c3d4...", "device_name": "iPhone 15 Pro" },
    "tz_info": { "gmt_string": "-05:00", "hours": -5, "is_dst": 0, "minutes": 0, "timezone": "America/New_York" },
    "verification_status": "legacy",
    "weekend_start_day": 6,
    "weekly_goal": 30
  },
  "projects": [
    { "id": "6X7fqH39MwjmwV4q", "name": "Inbox", "description": "", "color": "charcoal", "icon": null, "parent_id": null, "child_order": 0, "order_key": "a0", "is_collapsed": false, "is_shared": false, "can_assign_tasks": false, "is_deleted": false, "is_archived": false, "is_favorite": false, "is_frozen": false, "view_style": "list", "role": null, "inbox_project": true, "creator_uid": "2671355", "created_at": "2023-07-13T10:20:59Z", "updated_at": "2024-12-10T13:27:29Z", "default_order": 0, "default_order_key": null, "public_key": "", "access": null, "can_comment": true },
    { "id": "6Jf8VQXxpwv56VQ7", "name": "Shopping List", "description": "Stuff to buy", "workspace_id": 12345, "is_invite_only": false, "status": "IN_PROGRESS", "is_link_sharing_enabled": true, "collaborator_role_default": "READ_WRITE", "color": "lime_green", "icon": "lightbulb", "parent_id": null, "child_order": 1, "order_key": "a1V", "is_collapsed": false, "shared": false, "can_assign_tasks": false, "is_deleted": false, "is_archived": false, "is_favorite": false, "is_frozen": false, "view_style": "list", "role": "READ_WRITE", "inbox_project": false, "folder_id": null, "created_at": "2023-07-13T10:20:59Z", "updated_at": "2024-12-10T13:27:29Z", "is_pending_default_collaborator_invites": false },
    { "id": "pB", "name": "B dragged first", "color": "blue", "parent_id": null, "child_order": 3, "order_key": "a0V", "is_deleted": false, "is_archived": false },
    { "id": "pW", "name": "Team project", "color": "teal", "parent_id": null, "child_order": 2, "order_key": null, "default_order_key": "a2", "workspace_id": "88", "folder_id": "f1", "is_shared": true, "is_deleted": false, "is_archived": false, "status": "IN_PROGRESS" }
  ],
  "sections": [
    { "id": "6Jf8VQXxpwv56VQ8", "name": "Groceries", "description": "Tasks for the launch plan", "project_id": "6Jf8VQXxpwv56VQ7", "section_order": 1, "order_key": "a1V", "is_collapsed": false, "user_id": "2671355", "is_deleted": false, "is_archived": false, "archived_at": null, "added_at": "2019-10-07T07:09:27.000000Z", "updated_at": "2019-10-07T07:09:27.000000Z" },
    { "id": "sArch", "name": "Old shelf", "description": null, "project_id": "6Jf8VQXxpwv56VQ7", "section_order": 2, "order_key": "a2", "is_collapsed": false, "user_id": "2671355", "is_deleted": false, "is_archived": true, "archived_at": "2026-11-01T07:09:27.000000Z", "added_at": "2019-10-07T07:09:27.000000Z", "updated_at": "2026-11-01T07:09:27.000000Z" }
  ],
  "items": [
    { "id": "6X7rM8997g3RQmvh", "user_id": "2671355", "project_id": "6Jf8VQXxpwv56VQ7", "content": "Buy Milk", "description": "", "priority": 1, "due": null, "deadline": null, "parent_id": null, "child_order": 1, "order_key": "a1V", "section_id": "6Jf8VQXxpwv56VQ8", "day_order": -1, "is_collapsed": false, "labels": ["Food", "Shopping"], "added_by_uid": "2671355", "assigned_by_uid": "2671355", "responsible_uid": null, "checked": false, "is_deleted": false, "added_at": "2025-01-21T21:28:43.841504Z", "updated_at": "2025-01-21T21:28:43Z", "completed_at": null, "duration": { "amount": 15, "unit": "minute" }, "note_count": 0, "completed_count": 0, "postponed_count": 0 },
    { "id": "iOrder2", "user_id": "2671355", "project_id": "6Jf8VQXxpwv56VQ7", "content": "Dragged to the top in a current app", "description": "", "priority": 1, "due": null, "deadline": null, "parent_id": null, "child_order": 2, "order_key": "a0", "section_id": null, "labels": [], "checked": false, "is_deleted": false, "duration": null },
    { "id": "iOrder3", "user_id": "2671355", "project_id": "6Jf8VQXxpwv56VQ7", "content": "Second in Todoist", "description": "", "priority": 1, "due": null, "deadline": null, "parent_id": null, "child_order": 1, "order_key": "a0V", "section_id": null, "labels": [], "checked": false, "is_deleted": false, "duration": null },
    { "id": "iFull", "user_id": "2671355", "project_id": "6X7fqH39MwjmwV4q", "content": "Full-day repeat", "description": "", "priority": 4, "due": { "date": "2026-12-01", "timezone": null, "string": "every day", "lang": "en", "is_recurring": true }, "deadline": { "date": "2026-12-20", "lang": "en" }, "parent_id": null, "child_order": 1, "order_key": "a1", "section_id": null, "labels": [], "checked": false, "is_deleted": false, "duration": { "amount": "30", "unit": "minute" } },
    { "id": "iFloat", "user_id": "2671355", "project_id": "6X7fqH39MwjmwV4q", "content": "Floating repeat", "description": "", "priority": 3, "due": { "date": "2026-12-03T12:00:00.000000", "timezone": null, "string": "every day at 12", "lang": "en", "is_recurring": true }, "deadline": null, "parent_id": null, "child_order": 2, "order_key": "a2", "section_id": null, "labels": [], "checked": false, "is_deleted": false, "duration": null },
    { "id": "iFixed", "user_id": "2671355", "project_id": "6X7fqH39MwjmwV4q", "content": "Fixed repeat", "description": "", "priority": 2, "due": { "date": "2026-12-06T13:00:00.000000Z", "timezone": "Europe/Madrid", "string": "ev day at 2pm", "lang": "en", "is_recurring": true }, "deadline": null, "parent_id": null, "child_order": 3, "order_key": "a3", "section_id": null, "labels": [], "checked": false, "is_deleted": false, "duration": null },
    { "id": "iJakarta", "user_id": "2671355", "project_id": "6X7fqH39MwjmwV4q", "content": "Fixed one-off", "description": "", "priority": 1, "due": { "date": "2026-12-16T05:00:00.000000Z", "timezone": "Asia/Jakarta", "is_recurring": false, "string": "tomorrow at 12", "lang": "en" }, "deadline": null, "parent_id": null, "child_order": 4, "order_key": "a4", "section_id": null, "labels": [], "checked": false, "is_deleted": false, "duration": null },
    { "id": "iTimed", "user_id": "2671355", "project_id": "6X7fqH39MwjmwV4q", "content": "Timed, with the documented absolute reminder", "description": "", "priority": 1, "due": { "date": "2026-12-05T10:00:00.000000", "timezone": null, "is_recurring": false, "string": "Dec 5 10:00", "lang": "en" }, "deadline": null, "parent_id": null, "child_order": 5, "order_key": "a5", "section_id": null, "labels": [], "checked": false, "is_deleted": false, "duration": null },
    { "id": "iArchSec", "user_id": "2671355", "project_id": "6Jf8VQXxpwv56VQ7", "content": "In an archived section", "description": "", "priority": 1, "due": null, "deadline": null, "parent_id": null, "child_order": 9, "order_key": "a9", "section_id": "sArch", "labels": [], "checked": false, "is_deleted": false, "duration": null },
    { "id": "iTeam", "user_id": "2671355", "project_id": "pW", "content": "A colleague's task", "description": "", "priority": 1, "due": null, "deadline": null, "parent_id": null, "child_order": 1, "order_key": "a1", "section_id": null, "labels": ["Shared label"], "responsible_uid": "2671362", "checked": false, "is_deleted": false, "duration": null },
    { "id": "iHead", "user_id": "2671355", "project_id": "pB", "content": "* Uncompletable with a label", "description": "", "priority": 1, "due": null, "deadline": null, "parent_id": null, "child_order": 1, "order_key": "a1", "section_id": null, "labels": ["Food"], "checked": false, "is_deleted": false, "duration": null }
  ],
  "labels": [
    { "id": "2156154810", "name": "Food", "color": "lime_green", "item_order": 0, "order_key": "a1V", "is_deleted": false, "is_favorite": false },
    { "id": "2156154811", "name": "Shopping", "color": "berry_red", "item_order": 1, "order_key": "a0", "is_deleted": false, "is_favorite": false }
  ],
  "filters": [
    { "id": "4638878", "name": "Important", "query": "priority 1", "description": "Everything I owe the launch this week.", "color": "lime_green", "item_order": 3, "order_key": "a3", "is_deleted": false, "is_favorite": false, "is_frozen": false },
    { "id": "f2", "name": "Shopping list", "query": "#Shopping\\ List & no labels", "description": "", "color": "blue", "item_order": 1, "order_key": "a4", "is_deleted": false, "is_favorite": false, "is_frozen": false },
    { "id": "f3", "name": "Next 5", "query": "5 days | next 5 days", "description": "", "color": "blue", "item_order": 2, "order_key": "a5", "is_deleted": false, "is_favorite": false, "is_frozen": false },
    { "id": "f4", "name": "Groceries", "query": "/Groceries", "description": "", "color": "blue", "item_order": 4, "order_key": "a6", "is_deleted": false, "is_favorite": false, "is_frozen": false },
    { "id": "f5", "name": "Food", "query": "@Food", "description": "", "color": "blue", "item_order": 5, "order_key": "a7", "is_deleted": false, "is_favorite": false, "is_frozen": false }
  ],
  "reminders": [
    { "id": "6X7Vfq5rqPMM5j5q", "notify_uid": "2671355", "item_id": "iTimed", "type": "absolute", "due": { "date": "2026-12-05T07:00:00.000000Z", "timezone": null, "is_recurring": false, "string": "tomorrow at 10:00", "lang": "en" }, "minute_offset": 180, "is_deleted": false, "is_urgent": false },
    { "id": "rRel", "notify_uid": "2671355", "item_id": "iFloat", "type": "relative", "due": { "date": "2026-12-03T11:30:00.000000", "timezone": null, "is_recurring": false, "string": "", "lang": "en" }, "minute_offset": 30, "is_deleted": false, "is_urgent": false },
    { "id": "rLocInReminders", "notify_uid": "2671355", "item_id": "6X7rM8997g3RQmvh", "type": "location", "name": "Aldi", "loc_lat": "51.5", "loc_long": "-0.1", "loc_trigger": "on_enter", "radius": 100, "is_deleted": false }
  ],
  "reminders_location": [
    { "id": "rLocInReminders", "notify_uid": "2671355", "item_id": "6X7rM8997g3RQmvh", "project_id": "6Jf8VQXxpwv56VQ7", "type": "location", "name": "Aldi", "loc_lat": "51.5", "loc_long": "-0.1", "loc_trigger": "on_enter", "radius": 100, "is_deleted": false }
  ],
  "notes": [
    { "id": "6X7gfQHG59V8CJJV", "posted_uid": "2671355", "item_id": "6X7rM8997g3RQmvh", "content": "Note", "file_attachment": { "file_type": "text/plain", "file_name": "File1.txt", "file_size": 1234, "file_url": "https://example.com/File1.txt", "upload_state": "completed" }, "uids_to_notify": ["84129"], "is_deleted": false, "posted_at": "2014-10-01T14:54:55.000000Z", "reactions": { "❤️": ["2671362"], "👍": ["2671362", "2671366"] } }
  ],
  "project_notes": [],
  "collaborators": [
    { "id": "2671362", "email": "you@example.com", "full_name": "Example User", "timezone": "GMT +3:00", "image_id": null }
  ],
  "collaborator_states": [
    { "project_id": "pW", "user_id": "2671362", "state": "active", "is_deleted": false, "role": "READ_WRITE" }
  ],
  "completed_info": [
    { "project_id": "6Jf8VQXxpwv56VQ7", "completed_items": 12, "archived_sections": 1 },
    { "section_id": "6Jf8VQXxpwv56VQ8", "completed_items": 4 },
    { "item_id": "6X7rM8997g3RQmvh", "completed_items": 2 }
  ],
  "workspace_filters": [
    { "id": "wf1", "workspace_id": "88", "name": "Team this week", "query": "#Team\\ project & 7 days", "color": "red", "item_order": 1, "is_deleted": false }
  ]
}
"""##

    func account() throws -> TodoistAccount { try TodoistAccount.read(sync: Data(Self.json.utf8)) }

    func plan() throws -> TodoistPlan {
        TodoistAccountMapping.plan(try account(), existing: TodoistExisting(), now: Self.now, calendar: Self.calendar)
    }

    func task(_ plan: TodoistPlan, _ title: String, file: StaticString = #filePath, line: UInt = #line) throws -> TodoistPlannedTask {
        try XCTUnwrap(plan.tasks.first { $0.title == title }, title, file: file, line: line)
    }

    func testTheDocumentationsOwnObjectsAreReadWithNothingUnread() throws {
        let account = try account()
        XCTAssertEqual(account.unread, [:])
        XCTAssertEqual(account.items.count, 11)
        XCTAssertEqual(account.reminders.map(\.id), ["6X7Vfq5rqPMM5j5q", "rRel", "rLocInReminders"], "read once from both lists")
        XCTAssertEqual(account.filters.filter(\.isWorkspace).map(\.name), ["Team this week"])
        XCTAssertEqual(account.projects.first { $0.id == "pW" }?.workspaceID, "88")
        XCTAssertEqual(account.syncToken, "TnYUZEpuzf2FMA9qzyY3j4xky6dXiYejmSO85S5paZ_a9y1FI85mBbIWZGpW")
        XCTAssertEqual(account.collaborators.first?.name, "Example User")
        XCTAssertFalse(String(describing: account).contains("0123456789abcdef0123456789abcdef01234567"), "the token is never read")
    }

    /// API review 3: siblings sort by `order_key` where every one has one; a workspace's projects come after his own.
    func testOrderFollowsOrderKeyWhereTodoistHasOne() throws {
        let plan = try plan()
        let shopping = plan.tasks.filter { $0.groupName == "Shopping List" }.map(\.title)
        XCTAssertEqual(Array(shopping.prefix(2)), ["Dragged to the top in a current app", "Second in Todoist"])
        XCTAssertEqual(plan.projects.map(\.name), ["Inbox", "B dragged first", "Shopping List", "Team project"])
        XCTAssertEqual(Array(plan.labelsToMake.prefix(2)), ["Shopping", "Food"])
    }

    /// API review 5: `section_archive` "Archive a section and all its child tasks."
    func testATaskInAnArchivedSectionStaysInTodoistAndIsCounted() throws {
        let plan = try plan()
        XCTAssertNil(plan.tasks.first { $0.title == "In an archived section" })
        XCTAssertEqual(plan.account?.inArchivedSections, 1)
        XCTAssertTrue(plan.accountNotes.contains("1 task in archived sections stays in Todoist."), "\(plan.accountNotes)")
    }

    func testTheDocumentedAbsoluteReminderIsAMoment() throws {
        let t = try task(plan(), "Timed, with the documented absolute reminder")
        XCTAssertEqual(t.reminderDate, Date(timeIntervalSince1970: 1_796_454_000)) // 2026-12-05T07:00:00Z
        XCTAssertNil(t.reminderOffsetMinutes)
    }

    /// API review 7.
    func testAnUncompletableTaskKeepsItsLabels() throws {
        let t = try task(plan(), "Uncompletable with a label")
        XCTAssertEqual(t.labels, ["Food"])
        XCTAssertTrue(t.notes.contains("Uncompletable in Todoist"))
    }

    /// API review 6: with sections as labels, a task in a section wears its section's label here.
    func testNoLabelsAndASectionsNameAreNotTranslatedWhileSectionsBecomeLabels() throws {
        let plan = try plan()
        XCTAssertNil(plan.filters.first { $0.name == "Shopping list" }, "no labels")
        XCTAssertEqual(plan.filters.first { $0.name == "Important" }?.query, "p1")
        XCTAssertNotNil(plan.filtersLeft.first { $0.name == "Shopping list" })
    }

    /// API review 8: a workspace's filters are asked for and treated as his own.
    func testAWorkspaceFilterIsBroughtAsHisOwnAre() throws {
        XCTAssertEqual(try plan().filters.first { $0.name == "Team this week" }?.query, "#\"Team project\" & 7 days")
    }

    /// API review 9: of two moments still to come, the sooner, whichever Todoist lists first.
    func testTheSoonerOfTwoAbsoluteRemindersBecomesTheMoment() throws {
        let json = #"""
        {"projects":[{"id":"p","name":"Inbox","inbox_project":true}],
         "items":[{"id":"i","project_id":"p","content":"Two reminders","priority":1,"labels":[],"checked":false,"is_deleted":false,
                   "due":{"date":"2026-12-10T10:00:00","timezone":null,"string":"Dec 10 10:00","lang":"en","is_recurring":false}}],
         "reminders":[
           {"id":"r-late","notify_uid":"u","item_id":"i","type":"absolute","due":{"date":"2026-12-09T15:00:00.000000Z","timezone":null,"is_recurring":false,"string":"","lang":"en"},"minute_offset":null,"is_deleted":false,"is_urgent":false},
           {"id":"r-soon","notify_uid":"u","item_id":"i","type":"absolute","due":{"date":"2026-12-04T15:00:00.000000Z","timezone":null,"is_recurring":false,"string":"","lang":"en"},"minute_offset":null,"is_deleted":false,"is_urgent":false},
           {"id":"r-60","notify_uid":"u","item_id":"i","type":"relative","minute_offset":60,"is_deleted":false},
           {"id":"r-10","notify_uid":"u","item_id":"i","type":"relative","minute_offset":10,"is_deleted":false}]}
        """#
        let plan = TodoistAccountMapping.plan(try TodoistAccount.read(sync: Data(json.utf8)), existing: TodoistExisting(),
                                              now: Self.now, calendar: Self.calendar)
        let t = try task(plan, "Two reminders")
        XCTAssertEqual(t.reminderDate, Date(timeIntervalSince1970: 1_796_396_400), "2026-12-04T15:00Z, the sooner")
        XCTAssertEqual(t.reminderOffsetMinutes, 10, "the smallest lead")
        XCTAssertTrue(t.notes.contains("Also reminded in Todoist: 1 hour before"))
        XCTAssertTrue(t.notes.contains("Also reminded in Todoist: 9 Dec 2026, 10:00"))
    }

    /// API review 9: every timed task reminds at its time here; Todoist did only with a relative reminder.
    func testATimedTaskWithOnlyAnAbsoluteReminderIsSaidToRemindAtItsTimeHere() throws {
        let line = try plan().accountNotes.first { $0.contains("no reminder at") }
        XCTAssertEqual(line?.hasPrefix("3 tasks"), true, "Fixed repeat, Fixed one-off, and the task with only an absolute reminder: \(line ?? "")")
    }

    /// API review 8: tasks assigned to someone else come with their note, and the preview counts them.
    func testTasksAssignedToOthersAreCountedInThePreview() throws {
        let plan = try plan()
        XCTAssertTrue(try task(plan, "A colleague's task").notes.contains("Assigned in Todoist to Example User"))
        XCTAssertEqual(plan.account?.assignedToOthers, 1)
        XCTAssertTrue(plan.accountNotes.contains { $0.hasPrefix("1 task assigned to someone else") }, "\(plan.accountNotes)")
    }

    /// API review 1, on the documented repeats: the words' time, Todoist's date.
    func testTheDocumentedRepeatsKeepTheirWordsTime() throws {
        let plan = try plan()
        XCTAssertEqual(try task(plan, "Floating repeat").recurrence?.time, .init(hour: 12, minute: 0))
        XCTAssertEqual(try task(plan, "Fixed repeat").recurrence?.time, .init(hour: 8, minute: 0), "14:00 Madrid is 08:00 New York")
        XCTAssertNil(try task(plan, "Full-day repeat").recurrence?.time)
    }
}
