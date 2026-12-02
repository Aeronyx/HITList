import XCTest
@testable import HITListCore

/// Brief 187: a whole account into the plan, a test named for each rule. The clock is `Fixed`: Wednesday 2026-10-21
/// 14:30 UTC, in UTC.
final class TodoistAccountMappingTests: XCTestCase {
    typealias A = TodoistAccount

    func item(_ id: String, _ content: String, project: String = "work", section: String? = nil, parent: String? = nil,
              order: Int = 0, priority: Int = 1, due: A.Due? = nil, labels: [String] = [], deadline: String? = nil,
              checked: Bool = false) -> A.Item {
        var item = A.Item(id: id, projectID: project, content: content)
        item.sectionID = section
        item.parentID = parent
        item.childOrder = order
        item.priority = priority
        item.due = due
        item.labels = labels
        item.deadline = deadline
        item.checked = checked
        return item
    }

    func account(_ items: [A.Item], projects: [A.Project]? = nil, sections: [A.Section] = [], labels: [A.Label] = [],
                 filters: [A.Filter] = [], reminders: [A.Reminder] = [], comments: [A.Comment] = []) -> A {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = projects ?? [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
                                        A.Project(id: "work", name: "Work", color: "blue", childOrder: 1)]
        account.items = items
        account.sections = sections
        account.labels = labels
        account.filters = filters
        account.reminders = reminders
        account.comments = comments
        return account
    }

    func plan(_ account: A, existing: TodoistExisting = TodoistExisting(), sectionsAsLabels: Bool = true) -> TodoistPlan {
        TodoistAccountMapping.plan(account, existing: existing, options: TodoistImportOptions(sectionsAsLabels: sectionsAsLabels),
                                   now: Fixed.now, calendar: Fixed.calendar)
    }

    func task(_ plan: TodoistPlan, _ title: String, file: StaticString = #filePath, line: UInt = #line) throws -> TodoistPlannedTask {
        try XCTUnwrap(plan.tasks.first { $0.title == title }, "no task \(title)", file: file, line: line)
    }

    // MARK: Rule 5

    func testRule5_DatesAreTodoistsAndTheWordsOnlyTheRepeat() throws {
        let p = plan(account([
            item("a", "Day", due: .init(date: "2026-10-27", string: "every monday", lang: "en", isRecurring: true)),
            item("b", "Floating", due: .init(date: "2026-10-22T09:15:00", string: "tomorrow 9:15")),
            item("c", "Unread", due: .init(date: "2026-10-23", string: "every other workday", lang: "en", isRecurring: true)),
            item("d", "Broken", due: .init(date: "someday", string: "someday")),
        ]))
        let day = try task(p, "Day")
        assertDate(day.due, 2026, 10, 27)
        XCTAssertEqual(day.recurrence, RecurrenceRule(frequency: .weekly, weekdays: [2]))
        let floating = try task(p, "Floating")
        assertDate(floating.due, 2026, 10, 22, 9, 15)
        XCTAssertTrue(floating.hasDueTime)
        let unread = try task(p, "Unread")
        assertDate(unread.due, 2026, 10, 23)
        XCTAssertNil(unread.recurrence)
        XCTAssertTrue(unread.notes.hasPrefix("Todoist repeat: every other workday"), "the words are the first line")
        XCTAssertEqual(p.unreadRepeats.map(\.title), ["Unread"])
        let broken = try task(p, "Broken")
        XCTAssertNil(broken.due)
        XCTAssertTrue(broken.notes.hasPrefix("Todoist date: someday"))
        XCTAssertEqual(p.unreadDates.map(\.title), ["Broken"])
    }

    // MARK: Rule 6

    func testRule6_ProjectsBecomeGroupsInTodoistsOrderWithTheNearestColour() throws {
        let projects = [
            A.Project(id: "inbox", name: "Inbox", isInbox: true),
            A.Project(id: "home", name: "Home", color: "lime_green", childOrder: 2),
            A.Project(id: "work", name: "Work", color: "berry_red", childOrder: 1),
            A.Project(id: "reports", name: "Reports", color: "grape", parentID: "work", childOrder: 1),
            A.Project(id: "q4", name: "Q4", color: "taupe", parentID: "reports", childOrder: 1),
            A.Project(id: "old", name: "Old house", isArchived: true),
        ]
        let p = plan(account([item("1", "In the inbox", project: "inbox"), item("2", "Deep", project: "q4")], projects: projects))
        XCTAssertEqual(p.projects.map(\.name), ["Inbox", "Work", "Reports", "Q4", "Home"], "the Inbox, then Todoist's tree in order")
        XCTAssertEqual(p.projects.map(\.depth), [0, 0, 1, 2, 0])
        XCTAssertEqual(p.projects.first?.destination, .inbox)
        XCTAssertEqual(p.projects.map(\.colorHex), [nil, TodoistColors.Palette.pink, TodoistColors.Palette.purple,
                                                    TodoistColors.Palette.brown, TodoistColors.Palette.green])
        XCTAssertEqual(p.groupsToMake, ["Work", "Reports", "Q4", "Home"], "every project, as Todoist has them")
        XCTAssertNil(try task(p, "In the inbox").groupName, "the Inbox project is HITList's Inbox")
        XCTAssertEqual(try task(p, "Deep").groupName, "Q4")
        XCTAssertEqual(p.account?.archivedProjects, ["Old house"], "archived projects stay in Todoist and are counted")
    }

    func testRule6_ANestedProjectIsParentSlashChildOnlyWhenItsNameCollides() throws {
        let projects = [
            A.Project(id: "inbox", name: "Inbox", isInbox: true),
            A.Project(id: "work", name: "Work", childOrder: 1), A.Project(id: "home", name: "Home", childOrder: 2),
            A.Project(id: "wa", name: "Admin", parentID: "work", childOrder: 1),
            A.Project(id: "ha", name: "Admin", parentID: "home", childOrder: 1),
            A.Project(id: "garden", name: "Garden", parentID: "home", childOrder: 2),
        ]
        let p = plan(account([item("1", "File taxes", project: "ha"), item("2", "Expenses", project: "wa"),
                              item("3", "Weed", project: "garden")], projects: projects))
        XCTAssertEqual(p.projects.map(\.name), ["Inbox", "Work", "Work / Admin", "Home", "Home / Admin", "Garden"])
        XCTAssertEqual(try task(p, "File taxes").groupName, "Home / Admin")
        XCTAssertEqual(try task(p, "Weed").groupName, "Garden", "its own name collides with nothing")
    }

    func testRule6_AnExistingGroupIsUsedAndARenamedOneFollowed() throws {
        let existing = TodoistExisting(groupNames: ["work"], brought: .init(groups: ["home": "House"]))
        let projects = [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "work", name: "Work", childOrder: 1),
                        A.Project(id: "home", name: "Home", childOrder: 2)]
        let p = plan(account([item("1", "A", project: "work"), item("2", "B", project: "home")], projects: projects), existing: existing)
        XCTAssertEqual(p.projects[1].destination, .existingGroup("work"))
        XCTAssertEqual(p.projects[2].destination, .existingGroup("House"), "the Group it went to before, renamed since")
        XCTAssertEqual(try task(p, "B").groupName, "House")
        XCTAssertEqual(p.groupsToMake, [])
    }

    // MARK: Rule 7

    func testRule7_TasksContentPriorityLabelsOrderDeadlineDurationAssignee() throws {
        var a = item("1", "Email @boss about Q4", order: 2, priority: 4, labels: ["Focus", "focus"], deadline: "2026-11-30")
        a.description = "Before Friday"
        a.durationAmount = 45
        a.durationUnit = "minute"
        a.responsibleUID = "u2"
        var b = item("2", "First by order", order: 1, priority: 2)
        b.responsibleUID = "me"
        var acct = account([a, b, item("3", "Done", checked: true)])
        acct.collaborators = [A.Collaborator(id: "u2", name: "Alex")]
        acct.completedCount = 40
        let p = plan(acct)
        XCTAssertEqual(p.tasks.map(\.title), ["First by order", "Email @boss about Q4"], "child_order; a title's @ is kept")
        let email = try task(p, "Email @boss about Q4")
        XCTAssertEqual(email.priority, .p1, "the API's 4 is p1")
        XCTAssertEqual(try task(p, "First by order").priority, .p3)
        XCTAssertEqual(email.labels, ["Focus"], "from the item's own list, each once")
        XCTAssertEqual(email.deadline, Fixed.date(2026, 11, 30))
        XCTAssertEqual(email.notes, "Before Friday\nDuration in Todoist: 45 minutes\nAssigned in Todoist to Alex")
        XCTAssertFalse(try task(p, "First by order").notes.contains("Assigned"), "assigned to the person: nothing said")
        XCTAssertNil(p.tasks.first { $0.title == "Done" }, "completed tasks stay in Todoist")
        XCTAssertEqual(p.account?.completedLeft, 40)
    }

    func testRule7_SectionsAreLabelsOrNotesByTheSwitch() throws {
        let sections = [A.Section(id: "s2", name: "Later", projectID: "work", order: 2), A.Section(id: "s1", name: "Now", projectID: "work", order: 1)]
        let items = [item("1", "Later thing", section: "s2"), item("2", "Now thing", section: "s1"), item("3", "Loose")]
        let labelled = plan(account(items, sections: sections))
        XCTAssertEqual(labelled.tasks.map(\.title), ["Loose", "Now thing", "Later thing"], "unsectioned first, then sections in order")
        XCTAssertEqual(try task(labelled, "Now thing").labels, ["Now"])
        let noted = plan(account(items, sections: sections), sectionsAsLabels: false)
        XCTAssertEqual(try task(noted, "Now thing").labels, [])
        XCTAssertTrue(try task(noted, "Now thing").notes.contains("Section in Todoist: Now"))
    }

    func testRule7_SubTasksAreChecklistLinesUnlessTheyHaveSomethingOfTheirOwnAReminderIncluded() throws {
        let items = [
            item("p", "Groceries", order: 1),
            item("c1", "Bread", parent: "p", order: 1), item("c1a", "Sourdough", parent: "c1", order: 1),
            item("c2", "Eggs", parent: "p", order: 2),
            item("c3", "Pick up the cake", parent: "p", order: 3, due: .init(date: "2026-10-24")),
            item("c4", "Call ahead", parent: "p", order: 4),
        ]
        let reminder = A.Reminder(id: "r", itemID: "c4", kind: .absolute, due: .init(date: "2026-10-23T09:00:00.000000Z"))
        let p = plan(account(items, reminders: [reminder]))
        let groceries = try task(p, "Groceries")
        XCTAssertEqual(groceries.checklist, ["Bread", "Bread › Sourdough", "Eggs"])
        XCTAssertEqual(groceries.checklistTodoistIDs, ["c1", "c1a", "c2"])
        XCTAssertEqual(p.tasks.map(\.title), ["Groceries", "Pick up the cake", "Call ahead"])
        XCTAssertTrue(try task(p, "Call ahead").notes.contains("Under: Groceries"), "a reminder is its own")
        XCTAssertEqual(p.subtasksAsTasks, 2)
        XCTAssertEqual(p.checklistLineCount, 3)
    }

    func testRule7_ATooLongTitleOrNotesIsShortenedAndCounted() throws {
        var long = item("1", String(repeating: "t", count: TaskLimits.titleCharacters + 20))
        long.description = String(repeating: "n", count: TaskLimits.notesCharacters + 5)
        let p = plan(account([long]))
        XCTAssertEqual(p.tasks.first?.title.count, TaskLimits.titleCharacters)
        XCTAssertEqual(p.tasks.first?.notes.count, TaskLimits.notesCharacters)
        XCTAssertEqual(p.account?.clampedTitles, 1)
        XCTAssertEqual(p.account?.clampedNotes, 1)
    }

    /// Round 2 (API review 7): an uncompletable task ("* ") keeps its labels, and its note uses Todoist's word.
    func testRule7_AnUncompletableTaskLosesItsStarAndKeepsItsLabels() throws {
        let p = plan(account([item("1", "* Spring cleaning", labels: ["home"])]))
        let heading = try task(p, "Spring cleaning")
        XCTAssertEqual(heading.labels, ["home"])
        XCTAssertTrue(heading.notes.contains("Uncompletable in Todoist"))
        XCTAssertTrue(p.choices.contains("1 uncompletable task comes in as an ordinary task."), "\(p.choices)")
    }

    // MARK: Rule 8

    func testRule8_RemindersIntoTheTwoFieldsAndThePlaceAndTheNotes() throws {
        let timed = item("t", "Standup", due: .init(date: "2026-10-22T09:00:00", string: "tomorrow 9am"))
        let reminders = [
            A.Reminder(id: "r1", itemID: "t", kind: .relative, minuteOffset: 15),
            A.Reminder(id: "r2", itemID: "t", kind: .relative, minuteOffset: 1440),
            A.Reminder(id: "r3", itemID: "t", kind: .absolute, due: .init(date: "2026-10-22T07:30:00.000000Z")),
            A.Reminder(id: "r4", itemID: "t", kind: .absolute, due: .init(date: "2026-10-22T08:00:00")),
            A.Reminder(id: "r5", itemID: "t", kind: .absolute, due: .init(date: "2026-10-20T08:00:00.000000Z")),
            A.Reminder(id: "r6", itemID: "t", kind: .location, name: "Office", trigger: "on_enter"),
            A.Reminder(id: "r7", itemID: "t", kind: .location, name: "Gym", trigger: "on_leave"),
        ]
        let p = plan(account([timed], reminders: reminders))
        let standup = try task(p, "Standup")
        XCTAssertEqual(standup.reminderOffsetMinutes, 15, "the first relative one")
        XCTAssertEqual(standup.reminderDate, Fixed.date(2026, 10, 22, 7, 30), "the first absolute one still to come")
        XCTAssertEqual(standup.locationName, "Office")
        XCTAssertTrue(standup.notes.contains("Also reminded in Todoist: 1 day before"))
        XCTAssertTrue(standup.notes.contains("Also reminded in Todoist: 22 Oct 2026, 08:00"))
        XCTAssertTrue(standup.notes.contains("Also reminded in Todoist: leaving Gym"))
        XCTAssertFalse(standup.notes.contains("20 Oct"), "one already past is dropped")
        let report = try XCTUnwrap(p.account)
        XCTAssertEqual([report.remindersAsOffset, report.remindersAsMoment, report.remindersAsPlace, report.remindersInNotes, report.remindersPast],
                       [1, 1, 1, 3, 1])
    }

    func testRule8_ARelativeReminderOnADayWithoutATimeIsANote() throws {
        let p = plan(account([item("d", "All day", due: .init(date: "2026-10-22"))],
                             reminders: [A.Reminder(id: "r", itemID: "d", kind: .relative, minuteOffset: 30)]))
        let allDay = try task(p, "All day")
        XCTAssertNil(allDay.reminderOffsetMinutes, "HITList's offset needs a time")
        XCTAssertTrue(allDay.notes.contains("Also reminded in Todoist: 30 minutes before"))
    }

    func testRule8_TimedTasksWithoutAReminderAndTheAutomaticReminderAreSaid() throws {
        var acct = account([item("a", "No reminder", due: .init(date: "2026-10-22T09:00:00")),
                            item("b", "Has one", due: .init(date: "2026-10-22T10:00:00"))],
                           reminders: [A.Reminder(id: "r", itemID: "b", kind: .relative, minuteOffset: 30)])
        acct.user?.autoReminder = 30
        let p = plan(acct)
        XCTAssertEqual(p.account?.timedWithoutReminder, 1)
        XCTAssertEqual(p.account?.autoReminderMinutes, 30)
    }

    // MARK: Rule 9

    func testRule9_EveryPersonalLabelWornOrNotWithItsColourAndOneHereKeepsItsOwn() throws {
        let labels = [A.Label(id: "l2", name: "someday", color: "grey", order: 2), A.Label(id: "l1", name: "Focus", color: "teal", order: 1),
                      A.Label(id: "l3", name: "Phone", color: "red", order: 3), A.Label(id: "l4", name: "gone", isDeleted: true)]
        let p = plan(account([item("1", "Call", labels: ["phone", "shared-one"])], labels: labels),
                     existing: TodoistExisting(labelNames: ["phone"]))
        XCTAssertEqual(p.labelsToMake, ["Focus", "someday", "shared-one"], "Todoist's order; one here is not made again")
        XCTAssertEqual(p.labelColors, ["focus": TodoistColors.Palette.teal, "someday": TodoistColors.Palette.gray])
        XCTAssertEqual(try task(p, "Call").labels, ["phone", "shared-one"], "the existing label's own spelling")
    }

    func testRule9_TheFlipboardLabelIsSaid() throws {
        let p = plan(account([item("1", "Brush teeth", labels: ["Flipboard"]), item("2", "Other")],
                             labels: [A.Label(id: "l", name: "Flipboard")]))
        XCTAssertEqual(p.account?.flipboardTasks, 1)
        XCTAssertNil(plan(account([item("1", "Other")])).account?.flipboardTasks)
    }

    // MARK: Rule 10

    func testRule10_FiltersTranslatedAreBroughtAndTheRestListedNeverHalfTranslated() throws {
        let filters = [
            A.Filter(id: "f1", name: "Urgent", query: "(today | overdue) & p1", color: "red", order: 1),
            A.Filter(id: "f2", name: "Two lists", query: "today, overdue", order: 2),
            A.Filter(id: "f3", name: "Work", query: "##Work & !#Inbox", order: 3),
            A.Filter(id: "f4", name: "Mine", query: "p2", order: 4),
            A.Filter(id: "f5", name: "Same", query: "p3", order: 5),
        ]
        let existing = TodoistExisting(filters: [.init(name: "mine", query: "p1"), .init(name: "Same", query: "p3")])
        let p = plan(account([item("1", "x")], filters: filters), existing: existing)
        XCTAssertEqual(p.filters.map(\.name), ["Urgent", "Work"])
        XCTAssertEqual(p.filters.first?.query, "( today | overdue ) & p1")
        XCTAssertEqual(p.filters.first?.colorHex, TodoistColors.Palette.red)
        XCTAssertEqual(p.filters.last?.query, "#Work & ! #Inbox")
        XCTAssertEqual(p.filtersLeft.map(\.name), ["Two lists", "Mine"])
        XCTAssertEqual(p.filtersLeft.first?.query, "today, overdue", "the query as Todoist had it")
        XCTAssertEqual(p.filtersAlreadyHere, 1, "the same name and query: skipped")
    }

    func testRule10_ADeadlineWithoutADateKeepsDueWordsOut() throws {
        let p = plan(account([item("1", "Only a deadline", deadline: "2026-11-01")],
                             filters: [A.Filter(id: "f", name: "Today", query: "today")]))
        XCTAssertEqual(p.filters, [])
        XCTAssertEqual(p.filtersLeft.map(\.name), ["Today"])
    }

    // MARK: Rule 11

    func testRule11_CommentsInOrderWithTheirDayAndAttachments() throws {
        let comments = [
            A.Comment(id: "c2", itemID: "1", content: "Second", postedAt: "2026-10-12T10:00:00.000000Z"),
            A.Comment(id: "c1", itemID: "1", content: "First", postedAt: "2025-11-12T10:00:00.000000Z"),
            A.Comment(id: "c3", itemID: "1", content: "", postedAt: "2026-10-13T10:00:00.000000Z", fileName: "plan.pdf",
                      fileURL: "https://example.com/plan.pdf"),
            A.Comment(id: "c4", itemID: "1", content: "Deleted", isDeleted: true),
        ]
        var withDescription = item("1", "Plan")
        withDescription.description = "Notes first"
        let p = plan(account([withDescription], comments: comments))
        XCTAssertEqual(try task(p, "Plan").notes,
                       "Notes first\n12 Nov 2025: First\n12 Oct: Second\n13 Oct: Attachment: plan.pdf https://example.com/plan.pdf")
    }

    // MARK: Rule 12

    func testRule12_NothingTwiceByIdEvenRenamedMovedOrCompletedHereAndTheTitleRuleStill() throws {
        let items = [item("p", "Groceries", order: 1), item("c1", "Bread", parent: "p", order: 1),
                     item("c2", "Milk (new)", parent: "p", order: 2), item("n", "New since", order: 2),
                     item("t", "Typed by hand too", order: 3)]
        let existing = TodoistExisting(openTasks: [.init(title: "typed by hand too", groupName: "work")],
                                       brought: .init(taskIDs: ["p", "c1"]))
        let p = plan(account(items), existing: TodoistExisting(groupNames: ["Work"], openTasks: existing.openTasks, brought: existing.brought))
        XCTAssertEqual(p.tasks.map(\.title), ["Milk (new)", "New since"])
        XCTAssertTrue(try task(p, "Milk (new)").notes.contains("Under: Groceries"), "new under what came before: a task of its own")
        XCTAssertEqual(p.account?.alreadyBrought, 2)
        XCTAssertEqual(p.skipped.map(\.title), ["Typed by hand too"])
    }

    func testRule12_ThePreviewCountsOnlyWhatWillBeMade() throws {
        let timed = item("t", "Standup", due: .init(date: "2026-10-22T09:00:00"), labels: ["flipboard"])
        let orphan = item("o", "Orphan", project: "unknown")
        let reminders = [A.Reminder(id: "r", itemID: "t", kind: .relative, minuteOffset: 15)]
        let existing = TodoistExisting(groupNames: ["Work"], openTasks: [.init(title: "standup", groupName: "work")],
                                       brought: .init(taskIDs: ["o"]))
        let p = plan(account([timed, orphan], labels: [A.Label(id: "l", name: "flipboard")], reminders: reminders), existing: existing)
        XCTAssertEqual(p.tasks, [])
        let report = try XCTUnwrap(p.account)
        XCTAssertEqual(report.tasksWithoutProject, 0, "the orphan came before")
        XCTAssertEqual(report.remindersAsOffset, 0, "the skipped task's reminder is not counted")
        XCTAssertEqual(report.flipboardTasks, 0)
        XCTAssertFalse(p.accountNotes.contains { $0.contains("switch") || $0.contains("did not send") || $0.hasPrefix("Reminders:") },
                       "\(p.accountNotes)")
    }

    func testRule12_FiltersBroughtBeforeAreNotBroughtAgain() {
        let p = plan(account([], filters: [A.Filter(id: "f", name: "Urgent", query: "p1")]),
                     existing: TodoistExisting(brought: .init(filterIDs: ["f"])))
        XCTAssertEqual(p.filters, [])
        XCTAssertEqual(p.filtersAlreadyHere, 1)
    }

    // MARK: Rule 3, in the preview

    func testUnreadEntriesAreNamedInThePlan() {
        var acct = account([item("1", "x")])
        acct.unread = ["reminders": 2]
        XCTAssertEqual(plan(acct).account?.unreadLines, ["2 reminders could not be read"])
    }

    func testATaskInAProjectNotReadComesToTheInboxSayingSo() throws {
        let p = plan(account([item("1", "Orphan", project: "unknown")]))
        let orphan = try task(p, "Orphan")
        XCTAssertNil(orphan.groupName)
        XCTAssertTrue(orphan.notes.contains("In Todoist, in a project Todoist did not send."))
        XCTAssertEqual(p.account?.tasksWithoutProject, 1)
    }

    func testATaskInAnArchivedProjectStaysThere() {
        var acct = account([item("1", "Old", project: "old")])
        acct.archivedProjects = ["old": "Old house"]
        XCTAssertEqual(plan(acct).tasks, [])
    }
}
