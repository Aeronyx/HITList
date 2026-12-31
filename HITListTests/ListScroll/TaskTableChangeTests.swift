#if os(macOS)
import XCTest
@testable import HITList

/// The steps that bring a table from one set of rows to another, done one after the other as AppKit does them (round 45, brief 241).
final class TaskTableChangeTests: XCTestCase {
    private typealias Change = TaskTableChange<Int>

    /// What AppKit has after them.
    private func play(_ change: Change, on old: [Int], new: [Int]) -> [Int?] {
        var rows: [Int?] = old
        for step in change.steps {
            switch step {
            case .remove(let gone): for row in gone.reversed() { rows.remove(at: row) }
            case .insert(let row): rows.insert(nil, at: row) // a row that nobody has seen: it asks for what the new list has there
            case .move(let from, let to): rows.insert(rows.remove(at: from), at: to)
            }
        }
        return rows
    }

    private func check(_ old: [Int], _ new: [Int], line: UInt = #line) throws {
        let change = try XCTUnwrap(Change(from: old, to: new), line: line)
        let after = play(change, on: old, new: new)
        XCTAssertEqual(after.count, new.count, line: line)
        for (row, id) in after.enumerated() { XCTAssertEqual(id ?? new[row], new[row], "\(old) to \(new): \(change.steps)", line: line) }
        for (row, id) in after.enumerated() where id == nil { XCTAssertFalse(old.contains(new[row]), "\(new[row]) kept its view: \(change.steps)", line: line) }
    }

    func testWhatHappensEveryDay() throws {
        XCTAssertEqual(try XCTUnwrap(Change(from: [1, 2, 3], to: [1, 2, 3])).steps, [])
        XCTAssertEqual(try XCTUnwrap(Change(from: [1, 2, 3, 4], to: [1, 4])).steps, [.remove([1, 2])], "completed together, they leave together")
        XCTAssertEqual(try XCTUnwrap(Change(from: [1, 2, 3], to: [1, 9, 2, 3])).steps, [.insert(1)])
        XCTAssertEqual(try XCTUnwrap(Change(from: [1, 2, 3, 4, 5], to: [2, 3, 4, 1, 5])).steps, [.move(from: 0, to: 3)], "one row is moved, not the three it passes")
        XCTAssertEqual(try XCTUnwrap(Change(from: [1, 2, 3, 4, 5], to: [4, 1, 2, 3, 5])).steps, [.move(from: 3, to: 0)])
    }

    func testAnyListToAnyOther() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<TestDepth.of(400, whole: 6000) {
            let old = Array((0..<Int.random(in: 0...12)).shuffled(using: &random))
            let new = Array((0..<14).shuffled(using: &random).prefix(Int.random(in: 0...14)))
            try check(old, new)
        }
    }

    func testAListOfOtherRowsIsDrawnAfresh() {
        XCTAssertNil(Change(from: Array(0..<400), to: Array(1000..<1400)))
        XCTAssertNil(Change(from: Array(0..<400), to: Array(0..<400).reversed()))
    }
}
#endif
