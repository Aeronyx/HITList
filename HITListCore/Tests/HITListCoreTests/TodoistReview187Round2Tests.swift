import XCTest
@testable import HITListCore

/// Data review of brief 187, second look: the plan made again at the press of Import must equal the one shown when
/// nothing changed, or Import shows the preview again and writes nothing.
final class TodoistReview187Round2Tests: XCTestCase {
    private func account() -> TodoistAccount {
        var a = TodoistAccount()
        a.projects = [
            TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true),
            TodoistAccount.Project(id: "work", name: "Work", childOrder: 1),
            TodoistAccount.Project(id: "work-admin", name: "Admin", parentID: "work", childOrder: 1),
            TodoistAccount.Project(id: "home", name: "Home", childOrder: 2),
            TodoistAccount.Project(id: "home-admin", name: "Admin", parentID: "home", childOrder: 1),
            TodoistAccount.Project(id: "side", name: "Side", childOrder: 3),
            TodoistAccount.Project(id: "side-admin", name: "Admin", parentID: "side", childOrder: 1),
        ]
        a.items = [TodoistAccount.Item(id: "t1", projectID: "work-admin", content: "File the receipts")]
        a.filters = [TodoistAccount.Filter(id: "f1", name: "All admin", query: "#Admin")]
        return a
    }

    /// Nothing changed between the preview and the press: the two plans are the same, every time.
    func testThePlanOfOneAccountIsTheSameEachTimeItIsMade() {
        let now = Date()
        let first = TodoistAccountMapping.plan(account(), existing: TodoistExisting(), now: now)
        XCTAssertEqual(first.filters.count, 1)
        var differing: [String] = []
        for _ in 0..<50 {
            let again = TodoistAccountMapping.plan(account(), existing: TodoistExisting(), now: now)
            if again != first { differing.append(again.filters.first?.query ?? "?") }
        }
        XCTAssertEqual(differing, [], "shown: \(first.filters.first?.query ?? "?")")
    }

    // Round 4: the files test that compared two plans made at the same moment held nothing by itself (data review, third
    // look) and is gone; the rule that the clock is frozen at the preview is held by the model's
    // `testTheClockIsFrozenAtThePreview` (an Import pressed ninety seconds later imports the preview's dates).

    // MARK: Third look: the second-device warning's thresholds

    /// An account of `count` tasks in one project, all of it imported on another device; of those, `open` are still open
    /// there under the same title and Group (the rest completed, renamed or moved there since). This device has no record.
    private func secondDevice(count: Int, open: Int) -> TodoistPlan {
        var a = TodoistAccount()
        a.projects = [TodoistAccount.Project(id: "inbox", name: "Inbox", isInbox: true),
                      TodoistAccount.Project(id: "work", name: "Work", childOrder: 1)]
        a.items = (1...count).map { n in
            var item = TodoistAccount.Item(id: "t\(n)", projectID: "work", content: "Task \(n)")
            item.childOrder = n
            return item
        }
        let here = (1...open).map { TodoistExisting.OpenTask(title: "Task \($0)", groupName: "Work") }
        return TodoistAccountMapping.plan(a, existing: TodoistExisting(groupNames: ["Work"], openTasks: here))
    }

    /// A second device whose first device has moved on most (here 30 of 50 completed or renamed there): the doubling is
    /// largest exactly here, and the warning does not show ("at least half already here" fails).
    func testASecondDeviceThatDivergedMostIsWarned() {
        let plan = secondDevice(count: 50, open: 20)
        XCTAssertEqual(plan.taskCount, 30, "thirty would come again")
        XCTAssertNotNil(plan.secondDeviceWarning, "only: \(plan.skippedByTitleLine ?? "nothing")")
    }

    /// A small account on a real second device: eight of eight here by title.
    func testASmallAccountOnASecondDeviceIsWarned() {
        let plan = secondDevice(count: 8, open: 6)
        XCTAssertNotNil(plan.secondDeviceWarning, "only: \(plan.skippedByTitleLine ?? "nothing")")
    }
}
