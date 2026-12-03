import XCTest
@testable import HITListCore

/// Brief 212: search shows its open matches as before, then at most `TaskOrdering.searchCompletedShown` completed ones:
/// a match in the title before a match only in the notes, the most recently completed first inside each.
final class SearchCompletedTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_790_000_000)

    private func done(_ title: String, notes: String = "", daysAgo: Int) -> (PlainTask, Date) {
        (PlainTask(title: title, notes: notes, isCompleted: true), base.addingTimeInterval(-Double(daysAgo) * 86_400))
    }

    private func matches(_ items: [(PlainTask, Date?)], open: [PlainTask] = [], text: String)
        -> TaskOrdering.SearchMatches<PlainTask> {
        let moments = Dictionary(items.map { ($0.0.filterTitle, $0.1) }, uniquingKeysWith: { a, _ in a })
        return TaskOrdering.searchMatches(open + items.map(\.0), text: text) { moments[$0.filterTitle] ?? nil }
    }

    /// Review of 212, C2: each word once, at most `searchWordLimit` (32) of them, in memory as in the store.
    func testWordsAreEachOnceAndAtMost32() {
        XCTAssertEqual(TaskOrdering.searchWordLimit, 32)
        XCTAssertEqual(TaskOrdering.searchWords("a b a B café cafe ｃａｆｅ"), ["a", "b", "café"])
        let pasted = (0..<1_000).map { "w\($0)" }.joined(separator: " ")
        XCTAssertEqual(TaskOrdering.searchWords(pasted), (0..<32).map { "w\($0)" })
        XCTAssertEqual(TaskOrdering.searchWords(String(repeating: "a ", count: 1_000)), ["a"])
        let task = PlainTask(title: (0..<40).map { "w\($0)" }.joined(separator: " "), isCompleted: true)
        XCTAssertEqual(TaskOrdering.searchMatches([task], text: pasted).completedCount, 1)
    }

    /// Review of 212, C1: width is ignored, as the store ignores it ("Room １２３" is found by "123", and the other way).
    func testWidthIsIgnored() {
        let wide = PlainTask(title: "Room \u{FF11}\u{FF12}\u{FF13}", isCompleted: true)
        let narrow = PlainTask(title: "Room 123", isCompleted: true)
        XCTAssertEqual(TaskOrdering.searchMatches([wide, narrow], text: "123").completedCount, 2)
        XCTAssertEqual(TaskOrdering.searchMatches([wide, narrow], text: "\u{FF11}\u{FF12}\u{FF13}").completedCount, 2)
        XCTAssertEqual(TaskOrdering.searchMatches([wide], text: "123").completed.count, 1)
    }

    func testTheCapIsThree() {
        XCTAssertEqual(TaskOrdering.searchCompletedShown, 3)
    }

    func testAtMostThreeCompletedAreShownAndAllAreCounted() {
        let items = (1...5).map { done("Passport \($0)", daysAgo: $0) }
        let found = matches(items.map { ($0.0, $0.1) }, open: [PlainTask(title: "Passport photos")], text: "passport")
        XCTAssertEqual(found.open.map(\.filterTitle), ["Passport photos"])
        XCTAssertEqual(found.completed.count, TaskOrdering.searchCompletedShown)
        XCTAssertEqual(found.completedCount, 5)
        XCTAssertEqual(found.completed.map(\.filterTitle), ["Passport 1", "Passport 2", "Passport 3"], "newest first")
    }

    func testATitleMatchComesBeforeANotesMatchWhateverTheirMoments() {
        let items = [
            done("Call the bank", notes: "about the passport fee", daysAgo: 1),
            done("Renew passport", daysAgo: 30),
            done("Mail the form", notes: "passport copy", daysAgo: 2),
            done("Passport photos", daysAgo: 400),
        ]
        let found = matches(items.map { ($0.0, $0.1) }, text: "PASSPORT")
        XCTAssertEqual(found.completed.map(\.filterTitle), ["Renew passport", "Passport photos", "Call the bank"])
        XCTAssertEqual(found.completedCount, 4)
    }

    /// With two words, a title match holds every word in the title; a task that needs its notes for one of them is a
    /// notes match.
    func testTwoWordsMatchInTheTitleOnlyWhenBothAreThere() {
        let items = [
            done("Dentist", notes: "bring the passport card", daysAgo: 1),
            done("Passport card", daysAgo: 50),
            done("Card for mum", daysAgo: 2),
        ]
        let found = matches(items.map { ($0.0, $0.1) }, text: "card passport")
        XCTAssertEqual(found.completed.map(\.filterTitle), ["Passport card", "Dentist"])
        XCTAssertEqual(found.completedCount, 2)
    }

    func testNoCompletedMatchNoCompletedRows() {
        let found = matches([done("Buy milk", daysAgo: 1)].map { ($0.0, $0.1) }, open: [PlainTask(title: "Passport")],
                            text: "passport")
        XCTAssertTrue(found.completed.isEmpty)
        XCTAssertEqual(found.completedCount, 0)
    }

    /// A task completed with no moment (an old store's) is the oldest; ties keep the order they were given in.
    func testNoMomentIsOldestAndTiesKeepTheirOrder() {
        let tie = base.addingTimeInterval(-86_400)
        let items: [(PlainTask, Date?)] = [
            (PlainTask(title: "Visa a", isCompleted: true), nil),
            (PlainTask(title: "Visa b", isCompleted: true), tie),
            (PlainTask(title: "Visa c", isCompleted: true), tie),
        ]
        XCTAssertEqual(matches(items, text: "visa").completed.map(\.filterTitle), ["Visa b", "Visa c", "Visa a"])
    }

    func testSubtasksStayOut() {
        let items: [(PlainTask, Date?)] = [(PlainTask(title: "Pack socks", isCompleted: true, isSubtask: true), base)]
        XCTAssertEqual(matches(items, text: "socks").completedCount, 0)
    }

    /// `search`, the flat list the other callers read: the open matches, then the completed ones search shows.
    func testSearchIsTheOpenMatchesThenTheShownCompleted() {
        let open = [PlainTask(title: "Passport photos", priority: 1), PlainTask(title: "Call", notes: "passport")]
        let completed = (1...5).map { PlainTask(title: "Passport \($0)", isCompleted: true) }
        let flat = TaskOrdering.search(open + completed, text: "passport")
        XCTAssertEqual(flat.map(\.filterTitle), ["Passport photos", "Call", "Passport 1", "Passport 2", "Passport 3"])
    }

    /// The order of the shown completed tasks is one rule, also given to the store's fetches (`searchCompletedOrder`).
    func testTheOrderRuleAlone() {
        let words = TaskOrdering.searchWords("  café  ")
        XCTAssertEqual(words, ["café"])
        let a = PlainTask(title: "Cafe", isCompleted: true)
        let b = PlainTask(title: "Lunch", notes: "CAFÉ", isCompleted: true)
        let c = PlainTask(title: "Café two", isCompleted: true)
        let moments = ["Cafe": base.addingTimeInterval(-10), "Lunch": base, "Café two": base.addingTimeInterval(-5)]
        let ordered = TaskOrdering.searchCompletedOrder([a, b, c], words: words) { moments[$0.filterTitle] }
        XCTAssertEqual(ordered.map(\.filterTitle), ["Café two", "Cafe", "Lunch"])
        XCTAssertTrue(TaskOrdering.matchesSearch(b, words: words))
        XCTAssertFalse(TaskOrdering.matchesSearchInTitle(b, words: words))
    }
}
