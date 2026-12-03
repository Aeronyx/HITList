import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Review of brief 212, item 7: reopening a completed search result and its Undo put every field back.
@MainActor
final class Review212ToastUndoTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    /// A completed task with a checklist (completed with it): reopened from the results, then Undo.
    private func roundTrip(recurrence: RecurrenceRule?) throws -> (TaskItem, [TaskItem]) {
        let task = TaskItem(title: "Checklist task", recurrence: recurrence)
        context.insert(task)
        try context.save()
        let a = try TaskActions.addSubtask("Line a", to: task, in: context)
        let b = try TaskActions.addSubtask("Line b", to: task, in: context)
        let moment = Date().addingTimeInterval(-86_400)
        TaskActions.toggleCompletion(task, in: context, now: moment)
        XCTAssertTrue(task.isCompleted, "a task with no date completes for good, a repeat too")
        XCTAssertTrue(a.isCompleted && b.isCompleted, "its lines with it")

        let toggles = SearchToggles()
        toggles.toggle(task, in: context)
        XCTAssertFalse(task.isCompleted)
        XCTAssertFalse(a.isCompleted || b.isCompleted, "reopening reopens the lines completed with it")
        toggles.undo(in: context)
        XCTAssertTrue(task.isCompleted)
        XCTAssertEqual(task.completedAt, moment)
        return (task, [a, b])
    }

    func testUndoOfAReopenedTaskTicksItsLinesAgain() throws {
        let (_, lines) = try roundTrip(recurrence: nil)
        XCTAssertTrue(lines.allSatisfy(\.isCompleted), "a plain task's lines are ticked again")
    }

    func testUndoOfAReopenedRepeatTicksItsLinesAgain() throws {
        let (_, lines) = try roundTrip(recurrence: RecurrenceRule(frequency: .daily))
        XCTAssertTrue(lines.allSatisfy(\.isCompleted),
                      "a repeat's lines, reopened with it, are ticked again by Undo: got \(lines.map(\.isCompleted))")
    }
}
