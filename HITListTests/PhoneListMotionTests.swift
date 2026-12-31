#if os(iOS)
import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// How the iPhone's list moves as tasks are completed and added (round 44, brief 228), seen from moment to moment. The Mac's:
/// `InlineAddRoomTests`.
@MainActor
final class PhoneListMotionTests: XCTestCase {
    private var stage: PhoneListStage!

    override func setUp() async throws { stage = try PhoneListStage(tasks: 40) }

    override func tearDown() async throws {
        stage?.close()
        stage = nil
    }

    /// How many rows the list has, its headers among them.
    private var rowCount: Int { (0..<stage.list.numberOfSections).map { stage.list.numberOfItems(inSection: $0) }.reduce(0, +) }

    private func title(_ number: Int) -> String { String(format: "Task %02d", number) }

    /// Three checked one after another go together once the last one's check has been seen, and Undo brings all three back.
    func testThreeCheckedQuicklyLeaveTogetherAndComeBack() throws {
        let rows = (2...4).map { stage.row(title($0)) }, row = try XCTUnwrap(rows[0]).bounds.height, start = CACurrentMediaTime()
        var taps: [TimeInterval] = []
        let count = rowCount
        let film = try stage.film(["under": stage.row(title(7))], until: { rowCount <= count - 3 }) {
            for row in rows {
                try stage.check(row)
                taps.append(CACurrentMediaTime() - start)
                stage.wait(0.05)
            }
        }
        let from = try XCTUnwrap(film.first?.tops["under"]), to = try XCTUnwrap(film.last?.tops["under"])
        XCTAssertEqual(from - to, 3 * row, accuracy: 1, "three rows have gone")
        // Only where nothing kept the simulator from the taps: rows checked half a second apart leave one by one.
        if zip(taps, taps.dropFirst()).allSatisfy({ $1 - $0 < 0.3 }) {
            XCTAssertGreaterThan(try XCTUnwrap(film.setsOut("under")).time, taps[2] + 0.36, "the list moved before the last check was seen: \(taps)")
        }
        try XCTUnwrap(stage.popouts.listToast).undo()
        _ = stage.film([:], until: { rowCount == count }) {}
        XCTAssertEqual(try stage.context.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted })), 0)
        for number in 2...4 { XCTAssertNotNil(stage.row(title(number)), title(number)) }
    }

    /// A new task slides in where it belongs, and the rows under it go down by one.
    func testAnAddedTaskSlidesIn() throws {
        stage.popouts.openQuickAdd(.today)
        for _ in 0..<60 where stage.views(UITextView.self).isEmpty { stage.wait(0.25) }
        stage.wait(0.5)
        try XCTUnwrap(stage.views(UITextView.self).first).insertText("Aaa new p1")
        /// The card's pill, once there is something to add.
        func pill() -> NSObject? { stage.element(under: stage.window) { $0.accessibilityLabel == "Add task" && !$0.accessibilityTraits.contains(.notEnabled) } }
        for _ in 0..<60 where pill() == nil { stage.wait(0.25) }
        stage.wait(0.3)
        let under = stage.row(title(6)), row = try XCTUnwrap(under).bounds.height, add = try XCTUnwrap(pill())
        let count = rowCount
        let film = stage.film(["under": under], until: { rowCount > count }) { XCTAssertTrue(add.accessibilityActivate()) }
        // Asked for again: the list may have given the row another cell. On a slow machine the rows set out after the film.
        let tops = film.tops("under"), from = try XCTUnwrap(tops.first)
        func top() -> CGFloat? { stage.seen(stage.row(title(6)))?.top }
        for _ in 0..<40 where abs((top() ?? from) - from - row) > 1 { stage.wait(0.25) }
        let to = try XCTUnwrap(top())
        XCTAssertEqual(to - from, row, accuracy: 1, "one row down; the list went from \(film.first?.offset ?? -1) to \(stage.list.contentOffset.y)")
        if film.isSmooth { XCTAssertFalse(tops.filter { $0 > from + 4 && $0 < to - 4 }.isEmpty, "it was never seen between its places") }
        XCTAssertNotNil(stage.row("Aaa new"))
    }
}
#endif
