import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Review of brief 212: where the store's matching (`CompletedSearch`, SQLite) and core's in-memory rule
/// (`TaskOrdering.matchesSearch`, which master used for every task) disagree. A disagreement where the store finds
/// nothing is a completed task master's search found and this branch's does not.
@MainActor
final class Review212SearchProbeTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private struct Case {
        let title: String
        let notes: String
        let query: String
    }

    private let cases: [Case] = [
        Case(title: "Straße", notes: "", query: "strasse"),
        Case(title: "STRASSE", notes: "", query: "straße"),
        Case(title: "İstanbul", notes: "", query: "istanbul"),
        Case(title: "istanbul", notes: "", query: "İSTANBUL"),
        Case(title: "ılık", notes: "", query: "ILIK"),
        Case(title: "Caf\u{E9}", notes: "", query: "cafe"),
        Case(title: "Cafe\u{301}", notes: "", query: "caf\u{E9}"),
        Case(title: "Caf\u{E9}", notes: "", query: "cafe\u{301}"),
        Case(title: "Cafe\u{301} run", notes: "", query: "cafe"),
        Case(title: "\u{FB01}le", notes: "", query: "file"),
        Case(title: "file", notes: "", query: "\u{FB01}le"),
        Case(title: "Room \u{FF11}\u{FF12}\u{FF13}", notes: "", query: "123"),
        Case(title: "Room 123", notes: "", query: "\u{FF11}\u{FF12}\u{FF13}"),
        Case(title: "🎉", notes: "", query: "🎉"),
        Case(title: "Party 🎉🎂", notes: "", query: "🎂"),
        Case(title: "👨‍👩‍👧 trip", notes: "", query: "👨‍👩‍👧"),
        Case(title: "שָׁלוֹם", notes: "", query: "שלום"),
        Case(title: "مُحَمَّد", notes: "", query: "محمد"),
        Case(title: "東京都の会議", notes: "", query: "会議"),
        Case(title: "東京都の会議", notes: "", query: "京都"),
        Case(title: "100% done", notes: "", query: "%"),
        Case(title: "100 done", notes: "", query: "%"),
        Case(title: "axb", notes: "", query: "a_b"),
        Case(title: "a_b", notes: "", query: "_"),
        Case(title: "axyb", notes: "", query: "a%b"),
        Case(title: "axb", notes: "", query: "a*b"),
        Case(title: "axb", notes: "", query: "a?b"),
        Case(title: "a*b", notes: "", query: "*"),
        Case(title: "say \"hi\"", notes: "", query: "\"hi\""),
        Case(title: "back\\slash", notes: "", query: "\\"),
        Case(title: "C:\\path", notes: "", query: "c:\\p"),
        Case(title: "#Work", notes: "", query: "#work"),
        Case(title: "@home", notes: "", query: "@HOME"),
        Case(title: "Wow!", notes: "", query: "wow!"),
        Case(title: "It\u{2019}s", notes: "", query: "it's"),
        Case(title: "Title", notes: "line one\nsecret word", query: "secret"),
        Case(title: "Title", notes: "line one\nsecret word", query: "one secret"),
        Case(title: "\u{212A}elvin", notes: "", query: "kelvin"),
        Case(title: "\u{212B}ngstrom", notes: "", query: "angstrom"),
        Case(title: "Øresund", notes: "", query: "oresund"),
        Case(title: "Œuvre", notes: "", query: "oeuvre"),
        Case(title: "x\u{B2}", notes: "", query: "x2"),
        Case(title: "\u{D55C}\u{AD6D}", notes: "", query: "\u{1112}\u{1161}\u{11AB}"),
        Case(title: "\u{1112}\u{1161}\u{11AB}\u{1100}\u{116E}\u{11A8}", notes: "", query: "\u{D55C}"),
        Case(title: "ǅ", notes: "", query: "dž"),
        Case(title: "ﬀ", notes: "", query: "FF"),
        Case(title: "ΣΊΣΥΦΟΣ", notes: "", query: "σίσυφος"),
        Case(title: "Mañana", notes: "", query: "MANANA"),
        Case(title: "a\u{00A0}b", notes: "", query: "a"),
        Case(title: "x", notes: "", query: "x"),
        Case(title: "Zebra", notes: "", query: "z"),
        Case(title: "Ⅻ", notes: "", query: "xii"),
        Case(title: "ｶﾀｶﾅ", notes: "", query: "カタカナ"),
        Case(title: "ひらがな", notes: "", query: "ヒラガナ"),
    ]

    /// One completed task per case, alone in the store; the store's count and three against core's rule.
    func testStoreAgainstMemoryCaseByCase() throws {
        var lines: [String] = []
        for item in cases {
            container = ModelContainerFactory.preview()
            let task = TaskItem(title: item.title, notes: item.notes)
            task.isCompleted = true
            task.completedAt = Date()
            context.insert(task)
            try context.save()
            let words = TaskOrdering.searchWords(item.query)
            let every = try context.fetch(FetchDescriptor<TaskItem>())
            let memory = TaskOrdering.searchMatches(every, text: item.query) { $0.completedAt }
            let store = CompletedSearch.count(words, in: context)
            let shown = CompletedSearch.shown(words, in: context).count
            let intent = SearchIntent(item.query)
            let isText: Bool = { if case .text = intent { return true }; return false }()
            let line = "\(store == memory.completedCount ? "same" : "DIFF") memory=\(memory.completedCount) store=\(store) shown=\(shown) text=\(isText) title=\(item.title.debugDescription) query=\(item.query.debugDescription)"
            lines.append(line)
        }
        let report = lines.joined(separator: "\n")
        print("REV212-PROBE\n" + report + "\nREV212-END")
        // Known, left on purpose (the supervisor's message after the review of brief 212: "the decomposed-Hangul
        // difference is left"): Hangul typed one way and stored the other, precomposed ("한") against conjoining jamo
        // ("ᄒ ᅡ ᆫ"), is not found by the store where core's in-memory rule finds it. Both directions are that one case.
        let knownHangul = ["title=\"\u{D55C}\u{AD6D}\" query=\"\u{1112}\u{1161}\u{11AB}\"",
                           "title=\"\u{1112}\u{1161}\u{11AB}\u{1100}\u{116E}\u{11A8}\" query=\"\u{D55C}\""]
        // Compared scalar by scalar: as Strings, the two are equal and equal to their composed forms.
        let known = knownHangul.map { Array($0.unicodeScalars) }
        let diffs = lines.filter { line in
            line.hasPrefix("DIFF") && !known.contains { Array(line.unicodeScalars.suffix($0.count)) == $0 }
        }
        XCTAssertTrue(diffs.isEmpty, "store and memory disagree:\n" + diffs.joined(separator: "\n"))
    }

    /// One letter typed many times ("a a a …"): the count and the three rows as SQLite's depth limit nears.
    func testARepeatedWordNearTheDepthLimit() throws {
        container = ModelContainerFactory.preview()
        for n in 1...5 {
            let task = TaskItem(title: "a\(n)")
            task.isCompleted = true
            task.completedAt = Date().addingTimeInterval(-Double(n))
            context.insert(task)
        }
        try context.save()
        var absurd: [String] = []
        for count in stride(from: 400, through: 1_100, by: 50) {
            let words = Array(repeating: "a", count: count)
            let n = CompletedSearch.count(words, in: context)
            let shown = CompletedSearch.shown(words, in: context).count
            let model = SearchResultsModel(text: words.joined(separator: " "), unfinishedQuery: nil, open: [],
                                           completed: CompletedSearch.shown(words, in: context), completedCount: n)
            print("REV212-REPEAT \(count) words: count=\(n) shown=\(shown) row=\(model.leadsToCompleted ? SearchAllCompletedRow.words(n) : "none")")
            if model.leadsToCompleted && !model.completed.isEmpty && n != 5 { absurd.append("\(count): \(SearchAllCompletedRow.words(n))") }
            XCTAssertTrue(n == 5 || n == 0, "\(count) words: count \(n)")
        }
        XCTAssertTrue(absurd.isEmpty, "rows shown with a wrong count: \(absurd)")
    }

    /// Many words: a pasted paragraph. Every word nests one more predicate; SQLite's expression depth is finite.
    func testManyWordsStillCountAndList() throws {
        for count in [10, 50, 200, 600, 1_000] {
            container = ModelContainerFactory.preview()
            let words = (0..<count).map { "w\($0 % 40)" }
            let task = TaskItem(title: (0..<40).map { "w\($0)" }.joined(separator: " "))
            task.isCompleted = true
            task.completedAt = Date()
            context.insert(task)
            try context.save()
            let start = Date()
            let n = CompletedSearch.count(words, in: context)
            let shown = CompletedSearch.shown(words, in: context).count
            var fetchError: String = "none"
            do {
                _ = try context.fetch(TaskListView.tasks(for: .completed, showCompleted: false, completedLimit: 150,
                                                         completedWords: words))
            } catch {
                fetchError = "\(error)"
            }
            print("REV212-WORDS \(count) words: count=\(n) shown=\(shown) error=\(fetchError.prefix(200)) in \(Date().timeIntervalSince(start))s")
            XCTAssertEqual(n, 1, "\(count) words: the one task holds every word")
            XCTAssertEqual(shown, 1, "\(count) words")
        }
    }
}
