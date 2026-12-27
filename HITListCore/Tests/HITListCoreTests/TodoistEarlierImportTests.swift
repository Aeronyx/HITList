import XCTest
@testable import HITListCore

/// Brief 218: the preview's orange line, word for word, and which of the account's tasks count as open there; the planner
/// once every import has been undone; and what is already here standing in for one of Todoist's, never for two, with what
/// that leaves in Todoist said.
final class TodoistEarlierImportTests: XCTestCase {
    typealias A = TodoistAccount

    // MARK: The words

    func testTheLineSaysWhatStaysAndHowToTakeOverTheRest() {
        XCTAssertEqual(TodoistEarlierImport(open: 386, goneThere: 43, day: "Dec 2").line,
                       "386 open tasks from your import on Dec 2 stay as they are here, though 43 are no longer open in Todoist. Import only adds what’s new. To take over every change made there, first press “Undo last import” above.")
        XCTAssertEqual(TodoistEarlierImport(open: 1_386, goneThere: 1_043, day: nil, undos: 2).line,
                       "1,386 open tasks from your earlier imports stay as they are here, though 1,043 are no longer open in Todoist. Import only adds what’s new. To take over every change made there, first press “Undo last import” above, twice.")
    }

    func testNothingIsSaidOfZero() {
        XCTAssertEqual(TodoistEarlierImport(open: 386, day: "Dec 2").line,
                       "386 open tasks from your import on Dec 2 stay as they are here. Import only adds what’s new in Todoist. To take over every change made there, first press “Undo last import” above.")
        XCTAssertNil(TodoistEarlierImport(open: 0, goneThere: 0, day: nil, undos: 1).line, "nothing of an earlier import is left")
        XCTAssertNil(TodoistEarlierImport(open: 0, goneThere: 0, day: "Dec 2", undos: 3).line)
    }

    func testOneTaskIsSaidAsOne() {
        XCTAssertEqual(TodoistEarlierImport(open: 1, day: "Dec 2").line,
                       "1 open task from your import on Dec 2 stays as it is here. Import only adds what’s new in Todoist. To take over every change made there, first press “Undo last import” above.")
        XCTAssertEqual(TodoistEarlierImport(open: 1, goneThere: 1, day: "Dec 2").line,
                       "1 open task from your import on Dec 2 stays as it is here, though it is no longer open in Todoist. Import only adds what’s new. To take over every change made there, first press “Undo last import” above.")
        XCTAssertEqual(TodoistEarlierImport(open: 12, goneThere: 1, day: "Dec 2", undos: 3).line,
                       "12 open tasks from your import on Dec 2 stay as they are here, though 1 is no longer open in Todoist. Import only adds what’s new. To take over every change made there, first press “Undo last import” above, 3 times.")
    }

    /// Ticked or deleted here, or taken by an Undo cut short: how many are open there and will not come.
    func testWhatAnImportHereHoldsBackIsSaid() {
        XCTAssertEqual(TodoistEarlierImport(open: 386, goneThere: 43, heldBack: 25, day: "Dec 2", undos: 2).line,
                       "386 open tasks from your import on Dec 2 stay as they are here, though 43 are no longer open in Todoist. Import skips 25 more that are open there but not here. To take over every change made there, first press “Undo last import” above, twice.")
        XCTAssertEqual(TodoistEarlierImport(open: 386, heldBack: 1, day: "Dec 2").line,
                       "386 open tasks from your import on Dec 2 stay as they are here. Import skips 1 more that is open in Todoist but not here. To take over every change made there, first press “Undo last import” above.")
        XCTAssertEqual(TodoistEarlierImport(open: 0, heldBack: 1_041, day: "Dec 2").line,
                       "1,041 tasks open in Todoist are not open here, and Import skips them because of your import on Dec 2. To bring them, first press “Undo last import” above.")
        XCTAssertEqual(TodoistEarlierImport(open: 0, heldBack: 1).line,
                       "1 task open in Todoist is not open here, and Import skips it because of your earlier import. To bring it, first press “Undo last import” above.")
        XCTAssertEqual(TodoistEarlierImport(open: 0, heldBack: 8, undos: 3).line,
                       "8 tasks open in Todoist are not open here, and Import skips them because of your earlier imports. To bring them, first press “Undo last import” above, 3 times.")
    }

    /// With an import here and completed tasks asked for, Import adds completed tasks only: “what's new” would not be true.
    func testTheLineIsTrueWhileCompletedTasksAreAskedFor() {
        var earlier = TodoistEarlierImport(open: 386, goneThere: 43, day: "Dec 2", undos: 2)
        earlier.completedOnly = true
        XCTAssertEqual(earlier.line, "386 open tasks from your import on Dec 2 stay as they are here, though 43 are no longer open in Todoist. With completed tasks on, Import adds only those. To take over every change made there, first press “Undo last import” above, twice.")
        earlier.goneThere = 0
        XCTAssertEqual(earlier.line, "386 open tasks from your import on Dec 2 stay as they are here. With completed tasks on, Import adds only those. To take over every change made in Todoist, first press “Undo last import” above, twice.")
        earlier.heldBack = 25
        XCTAssertEqual(earlier.line, "386 open tasks from your import on Dec 2 stay as they are here. With completed tasks on, Import adds only those. 25 more are open in Todoist but not here. To take over every change made there, first press “Undo last import” above, twice.")
    }

    /// From Todoist's files, whose tasks no record knows: Import goes by their title and Group.
    func testAnImportFromFilesIsSaidAsWhatItIs() {
        XCTAssertEqual(TodoistEarlierImport(open: 4, byTitleOnly: 4, day: "Nov 3").line,
                       "4 open tasks from your import on Nov 3 stay as they are here. Any renamed or moved since comes again. To take over every change made in Todoist, first press “Undo last import” above.")
        XCTAssertEqual(TodoistEarlierImport(open: 1, byTitleOnly: 1, day: "Nov 3").line,
                       "1 open task from your import on Nov 3 stays as it is here. Renamed or moved since, it comes again. To take over every change made in Todoist, first press “Undo last import” above.")
        // Some from files and some from the account: “only adds what's new” is not said, since one of the four may come again.
        XCTAssertEqual(TodoistEarlierImport(open: 390, goneThere: 43, byTitleOnly: 4, undos: 2).line,
                       "390 open tasks from your earlier imports stay as they are here, though 43 are no longer open in Todoist. To take over every change made there, first press “Undo last import” above, twice.")
    }

    /// After Undo: what stayed of an import because he had added to it.
    func testWhatUndoKeptIsSaid() {
        XCTAssertEqual(TodoistEarlierImport(kept: 3).line,
                       "3 tasks stay as they are here, whatever Todoist has now: your own, or ones you had added to. “Copy what can’t come across” lists them.")
        XCTAssertEqual(TodoistEarlierImport(kept: 1).line,
                       "1 task stays as it is here, whatever Todoist has now: your own, or one you had added to. “Copy what can’t come across” lists it.")
        XCTAssertNil(TodoistEarlierImport(kept: 0).line)
        // Tasks of his own that an import had matched, renamed or moved since.
        XCTAssertEqual(TodoistEarlierImport(kept: 2, own: 2).line,
                       "2 tasks of your own stay as they are here, whatever Todoist has now. “Copy what can’t come across” lists them.")
        XCTAssertEqual(TodoistEarlierImport(kept: 1, own: 1).line,
                       "1 task of your own stays as it is here, whatever Todoist has now. “Copy what can’t come across” lists it.")
        XCTAssertEqual(TodoistEarlierImport(kept: 5, own: 2).line,
                       "5 tasks stay as they are here, whatever Todoist has now: your own, or ones you had added to. “Copy what can’t come across” lists them.")
    }

    // MARK: Open in Todoist

    private func item(_ id: String, _ project: String?, parent: String? = nil, section: String? = nil) -> A.Item {
        var item = A.Item(id: id, projectID: project, content: id)
        item.parentID = parent
        item.sectionID = section
        return item
    }

    private func account() -> A {
        var a = A()
        a.projects = [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "home", name: "Home"),
                      A.Project(id: "old", name: "Old", isArchived: true), A.Project(id: "gone", name: "Gone", isDeleted: true),
                      A.Project(id: "back", name: "Unarchived a minute ago")]
        a.archivedProjects = ["old": "Old", "listed": "Archived, listed only", "back": "Unarchived a minute ago"]
        a.sections = [A.Section(id: "s-gone", name: "Gone", projectID: "home", isDeleted: true),
                      A.Section(id: "s-old", name: "Old", projectID: "home", isArchived: true), A.Section(id: "s", name: "Now", projectID: "home")]
        return a
    }

    /// Open there is what the plan would bring: a sub-task too, a task of a project Todoist did not send too.
    func testWhatIsOpenInTodoistIsWhatThePlanWouldBring() {
        var a = account()
        var ticked = item("ticked", "home"), deleted = item("deleted", "home")
        ticked.checked = true
        deleted.isDeleted = true
        a.items = [item("plain", "inbox"), item("in-section", "home", section: "s"), item("parent", "home"), item("child", "home", parent: "parent"),
                   item("unsent", "nowhere"), item("none", nil), item("back", "back"),
                   ticked, item("under-ticked", "home", parent: "ticked"), item("deeper", "home", parent: "under-ticked"), deleted,
                   item("section-gone", "home", section: "s-gone"), item("section-old", "home", section: "s-old"),
                   item("archived", "old"), item("listed", "listed"), item("project-gone", "gone")]
        let open = TodoistAccountMapping.openItemIDs(in: a)
        XCTAssertEqual(open, ["plain", "in-section", "parent", "child", "unsent", "none", "back"])
        // The plan of a first import, asked the same: each open one is a task or a checklist line of it, and nothing else is.
        let plan = TodoistAccountMapping.plan(a, existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(Set(plan.tasks.compactMap(\.todoistID) + plan.tasks.flatMap(\.checklistTodoistIDs)), open)
        XCTAssertEqual(plan.account?.goneWithParentOrSection, 3)
    }

    /// A task of the answer that could not be read may be one of his: nothing is claimed of what is missing.
    func testAnAnswerNotReadWholeClaimsNothing() {
        var a = account()
        a.items = [item("plain", "inbox")]
        a.unread = ["reminders": 2]
        XCTAssertEqual(TodoistAccountMapping.openItemIDs(in: a), ["plain"])
        a.unread["tasks"] = 1
        XCTAssertNil(TodoistAccountMapping.openItemIDs(in: a))
    }

    // MARK: The plan once every import has been undone

    /// Completed tasks come with the open ones, in Groups that are made in the same run; while an import is here, they come
    /// alone (brief 188, data review 1).
    func testCompletedTasksComeWithTheOpenOnesOnlyOnceEveryImportIsUndone() {
        var a = account()
        a.items = [item("plain", "home")]
        var done = A.Item(id: "c1", projectID: "home", content: "Mow the lawn")
        done.checked = true
        var listing = TodoistCompletedListing()
        listing.add(TodoistCompletedEntry(item: done, completedAtText: "2026-11-10T10:00:00Z",
                                          completedAt: TodoistCompleted.moment("2026-11-10T10:00:00Z")!))
        var existing = TodoistExisting(groupNames: ["Work"], brought: .init(groups: ["work": "Work"]))
        let held = TodoistAccountMapping.plan(a, existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(held.tasks, [])
        XCTAssertEqual(held.completedReport?.completedOnly, true)
        XCTAssertEqual(held.completed.map(\.groupName), [nil])
        existing.brought.everyRunUndone = true
        let both = TodoistAccountMapping.plan(a, existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(both.tasks.map(\.title), ["plain"])
        XCTAssertEqual(both.completedReport?.completedOnly, false)
        XCTAssertEqual(both.completed.map(\.groupName), ["Home"])
    }

    /// Named for the copy: the tasks Undo kept, open in Todoist still or not, and his own that an import had matched by title
    /// and he has renamed since; one of the same title still is told as any other. While an import is here nothing of it.
    func testWhatStaysAsItIsIsNamedOnceEveryImportIsUndone() {
        var a = account()
        a.items = [item("shelf", "home"), item("new", "home"), item("Call the bank", "home"), item("Buy stamps", "home")]
        let here: [TodoistExisting.OpenTask] = [.init(title: "Fix the shelf", groupName: "Home", id: "row1", lines: ["mine"]),
                                                .init(title: "Return the drill", groupName: "Home", id: "row2", lines: ["mine"]),
                                                .init(title: "Ring the bank", groupName: "Home", id: "own1"), .init(title: "buy stamps", groupName: "home", id: "own2")]
        var existing = TodoistExisting(groupNames: ["Home"], openTasks: here, brought: .init(taskIDs: ["shelf", "drill", "Call the bank", "Buy stamps"]))
        existing.brought.rows = ["shelf": "row1", "drill": "row2", "Call the bank": "own1", "Buy stamps": "own2"]
        XCTAssertEqual(plan(a, existing).account?.keptTitles, [])
        XCTAssertEqual(plan(a, existing).account?.alreadyBrought, 3)
        existing.brought.everyRunUndone = true
        existing.brought.kept = ["row1", "row2"]
        let after = plan(a, existing)
        XCTAssertEqual(after.tasks.map(\.title), ["new"])
        XCTAssertEqual(after.account?.keptTitles, ["Fix the shelf", "Return the drill", "Ring the bank"])
        XCTAssertEqual(after.account?.keptOwn, 1)
        XCTAssertEqual(after.skipped.map(\.title), ["Buy stamps"])
        XCTAssertEqual(after.alreadyHereCount, 3)
        XCTAssertTrue(after.leftBehindText.contains("Tasks that stay as they are here (Todoist may have changed them since):\n- Fix the shelf\n- Return the drill\n- Ring the bank"), after.leftBehindText)
    }

    // MARK: One of his for one of Todoist's

    private func plan(_ a: A, _ existing: TodoistExisting) -> TodoistPlan {
        TodoistAccountMapping.plan(a, existing: existing, now: Fixed.now, calendar: Fixed.calendar)
    }

    private func laundries(_ n: Int) -> A {
        var a = account()
        a.items = (0..<n).map { var one = item("l\($0)", "home"); one.content = "Laundry"; one.childOrder = $0; return one }
        return a
    }

    func testOneTaskHereStandsInForOneOfTodoists() {
        let one = TodoistExisting.OpenTask(title: "laundry ", groupName: "home", id: "b"), two = TodoistExisting.OpenTask(title: "Laundry", groupName: "Home", id: "a")
        let p = plan(laundries(3), TodoistExisting(groupNames: ["Home"], openTasks: [one]))
        XCTAssertEqual([p.skipped.count, p.taskCount], [1, 2])
        XCTAssertEqual(p.titleMatches, ["l0": "b"])
        let both = plan(laundries(3), TodoistExisting(groupNames: ["Home"], openTasks: [one, two]))
        XCTAssertEqual([both.skipped.count, both.taskCount], [2, 1])
        XCTAssertEqual(both.titleMatches, ["l0": "a", "l1": "b"], "each for one, the same way each time")
        // Tied by the record to one still open there, it is not matched by title to another; to one that is gone there, it is.
        var tied = TodoistExisting(groupNames: ["Home"], openTasks: [one], brought: .init(taskIDs: ["l1"]))
        tied.brought.rows = ["l1": "b"]
        XCTAssertEqual(plan(laundries(3), tied).tasks.compactMap(\.todoistID), ["l0", "l2"])
        tied.brought.taskIDs = ["gone"]
        tied.brought.rows = ["gone": "b"]
        XCTAssertEqual(plan(laundries(3), tied).tasks.compactMap(\.todoistID), ["l1", "l2"])
        // The files' planner: the same.
        let file = TodoistProject(name: "Home", sections: [.init(name: nil, tasks: [TodoistTask(content: "Laundry"), TodoistTask(content: "Laundry")])])
        let files = TodoistMapping.plan([file], existing: TodoistExisting(groupNames: ["Home"], openTasks: [two]))
        XCTAssertEqual([files.skipped.count, files.taskCount], [1, 1])
    }

    /// A checklist line never stands in for a whole task, whatever an earlier version tied to it; for a sub-task it does. The
    /// whole one comes with its own lines, which that version had told by the same line here.
    func testAChecklistLineStandsInForASubTaskOnly() {
        var a = account()
        a.items = [item("desk", "home"), item("screws", "home", parent: "desk"), item("whole", "home"), item("part", "home", parent: "whole")]
        var existing = TodoistExisting(groupNames: ["Home"], openTasks: [.init(title: "desk", groupName: "Home", id: "row", lines: ["screws", "whole"])],
                                       brought: .init(taskIDs: ["desk", "screws", "whole", "part"]))
        existing.brought.rows = ["desk": "row", "screws": "line1", "whole": "line2", "part": "line2"]
        existing.brought.lineIDs = ["screws", "whole", "part"]
        for undone in [false, true] {
            existing.brought.everyRunUndone = undone
            let p = plan(a, existing)
            XCTAssertEqual(p.tasks.map(\.title), ["whole"])
            XCTAssertEqual(p.tasks.first?.checklist, ["part"])
            XCTAssertEqual(p.linesLeft, [])
        }
        // A task an import here brought and he made a line of another is not among `lineIDs`: it stays where he put it.
        existing.brought.lineIDs = ["screws"]
        existing.brought.rows["part"] = nil
        existing.brought.taskIDs.remove("part")
        XCTAssertEqual(plan(a, existing).tasks.map(\.title), ["part"], "only what is new under it")
    }

    /// 0.9.23 could tie two tasks of one title to one of his: one of them stands, the other comes, with its sub-tasks.
    func testTwoTiedToOneHereAreOneHereAndOneToCome() {
        var a = laundries(2)
        a.items.append(item("Whites", "home", parent: "l1"))
        let his = TodoistExisting.OpenTask(title: "Laundry", groupName: "Home", id: "row")
        var existing = TodoistExisting(groupNames: ["Home"], openTasks: [his], brought: .init(taskIDs: ["l0", "l1", "Whites"]))
        existing.brought.rows = ["l0": "row", "l1": "row", "Whites": "row"]
        let p = plan(a, existing)
        XCTAssertEqual(p.tasks.compactMap(\.todoistID), ["l1"])
        XCTAssertEqual(p.tasks.first?.checklist, ["Whites"])
        XCTAssertEqual(p.account?.alreadyBrought, 1)
        // Where another of his has that title, it is that one's.
        existing.openTasks.append(.init(title: "Laundry", groupName: "Home", id: "row2", lines: ["whites"]))
        let two = plan(a, existing)
        XCTAssertEqual(two.tasks, [])
        XCTAssertEqual(two.titleMatches, ["l1": "row2", "Whites": "row2"])
        XCTAssertEqual(two.linesLeft, [])
    }

    /// Whatever either is called now, a task stands for the one an import here made it from. Where that is gone, and for his
    /// own: the one of its title; else the first, if nothing else was ever tied to it but that one and sub-tasks; else none,
    /// since the tie could be a sub-task's whose task is gone, and a double can be seen where a task hidden cannot.
    func testATieIsSettledByWhatATaskWasMadeFromThenByItsTitle() {
        var a = laundries(2)
        a.items[0].content = "Laundry, whites"
        a.items[0].addedAt = "2026-11-01T08:00:00Z"
        a.items[1].addedAt = "2026-12-01T08:00:00Z"
        var existing = TodoistExisting(groupNames: ["Home"], openTasks: [.init(title: "Wash", groupName: "Home", id: "row")],
                                       brought: .init(taskIDs: ["l0", "l1", "gone"]))
        existing.brought.rows = ["l0": "row", "l1": "row", "gone": "row"]
        existing.brought.madeFrom = ["row": "l1"]
        XCTAssertEqual(plan(a, existing).tasks.compactMap(\.todoistID), ["l0"], "made from the other")
        existing.brought.madeFrom = ["row": "gone"]
        XCTAssertEqual(plan(a, existing).tasks.compactMap(\.todoistID), ["l1"], "made from one that is gone, then matched to both: the first stands")
        existing.brought.madeFrom = [:]
        XCTAssertEqual(plan(a, existing).tasks.compactMap(\.todoistID), ["l0", "l1"], "“gone” could have been their task")
        existing.brought.rowTitles = ["row": "laundry"]
        XCTAssertEqual(plan(a, existing).tasks.compactMap(\.todoistID), ["l0"], "the one of its title")
        // A sub-task told by its task's row, on its own in Todoist now: nothing here is it.
        a.items = [item("Groceries", "home"), item("Milk", "home", parent: "Groceries")]
        existing = TodoistExisting(groupNames: ["Home"], openTasks: [.init(title: "Groceries", groupName: "Home", id: "row")],
                                   brought: .init(taskIDs: ["Groceries", "Milk"]))
        existing.brought.rows = ["Groceries": "row", "Milk": "row"]
        XCTAssertEqual(plan(a, existing).linesLeft.map(\.lines), [["Milk"]])
        a.items[1].due = .init(date: "2026-12-30")
        XCTAssertEqual(plan(a, existing).tasks.map(\.title), ["Milk"])
        a.items[1].due = nil
        a.items[1].parentID = nil
        XCTAssertEqual(plan(a, existing).tasks.map(\.title), ["Milk"])
    }

    // MARK: Sub-tasks left in Todoist

    /// A task of his of the same title is here without them: said in the preview and named in the copy, at the import that
    /// matches it and at every later one; not the ones his own has.
    func testSubTasksOfATaskAlreadyHereAreSaidToStay() {
        var a = account()
        a.items = [item("Groceries", "home"), item("Milk", "home", parent: "Groceries"), item("Eggs", "home", parent: "Groceries"),
                   item("Bread", "home", parent: "Groceries")]
        let his = TodoistExisting.OpenTask(title: "Groceries", groupName: "Home", id: "row", lines: ["eggs"])
        let first = plan(a, TodoistExisting(groupNames: ["Home"], openTasks: [his]))
        XCTAssertEqual(first.linesLeft, [.init(id: "row", title: "Groceries", lines: ["Bread", "Milk"])])
        XCTAssertTrue(first.accountNotes.contains("2 sub-tasks of 1 task already here stay in Todoist. “Copy what can’t come across” lists them."), "\(first.accountNotes)")
        XCTAssertTrue(first.leftBehindText.contains("Sub-tasks left in Todoist (their task is already here):\n- Groceries: Bread; Milk"), first.leftBehindText)
        // The run records each against his task; the next plan knows them by that.
        var known = TodoistExisting(groupNames: ["Home"], openTasks: [his], brought: .init(taskIDs: Set(first.titleMatches.keys)))
        known.brought.rows = first.titleMatches
        let later = plan(a, known)
        XCTAssertEqual(later.linesLeft, first.linesLeft)
        XCTAssertEqual(later.account?.alreadyBrought, 2, "the task, and the line his own has")
        // One is one; none is not said.
        a.items.removeAll { $0.id == "Milk" }
        XCTAssertTrue(plan(a, known).accountNotes.contains("1 sub-task of 1 task already here stays in Todoist. “Copy what can’t come across” lists it."))
        a.items.removeAll { $0.id == "Bread" }
        XCTAssertNil(plan(a, known).linesLeftLine)
        // From the files, a line of the choices.
        var groceries = TodoistTask(content: "Groceries")
        groceries.children = [TodoistTask(content: "Milk")]
        let file = TodoistProject(name: "Home", sections: [.init(name: nil, tasks: [groceries])])
        XCTAssertTrue(TodoistMapping.plan([file], existing: TodoistExisting(groupNames: ["Home"], openTasks: [his])).choices.contains("1 sub-task of 1 task already here stays in Todoist."))
    }

    // MARK: What is said of the device and of an empty account

    func testAnotherDeviceIsNamedOnlyWhereNoImportIsHere() {
        let tasks = (0..<12).map { TodoistExisting.OpenTask(title: "Laundry", groupName: "Home", id: "\($0)") }
        var existing = TodoistExisting(groupNames: ["Home"], openTasks: tasks)
        XCTAssertTrue(plan(laundries(12), existing).secondDeviceWarning?.hasPrefix("No import from Todoist is on this device, yet 12 of the 12 tasks it would bring are already here.") == true)
        // One from Todoist's files is here: the record is empty, and this device has imported.
        existing.hasImport = true
        XCTAssertNil(plan(laundries(12), existing).secondDeviceWarning)
        XCTAssertEqual(plan(laundries(12), existing).skippedByTitleLine, "12 tasks already here under the same title and Group are skipped.")
    }

    func testNothingToImportIsSaidOfAnEmptyAccountOnly() {
        var a = A()
        a.projects = [A.Project(id: "inbox", name: "Inbox", isInbox: true), A.Project(id: "home", name: "Home")]
        XCTAssertTrue(TodoistAccountMapping.holdsNothing(a))
        a.unread = ["tasks": 8]
        XCTAssertFalse(TodoistAccountMapping.holdsNothing(a), "eight could not be read")
        a.unread = [:]
        var done = item("done", "home")
        done.checked = true
        a.items = [done]
        XCTAssertTrue(TodoistAccountMapping.holdsNothing(a))
        a.items.append(item("open", "home"))
        XCTAssertFalse(TodoistAccountMapping.holdsNothing(a))
        a.items = []
        a.labels = [A.Label(id: "1", name: "errand")]
        XCTAssertFalse(TodoistAccountMapping.holdsNothing(a))
    }
}
