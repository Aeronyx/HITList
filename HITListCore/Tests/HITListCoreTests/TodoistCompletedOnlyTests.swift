import XCTest
@testable import HITListCore

/// Brief 188, round 3 (data review 1): connecting again to bring completed tasks never writes an open task. With a record
/// here, a run with the switch on writes only the completed tasks, counts what else is new in one line, and the button
/// names only what it writes; a first import (no record) still brings both (rule 17). A Todoist task matched to one of
/// his by title and Group is recorded against his from now on.
final class TodoistCompletedOnlyTests: XCTestCase {
    typealias A = TodoistAccount

    func account() -> A {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
                            A.Project(id: "work", name: "Work", color: "blue", childOrder: 1),
                            A.Project(id: "garden", name: "Garden", color: "green", childOrder: 2)]
        var call = A.Item(id: "t1", projectID: "work", content: "Call the bank")
        call.childOrder = 1
        let line = A.Item(id: "t1-line", projectID: "work", content: "Ask about the fee")
        var withLine = line
        withLine.parentID = "t1"
        var new = A.Item(id: "t2", projectID: "work", content: "Book the venue")
        new.childOrder = 2
        let seeds = A.Item(id: "t3", projectID: "garden", content: "Order seeds")
        account.items = [call, withLine, new, seeds]
        account.labels = [A.Label(id: "l1", name: "Focus"), A.Label(id: "l2", name: "Outdoors")]
        account.filters = [A.Filter(id: "f1", name: "Urgent", query: "p1")]
        return account
    }

    func listing() -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        var dig = A.Item(id: "c1", projectID: "garden", content: "Dig the bed")
        dig.labels = ["Outdoors", "Focus"]
        dig.checked = true
        listing.add(TodoistCompletedEntry(item: dig, completedAtText: "2026-10-01T10:00:00Z", completedAt: TodoistCompleted.moment("2026-10-01T10:00:00Z")!))
        var memo = A.Item(id: "c2", projectID: "work", content: "Send the memo")
        memo.checked = true
        listing.add(TodoistCompletedEntry(item: memo, completedAtText: "2026-10-02T10:00:00Z", completedAt: TodoistCompleted.moment("2026-10-02T10:00:00Z")!))
        return listing
    }

    /// He imported before (Work was made, "Focus" too); "Call the bank" is his own, matched by title and Group.
    var hisStore: TodoistExisting {
        TodoistExisting(groupNames: ["Work"], labelNames: ["Focus"],
                        openTasks: [.init(title: "Call the bank", groupName: "Work", id: "B-his"),
                                    .init(title: "call the bank ", groupName: "work", id: "A-his")],
                        brought: .init(groups: ["work": "Work"], labels: ["focus": "Focus"]))
    }

    func testWithARecordOnlyTheCompletedTasksAreWrittenAndTheRestIsOneLine() throws {
        let p = TodoistAccountMapping.plan(account(), existing: hisStore, now: Fixed.now, calendar: Fixed.calendar, completed: listing())
        XCTAssertEqual(p.tasks, [], "no open task is written")
        XCTAssertEqual(p.groupsToMake, [], "nor a Group (Garden would be new)")
        XCTAssertEqual(p.labelsToMake, [], "nor a label (Outdoors would be new)")
        XCTAssertEqual(p.filters, [], "nor a filter")
        XCTAssertEqual(p.projects, [])
        XCTAssertEqual(p.completed.map(\.title), ["Dig the bed", "Send the memo"])
        let dig = try XCTUnwrap(p.completed.first)
        XCTAssertNil(dig.groupName, "Garden is not here: it is not made for a completed task")
        XCTAssertEqual(dig.labels, ["Focus"])
        XCTAssertEqual(dig.notes, "Was in: Garden\nLabels in Todoist: Outdoors")
        XCTAssertEqual(p.completed.last?.groupName, "Work")
        let report = try XCTUnwrap(p.completedReport)
        XCTAssertTrue(report.completedOnly)
        XCTAssertEqual(report.openTasksNew, 2, "Book the venue and Order seeds")
        XCTAssertEqual(report.groupsNew, 1)
        XCTAssertEqual(report.labelsNew, 1)
        XCTAssertEqual(report.filtersNew, 1)
        XCTAssertTrue(p.completedNotes.contains("2 open tasks, 1 Group, 1 label and 1 filter are new in Todoist since your first import: switch completed tasks off to bring them."),
                      "\(p.completedNotes)")
        XCTAssertTrue(p.hasWork)
        XCTAssertEqual(p.account?.completedLeft, nil)
        XCTAssertEqual(p.accountNotes, [], "nothing said of an open part that does not come")
        // The match is kept for the record, against the smallest of his ids, with its checklist line.
        XCTAssertEqual(p.titleMatches, ["t1": "A-his", "t1-line": "A-his"])
    }

    func testNothingElseNewSaysNothingAndOneThingSaysIt() {
        var a = account()
        a.items = a.items.filter { $0.id == "t1" || $0.id == "t1-line" }
        a.projects.removeLast()
        a.labels.removeLast()
        a.filters = []
        let none = TodoistAccountMapping.plan(a, existing: hisStore, now: Fixed.now, calendar: Fixed.calendar, completed: listing())
        XCTAssertFalse(none.completedNotes.contains { $0.contains("new in Todoist") }, "\(none.completedNotes)")
        a.items.append(A.Item(id: "t9", projectID: "work", content: "One more"))
        let one = TodoistAccountMapping.plan(a, existing: hisStore, now: Fixed.now, calendar: Fixed.calendar, completed: listing())
        XCTAssertTrue(one.completedNotes.contains("1 open task is new in Todoist since your first import: switch completed tasks off to bring it."), "\(one.completedNotes)")
    }

    func testWithTheSwitchOffTheOpenPartIsAsBeforeAndTheMatchIsRecorded() {
        let p = TodoistAccountMapping.plan(account(), existing: hisStore, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.tasks.map(\.title), ["Book the venue", "Order seeds"])
        XCTAssertEqual(p.skipped.map(\.title), ["Call the bank"])
        XCTAssertEqual(p.groupsToMake, ["Garden"])
        XCTAssertEqual(p.titleMatches, ["t1": "A-his", "t1-line": "A-his"])
        XCTAssertNil(p.completedReport)
    }

    func testAFirstImportWithTheSwitchOnStillBringsBoth() {
        var existing = hisStore
        existing.brought = .init()
        let p = TodoistAccountMapping.plan(account(), existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing())
        XCTAssertEqual(p.tasks.map(\.title), ["Book the venue", "Order seeds"], "rule 17: both in one run")
        XCTAssertEqual(p.completedReport?.completedOnly, false)
        XCTAssertEqual(p.completed.first?.groupName, "Garden", "into the Group this run makes")
        XCTAssertEqual(p.completed.first?.labels, ["Outdoors", "Focus"])
    }
}

/// Brief 188, round 3 (data review 5): a device with no record and many tasks already here is warned for completed
/// tasks too: completed tasks here of the same title and second (rule 14) count as tasks already here.
final class TodoistSecondDeviceCompletedTests: XCTestCase {
    typealias A = TodoistAccount

    func testNoRecordAndCompletedTasksHereByTitleAndSecondRaiseTheLine() {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true)]
        var listing = TodoistCompletedListing()
        var existing = TodoistExisting()
        for n in 0..<12 {
            let at = "2026-10-\(String(format: "%02d", n + 1))T10:00:00Z"
            var item = A.Item(id: "c\(n)", projectID: "inbox", content: "Done \(n)")
            item.checked = true
            let moment = TodoistCompleted.moment(at)!
            listing.add(TodoistCompletedEntry(item: item, completedAtText: at, completedAt: moment))
            if n < 10 { existing.completedTasks.insert(.init(title: "Done \(n)", completedAt: moment)) }
        }
        let p = TodoistAccountMapping.plan(account, existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(p.completed.count, 2)
        XCTAssertEqual(p.secondDeviceWarning, "This device has not imported from Todoist before, yet 10 of the 12 tasks it would bring, completed ones among them, are already here. If another of your devices imported, importing here adds again whatever was renamed, moved, completed or reopened there since: import on one device.")
        // The switch off: nothing here by title, nothing said, as in 0.9.21.
        XCTAssertNil(TodoistAccountMapping.plan(account, existing: existing, now: Fixed.now, calendar: Fixed.calendar).secondDeviceWarning)
        // With a record on this device, no line is said.
        var recorded = existing
        recorded.brought = .init(completionKeys: ["elsewhere"])
        XCTAssertNil(TodoistAccountMapping.plan(account, existing: recorded, now: Fixed.now, calendar: Fixed.calendar, completed: listing).secondDeviceWarning)
    }
}
