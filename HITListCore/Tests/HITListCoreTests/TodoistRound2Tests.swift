import XCTest
@testable import HITListCore

/// Brief 187, round 2: the supervisor's rulings on the two reviews that live in core, a test each. The clock is `Fixed`
/// (Wednesday 2026-10-21 14:30 UTC) unless a test sets its own.
final class TodoistRound2Tests: XCTestCase {
    typealias A = TodoistAccount

    func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    func read(_ due: A.Due, _ zone: String = "UTC") throws -> TodoistDueReading {
        try XCTUnwrap(TodoistDue.read(due, reader: TodoistDateReader(now: Fixed.now, calendar: calendar(zone))))
    }

    // MARK: Item 12: a repeat's time is its words' time; this occurrence is Todoist's date

    func testAnOccurrenceMovedToAnotherTimeKeepsTheRepeatsOwnTime() throws {
        let moved = try read(.init(date: "2026-10-21T14:00:00", string: "every day at 9am", lang: "en", isRecurring: true))
        assertDate(moved.due, 2026, 10, 21, 14)
        XCTAssertEqual(moved.recurrence?.time, .init(hour: 9, minute: 0))
        assertDate(moved.recurrence?.nextOccurrence(after: moved.due, calendar: Fixed.calendar), 2026, 10, 22, 9)
        XCTAssertFalse(moved.timeDiffers)
        let monday = try read(.init(date: "2026-10-26T15:00:00", string: "every monday at 9am", lang: "en", isRecurring: true))
        assertDate(monday.recurrence?.nextOccurrence(after: monday.due, calendar: Fixed.calendar), 2026, 11, 2, 9)
    }

    func testWhenOnlyOneOfTheWordsAndTheDateHasATimeTheNotesSaySo() throws {
        let onlyThis = try read(.init(date: "2026-10-21T15:00:00", string: "every day", lang: "en", isRecurring: true))
        XCTAssertTrue(onlyThis.timeDiffers)
        XCTAssertEqual(onlyThis.notes, ["Todoist gave only this occurrence a time (15:00); HITList repeats it at that time."])
        let allDay = try read(.init(date: "2026-10-21", string: "every day at 9am", lang: "en", isRecurring: true))
        XCTAssertTrue(allDay.timeDiffers)
        XCTAssertFalse(allDay.hasTime)
        XCTAssertNil(allDay.recurrence?.time)
        XCTAssertEqual(allDay.notes, ["Todoist repeats it at 09:00; this occurrence has no time, so HITList repeats it without one."])
    }

    func testAMovedOccurrenceInAnotherZoneKeepsTheWordsTimeThere() throws {
        // "every day at 2pm" in Madrid, this occurrence moved to 18:00 Madrid (17:00Z in November): the repeat stays at
        // 14:00 Madrid, which is 08:00 in New York.
        let due = A.Due(date: "2026-11-24T17:00:00.000000Z", timezone: "Europe/Madrid", string: "every day at 2pm", lang: "en", isRecurring: true)
        let ny = try read(due, "America/New_York")
        XCTAssertEqual(ny.due, Date(timeIntervalSince1970: 1_795_539_600))
        XCTAssertEqual(ny.recurrence?.time, .init(hour: 8, minute: 0))
        XCTAssertEqual(ny.notes, ["Todoist repeated it at 14:00 Europe/Madrid time."])
    }

    // MARK: Item 15 and 21: words Todoist writes

    func testEverydayFromAndStartingAreRead() throws {
        for words in ["everyday", "everyday from aug 3", "everyday starting on aug 3", "everyday until aug 3", "every day from aug 3",
                      "every day starting tomorrow"] {
            XCTAssertEqual(try read(.init(date: "2026-10-21", string: words, lang: "en", isRecurring: true)).recurrence, .daily, words)
        }
        let withTime = try read(.init(date: "2026-10-22T07:00:00", string: "every 2 days starting tomorrow at 7am", lang: "en", isRecurring: true))
        XCTAssertEqual(withTime.recurrence?.time, .init(hour: 7, minute: 0), "a time said in the start stays with the repeat")
        XCTAssertFalse(withTime.timeDiffers)
    }

    func testEveryWeekendIsNotReadUntilAnAccountShowsWhatTodoistMeans() throws {
        let weekend = try read(.init(date: "2026-10-24", string: "every weekend", lang: "en", isRecurring: true))
        XCTAssertNil(weekend.recurrence)
        XCTAssertEqual(weekend.unreadRepeat, "every weekend")
        XCTAssertNil(try read(.init(date: "2026-10-24T10:00:00", string: "every weekend at 10am", lang: "en", isRecurring: true)).recurrence)
    }

    func testNamedDaysAndABareDayOfTheMonth() throws {
        XCTAssertEqual(try read(.init(date: "2027-10-31", string: "every halloween", lang: "en", isRecurring: true)).recurrence?.place,
                       .date(month: 10, day: 31))
        XCTAssertEqual(try read(.init(date: "2026-11-15", string: "every 15", lang: "en", isRecurring: true)).recurrence?.place, .day(15))
        XCTAssertEqual(try read(.init(date: "2026-10-28", string: "after a week", lang: "en", isRecurring: true)).recurrence, .weekly)
    }

    // MARK: Item 9: "every!" and "until" are counted and copied

    func testRepeatsFromCompletionAndWithAnEndAreCountedAndCopied() throws {
        var account = A()
        account.projects = [A.Project(id: "inbox", name: "Inbox", isInbox: true)]
        var a = A.Item(id: "a", projectID: "inbox", content: "Water")
        a.due = .init(date: "2026-10-22", string: "every! 3 days", lang: "en", isRecurring: true)
        var b = A.Item(id: "b", projectID: "inbox", content: "Course")
        b.due = .init(date: "2026-10-22", string: "every day until Dec 31", lang: "en", isRecurring: true)
        account.items = [a, b]
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(plan.account?.repeatsFromCompletion, 1)
        XCTAssertEqual(plan.account?.repeatsWithEnd, 1)
        XCTAssertTrue(plan.accountNotes.contains("1 repeat Todoist counted from completion (“every!”) repeats on a fixed schedule here; its notes say so."))
        XCTAssertTrue(plan.accountNotes.contains("1 repeat with an end (“until”) does not stop here; its notes say when Todoist stopped it."))
        XCTAssertTrue(plan.leftBehindText.contains("Repeats Todoist counted from completion (“every!”), on a fixed schedule here:\n- Water"))
        XCTAssertTrue(plan.leftBehindText.contains("Repeats with an end (“until”), which do not stop here:\n- Course"))
    }

    // MARK: Item 13: one incremental read after the full one, merged by id

    func testAnIncrementalReadIsMergedByID() throws {
        var account = try A.read(sync: Data(#"""
        {"sync_token":"first","projects":[{"id":"p","name":"Inbox","inbox_project":true}],
         "items":[{"id":"done-since","project_id":"p","content":"Completed in Todoist just before"},
                  {"id":"moved","project_id":"p","content":"Old title","due":{"date":"2026-10-22"}},
                  {"id":"gone","project_id":"p","content":"Deleted in Todoist"}]}
        """#.utf8))
        let newer = try A.read(sync: Data(#"""
        {"sync_token":"second","full_sync":false,
         "items":[{"id":"done-since","project_id":"p","content":"Completed in Todoist just before","checked":true},
                  {"id":"moved","project_id":"p","content":"New title","due":{"date":"2026-10-25"}},
                  {"id":"gone","project_id":"p","content":"Deleted in Todoist","is_deleted":true},
                  {"id":"new","project_id":"p","content":"Added a minute ago"}]}
        """#.utf8), incremental: true)
        account.merge(newer: newer)
        XCTAssertEqual(account.syncToken, "second")
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(plan.tasks.map(\.title).sorted(), ["Added a minute ago", "New title"])
        assertDate(plan.tasks.first { $0.title == "New title" }?.due, 2026, 10, 25)
        XCTAssertThrowsError(try A.read(sync: Data(#"{"items":[]}"#.utf8), incremental: true), "an incremental answer has its token")
    }

    // MARK: Item 22: collaborators as a list or an object

    func testCollaboratorsAreReadAsAListOrAnObject() throws {
        let object = try A.read(sync: Data(#"""
        {"projects":[],"items":[],"collaborators":{"projects":{"p1":[{"id":"u2","full_name":"Alex"}]},"u3":{"id":"u3","full_name":"Sam"}}}
        """#.utf8))
        XCTAssertEqual(Set(object.collaborators.map(\.name)), ["Alex", "Sam"])
        let list = try A.read(sync: Data(#"{"projects":[],"items":[],"collaborators":[{"id":"u2","full_name":"Alex"}]}"#.utf8))
        XCTAssertEqual(list.collaborators.map(\.name), ["Alex"])
    }

    // MARK: Item 4: deleted here since is counted apart and not brought again

    func item(_ id: String, _ content: String, project: String = "work", parent: String? = nil, order: Int = 0) -> A.Item {
        var item = A.Item(id: id, projectID: project, content: content)
        item.parentID = parent
        item.childOrder = order
        return item
    }

    func account(_ items: [A.Item], projects: [A.Project]? = nil) -> A {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = projects ?? [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "work", name: "Work", childOrder: 1)]
        account.items = items
        return account
    }

    func testWhatWasDeletedHereSinceIsCountedApartAndNotBroughtAgain() {
        let existing = TodoistExisting(brought: .init(taskIDs: ["kept"], deletedTaskIDs: ["deleted"]))
        let plan = TodoistAccountMapping.plan(account([item("kept", "Still here", order: 1), item("deleted", "Deleted here", order: 2),
                                                       item("new", "New", order: 3)]),
                                              existing: existing, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(plan.tasks.map(\.title), ["New"])
        XCTAssertEqual(plan.alreadyHereCount, 1)
        XCTAssertEqual(plan.deletedHereCount, 1)
        XCTAssertTrue(plan.leftBehindText.contains("Brought before and deleted here since, not brought again: 1"))
    }

    // MARK: Item 3: a second device

    /// Round 3 (ruling 8): one task here that matches Todoist's is a plain line with its title, never the warning; the
    /// warning only when it is likely. Round 4 (data review T1): no record here and at least ten already here, or at least
    /// three that are half of the account; the plain line then says where to connect instead.
    func testASecondDeviceIsWarnedOnlyWhenItIsLikely() throws {
        let here = TodoistExisting(groupNames: ["Work"], openTasks: [.init(title: "already", groupName: "work")])
        let one = TodoistAccountMapping.plan(account([item("a", "Already", order: 1), item("b", "Other", order: 2)]),
                                             existing: here, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertNil(one.secondDeviceWarning, "one matching task")
        XCTAssertEqual(one.skippedByTitleLine,
                       "1 task already here under the same title and Group is skipped. If another of your devices already imported, connect there instead.")
        XCTAssertEqual(one.skipped.map(\.title), ["Already"])

        let titles = (1...12).map { "Task \($0)" }
        let many = TodoistExisting(groupNames: ["Work"], openTasks: titles.prefix(10).map { .init(title: $0, groupName: "work") })
        let items = titles.enumerated().map { item("t\($0.offset)", $0.element, order: $0.offset) }
        let likely = TodoistAccountMapping.plan(account(items), existing: many, now: Fixed.now, calendar: Fixed.calendar)
        let line = try XCTUnwrap(likely.secondDeviceWarning, "10 of 12 already here")
        XCTAssertTrue(line.hasPrefix("This device has not imported from Todoist before, yet 10 of the 12 tasks it would bring are already here."), line)
        XCTAssertTrue(line.hasSuffix("import on one device."))
        let more = titles + (13...40).map { "Task \($0)" }
        let tenOfForty = TodoistAccountMapping.plan(account(more.enumerated().map { item("t\($0.offset)", $0.element, order: $0.offset) }),
                                                    existing: many, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertNotNil(tenOfForty.secondDeviceWarning, "10 of 40: ten is enough (round 4)")
        let two = TodoistExisting(groupNames: ["Work"], openTasks: titles.prefix(2).map { .init(title: $0, groupName: "work") })
        let unlikely = TodoistAccountMapping.plan(account(more.enumerated().map { item("t\($0.offset)", $0.element, order: $0.offset) }),
                                                  existing: two, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertNil(unlikely.secondDeviceWarning, "2 of 40")
        XCTAssertEqual(unlikely.skippedByTitleLine,
                       "2 tasks already here under the same title and Group are skipped. If another of your devices already imported, connect there instead.")
        let recorded = TodoistExisting(groupNames: ["Work"], openTasks: many.openTasks, brought: .init(taskIDs: ["x"]))
        XCTAssertNil(TodoistAccountMapping.plan(account(items), existing: recorded, now: Fixed.now,
                                                calendar: Fixed.calendar).secondDeviceWarning, "this device imported before")
        XCTAssertNil(TodoistAccountMapping.plan(account([item("b", "Other")]), existing: TodoistExisting(), now: Fixed.now,
                                                calendar: Fixed.calendar).skippedByTitleLine, "nothing already here")
    }

    // MARK: Item 11: names

    func testGroupNamesInboxTodoistJoinsAndSpaces() {
        let projects = [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "fake", name: "Inbox", childOrder: 1),
                        A.Project(id: "w1", name: "Work", childOrder: 2), A.Project(id: "w2", name: "Work", childOrder: 3),
                        A.Project(id: "h", name: "Home", childOrder: 4)]
        let plan = TodoistAccountMapping.plan(account([], projects: projects), existing: TodoistExisting(groupNames: ["Home "]),
                                              now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(plan.projects.map(\.name), ["Inbox", "Inbox (Todoist)", "Work", "Work", "Home"])
        XCTAssertEqual(plan.projects.map(\.destination), [.inbox, .newGroup("Inbox (Todoist)"), .newGroup("Work"), .joins("Work"),
                                                          .existingGroup("Home ")], "his Group named “Home ” is used")
        XCTAssertEqual(plan.groupsToMake, ["Inbox (Todoist)", "Work"])
    }

    // MARK: Item 22: a sub-task's duration

    func testASubTasksDurationGoesInItsParentsNotes() {
        var child = item("c", "Bake", parent: "p", order: 1)
        child.durationAmount = 30
        child.durationUnit = "minute"
        let plan = TodoistAccountMapping.plan(account([item("p", "Cake", order: 1), child]), existing: TodoistExisting(),
                                              now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(plan.tasks.first?.checklist, ["Bake"])
        XCTAssertTrue(plan.tasks.first?.notes.contains("Bake: Duration in Todoist: 30 minutes") == true)
    }

    // MARK: Item 14: order

    func testOrderKeyWhereEverySiblingHasOneElseChildOrder() {
        var a = item("a", "A", order: 1); a.orderKey = "a1"
        var b = item("b", "B", order: 2); b.orderKey = "a0V"
        let keyed = TodoistAccountMapping.plan(account([a, b]), existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(keyed.tasks.map(\.title), ["B", "A"])
        b.orderKey = nil
        let mixed = TodoistAccountMapping.plan(account([a, b]), existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(mixed.tasks.map(\.title), ["A", "B"], "one without a key: child_order for all")
    }
}

/// Item 22: the "does not come across" list names descriptions, favourites and sub-tasks' durations.
final class TodoistRound2LeftBehindTests: XCTestCase {
    func testDescriptionsFavouritesAndSubTaskDurationsAreSaid() throws {
        let account = try TodoistAccount.read(sync: Data(#"""
        {"projects":[{"id":"inbox","name":"Inbox","inbox_project":true,"description":""},
                     {"id":"w","name":"Work","description":"Stuff to buy","is_favorite":true,"child_order":1}],
         "sections":[{"id":"s","name":"Groceries","project_id":"w","description":"For the launch"}],
         "labels":[{"id":"l","name":"Food","is_favorite":true,"description":"Eat"}],
         "filters":[{"id":"f","name":"Important","query":"p1","description":"What I owe","is_favorite":false}],
         "items":[{"id":"p","project_id":"w","content":"Cake","child_order":1},
                  {"id":"c","project_id":"w","parent_id":"p","content":"Bake","duration":{"amount":30,"unit":"minute"}}]}
        """#.utf8))
        let plan = TodoistAccountMapping.plan(account, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(plan.account?.descriptionsLeft, 4)
        XCTAssertEqual(plan.account?.favouritesLeft, 2)
        XCTAssertEqual(plan.account?.subtaskDurations, 1)
        XCTAssertTrue(plan.accountNotes.contains("4 descriptions of projects, sections, labels or filters stay in Todoist."), "\(plan.accountNotes)")
        XCTAssertTrue(plan.accountNotes.contains("2 favourites stay in Todoist: HITList has none."))
        XCTAssertTrue(plan.accountNotes.contains("1 sub-task’s duration is kept in its parent’s notes."))
        XCTAssertTrue(plan.leftBehindText.contains("Descriptions of projects, sections, labels and filters, left in Todoist: 4"))
        XCTAssertTrue(plan.leftBehindText.contains("Favourites, left in Todoist: 2"))
        XCTAssertTrue(plan.leftBehindText.contains("Sub-tasks’ durations, kept in their parent’s notes: 1"))
    }
}
