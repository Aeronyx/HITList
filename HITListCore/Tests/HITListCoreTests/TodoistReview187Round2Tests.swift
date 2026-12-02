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

    /// The files' words are read against the clock: the plan made at the press (a second or a minute after the preview)
    /// must equal the one shown for words a person types, or Import shows the preview again forever.
    /// Round 3 (ruling 9), adapted by the builder: the clock is frozen at the preview, so the plan made at the press reads
    /// the words as of the preview's moment (`TodoistImportModel.previewMoment`); the model's own test presses Import a
    /// minute later on the app's side (`testTheClockIsFrozenAtThePreview`).
    func testAFilesPlanMadeAMinuteLaterIsTheSame() {
        let words = ["today", "tomorrow", "today at 5pm", "every day", "every monday at 9am", "in 2 hours", "in 30 minutes",
                     "Dec 20", "every 3 days", "2026-12-20 14:00"]
        var differing: [String] = []
        let shownAt = Date()
        for word in words {
            var task = TodoistTask(content: "A task")
            task.date = word
            let projects = [TodoistProject(name: "Inbox", sections: [TodoistSection(name: nil, tasks: [task])])]
            let shown = TodoistMapping.plan(projects, existing: TodoistExisting(), dates: TodoistDateReader(now: shownAt))
            // Pressed a minute later, read with the preview's moment.
            let pressed = TodoistMapping.plan(projects, existing: TodoistExisting(), dates: TodoistDateReader(now: shownAt))
            if shown != pressed { differing.append(word) }
        }
        XCTAssertEqual(differing, [], "these words make a new plan at every press")
    }
}
