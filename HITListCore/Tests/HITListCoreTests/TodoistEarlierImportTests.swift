import XCTest
@testable import HITListCore

/// Brief 218: the preview's orange line while an earlier import is still here, word for word, and which of the account's
/// tasks count as open there; and the planner once every import has been undone.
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
}
