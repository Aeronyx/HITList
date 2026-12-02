import XCTest
@testable import HITListCore

/// Review of brief 188 (data lens): each test is a sequence that should hold and, where it fails, a finding.
final class Review188DataTests: XCTestCase {
    typealias A = TodoistAccount

    func item(_ id: String, _ content: String, project: String? = "work", parent: String? = nil, due: A.Due? = nil,
              labels: [String] = [], checked: Bool = false) -> A.Item {
        var item = A.Item(id: id, projectID: project, content: content)
        item.parentID = parent
        item.due = due
        item.labels = labels
        item.checked = checked
        return item
    }

    func account(_ items: [A.Item] = [], labels: [A.Label] = []) -> A {
        var account = A()
        account.user = A.User(id: "me", inboxProjectID: "inbox")
        account.projects = [A.Project(id: "inbox", name: "Inbox", childOrder: 0, isInbox: true),
                            A.Project(id: "work", name: "Work", color: "blue", childOrder: 1),
                            A.Project(id: "home", name: "Home", color: "green", childOrder: 2)]
        account.items = items
        account.labels = labels
        return account
    }

    func done(_ item: A.Item, at moment: String) -> TodoistCompletedEntry {
        var item = item
        item.checked = true
        return TodoistCompletedEntry(item: item, completedAtText: moment, completedAt: TodoistCompleted.moment(moment)!)
    }

    func plan(_ account: A, _ entries: [TodoistCompletedEntry], existing: TodoistExisting) -> TodoistPlan {
        var listing = TodoistCompletedListing()
        for entry in entries { listing.add(entry) }
        return TodoistAccountMapping.plan(account, existing: existing, now: Fixed.now, calendar: Fixed.calendar, completed: listing)
    }

    // F-A: with the record present, the "same title, same second" check still runs and drops a completion the record
    // does not know: a read stopped part way brought A; the next read brings A and B (another task, same title, completed
    // in the same bulk action). B never comes.
    func testTwoTasksOfOneTitleCompletedInOneBulkActionAcrossTwoRunsLoseOne() {
        let a = done(item("a", "Water the plants", project: "work"), at: "2026-10-01T10:00:00Z")
        let b = done(item("b", "Water the plants", project: "home"), at: "2026-10-01T10:00:00.400Z")
        // After run 1 (A only): the record names A, and A is a completed task here. The mend (round 3, mend 3) is in what
        // the app offers rule 14: only completed rows the record's completions do not name (`TodoistImporter.existing`),
        // so A's row is not among them. The same input with A's row offered describes another case since: a row saved
        // and not recorded (a kill between the save and the record), where taking B as here is right.
        // `testTwoTasksOfOneTitleAcrossAStoppedReadBothCome` proves the sequence through the app's own record.
        let existing = TodoistExisting(groupNames: ["Work", "Home"],
                                       brought: .init(groups: ["work": "Work", "home": "Home"], completionKeys: Set(a.keys(repeats: false))))
        let p = plan(account(), [a, b], existing: existing)
        XCTAssertEqual(p.completedReport?.alreadyBrought, 1, "A, by the record")
        XCTAssertEqual(p.completed.map(\.completionKeys), [b.keys(repeats: false)],
                       "B is another task: the record knows it never came, and it should come")
        // A row of that title and second the record does not name stands in for a missing record: B is taken as here.
        var unrecorded = existing
        unrecorded.completedTasks = [.init(title: "Water the plants", completedAt: b.completedAt)]
        XCTAssertEqual(plan(account(), [a, b], existing: unrecorded).completedReport?.sameTitleAndMoment, 1)
    }

    // F-B: George's path. A Group and a label the first import made, deleted here since. With the switch on, the open part
    // makes them again, and the completed tasks go into them: rule 6 ("This import makes no Group") and rule 7 ("A label
    // name that is no label here is not made").
    func testAGroupAndALabelDeletedHereAreMadeAgainAndFilledByCompletedTasks() {
        let open = item("o1", "Already here", project: "home")
        let a = account([open], labels: [A.Label(id: "l1", name: "Errands")])
        // After 0.9.21 and his day: "Work" and the label "Errands" deleted here; the record no longer finds them.
        let existing = TodoistExisting(groupNames: ["Home"], labelNames: [],
                                       openTasks: [.init(title: "Already here", groupName: "Home")],
                                       brought: .init(taskIDs: ["o1"], groups: ["home": "Home"]))
        let p = plan(a, [done(item("c1", "Old report", project: "work", labels: ["Errands"]), at: "2026-09-01T10:00:00Z")],
                     existing: existing)
        XCTAssertEqual(p.tasks.count, 0, "no open task is new")
        XCTAssertEqual(p.groupsToMake, [], "a Group he deleted is not made again by a connection for completed tasks")
        XCTAssertEqual(p.labelsToMake, [], "nor a label he deleted")
        XCTAssertNil(p.completed.first?.groupName, "the completed task is not filed in a Group the run makes")
        XCTAssertEqual(p.completed.first?.labels, [])
    }

    // F-C: a task of his that matched a Todoist task by title and Group on day 1 was not recorded; he completed it here
    // today. Switching completed tasks on runs the open part again: the Todoist one comes back open.
    func testATitleMatchedTaskHeCompletedHereComesBackOpen() {
        let call = item("t1", "Call the bank", project: "work")
        let a = account([call])
        // He completed his own "Call the bank" today: it is no longer an open task here. The record has no t1.
        let existing = TodoistExisting(groupNames: ["Work", "Home"], brought: .init(groups: ["work": "Work", "home": "Home"]))
        let p = plan(a, [done(item("c1", "Something done", project: "work"), at: "2026-09-01T10:00:00Z")], existing: existing)
        XCTAssertEqual(p.tasks.map(\.title), [], "his task, completed here, does not come back open")
    }

    // Twice? A repeat's completions brought while its task was open and repeating in Todoist; later it no longer repeats
    // (ended there): the same completions, now planned as a task that did not repeat, are not brought again.
    func testARepeatsCompletionsAreNotBroughtAgainWhenItStopsRepeating() {
        let repeating = item("w", "Water", due: .init(date: "2026-10-24", string: "every 3 days", lang: "en", isRecurring: true))
        let e1 = done(item("w", "Water"), at: "2026-10-15T07:00:00Z"), e2 = done(item("w", "Water"), at: "2026-10-18T07:00:00Z")
        let first = plan(account([repeating]), [e1, e2], existing: TodoistExisting(groupNames: ["Work"], brought: .init(groups: ["work": "Work"])))
        XCTAssertEqual(first.completed.count, 2)
        var existing = TodoistExisting(groupNames: ["Work"], brought: .init(groups: ["work": "Work"],
                                                                             completionKeys: Set(first.completed.flatMap(\.completionKeys))))
        existing.completedTasks = Set(first.completed.map { .init(title: $0.title, completedAt: $0.completedAt!) })
        let again = plan(account([]), [e1, e2], existing: existing)
        XCTAssertEqual(again.completed.count, 0)
    }

    // Twice? With no record, a title edited in Todoist between two reads.
    func testNoRecordATitleEditedInTodoistComesTwice() {
        let e1 = done(item("x", "Pay rent"), at: "2026-10-01T07:00:00Z")
        var existing = TodoistExisting(groupNames: ["Work"])
        existing.completedTasks = [.init(title: "Pay rent", completedAt: e1.completedAt)]
        let edited = done(item("x", "Pay the rent"), at: "2026-10-01T07:00:00Z")
        let p = plan(account(), [edited], existing: existing)
        // Recorded as what it is, not asserted as a bug: rule 14 is title and second.
        XCTAssertEqual(p.completed.count, 1, "with no record, an edited title is another task (documented limit of rule 14)")
    }

    // The moment, its second and the day it is filed under, across a daylight-saving change and another zone.
    func testTheMomentAndItsDayAcrossDSTAndZones() throws {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = TimeZone(identifier: "America/New_York")!
        // 23:30 in Los Angeles on 31 May 2026 is 06:30 UTC on 1 June, 02:30 in New York on 1 June.
        let la = try XCTUnwrap(TodoistCompleted.moment("2026-06-01T06:30:00Z"))
        XCTAssertEqual(ny.component(.day, from: la), 1)
        let offset = try XCTUnwrap(TodoistCompleted.moment("2026-05-31T23:30:00-07:00"))
        XCTAssertEqual(offset, la)
        // The night the clocks go forward in New York (8 March 2026, 02:00 → 03:00).
        let spring = try XCTUnwrap(TodoistCompleted.moment("2026-03-08T07:30:00.999999Z"))
        XCTAssertEqual(TodoistCompleted.second(of: spring), Int64(TodoistCompleted.moment("2026-03-08T07:30:01Z")!.timeIntervalSince1970))
        XCTAssertEqual(ny.component(.hour, from: spring), 3)
        // A moment with no zone is UTC; an offset with no colon.
        XCTAssertEqual(TodoistCompleted.moment("2026-03-08T07:30:00"), TodoistCompleted.moment("2026-03-08T07:30:00Z"))
        XCTAssertEqual(TodoistCompleted.moment("2026-03-08T08:30:00+0100"), TodoistCompleted.moment("2026-03-08T07:30:00Z"))
    }

    // Rule 5 over a mixed read: no completed task repeats, a repeat's completion has no date.
    func testNoCompletedTaskRepeatsAndARepeatsCompletionHasNoDateEvenWhenListedWithADue() {
        let open = item("r", "Stretch", due: .init(date: "2026-10-24", string: "every day", lang: "en", isRecurring: true))
        let listed = done(item("r", "Stretch", due: .init(date: "2026-10-20", string: "Oct 20", lang: "en", isRecurring: false)),
                          at: "2026-10-20T07:00:00Z")
        let p = plan(account([open]), [listed], existing: TodoistExisting(groupNames: ["Work"], brought: .init(groups: ["work": "Work"])))
        XCTAssertEqual(p.completed.count, 1)
        XCTAssertNil(p.completed.first?.due)
        XCTAssertNil(p.completed.first?.recurrence)
        XCTAssertTrue(p.completed.first?.isRepeatCompletion == true)
    }

    // A completed sub-task whose parent came open as a task with checklist lines, the line naming the parent's id in
    // the record (lines and ids did not match): already here, not a second copy.
    func testACompletedSubtaskWhoseLineMapsToItsParentIsAlreadyHere() {
        let p = plan(account(), [done(item("s1", "Butter", parent: "g"), at: "2026-10-01T07:00:00Z")],
                     existing: TodoistExisting(groupNames: ["Work"], brought: .init(taskIDs: ["g", "s1"], groups: ["work": "Work"])))
        XCTAssertEqual(p.completed.count, 0)
        XCTAssertEqual(p.completedReport?.broughtOpen, 1)
    }
}
