import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// The review of brief 248 (round 46): a task completed or added with the answer first, and what comes in between.
@MainActor
final class Review248Tests: XCTestCase {
    #if os(macOS)
    private typealias Stage = MacListStage
    #else
    private typealias Stage = PhoneListStage
    #endif
    private var stage: Stage?
    private var observers: [NSObjectProtocol] = []

    override func tearDown() async throws {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        stage?.close()
        stage = nil
    }

    private func task(_ title: String, on stage: Stage) throws -> TaskItem {
        try XCTUnwrap(stage.context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title })).first, title)
    }

    /// As another reader of the store has it.
    private func storedAsCompleted(_ id: UUID, on stage: Stage) throws -> Bool {
        let other = ModelContext(stage.container)
        return try XCTUnwrap(other.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })).first).isCompleted
    }

    /// A press of the circle of the editor that is open.
    private func pressTheEditorsCircle(on stage: Stage, count: Int = 1) throws {
        #if os(macOS)
        // Left of the title's first line (`EditorMetrics`).
        let title = try stage.title(), place = title.convert(title.bounds, to: nil)
        let point = NSPoint(x: place.minX - EditorMetrics.gap - EditorMetrics.iconColumn / 2, y: place.maxY - EditorMetrics.titleLine / 2)
        EventLoop.click(point, in: stage.window, count: count, settle: 0.04)
        #else
        let circle = try XCTUnwrap(stage.element(under: stage.window) { $0.accessibilityIdentifierOfIt == "popoutCheckbox" }, "the editor's circle")
        XCTAssertTrue(circle.accessibilityActivate())
        #endif
    }

    // MARK: The editor

    /// One press: completed, the card goes, the toast says so. (That the means of this test press the circle at all.)
    func testOnePressInTheEditorCompletes() throws {
        let stage = try Stage(tasks: 3)
        self.stage = stage
        let task = try task("Task 01", on: stage)
        stage.popouts.open(task)
        stage.wait(0.8)
        try pressTheEditorsCircle(on: stage)
        stage.wait(1.2)
        XCTAssertTrue(try storedAsCompleted(task.id, on: stage))
        XCTAssertNil(stage.popouts.task)
        XCTAssertEqual(stage.popouts.toast.completed.map(\.id), [task.id])
    }

    /// A double click on the circle, or a finger that taps twice: until 1.0.4 the second press did nothing (the task was completed with the
    /// card's closing, 0.38 s later, and `completing` held it off). Now the task is completed already, and the second press opens it again,
    /// under a toast that says "Completed".
    func testASecondPressInTheEditorDoesNotOpenTheTaskAgain() throws {
        let stage = try Stage(tasks: 3)
        self.stage = stage
        let task = try task("Task 01", on: stage)
        stage.popouts.open(task)
        stage.wait(0.8)
        try pressTheEditorsCircle(on: stage)
        try pressTheEditorsCircle(on: stage, count: 2)
        stage.wait(1.2)
        XCTAssertEqual(stage.popouts.toast.completed.map(\.id), [task.id], "the toast says that it is completed")
        XCTAssertTrue(try storedAsCompleted(task.id, on: stage), "and it is")
    }
}

#if os(iOS)
extension NSObject {
    /// `UIAccessibilityIdentification`'s, of whatever VoiceOver finds.
    var accessibilityIdentifierOfIt: String? {
        (self as? UIAccessibilityIdentification)?.accessibilityIdentifier
            ?? (responds(to: NSSelectorFromString("accessibilityIdentifier")) ? value(forKey: "accessibilityIdentifier") as? String : nil)
    }
}
#endif
