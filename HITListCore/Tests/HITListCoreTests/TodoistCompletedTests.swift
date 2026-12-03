import XCTest
@testable import HITListCore

/// Brief 188: a Todoist account's completed tasks, read from the completed listing and planned. A test named for each
/// rule. The clock is `Fixed`: Wednesday 2026-10-21 14:30 UTC, in UTC.
final class TodoistCompletedTests: XCTestCase {
    typealias A = TodoistAccount

    // MARK: Helpers

    func item(_ id: String, _ content: String, project: String? = "work", section: String? = nil, parent: String? = nil,
              priority: Int = 1, due: A.Due? = nil, labels: [String] = [], deadline: String? = nil, checked: Bool = false) -> A.Item {
        var item = A.Item(id: id, projectID: project, content: content)
        item.sectionID = section
        item.parentID = parent
        item.priority = priority
        item.due = due
        item.labels = labels
        item.deadline = deadline
        item.checked = checked
        return item
    }

    func account(_ items: [A.Item] = [], projects: [A.Project]? = nil, sections: [A.Section] = [],
                 labels: [A.Label] = []) -> A {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = projects ?? [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
                                        A.Project(id: "work", name: "Work", color: "blue", childOrder: 1),
                                        A.Project(id: "home", name: "Home", color: "green", childOrder: 2)]
        account.items = items
        account.sections = sections
        account.labels = labels
        return account
    }

    /// One completion as the listing writes it.
    func done(_ item: A.Item, at moment: String, added: String? = nil) -> TodoistCompletedEntry {
        var item = item
        item.checked = true
        return TodoistCompletedEntry(item: item, completedAtText: moment, completedAt: TodoistCompleted.moment(moment)!,
                                     addedAt: added.flatMap(TodoistCompleted.moment))
    }

    func listing(_ entries: [TodoistCompletedEntry]) -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        for entry in entries { listing.add(entry) }
        return listing
    }

    func plan(_ account: A, _ entries: [TodoistCompletedEntry], existing: TodoistExisting = TodoistExisting(),
              sectionsAsLabels: Bool = true) -> TodoistPlan {
        TodoistAccountMapping.plan(account, existing: existing, options: TodoistImportOptions(sectionsAsLabels: sectionsAsLabels),
                                   now: Fixed.now, calendar: Fixed.calendar, completed: listing(entries))
    }

    func completed(_ plan: TodoistPlan, _ title: String, file: StaticString = #filePath, line: UInt = #line) throws -> TodoistPlannedTask {
        try XCTUnwrap(plan.completed.first { $0.title == title }, "no completed task \(title)", file: file, line: line)
    }

    // MARK: Rule 1: without the listing, nothing changes

    func testRule1_WithNoListingThePlanIsTheOneWithoutCompletedTasks() {
        let a = account([item("o", "Open one")])
        let without = TodoistAccountMapping.plan(a, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        let none = TodoistAccountMapping.plan(a, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar, completed: nil)
        XCTAssertEqual(without, none)
        XCTAssertTrue(none.completed.isEmpty)
        XCTAssertNil(none.completedReport)
        XCTAssertEqual(none.completedNotes, [])
    }

    func testRule1_TheOpenPartOfAPlanIsTheSameWithTheListing() {
        let a = account([item("o", "Open one", labels: ["Focus"])], labels: [A.Label(id: "l", name: "Focus")])
        let without = TodoistAccountMapping.plan(a, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        var with = plan(a, [done(item("c", "Done one", labels: ["Focus"]), at: "2026-10-01T10:00:00Z")])
        XCTAssertEqual(with.completed.count, 1)
        with.completed = []
        with.completedReport = nil
        XCTAssertEqual(with, without, "the open tasks, Groups, labels, filters and words are untouched")
    }

    // MARK: Rule 2: the read's windows, pages and what will not decode

    func testRule2_WindowsAreAtMost89DaysNewestFirstBackToTheAccountsFirstDay() {
        let joined = Fixed.date(2025, 3, 10)
        let windows = TodoistCompleted.windows(now: Fixed.now, joinedAt: joined)
        XCTAssertEqual(windows.first?.until, Fixed.now.addingTimeInterval(86_400),
                       "a day ahead: a completion can be dated a day ahead, and a clock can be behind (API review 7)")
        for (i, w) in windows.enumerated() {
            XCTAssertLessThanOrEqual(w.until.timeIntervalSince(w.since), 89 * 86_400)
            XCTAssertGreaterThan(w.until, w.since)
            if i > 0 { XCTAssertEqual(w.until, windows[i - 1].since, "no gap and no overlap") }
        }
        XCTAssertEqual(windows.last?.since, joined.addingTimeInterval(-86_400), "a day before the account began")
        XCTAssertEqual(windows.count, 7, "593 days in windows of 89")
        let unknown = TodoistCompleted.windows(now: Fixed.now, joinedAt: nil)
        XCTAssertEqual(unknown.last?.since, TodoistCompleted.earliest, "with no first day, back to Todoist's first year")
        XCTAssertEqual(TodoistCompleted.queryText(Fixed.date(2025, 2, 1, 9, 5)), "2025-02-01T09:05:00Z")
        XCTAssertEqual(TodoistCompleted.pageSize, 200)
        XCTAssertEqual(TodoistCompleted.ceiling, 50_000)
    }

    func testRule2_TheAccountsFirstDayIsReadFromItsUser() throws {
        let account = try A.read(sync: Data(#"""
        {"user":{"id":"u1","joined_at":"2015-07-31T18:32:06.000000Z","token":"never-kept"},"projects":[],"items":[]}
        """#.utf8))
        XCTAssertEqual(account.user?.joinedAt, Fixed.date(2015, 7, 31, 18, 32).addingTimeInterval(6))
        let none = try A.read(sync: Data(#"{"user":{"id":"u1"},"projects":[],"items":[]}"#.utf8))
        XCTAssertNil(none.user?.joinedAt)
    }

    func testRule2_APageIsReadLenientlyAndAnEntryThatWillNotDecodeIsCounted() throws {
        var listing = TodoistCompletedListing()
        let (cursor, new, served) = try listing.add(page: Data(#"""
        {"items":[
          {"id":"a","project_id":"work","content":"Read","checked":true,"completed_at":"2026-10-01T10:00:00.250000Z","added_at":"2026-09-01T08:00:00Z","a_new_field":1},
          {"id":"b","project_id":"work","checked":true,"completed_at":"2026-10-01T10:00:00Z"},
          {"id":"c","project_id":"work","content":"No moment","checked":true},
          {"id":"d","project_id":"work","content":"Not a moment","checked":true,"completed_at":"soon"},
          "not even an object"
        ],"next_cursor":"abc.def"}
        """#.utf8))
        XCTAssertEqual(cursor, "abc.def")
        XCTAssertEqual(new, 1)
        XCTAssertEqual(served, 5, "every place in the page, read or not")
        XCTAssertEqual(listing.entries.map(\.item.id), ["a"])
        XCTAssertEqual(listing.unread, 4)
        let a = listing.entries[0]
        XCTAssertEqual(a.completedAt.timeIntervalSince1970, Fixed.date(2026, 10, 1, 10).timeIntervalSince1970 + 0.25, accuracy: 0.0001,
                       "the moment exactly, its fraction kept")
        XCTAssertEqual(a.addedAt, Fixed.date(2026, 9, 1, 8))
        XCTAssertNil(try listing.add(page: Data(#"{"items":[]}"#.utf8)).cursor, "no next_cursor: the last page")
        XCTAssertNil(try listing.add(page: Data(#"{"items":[],"next_cursor":null}"#.utf8)).cursor)
        XCTAssertNil(try listing.add(page: Data("{}".utf8)).cursor, "an empty object is an empty page (API review 11)")
        XCTAssertThrowsError(try listing.add(page: Data(#"{"results":[]}"#.utf8)), "not the listing's shape")
        XCTAssertThrowsError(try listing.add(page: Data(#"{"items":null}"#.utf8)))
        XCTAssertThrowsError(try listing.add(page: Data("<html>".utf8)))
        // RFC 3339's lowercase z (API review), and an offset.
        XCTAssertEqual(TodoistCompleted.moment("2026-10-01t10:00:00z"), Fixed.date(2026, 10, 1, 10))
        XCTAssertEqual(TodoistCompleted.moment("2026-10-01T12:00:00.5+02:00"), Fixed.date(2026, 10, 1, 10).addingTimeInterval(0.5))
    }

    func testRule2_NoReadTakesMoreThanTheCeiling() {
        var listing = TodoistCompletedListing()
        let page = "{\"items\":[" + (0..<300).map { "{\"id\":\"x\($0)\",\"content\":\"T\",\"completed_at\":\"2026-10-01T10:00:00Z\"}" }
            .joined(separator: ",") + "]}"
        for _ in 0..<200 where !listing.reachedCeiling { _ = try? listing.add(page: Data(page.replacingOccurrences(of: "\"x", with: "\"\(listing.count)-").utf8)) }
        XCTAssertEqual(listing.count, TodoistCompleted.ceiling)
        XCTAssertTrue(listing.reachedCeiling)
    }

    // MARK: Rule 3: told to wait

    func testRule3_HowLongTodoistAsksHITListToWait() {
        let now = Fixed.now
        XCTAssertEqual(TodoistCompleted.retryAfter(header: "12", body: Data(), now: now), 12)
        XCTAssertEqual(TodoistCompleted.retryAfter(header: "Wed, 21 Oct 2026 14:30:30 GMT", body: Data(), now: now), 30)
        XCTAssertEqual(TodoistCompleted.retryAfter(header: nil, body: Data(#"{"error_extra":{"retry_after":7}}"#.utf8), now: now), 7)
        XCTAssertEqual(TodoistCompleted.retryAfter(header: nil, body: Data(#"{"retry_after":"9"}"#.utf8), now: now), 9)
        XCTAssertNil(TodoistCompleted.retryAfter(header: nil, body: Data("{}".utf8), now: now))
        XCTAssertNil(TodoistCompleted.retryAfter(header: "soon", body: Data(), now: now))
        XCTAssertEqual(TodoistCompleted.longestWait, 60)
        XCTAssertEqual(TodoistCompleted.mostWaits, 5)
    }

    // MARK: Rule 4: one entry, one completed task

    func testRule4_OneEntryOneCompletedTaskWithTodoistsMomentAndItsOwnFields() throws {
        var source = item("a", "Send the slides\nto the team", priority: 4, labels: ["Focus"], deadline: "2026-10-03")
        source.description = "  The deck from Monday  "
        source.durationAmount = 45
        source.responsibleUID = "sam"
        var a = account(labels: [A.Label(id: "l", name: "Focus")])
        a.collaborators = [A.Collaborator(id: "sam", name: "Sam")]
        let p = plan(a, [done(source, at: "2026-10-02T16:45:30.123456Z", added: "2026-09-28T09:00:00Z")])
        let task = try completed(p, "Send the slides to the team")
        XCTAssertEqual(task.completedAt.map { $0.timeIntervalSince1970 } ?? 0,
                       Fixed.date(2026, 10, 2, 16, 45).timeIntervalSince1970 + 30.123456, accuracy: 0.000_001)
        XCTAssertEqual(task.addedAt, Fixed.date(2026, 9, 28, 9))
        XCTAssertEqual(task.priority, .p1)
        XCTAssertEqual(task.groupName, "Work")
        XCTAssertEqual(task.labels, ["Focus"])
        assertDate(task.deadline, 2026, 10, 3)
        XCTAssertEqual(task.notes, "The deck from Monday\nDuration in Todoist: 45 minutes\nAssigned in Todoist to Sam")
        XCTAssertNil(task.todoistID, "the record of open tasks is never written for a completion")
        XCTAssertEqual(task.completionKeys, ["a@\(TodoistCompleted.second(of: Fixed.date(2026, 10, 2, 16, 45).addingTimeInterval(30)))", "a"])
        XCTAssertTrue(p.tasks.isEmpty)
    }

    // MARK: Rule 5: its date

    func testRule5_ATaskThatDidNotRepeatKeepsTodoistsDueExactly() throws {
        let p = plan(account(), [
            done(item("d", "A day", due: .init(date: "2026-09-30", string: "Sep 30")), at: "2026-10-01T10:00:00Z"),
            done(item("f", "A floating time", due: .init(date: "2026-09-30T08:15:00", string: "Sep 30 8:15")), at: "2026-10-01T10:00:00Z"),
            done(item("z", "A time in Tokyo", due: .init(date: "2026-09-30T01:00:00Z", timezone: "Asia/Tokyo", string: "Sep 30 10am")),
                 at: "2026-10-01T10:00:00Z"),
            done(item("u", "No date it can read", due: .init(date: "someday", string: "someday")), at: "2026-10-01T10:00:00Z"),
        ])
        let day = try completed(p, "A day")
        assertDate(day.due, 2026, 9, 30)
        XCTAssertFalse(day.hasDueTime)
        let floating = try completed(p, "A floating time")
        assertDate(floating.due, 2026, 9, 30, 8, 15)
        XCTAssertTrue(floating.hasDueTime)
        let tokyo = try completed(p, "A time in Tokyo")
        XCTAssertEqual(tokyo.due, Fixed.date(2026, 9, 30, 1), "the moment, whatever this device's zone")
        let unread = try completed(p, "No date it can read")
        XCTAssertNil(unread.due)
        XCTAssertEqual(unread.notes, "Todoist date: someday")
    }

    func testRule5_ACompletionOfARepeatingTaskHasNoDateAndNoRepeat() throws {
        let water = item("w", "Water the plants", due: .init(date: "2026-10-24", string: "every 3 days", lang: "en", isRecurring: true))
        let p = plan(account([water]), [done(water, at: "2026-10-18T07:00:00Z"), done(water, at: "2026-10-15T07:00:00Z")])
        XCTAssertEqual(p.completed.count, 2)
        for task in p.completed {
            XCTAssertNil(task.due)
            XCTAssertFalse(task.hasDueTime)
            XCTAssertNil(task.recurrence)
            XCTAssertTrue(task.isRepeatCompletion)
            XCTAssertEqual(task.notes, "Repeated in Todoist: every 3 days")
        }
        XCTAssertEqual(p.completed.map(\.completedAt), [Fixed.date(2026, 10, 15, 7), Fixed.date(2026, 10, 18, 7)], "oldest first")
    }

    func testRule5_NoCompletedTaskThisImportMakesEverRepeats() {
        var entries: [TodoistCompletedEntry] = []
        let words = ["every day", "every 2 weeks at 9am", "every! 3 days", "every monday", "every month on the 28th", "ev weekday"]
        for (n, w) in words.enumerated() {
            entries.append(done(item("r\(n)", "Repeat \(n)", due: .init(date: "2026-10-\(10 + n)", string: w, lang: "en", isRecurring: true)),
                                at: "2026-10-0\(n + 1)T10:00:00Z"))
            entries.append(done(item("n\(n)", "Once \(n)", due: .init(date: "2026-10-\(10 + n)", string: w)), at: "2026-10-0\(n + 1)T10:00:00Z"))
        }
        let p = plan(account(), entries)
        XCTAssertEqual(p.completed.count, 12)
        XCTAssertTrue(p.completed.allSatisfy { $0.recurrence == nil }, "no completed task repeats")
    }

    // MARK: Rule 6: its Group

    func testRule6_TheGroupItsProjectHasHereByTheOpenImportsNaming() throws {
        var a = account(projects: [
            A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
            A.Project(id: "work", name: "Work", childOrder: 1),
            A.Project(id: "admin", name: "Admin", parentID: "work", childOrder: 1),
            A.Project(id: "side", name: "Side", childOrder: 2),
            A.Project(id: "side-admin", name: "Admin", parentID: "side", childOrder: 1),
            A.Project(id: "old", name: "Old flat", childOrder: 3, isArchived: true),
        ])
        a.archivedProjects["taxes"] = "2019 Taxes"
        a.projects.append(A.Project(id: "gone", name: "Gone project", isDeleted: true))
        let existing = TodoistExisting(groupNames: ["Side"], brought: .init(groups: ["work": "Day job"]))
        let p = plan(a, [
            done(item("1", "In the Inbox", project: "inbox"), at: "2026-10-01T10:00:00Z"),
            done(item("2", "In a renamed Group", project: "work"), at: "2026-10-01T10:00:01Z"),
            done(item("3", "In a nested project", project: "side-admin"), at: "2026-10-01T10:00:02Z"),
            done(item("4", "In an archived project", project: "old"), at: "2026-10-01T10:00:03Z"),
            done(item("5", "In an archived listing's project", project: "taxes"), at: "2026-10-01T10:00:04Z"),
            done(item("6", "In a deleted project", project: "gone"), at: "2026-10-01T10:00:05Z"),
            done(item("7", "In a project Todoist did not send", project: "p-missing"), at: "2026-10-01T10:00:06Z"),
        ], existing: existing)
        XCTAssertNil(try completed(p, "In the Inbox").groupName)
        XCTAssertEqual(try completed(p, "In the Inbox").notes, "")
        XCTAssertEqual(try completed(p, "In a renamed Group").groupName, "Day job", "the Group the record says, renamed since")
        // With a record here the run makes no Group (data review 1): "Side / Admin" is not here, so it is named instead.
        XCTAssertNil(try completed(p, "In a nested project").groupName)
        XCTAssertEqual(try completed(p, "In a nested project").notes, "Was in: Admin")
        XCTAssertNil(try completed(p, "In an archived project").groupName)
        XCTAssertEqual(try completed(p, "In an archived project").notes, "Was in: Old flat")
        XCTAssertEqual(try completed(p, "In an archived listing's project").notes, "Was in: 2019 Taxes")
        XCTAssertEqual(try completed(p, "In a deleted project").notes, "Was in: Gone project")
        XCTAssertNil(try completed(p, "In a project Todoist did not send").groupName)
        XCTAssertEqual(try completed(p, "In a project Todoist did not send").notes, "", "its name is not known")
        XCTAssertEqual(p.completedReport?.withoutGroup, 5)

        // A first import (no record) makes the open part's Groups in the same run: the completed task goes into the
        // Group its project becomes, by the open import's own naming (rule 17).
        let first = plan(a, [done(item("3", "In a nested project", project: "side-admin"), at: "2026-10-01T10:00:02Z")],
                         existing: TodoistExisting(groupNames: ["Side"]))
        XCTAssertEqual(try completed(first, "In a nested project").groupName, "Side / Admin", "the open import's own naming")
    }

    func testRule6_ThisImportMakesNoGroup() {
        let a = account(projects: [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "old", name: "Old", isArchived: true)])
        let without = TodoistAccountMapping.plan(a, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        let p = plan(a, [done(item("1", "Done", project: "old"), at: "2026-10-01T10:00:00Z")])
        XCTAssertEqual(p.groupsToMake, without.groupsToMake)
        XCTAssertEqual(p.projects, without.projects)
    }

    // MARK: Rule 7: its labels

    func testRule7_LabelsThatExistHereAreWornAndTheRestNamedInOneLine() throws {
        let a = account([item("o", "Open", labels: ["Errands"])], labels: [A.Label(id: "l1", name: "Focus"), A.Label(id: "l2", name: "Errands")])
        let existing = TodoistExisting(labelNames: ["home"])
        let p = plan(a, [done(item("1", "Done", labels: ["Home", "errands", "waiting", "Old one", "Focus"]), at: "2026-10-01T10:00:00Z")],
                     existing: existing)
        let task = try completed(p, "Done")
        XCTAssertEqual(task.labels, ["home", "Errands", "Focus"], "here already, or made by the open part of this run")
        XCTAssertEqual(task.notes, "Labels in Todoist: waiting, Old one")
        XCTAssertFalse(p.labelsToMake.contains("waiting"), "no label is made for a completed task")
        XCTAssertEqual(p.completedReport?.labelsNotHere, ["waiting", "Old one"])
        XCTAssertEqual(p.completedReport?.tasksWithLabelsNotHere, 1)
    }

    func testRule7_ACompletedTaskWearingFlipboardIsNeverASwitch() throws {
        let existing = TodoistExisting(labelNames: [FlipboardSwitch.labelName])
        let switchy = item("f", "Brush the dog", due: .init(date: "2026-10-22", string: "every day", lang: "en", isRecurring: true),
                           labels: ["flipboard"])
        let p = plan(account(), [done(switchy, at: "2026-10-20T08:00:00Z"), done(item("g", "Once", labels: ["flipboard"]), at: "2026-10-20T08:00:00Z")],
                     existing: existing)
        XCTAssertEqual(p.completed.count, 2)
        for task in p.completed {
            XCTAssertEqual(task.labels, ["flipboard"])
            XCTAssertNil(task.recurrence)
            XCTAssertFalse(FlipboardSwitch.isMember(isRecurring: task.recurrence != nil, isCompleted: true, labelNames: task.labels))
            XCTAssertFalse(FlipboardSwitch.isMember(isRecurring: task.recurrence != nil, isCompleted: false, labelNames: task.labels),
                           "not even reopened: it does not repeat")
        }
    }

    // MARK: Rule 8: sub-tasks

    func testRule8_EverySubTaskIsATaskOfItsOwnUnderItsParent() throws {
        let parentOpen = item("p", "Groceries")
        let p = plan(account([parentOpen]), [
            done(item("c1", "Butter", parent: "p"), at: "2026-10-01T10:00:00Z"),
            done(item("pp", "Plan the party", project: "home"), at: "2026-10-02T10:00:00Z"),
            done(item("c2", "Send the invitations", project: "home", parent: "pp"), at: "2026-10-01T09:00:00Z"),
            done(item("c3", "Orphan", parent: "unknown"), at: "2026-10-01T09:00:00Z"),
        ])
        XCTAssertEqual(try completed(p, "Butter").notes, "Under: Groceries")
        XCTAssertEqual(try completed(p, "Send the invitations").notes, "Under: Plan the party")
        XCTAssertEqual(try completed(p, "Orphan").notes, "")
        XCTAssertTrue(p.completed.allSatisfy { $0.checklist.isEmpty }, "no checklist line is built")
        XCTAssertEqual(p.completed.count, 4)
    }

    func testRule6And8_WasInThenUnderFirstInTheNotes() throws {
        let a = account(projects: [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "old", name: "Old", isArchived: true)])
        var child = item("c", "Child", project: "old", parent: "p")
        child.description = "Its own words"
        let p = plan(a, [done(item("p", "Parent", project: "old"), at: "2026-10-01T10:00:00Z"), done(child, at: "2026-10-01T09:00:00Z")])
        XCTAssertEqual(try completed(p, "Child").notes, "Was in: Old\nUnder: Parent\nIts own words")
    }

    // MARK: Rule 9: sections

    func testRule9_ASectionIsItsLabelWhereThatLabelIsHereOtherwiseANote() throws {
        let sections = [A.Section(id: "s1", name: "This week", projectID: "work"), A.Section(id: "s2", name: "Later", projectID: "work"),
                        A.Section(id: "s3", name: "Gone", projectID: "work", isDeleted: true)]
        let a = account([item("o", "Open in this week", section: "s1")], sections: sections)
        let entries = [done(item("1", "Done this week", section: "s1"), at: "2026-10-01T10:00:00Z"),
                       done(item("2", "Done later", section: "s2"), at: "2026-10-01T10:00:00Z"),
                       done(item("3", "Done in a deleted section", section: "s3"), at: "2026-10-01T10:00:00Z")]
        let on = plan(a, entries)
        XCTAssertEqual(try completed(on, "Done this week").labels, ["This week"], "the open part makes the section's label")
        XCTAssertEqual(try completed(on, "Done later").labels, [])
        XCTAssertEqual(try completed(on, "Done later").notes, "Section in Todoist: Later")
        XCTAssertEqual(try completed(on, "Done in a deleted section").notes, "")
        let off = plan(a, entries, sectionsAsLabels: false)
        XCTAssertEqual(try completed(off, "Done this week").labels, [])
        XCTAssertEqual(try completed(off, "Done this week").notes, "Section in Todoist: This week")
    }

    // MARK: Rule 10: comments

    func testRule10_CommentsStayInTodoistAndThePreviewSaysSo() {
        let p = plan(account(), [done(item("1", "Done"), at: "2026-10-01T10:00:00Z")])
        XCTAssertTrue(p.completedNotes.contains("Comments on completed tasks stay in Todoist."))
    }

    // MARK: Rule 12: nothing twice, by the record

    func testRule12_ACompletionIsItsTaskAndItsMomentAndTheOpenTasksIdHidesNone() {
        let water = item("w", "Water the plants", due: .init(date: "2026-10-24", string: "every 3 days", lang: "en", isRecurring: true))
        let first = done(water, at: "2026-10-18T07:00:00Z"), second = done(water, at: "2026-10-15T07:00:00.900Z")
        XCTAssertEqual(first.momentKey, "w@\(Int64(Fixed.date(2026, 10, 18, 7).timeIntervalSince1970))")
        XCTAssertEqual(second.momentKey, "w@\(Int64(Fixed.date(2026, 10, 15, 7).timeIntervalSince1970))", "to the second")
        XCTAssertEqual(first.keys(repeats: true), [first.momentKey])
        let once = done(item("x", "Once"), at: "2026-10-18T07:00:00Z")
        XCTAssertEqual(once.keys(repeats: false), [once.momentKey, "x"], "a task that did not repeat is its id too")
        // The open task was brought before: its id is in the record of open tasks, and hides none of its completions.
        let existing = TodoistExisting(brought: .init(taskIDs: ["w"], completionKeys: [first.momentKey]))
        let p = plan(account([water]), [first, second], existing: existing)
        XCTAssertEqual(p.completed.map(\.completionKeys), [[second.momentKey]], "only the completion not brought before")
        XCTAssertEqual(p.completedReport?.alreadyBrought, 1)
        XCTAssertTrue(p.tasks.isEmpty, "the open task is already here and not touched")
        // With a record here the run writes completed tasks only (data review 1): the open part is not planned.
        XCTAssertEqual(p.completedReport?.completedOnly, true)
        XCTAssertEqual(p.completedReport?.openTasksNew, 0)
    }

    func testRule12_DeletedHereSinceIsNotBroughtAgain() {
        let once = done(item("x", "Once"), at: "2026-10-18T07:00:00Z")
        let p = plan(account(), [once], existing: TodoistExisting(brought: .init(deletedCompletionKeys: ["x"])))
        XCTAssertTrue(p.completed.isEmpty)
        XCTAssertEqual(p.completedReport?.deletedHereSince, 1)
    }

    // MARK: Rule 13: brought open, completed since

    func testRule13_ATaskBroughtOpenAndCompletedInTodoistSinceIsAlreadyHereDeletedIncluded() {
        let entries = [done(item("a", "Brought open"), at: "2026-10-18T07:00:00Z"),
                       done(item("b", "Brought open, deleted here"), at: "2026-10-18T07:00:00Z")]
        let p = plan(account(), entries, existing: TodoistExisting(brought: .init(taskIDs: ["a"], deletedTaskIDs: ["b"])))
        XCTAssertTrue(p.completed.isEmpty)
        XCTAssertEqual(p.completedReport?.broughtOpen, 1)
        XCTAssertEqual(p.completedReport?.deletedHereSince, 1)
        XCTAssertTrue(p.leftBehindText.hasSuffix("Completed in Todoist since they were brought open (here as you left them):\n- Brought open"),
                      "the copy names it, so he can tick it off here")
    }

    func testRule13_OneOpenInTodoistAgainIsNotACompletedTask() {
        let reopened = item("r", "Reopened")
        let p = plan(account([reopened]), [done(reopened, at: "2026-10-18T07:00:00Z")])
        XCTAssertTrue(p.completed.isEmpty)
        XCTAssertEqual(p.tasks.map(\.title), ["Reopened"], "it comes as Todoist has it now: open")
        XCTAssertEqual(p.completedReport?.stillOpen, 1)
    }

    func testRule11_OneDeletedInTodoistIsLeftThereAsTheOpenImportLeavesIt() {
        var gone = item("g", "Deleted there")
        gone.isDeleted = true
        let p = plan(account(), [done(gone, at: "2026-10-01T07:00:00Z"), done(item("k", "Kept"), at: "2026-10-01T07:00:00Z")])
        XCTAssertEqual(p.completed.map(\.title), ["Kept"])
        XCTAssertEqual(p.completedReport?.deletedInTodoist, 1)
        XCTAssertTrue(p.leftBehindText.contains("Completed tasks deleted in Todoist, left there: 1"))
    }

    func testRule13_ATaskThatDidNotRepeatCompletedTwiceComesOnceWithItsLastCompletion() throws {
        let x = item("x", "Twice")
        let p = plan(account(), [done(x, at: "2026-10-01T07:00:00Z"), done(x, at: "2026-10-09T07:00:00Z")])
        XCTAssertEqual(p.completed.count, 1)
        XCTAssertEqual(try completed(p, "Twice").completedAt, Fixed.date(2026, 10, 9, 7))
        XCTAssertEqual(p.completedReport?.completedAgain, 1)
    }

    // MARK: Rule 14: with no record

    func testRule14_ACompletedTaskOfTheSameTitleAndSecondIsAlreadyHere() {
        let entries = [done(item("a", "Pay the plumber"), at: "2026-10-18T07:00:00.700Z"),
                       done(item("b", "Pay the plumber"), at: "2026-10-18T07:00:01Z"),
                       done(item("c", "Pay the gardener"), at: "2026-10-18T07:00:00Z")]
        var existing = TodoistExisting()
        existing.completedTasks = [.init(title: "  PAY THE PLUMBER ", completedAt: Fixed.date(2026, 10, 18, 7).addingTimeInterval(0.4))]
        let p = plan(account(), entries, existing: existing)
        XCTAssertEqual(p.completed.map(\.title), ["Pay the gardener", "Pay the plumber"], "another second is another completion")
        XCTAssertEqual(p.completed.last?.completedAt, Fixed.date(2026, 10, 18, 7, 0).addingTimeInterval(1))
        XCTAssertEqual(p.completedReport?.sameTitleAndMoment, 1)
    }

    func testRule14_ASecondIsCountedAsICloudKeepsIt() {
        // iCloud keeps milliseconds: 07:00:00.9996 is kept as 07:00:01.000, and is that second on both sides.
        let base = Fixed.date(2026, 10, 18, 7).timeIntervalSince1970
        XCTAssertEqual(TodoistCompleted.second(of: Date(timeIntervalSince1970: base + 0.9996)), Int64(base) + 1)
        XCTAssertEqual(TodoistCompleted.second(of: Date(timeIntervalSince1970: base + 1.0)), Int64(base) + 1)
        XCTAssertEqual(TodoistCompleted.second(of: Date(timeIntervalSince1970: base + 0.4)), Int64(base))
    }

    // MARK: Rule 15: the same completion twice in one read

    func testRule15_TheSameCompletionServedOnTwoPagesIsOne() throws {
        var listing = TodoistCompletedListing()
        let page1 = #"{"items":[{"id":"a","content":"A","completed_at":"2026-10-01T10:00:00Z"},{"id":"b","content":"B","completed_at":"2026-10-01T09:00:00Z"}],"next_cursor":"p.2"}"#
        let page2 = #"{"items":[{"id":"b","content":"B","completed_at":"2026-10-01T09:00:00.000000Z"},{"id":"c","content":"C","completed_at":"2026-10-01T08:00:00Z"}]}"#
        _ = try listing.add(page: Data(page1.utf8))
        _ = try listing.add(page: Data(page2.utf8))
        XCTAssertEqual(listing.entries.map(\.item.id), ["a", "b", "c"])
        XCTAssertEqual(listing.servedTwice, 1)
        // One that will not decode, served on two pages, is one unread.
        let bad = #"{"id":"bad","completed_at":"2026-10-01T07:00:00Z"}"#
        _ = try listing.add(page: Data("{\"items\":[\(bad)],\"next_cursor\":\"p.3\"}".utf8))
        _ = try listing.add(page: Data("{\"items\":[\(bad),\"not an object\"]}".utf8))
        XCTAssertEqual(listing.unread, 2, "the bad one once, the string once")
        let p = TodoistAccountMapping.plan(account(), existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(p.completed.count, 3)
        XCTAssertEqual(p.completedReport?.servedTwice, 1)
    }

    // MARK: Rule 16: the preview's lines

    func testRule16_ThePreviewSaysWhatCameAndWhatDidNotInOnePlainLineEach() {
        var a = account([item("w", "Water", due: .init(date: "2026-10-24", string: "every 3 days", lang: "en", isRecurring: true))],
                        projects: [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "work", name: "Work"),
                                   A.Project(id: "old", name: "Old", isArchived: true)])
        a.completedCount = 9
        let water = a.items[0]
        // He imported before (a record, the Group Work here): completed tasks only come, and the open task new in
        // Todoist is one line (data review 1).
        var existing = TodoistExisting(groupNames: ["Work"], brought: .init(completionKeys: ["here"]))
        existing.completedTasks = []
        var listing = listing([
            done(water, at: "2026-10-18T07:00:00Z"), done(water, at: "2026-10-15T07:00:00Z"),
            done(item("1", "In an archived project", project: "old"), at: "2026-10-01T10:00:00Z"),
            done(item("here", "Brought before"), at: "2026-10-01T10:00:00Z"),
            done(item("2", "With a gone label", labels: ["gone"]), at: "2026-10-01T10:00:00Z"),
        ])
        listing.unread = 2
        listing.stop = .toldToWait
        let p = TodoistAccountMapping.plan(a, existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(p.completedNotes, [
            "The read stopped after 5 completed tasks (Todoist asked HITList to wait): what was read can be imported now, and connecting again later brings the rest.",
            "4 completed tasks will come.",
            "1 open task is new in Todoist since your first import: switch completed tasks off to bring it.",
            "The oldest completion Todoist listed is from 1 Oct 2026.",
            "2 of them are completions of a task that repeats: each comes on its own, with no date and no repeat.",
            "1 comes without a Group: its project is archived, deleted or not here, and “Was in:” in the notes names it where Todoist did.",
            "1 is already here.",
            "1 task wears labels that are not here (gone): the names go in its notes, and no label is made.",
            "Comments on completed tasks stay in Todoist.",
            "2 completed tasks could not be read.",
            "Todoist counts 9 completed tasks in its active projects and 5 were read: its count covers active projects only, so the two can differ.",
        ])
        XCTAssertFalse(p.accountNotes.contains { $0.contains("completed tasks stay in Todoist") }, "the switch on, that line goes")
        XCTAssertTrue(p.leftBehindText.contains("Completed tasks read: 5"))
        XCTAssertTrue(p.leftBehindText.contains("Labels completed tasks wear that are not here: gone"))
        XCTAssertFalse(p.leftBehindText.contains("Completed tasks, left in Todoist"))
    }

    func testRule16_NoPastOccurrenceListedIsSaidWhenTheAccountRepeats() {
        let a = account([item("w", "Water", due: .init(date: "2026-10-24", string: "every 3 days", lang: "en", isRecurring: true))])
        let p = plan(a, [done(item("1", "Once"), at: "2026-10-01T10:00:00Z")])
        XCTAssertTrue(p.completedNotes.contains("Todoist listed no past completions of your repeating tasks: those stay in Todoist."))
        // Listed, but all here already (George's second connection): Todoist did list them, so the line is not said.
        let water = item("w", "Water", due: .init(date: "2026-10-24", string: "every 3 days", lang: "en", isRecurring: true))
        let done = done(water, at: "2026-10-18T07:00:00Z")
        let again = plan(account([water]), [done], existing: TodoistExisting(brought: .init(completionKeys: [done.momentKey])))
        XCTAssertTrue(again.completed.isEmpty)
        XCTAssertFalse(again.completedNotes.contains { $0.hasPrefix("Todoist listed no past completions") }, "\(again.completedNotes)")
        XCTAssertEqual(TodoistCompleted.number(4396), "4,396")
        XCTAssertEqual(TodoistCompleted.number(12), "12")
        XCTAssertEqual(TodoistCompleted.number(1_234_567), "1,234,567")
    }

    /// API review 3: "connecting again later brings the rest" only where it would (a stop, a wait, a failure for a while),
    /// never after a refusal or a ceiling, which a later read meets again.
    func testRule16_EachWayAReadStopsIsSaid() {
        var listing = TodoistCompletedListing()
        let later = "what was read can be imported now, and connecting again later brings the rest."
        let now = "what was read can be imported now."
        let cases: [(TodoistCompletedListing.Stop, String, String)] = [
            (.cancelled, "you stopped it", later), (.toldToWait, "Todoist asked HITList to wait", later),
            (.failed("HITList could not reach Todoist"), "HITList could not reach Todoist", later),
            (.refused("Todoist refused the request"), "Todoist refused the request", now),
            (.ceiling, "HITList reads at most 50,000 at a time", now),
            (.requestCeiling, "Todoist’s listing did not come to an end", now),
        ]
        for (stop, why, tail) in cases {
            listing.stop = stop
            let p = TodoistAccountMapping.plan(account(), existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar, completed: listing)
            XCTAssertEqual(p.completedNotes.first, "The read stopped after 0 completed tasks (\(why)): " + tail)
        }
    }

    func testRule17_OnlyCompletedTasksNewIsWorkToDo() {
        let p = plan(account(), [done(item("1", "Once"), at: "2026-10-01T10:00:00Z")])
        XCTAssertTrue(p.tasks.isEmpty)
        XCTAssertTrue(p.hasWork)
        XCTAssertFalse(p.isEmpty)
    }

    // MARK: The API review (round 39)

    /// Finding 1, as the supervisor ruled: someone else's completion is not his record. It stays in Todoist, counted.
    func testAPIReview1_SomeoneElsesCompletionStaysInTodoist() {
        var mine = done(item("m", "Mine"), at: "2026-10-01T10:00:00Z")
        mine.completedByUID = "me"
        var theirs = done(item("t", "Theirs"), at: "2026-10-01T11:00:00Z")
        theirs.completedByUID = "someone"
        let unsaid = done(item("u", "Not said"), at: "2026-10-01T12:00:00Z")
        let p = plan(account(), [mine, theirs, unsaid])
        XCTAssertEqual(p.completed.map(\.title), ["Mine", "Not said"])
        XCTAssertEqual(p.completedReport?.byOthers, 1)
        XCTAssertTrue(p.completedNotes.contains("1 task completed by someone else in Todoist stays there: HITList keeps your own record."))
        XCTAssertTrue(p.leftBehindText.contains("Completed by someone else, left in Todoist: 1"))
    }

    /// Finding 2, the reviewer's own case: an open repeating task and two of its completions listed with `due: null`.
    /// They are completions of a repeat; the preview's sentences do not contradict each other.
    func testAPIReview2_ARepeatsCompletionsListedWithNoDueAreStillCompletionsOfARepeat() throws {
        let r1 = item("r1", "Stretch", due: .init(date: "2026-10-22", string: "every day", lang: "en", isRecurring: true))
        let p = plan(account([r1]), [done(item("r1", "Stretch"), at: "2026-10-20T07:00:00Z"),
                                     done(item("r1", "Stretch"), at: "2026-10-19T07:00:00Z")])
        XCTAssertEqual(p.completed.count, 2)
        XCTAssertTrue(p.completed.allSatisfy { $0.isRepeatCompletion && $0.due == nil && $0.recurrence == nil })
        XCTAssertEqual(p.completed.first?.notes, "Repeated in Todoist: every day", "the open task's words")
        XCTAssertEqual(p.completedReport?.stillOpen, 0)
        XCTAssertEqual(p.completedReport?.completedAgain, 0)
        let notes = p.completedNotes
        XCTAssertTrue(notes.contains("2 of them are completions of a task that repeats: each comes on its own, with no date and no repeat."))
        XCTAssertFalse(notes.contains { $0.hasPrefix("Todoist listed no past completions") }, "\(notes)")
        XCTAssertFalse(notes.contains { $0.contains("reopened") }, "\(notes)")
        XCTAssertFalse(notes.contains { $0.contains("more than once") }, "\(notes)")
    }

    /// Finding 2: `completed_count` is the one documented signal of how many completions a repeat had.
    func testAPIReview2_TodoistsCountOfARepeatsCompletionsIsSaidBesideWhatWasListed() {
        var r1 = item("r1", "Stretch", due: .init(date: "2026-10-22", string: "every day", lang: "en", isRecurring: true))
        r1.completedCount = 40
        let listed = plan(account([r1]), [done(r1, at: "2026-10-20T07:00:00Z"), done(r1, at: "2026-10-19T07:00:00Z")])
        XCTAssertTrue(listed.completedNotes.contains("Todoist counts 40 completions of your repeating tasks and listed 2: Todoist did not list the other 38."),
                      "API review 2, F: not \"stay in Todoist\", which suggests they can be reached")
        let none = plan(account([r1]), [done(item("x", "Once"), at: "2026-10-01T10:00:00Z")])
        XCTAssertTrue(none.completedNotes.contains("Todoist counts 40 completions of your repeating tasks and listed 0: Todoist did not list the other 40."))
        XCTAssertFalse(none.completedNotes.contains { $0.hasPrefix("Todoist listed no past completions") }, "one line, never two")
        XCTAssertTrue(none.leftBehindText.contains("Completions of repeating tasks: Todoist counts 40, listed 0"))
    }

    /// Findings 10 and the documentation's own example, verbatim (tasks.md, `ItemSyncView`'s example): `checked: false` on a
    /// completed task, and a `parent_id` that is its own `id`.
    func testAPIReview10_TheDocumentationsOwnExampleObject() throws {
        let example = #"{"added_at": "2025-01-15T10:30:00Z", "added_by_uid": "1234567", "assigned_by_uid": "1234567", "checked": false, "child_order": 1, "completed_at": "2025-01-16T10:30:00Z", "completed_by_uid": "1234567", "completed_count": 3, "content": "Buy milk", "day_order": 1, "deadline": {"date": "2025-02-12", "lang": "en"}, "description": "Pick up organic milk", "due": {"date": "2025-02-12", "is_recurring": false, "lang": "en", "string": "tomorrow"}, "duration": {"amount": 30, "unit": "minute"}, "id": "6XGgmFVcrG5RRjVr", "is_collapsed": false, "is_deleted": false, "labels": ["priority"], "note_count": 0, "order_key": "a1V", "parent_id": "6XGgmFVcrG5RRjVr", "postponed_count": 1, "priority": 1, "project_id": "6XGgm6PHrGgMpCFX", "responsible_uid": "1234567", "section_id": "6fFPHV272WWh3gpW", "updated_at": "2025-01-17T10:30:00Z", "user_id": "1234567"}"#
        var listing = TodoistCompletedListing()
        _ = try listing.add(page: Data(("{\"items\":[" + example + "]}").utf8))
        XCTAssertEqual(listing.count, 1, "read, though its checked says false")
        let entry = listing.entries[0]
        XCTAssertEqual(entry.completedByUID, "1234567")
        XCTAssertEqual(entry.completedCount, 3)
        var a = account()
        a.user = A.User(id: "1234567", inboxProjectID: "inbox")
        let p = TodoistAccountMapping.plan(a, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        let task = try completed(p, "Buy milk")
        XCTAssertEqual(task.notes, "Pick up organic milk\nDuration in Todoist: 30 minutes\nLabels in Todoist: priority",
                       "no \"Under: Buy milk\": a parent that is itself is no parent")
        XCTAssertEqual(task.priority, .p4)
        assertDate(task.due, 2025, 2, 12)
        assertDate(task.deadline, 2025, 2, 12)
        XCTAssertEqual(task.completedAt, Fixed.date(2025, 1, 16, 10, 30))
        XCTAssertEqual(task.addedAt, Fixed.date(2025, 1, 15, 10, 30))
        XCTAssertEqual(p.completedReport?.byOthers, 0, "completed by the account's own user")
    }

    /// Findings 5, 6 and 8: a span the listing cut short, a workspace Todoist refused and the plan's gate are each said.
    func testAPIReview5To8_WhatLimitedTheReadIsSaid() throws {
        var listing = TodoistCompletedListing()
        listing.windowsCut = 1
        listing.workspacesSkipped = 2
        var a = account()
        a.planListsCompleted = false
        let p = TodoistAccountMapping.plan(a, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertTrue(p.completedNotes.contains("Todoist’s listing repeated itself in one of the three-month spans read, so completed tasks there may be missing."))
        XCTAssertTrue(p.completedNotes.contains("Todoist would not list the completed tasks of 2 team workspaces: theirs stay in Todoist."))
        XCTAssertTrue(p.completedNotes.contains("Todoist says this account’s plan does not open its completed tasks archive, which may limit what it listed."))
        // The account says which workspaces it is in and what its plan allows (sync/workspace.md, sync/user.md).
        let read = try A.read(sync: Data(#"""
        {"projects":[],"items":[],"workspaces":[{"id":"12","name":"Team","role":"MEMBER"},{"id":"13","name":"Gone","is_deleted":true},
         {"id":"14","name":"Left","role":null}],"user_plan_limits":{"current":{"plan_name":"free","completed_tasks":false},"next":null}}
        """#.utf8))
        XCTAssertEqual(read.workspaceIDs, ["12"])
        XCTAssertEqual(read.planListsCompleted, false)
        let item = try A.read(sync: Data(#"{"projects":[],"items":[{"id":"i","content":"C","completed_count":7}]}"#.utf8)).items[0]
        XCTAssertEqual(item.completedCount, 7)
    }

    /// API review 2, D: `workspaces` read in any shape: a list, an object of objects, an object holding a list.
    func testAPIReview2_WorkspacesInAnyShape() throws {
        func ids(_ workspaces: String) throws -> [String] {
            try A.read(sync: Data("{\"projects\":[],\"items\":[],\"workspaces\":\(workspaces)}".utf8)).workspaceIDs
        }
        XCTAssertEqual(try ids(#"[{"id":"1234","role":"MEMBER"}]"#), ["1234"])
        XCTAssertEqual(try ids(#"{"1234":{"id":"1234","name":"Team","role":"ADMIN"},"55":{"id":"55","role":null}}"#), ["1234"])
        XCTAssertEqual(try ids(#"{"items":[{"id":"9","role":"GUEST"}]}"#), ["9"])
        XCTAssertEqual(try ids(#"{"id":"7","role":"MEMBER"}"#), ["7"])
        XCTAssertEqual(try ids(#""not workspaces""#), [])
    }

    /// API review 2, F: the oldest completion listed, one line, from data already in hand.
    func testAPIReview2_TheOldestCompletionListedIsSaid() {
        let p = plan(account(), [done(item("a", "Old"), at: "2019-03-12T08:00:00Z"), done(item("b", "New"), at: "2026-10-01T10:00:00Z")])
        XCTAssertTrue(p.completedNotes.contains("The oldest completion Todoist listed is from 12 Mar 2019."))
        XCTAssertTrue(p.leftBehindText.contains("Oldest completion listed: 12 Mar 2019"))
        XCTAssertFalse(plan(account(), []).completedNotes.contains { $0.hasPrefix("The oldest completion") }, "nothing listed, nothing said")
    }

    /// The keys: a task that did not repeat is found by its id too, so it is one task however often it is listed; a
    /// repeat's completion is found by its moment only.
    func testRule12_ATaskThatDidNotRepeatIsOneTaskWhateverMomentItIsListedAt() {
        let first = done(item("x", "Once"), at: "2026-10-01T10:00:00Z")
        let later = done(item("x", "Once"), at: "2026-10-09T10:00:00Z")
        let p = plan(account(), [later], existing: TodoistExisting(brought: .init(completionKeys: Set(first.keys(repeats: false)))))
        XCTAssertTrue(p.completed.isEmpty)
        XCTAssertEqual(p.completedReport?.alreadyBrought, 1)
    }
}
