#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Where SwiftUI says that something was changed in the middle of its own update, step by step, with the card opened and a task added.
@MainActor
final class Review248LoopTests: XCTestCase {
    private func mark(_ words: String) { print("MARK \(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(words)") }

    func testStepByStep() throws {
        let stage = try PhoneListStage(tasks: 4)
        defer { stage.close() }
        func element(_ identifier: String) -> NSObject? { stage.element(under: stage.window) { $0.accessibilityIdentifierOfIt == identifier } }
        for round in 0..<3 {
            mark("round \(round): open")
            stage.popouts.openQuickAdd(.today)
            mark("opened, back from the call")
            for _ in 0..<60 where stage.views(UITextView.self).isEmpty { stage.wait(0.05) }
            mark("the card is there")
            stage.wait(1)
            mark("type")
            let field = try XCTUnwrap(stage.views(UITextView.self).first)
            field.insertText("Milk \(round)")
            stage.wait(0.5)
            mark("press the pill")
            XCTAssertTrue(try XCTUnwrap(element("quickAddSave")).accessibilityActivate())
            mark("pressed, back from the call; open \(stage.popouts.state.isQuickAddOpen)")
            stage.wait(1.2)
            mark("after; open \(stage.popouts.state.isQuickAddOpen), closing \(stage.popouts.state.isQuickAddClosing)")
        }
        mark("complete a row")
        try stage.check(stage.row("Task 02"))
        mark("completed, back from the call")
        stage.wait(1.5)
        mark("open the editor")
        let task = try XCTUnwrap(stage.context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == "Task 01" })).first)
        stage.popouts.open(task)
        stage.wait(1)
        mark("press its circle")
        XCTAssertTrue(try XCTUnwrap(element("popoutCheckbox")).accessibilityActivate())
        mark("pressed")
        stage.wait(1.5)
        mark("end")
    }
}
#endif
