import XCTest
@testable import HITListCore

/// Brief 188, round 4b (the data reviewer's second reading): on a record 0.9.21 began, an open task already in Todoist
/// at its first run that the record does not name was matched then to one of his by title (0.9.21 never wrote that
/// down) or left; it is counted apart and never brought, with the switch on or off. A first import, and a record begun
/// since 0.9.22 (it names every match), hold nothing; an `added_at` missing or unreadable, or a 0.9.21 first run of no
/// known moment, holds the task back (the safe side).
final class TodoistAlreadyThereTests: XCTestCase {
    typealias A = TodoistAccount
    let firstRun = TodoistCompleted.moment("2026-11-20T15:00:00Z")!

    func item(_ id: String, _ content: String, added: String?) -> A.Item {
        var item = A.Item(id: id, projectID: "work", content: content)
        item.addedAt = added
        return item
    }

    func account() -> A {
        var a = A()
        a.user = A.User(id: "me", inboxProjectID: "inbox")
        a.projects = [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true), A.Project(id: "work", name: "Work", childOrder: 1)]
        a.items = [item("t1", "Call the bank", added: "2026-11-02T08:00:00.000000Z"),
                   item("t2", "Book the venue", added: "2026-11-25T08:00:00.000000Z"),
                   item("t3", "Water the fern", added: nil),
                   item("t4", "Pay the rent", added: "not a moment")]
        return a
    }

    /// His 0.9.21 record (Work made; no title match written), and his own "Call the bank" completed here since.
    var hisStore: TodoistExisting {
        TodoistExisting(groupNames: ["Work"], brought: .init(groups: ["work": "Work"], matchesUnrecordedBefore: firstRun))
    }

    func listing() -> TodoistCompletedListing {
        var listing = TodoistCompletedListing()
        var done = A.Item(id: "c1", projectID: "work", content: "Send the memo")
        done.checked = true
        listing.add(TodoistCompletedEntry(item: done, completedAtText: "2026-11-10T10:00:00Z", completedAt: TodoistCompleted.moment("2026-11-10T10:00:00Z")!))
        return listing
    }

    func testTheSwitchOffBringsOnlyWhatIsNewSinceTheFirstImport() {
        let p = TodoistAccountMapping.plan(account(), existing: hisStore, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.tasks.map(\.title), ["Book the venue"], "his own, completed here, does not come back open")
        XCTAssertEqual(p.account?.alreadyThereThen, 3, "made before the first import, or of no readable date")
        XCTAssertEqual(p.account?.alreadyThereThenTitles, ["Call the bank", "Water the fern", "Pay the rent"])
        XCTAssertTrue(p.accountNotes.contains("3 open tasks were already in Todoist when you last imported with an earlier version of HITList and are not brought now: that version may have taken them for tasks of yours of the same title. “Copy what can’t come across” lists them, to add by hand."), "\(p.accountNotes)")
        XCTAssertTrue(p.leftBehindText.contains("Open tasks already in Todoist when you last imported with an earlier version of HITList, not brought (add one by hand if you want it):\n- Call the bank\n- Water the fern\n- Pay the rent"), p.leftBehindText)
        XCTAssertEqual(TodoistAccountMapping.plan(account(), existing: hisStore, now: Fixed.now, calendar: Fixed.calendar), p,
                       "the same plan each time it is made")
    }

    func testTheSwitchOnLineTellsTheTwoKindsApart() {
        let p = TodoistAccountMapping.plan(account(), existing: hisStore, now: Fixed.now, calendar: Fixed.calendar, completed: listing())
        XCTAssertEqual(p.tasks, [])
        XCTAssertEqual(p.completedReport?.openTasksNew, 1)
        XCTAssertEqual(p.completedReport?.openAlreadyThere, 3)
        XCTAssertTrue(p.completedNotes.contains("1 open task is new in Todoist since your first import: switch completed tasks off to bring it."), "\(p.completedNotes)")
        XCTAssertTrue(p.completedNotes.contains("3 open tasks were already in Todoist when you last imported with an earlier version of HITList and stay there: “Copy what can’t come across” lists them."), "\(p.completedNotes)")
        XCTAssertFalse(p.accountNotes.contains { $0.contains("already in Todoist") }, "said once, in the completed lines")
        XCTAssertTrue(p.leftBehindText.contains("- Call the bank"), p.leftBehindText)
    }

    func testAFirstImportBringsEverythingAndAMatchStillMatches() {
        let first = TodoistAccountMapping.plan(account(), existing: TodoistExisting(), now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(first.tasks.count, 4, "no record: nothing is held")
        XCTAssertEqual(first.account?.alreadyThereThen, 0)
        // His own still matches by title: skipped and recorded as before, not counted as already there.
        var matching = hisStore
        matching.openTasks = [.init(title: "Call the bank", groupName: "Work", id: "his")]
        let p = TodoistAccountMapping.plan(account(), existing: matching, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.skipped.map(\.title), ["Call the bank"])
        XCTAssertEqual(p.titleMatches["t1"], "his")
        XCTAssertEqual(p.account?.alreadyThereThen, 2)
    }

    func testA0921RecordOfNoKnownMomentHoldsEveryUnnamedTask() {
        var unknown = hisStore
        unknown.brought.matchesUnrecordedBefore = .distantFuture
        let p = TodoistAccountMapping.plan(account(), existing: unknown, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.tasks, [], "the safe side: none brought, all four listed")
        XCTAssertEqual(p.account?.alreadyThereThen, 4)
    }

    /// A record begun by 0.9.22 names every title match: what it does not name never came (a stopped run's rest, a
    /// task reopened in Todoist), and comes, however long ago Todoist made it.
    func testARecordBegunSince0922HoldsNothing() {
        var since0922 = hisStore
        since0922.brought.matchesUnrecordedBefore = nil
        let p = TodoistAccountMapping.plan(account(), existing: since0922, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.tasks.count, 4)
        XCTAssertEqual(p.account?.alreadyThereThen, 0)
    }

    /// Item 2: each unrecorded completed task here stands in for one completion only. A kill left A's row (saved, not
    /// recorded) and never saved B (same title, same second): A is here, B comes. Two rows: both here.
    func testEachCompletedTaskHereStandsInForOneCompletion() {
        func done(_ id: String, _ project: String, _ at: String) -> TodoistCompletedEntry {
            var item = A.Item(id: id, projectID: project, content: "Water the plants")
            item.checked = true
            return TodoistCompletedEntry(item: item, completedAtText: at, completedAt: TodoistCompleted.moment(at)!)
        }
        let a = done("a", "work", "2026-10-01T10:00:00Z"), b = done("b", "work", "2026-10-01T10:00:00.400Z")
        var listing = TodoistCompletedListing()
        listing.add(a)
        listing.add(b)
        var existing = TodoistExisting(groupNames: ["Work"], brought: .init(groups: ["work": "Work"]))
        let row = TodoistExisting.CompletedTask(title: "Water the plants", completedAt: a.completedAt)
        existing.completedTasks = [row]
        let one = TodoistAccountMapping.plan(account(), existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(one.completedReport?.sameTitleAndMoment, 1)
        XCTAssertEqual(one.completed.map(\.completionKeys), [b.keys(repeats: false)], "B comes")
        existing.completedTaskCounts[row] = 2
        let two = TodoistAccountMapping.plan(account(), existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
        XCTAssertEqual(two.completedReport?.sameTitleAndMoment, 2)
        XCTAssertEqual(two.completed, [])
    }

    /// What a run brought and Undo took back comes again.
    func testWhatUndoTookBackIsNotHeld() {
        var undone = hisStore
        undone.brought.undoneTaskIDs = ["t1"]
        let p = TodoistAccountMapping.plan(account(), existing: undone, now: Fixed.now, calendar: Fixed.calendar)
        XCTAssertEqual(p.tasks.map(\.title), ["Call the bank", "Book the venue"])
    }
}
