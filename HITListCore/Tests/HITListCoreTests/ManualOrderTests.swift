import XCTest
@testable import HITListCore

/// Round 44, brief 230: a list sorted by hand, by one number a task, of which a drag writes as few as it can.
final class ManualOrderTests: XCTestCase {
    /// A list as a person sees it: names in the list's own order, and the numbers given so far.
    private struct Model {
        var base: [String]
        var numbers: [String: Int] = [:]
        var fixed: Set<String> = []

        var shown: [String] {
            let tasks = base.map { PlainTask(title: $0, manualOrder: numbers[$0] ?? 0) }
            return ManualOrder.ordered(tasks).map(\.filterTitle)
        }

        /// Moves `name` to `offset` of what is shown, and says how many numbers that wrote.
        mutating func move(_ name: String, to offset: Int) -> Int {
            let rows = shown.map { ManualOrder.Row(id: $0, number: fixed.contains($0) ? nil : numbers[$0] ?? 0) }
            let changes = ManualOrder.changes(moving: name, to: offset, in: rows)
            for (name, number) in changes {
                XCTAssertGreaterThan(number, 0, "0 is a task with no place")
                XCTAssertNotEqual(numbers[name], number, "only what changes is written")
                numbers[name] = number
            }
            return changes.count
        }
    }

    func testChoosingByHandMovesNothing() {
        XCTAssertEqual(Model(base: ["c", "a", "b"]).shown, ["c", "a", "b"])
        let now = Date(timeIntervalSinceReferenceDate: 0)
        let tasks = [PlainTask(title: "low", priority: 4), PlainTask(title: "high", priority: 1), PlainTask(title: "middle", priority: 2)]
        let sections = GroupedOrdering.sections(tasks, by: .manual, groupOrder: [String](), now: now)
        XCTAssertEqual(sections.map(\.key), [.all], "one list with no headers")
        XCTAssertEqual(sections[0].tasks.map(\.filterTitle), ["high", "middle", "low"], "as by priority")
    }

    func testAMoveWritesAsFewNumbersAsItCan() {
        var list = Model(base: ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(list.move("e", to: 0), 1, "to the top: its own")
        XCTAssertEqual(list.shown, ["e", "a", "b", "c", "d", "f"])
        XCTAssertEqual(list.move("d", to: 3), 3, "among those with no place: its own and those of the two above it")
        XCTAssertEqual(list.shown, ["e", "a", "b", "d", "c", "f"])
        XCTAssertEqual(list.move("d", to: 1), 1, "between two that have one")
        XCTAssertEqual(list.shown, ["e", "d", "a", "b", "c", "f"])
        XCTAssertEqual(list.move("f", to: 0), 1, "to the top again")
        XCTAssertEqual(list.move("f", to: 5), 1, "to the end of those that have one")
        XCTAssertEqual(list.shown, ["e", "d", "a", "b", "f", "c"])
        XCTAssertEqual(list.numbers["c"], nil, "never moved, never written")
    }

    func testARowPutBackWritesNothing() {
        var list = Model(base: ["a", "b", "c"])
        XCTAssertEqual(list.move("b", to: 1), 0)
        XCTAssertEqual(list.move("b", to: 2), 0, "a list counts the row itself: just below it is where it is")
        XCTAssertEqual(list.move("a", to: 0), 0)
        XCTAssertEqual(list.move("c", to: 3), 0)
        XCTAssertEqual(list.move("nobody", to: 0), 0)
        XCTAssertTrue(list.numbers.isEmpty)
    }

    /// A new task joins those that nobody has moved, in the list's own order; it never lands among what was put in order.
    func testANewTaskComesBelowWhatWasPlaced() {
        var list = Model(base: ["a", "b", "c"])
        _ = list.move("c", to: 1)
        XCTAssertEqual(list.shown, ["a", "c", "b"])
        list.base.insert("first by priority", at: 0)
        XCTAssertEqual(list.shown, ["a", "c", "first by priority", "b"])
    }

    /// The same two rows parted again and again: when no number is left between them the few beside them are spread out, not the list.
    func testNoRoomLeftSpreadsTheShortestRun() {
        var list = Model(base: (0..<40).map { "t\($0)" })
        _ = list.move("t39", to: 38) // everything above gets a place
        let before = list.numbers.count
        XCTAssertEqual(before, 39)
        var most = 0
        for turn in 0..<200 {
            let shown = list.shown, name = shown[2 + turn % 3 + 10]
            most = max(most, list.move(name, to: 1))
            var expected = shown.filter { $0 != name }
            expected.insert(name, at: 1)
            XCTAssertEqual(list.shown, expected, "turn \(turn)")
        }
        XCTAssertLessThan(most, 12, "the run that was spread at the worst")
    }

    /// Neighbours with the same number, or with none between them, as two devices or an older record can leave them.
    func testNumbersThatOthersLeft() {
        var list = Model(base: ["a", "b", "c", "d"], numbers: ["a": 7, "b": 7, "c": 8, "d": 9])
        XCTAssertEqual(list.shown, ["a", "b", "c", "d"], "the list's own order parts equals")
        XCTAssertLessThanOrEqual(list.move("d", to: 1), 3)
        XCTAssertEqual(list.shown, ["a", "d", "b", "c"])
        list = Model(base: ["a", "b", "c"], numbers: ["a": 1, "b": 2, "c": 3])
        _ = list.move("c", to: 0)
        XCTAssertEqual(list.shown, ["c", "a", "b"], "above 1 there is no number: the run is spread")
    }

    /// A shared task has no number: it stays where the list's own order has it, below what was placed.
    func testARowThatCanHaveNoPlace() {
        var list = Model(base: ["a", "shared", "b", "c"], fixed: ["shared"])
        XCTAssertEqual(list.move("shared", to: 3), 0)
        XCTAssertEqual(list.move("c", to: 2), 2)
        XCTAssertEqual(list.shown, ["a", "c", "shared", "b"])
    }

    /// Whatever is dragged where, the list shows it there, and numbers no more than it must.
    func testMovesEndWhereTheyWereLetGo() {
        var random = SeededRandom(44)
        for _ in 0..<60 {
            let count = Int.random(in: 2...30, using: &random)
            var list = Model(base: (0..<count).map { "t\($0)" })
            for turn in 0..<80 {
                let shown = list.shown, from = Int.random(in: 0..<count, using: &random), to = Int.random(in: 0...count, using: &random)
                var expected = shown
                let name = expected.remove(at: from)
                expected.insert(name, at: to > from ? to - 1 : to)
                let unplacedAbove = expected.prefix { $0 != name }.filter { list.numbers[$0] == nil }.count
                let hadRoom = unplacedAbove > 0
                let written = list.move(name, to: to)
                XCTAssertEqual(list.shown, expected, "turn \(turn)")
                if expected == shown { XCTAssertEqual(written, 0) }
                if hadRoom, expected != shown { XCTAssertEqual(written, unplacedAbove + 1, "its own and those above it that had none") }
            }
        }
    }

    /// Two devices that each move a row before they hear of each other. What the engine makes of the numbers: one that one of them wrote
    /// stands, of two the moved row's own, else either. Each row is where it was put, and the others are as they were.
    func testTwoDevicesThatMoveARowEachKeepBoth() {
        var random = SeededRandom(247)
        for history in 0..<600 {
            let count = Int.random(in: 3...12, using: &random)
            var start = Model(base: (0..<count).map { "t\($0)" })
            func anywhere() -> Int { Int.random(in: 0...count, using: &random) }
            if history % 2 == 1 { _ = start.move("t\(anywhere() % count)", to: anywhere()) }
            let names = start.base.shuffled(using: &random), mine = names[0], theirs = names[1]
            var here = start, there = start, both = start
            _ = here.move(mine, to: anywhere())
            _ = there.move(theirs, to: anywhere())
            for name in names {
                let (a, b) = (here.numbers[name], there.numbers[name]), old = start.numbers[name]
                both.numbers[name] = a == old ? b : b == old || name == mine ? a : name == theirs ? b : Bool.random(using: &random) ? a : b
            }
            XCTAssertEqual(both.shown.filter { $0 != theirs }, here.shown.filter { $0 != theirs }, "\(history): \(start.shown), \(mine) here")
            XCTAssertEqual(both.shown.filter { $0 != mine }, there.shown.filter { $0 != mine }, "\(history): \(start.shown), \(theirs) there")
        }
    }
}
