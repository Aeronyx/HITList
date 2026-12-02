import XCTest
@testable import HITListCore

/// Brief 188, round 3 (data review 2): a Group or label an earlier connection made, and he deleted here since, is not
/// made again and nothing is filed into it: in the open part of a run (0.9.21 made both again, empty, or with the new
/// tasks of that project in them) as in the completed part (which filed completed tasks into them).
final class TodoistDeletedHereTests: XCTestCase {
    typealias A = TodoistAccount

    func account() -> A {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
                            A.Project(id: "work", name: "Work", color: "blue", childOrder: 1),
                            A.Project(id: "home", name: "Home", color: "green", childOrder: 2)]
        var mow = A.Item(id: "t-mow", projectID: "home", content: "Mow the lawn")
        mow.labels = ["Errands"]
        var call = A.Item(id: "t-call", projectID: "work", content: "Call the bank")
        call.labels = ["Errands", "Focus"]
        account.items = [mow, call]
        account.labels = [A.Label(id: "l1", name: "Errands"), A.Label(id: "l2", name: "Focus")]
        account.filters = [A.Filter(id: "f1", name: "Home things", query: "#Home"),
                           A.Filter(id: "f2", name: "To run", query: "@Errands"),
                           A.Filter(id: "f3", name: "Deep work", query: "@Focus & #Work")]
        return account
    }

    /// After the first connection, he deleted the Group Home and the label Errands here; Work and Focus stay.
    var afterHisDeletions: TodoistExisting {
        TodoistExisting(groupNames: ["Work"], labelNames: ["Focus"],
                        brought: .init(groups: ["work": "Work"], labels: ["focus": "Focus"],
                                       deletedGroups: ["home"], deletedLabels: ["errands"]))
    }

    func testTheOpenPartMakesNeitherAgainAndFilesNothingIntoThem() throws {
        let p = TodoistAccountMapping.plan(account(), existing: afterHisDeletions, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.groupsToMake, [], "Home is not made again")
        XCTAssertEqual(p.labelsToMake, [], "nor Errands")
        XCTAssertEqual(p.projects.first { $0.todoistID == "home" }?.destination, .deletedHere("Home"))
        let mow = try XCTUnwrap(p.tasks.first { $0.title == "Mow the lawn" })
        XCTAssertNil(mow.groupName, "into the Inbox")
        XCTAssertEqual(mow.labels, [])
        XCTAssertEqual(mow.notes, "Labels in Todoist: Errands\nWas in: Home")
        let call = try XCTUnwrap(p.tasks.first { $0.title == "Call the bank" })
        XCTAssertEqual(call.groupName, "Work")
        XCTAssertEqual(call.labels, ["Focus"], "the label still here is worn")
        XCTAssertEqual(call.notes, "Labels in Todoist: Errands")
        // A filter naming either is not brought; one naming only what is here is.
        XCTAssertEqual(p.filters.map(\.name), ["Deep work"])
        XCTAssertEqual(Set(p.filtersLeft.map(\.reason)), ["its project “Home” is not one being brought",
                                                          "its label “Errands” was deleted here since"])
        XCTAssertEqual(p.account?.groupsDeletedHere, ["Home"])
        XCTAssertEqual(p.account?.labelsDeletedHere, ["Errands"])
        XCTAssertTrue(p.accountNotes.contains("A Group you deleted here since (Home) is not made again: 1 new task comes into your Inbox, with “Was in:” in its notes."), "\(p.accountNotes)")
        XCTAssertTrue(p.accountNotes.contains("A label you deleted here since (Errands) is not made again: 2 tasks that wear it in Todoist say so in their notes."), "\(p.accountNotes)")
        XCTAssertTrue(p.leftBehindText.contains("Groups deleted here since, not made again: Home"))
    }

    func testAGroupOrLabelOfThatNameHeMadeSinceIsUsedByName() {
        var existing = afterHisDeletions
        existing.groupNames.append("Home")
        existing.labelNames.append("errands")
        let p = TodoistAccountMapping.plan(account(), existing: existing, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.projects.first { $0.todoistID == "home" }?.destination, .existingGroup("Home"))
        XCTAssertEqual(p.tasks.first { $0.title == "Mow the lawn" }?.groupName, "Home")
        XCTAssertEqual(p.tasks.first { $0.title == "Mow the lawn" }?.labels, ["errands"])
        XCTAssertEqual(p.account?.groupsDeletedHere, [])
        XCTAssertEqual(p.account?.labelsDeletedHere, [])
    }

    func testASectionWhoseLabelWasDeletedIsANote() {
        var a = account()
        a.sections = [A.Section(id: "s1", name: "Garden", projectID: "work")]
        var weed = A.Item(id: "t-weed", projectID: "work", content: "Weed the beds")
        weed.sectionID = "s1"
        a.items.append(weed)
        var existing = afterHisDeletions
        existing.brought.deletedLabels.insert("garden")
        let p = TodoistAccountMapping.plan(a, existing: existing, now: Fixed.now, calendar: Fixed.calendar)
        let task = p.tasks.first { $0.title == "Weed the beds" }
        XCTAssertEqual(task?.labels, [])
        XCTAssertEqual(task?.notes, "Section in Todoist: Garden")
        XCTAssertFalse(p.labelsToMake.contains("Garden"))
    }

    func testACompletedTaskSaysWasInAndItsLabelsAndNothingIsMade() {
        var listing = TodoistCompletedListing()
        var item = A.Item(id: "c1", projectID: "home", content: "Rake leaves")
        item.labels = ["Errands", "Focus"]
        item.checked = true
        listing.add(TodoistCompletedEntry(item: item, completedAtText: "2026-10-01T10:00:00Z", completedAt: TodoistCompleted.moment("2026-10-01T10:00:00Z")!))
        // A first import's record (not empty): the completed part alone is written (data review 1).
        let p = TodoistAccountMapping.plan(account(), existing: afterHisDeletions, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(p.groupsToMake, [])
        XCTAssertEqual(p.labelsToMake, [])
        let done = p.completed.first
        XCTAssertNil(done?.groupName)
        XCTAssertEqual(done?.labels, ["Focus"])
        XCTAssertEqual(done?.notes, "Was in: Home\nLabels in Todoist: Errands")
    }
}
