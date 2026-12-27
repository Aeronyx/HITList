import XCTest
@testable import HITListCore

/// Brief 218: the planner once every import has been undone.
final class TodoistEarlierImportTests: XCTestCase {
    typealias A = TodoistAccount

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
