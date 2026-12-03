import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Brief 212, item 5: what a keystroke in search costs, before and after, on grown stores of 500 open and 5,000 or
/// 50,000 completed tasks (`TaskActions.seedGrownStore`, the store `-seedGrownStore 500,5000` makes). A measurement,
/// not a rule: it runs only when asked (`TEST_RUNNER_HITLIST_MEASURE_SEARCH=1`), on an in-memory SQLite store, and
/// prints its numbers.
///
/// Before: the results held every task of the store (one query of them all) and each rested keystroke searched every
/// one in memory, completed ones too. After: the open top-level tasks are searched in memory as before; the completed
/// ones are asked of the store (a count, and two fetches of three), as is Completed's own narrowed list.
@MainActor
final class SearchKeystrokeCostTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MEASURE_SEARCH"] == "1",
                          "a measurement: TEST_RUNNER_HITLIST_MEASURE_SEARCH=1 runs it")
        container = ModelContainerFactory.preview()
    }

    override func tearDown() async throws { container = nil }

    /// The search as it was before brief 212 (`TaskOrdering.search` at 0.9.22): every task, every word.
    private func oldSearch(_ tasks: [TaskItem], text: String, now: Date) -> [TaskItem] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let matches = TaskOrdering.topLevel(tasks).filter { task in
            FlipboardSwitch.listing(for: task, now: now) != .hidden && words.allSatisfy { word in
                task.filterTitle.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                    || task.filterNotes.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
        return TaskOrdering.sorted(matches.filter { !$0.filterIsCompleted }, now: now)
            + TaskOrdering.sorted(matches.filter(\.filterIsCompleted), now: now)
    }

    private func ms(_ block: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try block()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    private static let keystrokes = ["d", "do", "don", "done", "done t", "done ta", "done task", "done task 1",
                                     "done task 12", "ordinary", "grown task 4"]

    func testKeystrokeCost5000() throws { try measureStore(open: 500, completed: 5_000) }
    func testKeystrokeCost50000() throws { try measureStore(open: 500, completed: 50_000) }

    private func measureStore(open: Int, completed: Int) throws {
        let now = Date()
        let seeding = try ms { try TaskActions.seedGrownStore(.init(open: open, completed: completed), in: context, now: now) }
        // Each path from a context of its own, as a screen opened anew would read the store.
        let oldContext = ModelContext(container)
        var every: [TaskItem] = []
        let oldOpen = try ms { every = try oldContext.fetch(SearchScreen.everyTask) }
        var oldCold: Double = 0
        var oldKeys: [Double] = []
        var oldCounts: [String: Int] = [:]
        for (i, text) in Self.keystrokes.enumerated() {
            var found: [TaskItem] = []
            let t = ms { found = oldSearch(every, text: text, now: now) }
            if i == 0 { oldCold = t } else { oldKeys.append(t) }
            oldCounts[text] = found.count
        }

        let newContext = ModelContext(container)
        var openTasks: [TaskItem] = []
        let newOpen = try ms { openTasks = try newContext.fetch(TextSearchReader<EmptyView>.openTasks) }
        var newCold: Double = 0
        var newKeys: [Double] = []
        var completedKeys: [Double] = []
        for (i, text) in Self.keystrokes.enumerated() {
            let words = TaskOrdering.searchWords(text)
            var model: SearchResultsModel?
            let t = try ms {
                let cap = TaskOrdering.searchCompletedShown
                let inTitle = try newContext.fetch(CompletedSearch.newest(words, titleOnly: true, limit: cap))
                let any = try newContext.fetch(CompletedSearch.newest(words, limit: cap))
                model = SearchResultsModel(text: text, unfinishedQuery: nil, open: openTasks,
                                           completed: CompletedSearch.shown(inTitle: inTitle, any: any, words: words),
                                           completedCount: CompletedSearch.count(words, in: newContext), now: now)
            }
            if i == 0 { newCold = t } else { newKeys.append(t) }
            // The same matches as before: the open ones, and every completed one counted.
            let model_ = try XCTUnwrap(model)
            XCTAssertEqual(model_.tasks.count + model_.completedCount, oldCounts[text], text)
            // Completed narrowed by its own field: its first page, as the screen fetches it.
            let c = try ms {
                let fetched = try newContext.fetch(TaskListView.tasks(for: .completed, showCompleted: false,
                                                                      completedLimit: CompletedPaging.page,
                                                                      completedWords: words))
                let page = CompletedPaging.tasks(fetched: fetched, limit: CompletedPaging.page, words: words, in: newContext)
                _ = CompletedPaging.ordered(try FilterQuery("completed").apply(to: page))
            }
            completedKeys.append(c)
        }
        let line = String(format: "SEARCH-COST %d,%d seed %.0f ms | before: open the results %.1f ms (%d tasks), first keystroke %.1f, keystroke median %.1f max %.1f | after: open the results %.1f ms (%d open), first keystroke %.1f, keystroke median %.1f max %.1f | Completed narrowed, keystroke median %.1f max %.1f",
                          open, completed, seeding, oldOpen, every.count, oldCold, median(oldKeys), oldKeys.max() ?? 0,
                          newOpen, openTasks.count, newCold, median(newKeys), newKeys.max() ?? 0,
                          median(completedKeys), completedKeys.max() ?? 0)
        print(line)
        let attachment = XCTAttachment(string: line)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
