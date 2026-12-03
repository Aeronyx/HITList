import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 212: search shows at most three completed matches and the way to the rest, and Completed can be searched. The
/// store answers (`CompletedSearch`): these run on an in-memory store, which is SQLite as the real one is.
@MainActor
final class CompletedSearchTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private let now = Date()

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    @discardableResult
    private func done(_ title: String, notes: String = "", minutesAgo: Double, parent: TaskItem? = nil) -> TaskItem {
        let task = TaskItem(title: title, notes: notes)
        task.isCompleted = true
        task.completedAt = now.addingTimeInterval(-minutesAgo * 60)
        task.createdAt = now.addingTimeInterval(-minutesAgo * 60 - 3_600)
        context.insert(task)
        task.parent = parent
        return task
    }

    @discardableResult
    private func open(_ title: String, notes: String = "") -> TaskItem {
        let task = TaskItem(title: title, notes: notes)
        context.insert(task)
        return task
    }

    // MARK: - Item 2: the count and the three rows

    func testTheCountIsEveryMatchAndTheRowsAreTheNewestThreeTitleMatches() throws {
        for n in 1...5 { done("Passport \(n)", minutesAgo: Double(n) * 10) }
        done("Bank", notes: "the passport fee", minutesAgo: 1)
        done("Form", notes: "passport copy", minutesAgo: 2)
        done("Milk", minutesAgo: 3)
        open("Passport photos")
        try context.save()
        let words = ["passport"]
        XCTAssertEqual(CompletedSearch.count(words, in: context), 7)
        XCTAssertEqual(CompletedSearch.shown(words, in: context).map(\.title), ["Passport 1", "Passport 2", "Passport 3"],
                       "title matches before the newer notes matches, newest first")
    }

    func testNotesMatchesFillWhatTitleMatchesLeave() throws {
        done("Renew passport", minutesAgo: 500)
        done("Bank", notes: "the passport fee", minutesAgo: 30)
        done("Form", notes: "PASSPORT copy", minutesAgo: 10)
        done("Lunch", notes: "passport photo booth", minutesAgo: 20)
        try context.save()
        XCTAssertEqual(CompletedSearch.shown(["passport"], in: context).map(\.title), ["Renew passport", "Form", "Lunch"])
        XCTAssertEqual(CompletedSearch.count(["passport"], in: context), 4)
    }

    func testTheStoreIgnoresCaseAndAccentsAsSearchDoes() throws {
        done("Café with Ana", minutesAgo: 5)
        done("cafe run", minutesAgo: 6)
        done("Lunch", notes: "CAFÉ on Friday", minutesAgo: 7)
        done("Coffee", minutesAgo: 8)
        try context.save()
        XCTAssertEqual(CompletedSearch.count(["cafe"], in: context), 3)
        XCTAssertEqual(CompletedSearch.count(["CAFÉ"], in: context), 3)
        XCTAssertEqual(CompletedSearch.shown(["café"], in: context).map(\.title), ["Café with Ana", "cafe run", "Lunch"])
        XCTAssertEqual(CompletedSearch.count(["cafe", "friday"], in: context), 1, "every word, in the title or the notes")
    }

    func testSubtasksAndOpenTasksStayOut() throws {
        let parent = open("Trip")
        done("Pack the passport", minutesAgo: 1, parent: parent)
        open("Passport photos")
        try context.save()
        XCTAssertEqual(CompletedSearch.count(["passport"], in: context), 0)
        XCTAssertTrue(CompletedSearch.shown(["passport"], in: context).isEmpty)
    }

    /// The store's rows and count are core's rule over every task (`TaskOrdering.searchMatches`), on random stores.
    func testTheStoreAgreesWithCoresRuleOnRandomStores() throws {
        var random = TaskActions.SeedRandom(seed: 212)
        let words = ["blue", "car", "Ärzte", "note", "plan"]
        let spellings = ["Blue", "blue", "BLUE", "car", "Car", "ärzte", "Arzte", "AERZTE", "note", "plan", "planet"]
        for n in 0..<400 {
            let title = (0..<(1 + random.next(3))).map { _ in spellings[random.next(spellings.count)] }.joined(separator: " ")
            let notes = random.next(3) == 0 ? spellings[random.next(spellings.count)] : ""
            let task = TaskItem(title: "\(title) \(n)", notes: notes)
            task.isCompleted = random.next(4) != 0
            task.completedAt = task.isCompleted ? now.addingTimeInterval(-Double(random.next(10_000)) * 60) : nil
            context.insert(task)
        }
        try context.save()
        let every = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
        for query in [["blue"], ["car", "blue"], ["arzte"], ["note"], ["plan", "car"], words] {
            let found = TaskOrdering.searchMatches(every, text: query.joined(separator: " ")) { $0.completedAt }
            XCTAssertEqual(CompletedSearch.count(query, in: context), found.completedCount, "\(query)")
            XCTAssertEqual(CompletedSearch.shown(query, in: context).map(\.id), found.completed.map(\.id), "\(query)")
        }
    }

    // MARK: - Item 3: the row to the rest

    func testTheRowShowsOnlyWhenMoreThanThreeMatch() throws {
        for n in 1...3 { done("Passport \(n)", minutesAgo: Double(n)) }
        try context.save()
        func model() -> SearchResultsModel {
            SearchResultsModel(text: "passport", unfinishedQuery: nil, open: [],
                               completed: CompletedSearch.shown(["passport"], in: context),
                               completedCount: CompletedSearch.count(["passport"], in: context))
        }
        XCTAssertEqual(model().completed.count, 3)
        XCTAssertFalse(model().leadsToCompleted, "three: no row")
        done("Passport 4", minutesAgo: 9)
        try context.save()
        XCTAssertEqual(model().completed.count, TaskOrdering.searchCompletedShown)
        XCTAssertEqual(model().completedCount, 4)
        XCTAssertTrue(model().leadsToCompleted)
        XCTAssertEqual(model().text, "passport")
        XCTAssertEqual(SearchAllCompletedRow.words(41), "All 41 completed matches")
    }

    func testNoCompletedMatchNoSection() throws {
        open("Passport photos")
        try context.save()
        let model = SearchResultsModel(text: "passport", tasks: try context.fetch(FetchDescriptor<TaskItem>()))
        XCTAssertEqual(model.tasks.map(\.title), ["Passport photos"])
        XCTAssertTrue(model.completed.isEmpty)
        XCTAssertFalse(model.leadsToCompleted)
    }

    /// The words travel with the press and are taken once; nothing is pending before a press or after Completed opened.
    func testTheRowHandsItsWordsToCompletedOnce() {
        CompletedSearchHandoff.forget()
        XCTAssertNil(CompletedSearchHandoff.take())
        XCTAssertTrue(CompletedSearchHandoff.hand("passport"))
        XCTAssertEqual(CompletedSearchHandoff.take(), "passport")
        XCTAssertNil(CompletedSearchHandoff.take(), "taken once: Completed opened another way starts empty")
    }

    /// Second and third reviews of 212: two quick presses open Completed once, whether or not the first one's
    /// Completed has already taken its words (it can appear before the second tap lands); a press a second later
    /// opens again, with its own words.
    func testTwoQuickPressesOpenCompletedOnce() {
        CompletedSearchHandoff.forget()
        let now = Date()
        XCTAssertTrue(CompletedSearchHandoff.hand("task 1", now: now))
        XCTAssertFalse(CompletedSearchHandoff.hand("task 1", now: now.addingTimeInterval(0.2)), "the second quick press")
        XCTAssertEqual(CompletedSearchHandoff.take(now: now.addingTimeInterval(0.3)), "task 1")
        XCTAssertFalse(CompletedSearchHandoff.hand("task", now: now.addingTimeInterval(0.4)),
                       "Completed took the first already: the second tap still opens nothing")
        XCTAssertNil(CompletedSearchHandoff.take(now: now.addingTimeInterval(0.5)), "and left no words behind")
        let later = now.addingTimeInterval(CompletedSearchHandoff.opening)
        XCTAssertTrue(CompletedSearchHandoff.hand("task 2", now: later), "a second later is a press of its own")
        XCTAssertEqual(CompletedSearchHandoff.take(now: later.addingTimeInterval(0.3)), "task 2", "the words of the press that opens")
        XCTAssertTrue(CompletedSearchHandoff.hand("task 3", now: later.addingTimeInterval(-60)), "a clock set back holds nothing back")
        CompletedSearchHandoff.forget()
    }

    /// Third review of 212: words handed to a Completed that never opened are not left for the next one.
    func testWordsHandedToACompletedThatNeverOpenedAreDropped() {
        CompletedSearchHandoff.forget()
        let now = Date()
        XCTAssertEqual(CompletedSearchHandoff.waits, 5)
        XCTAssertTrue(CompletedSearchHandoff.hand("passport", focus: true, now: now))
        XCTAssertNil(CompletedSearchHandoff.take(now: now.addingTimeInterval(CompletedSearchHandoff.waits)),
                     "Completed opened another way, later: empty")
        XCTAssertFalse(CompletedSearchHandoff.focuses, "and it does not take the keyboard")
        XCTAssertNil(CompletedSearchHandoff.take(now: now.addingTimeInterval(1)), "dropped, not kept for a later look")
        XCTAssertTrue(CompletedSearchHandoff.hand("lease", now: now.addingTimeInterval(10)))
        XCTAssertEqual(CompletedSearchHandoff.take(now: now.addingTimeInterval(10 + CompletedSearchHandoff.waits - 0.1)), "lease",
                       "inside the wait the words are Completed's")
        CompletedSearchHandoff.forget()
    }

    /// Review of 212, C4: the Mac's and the iPad's row hands the keyboard over with the words; the iPhone's does not.
    func testTheSidebarsRowHandsTheKeyboardOver() {
        CompletedSearchHandoff.forget()
        CompletedSearchHandoff.hand("task", focus: true)
        XCTAssertTrue(CompletedSearchHandoff.focuses)
        _ = CompletedSearchHandoff.take()
        XCTAssertFalse(CompletedSearchHandoff.focuses)
        CompletedSearchHandoff.forget()
        XCTAssertTrue(CompletedSearchHandoff.hand("task"))
        XCTAssertFalse(CompletedSearchHandoff.focuses)
        CompletedSearchHandoff.forget()
    }

    /// Review of 212, B3: the undo of a reopen puts back every stored field of the task and of the lines the reopen
    /// opened (all but `updatedAt`, which moves on so the sync sends the undo), a repeat's included.
    func testUndoOfAReopenPutsBackEveryStoredField() throws {
        for recurrence in [nil, RecurrenceRule.daily] {
            container = ModelContainerFactory.preview()
            let task = TaskItem(title: "Checklist task", notes: "n", priority: 2, recurrence: recurrence)
            context.insert(task)
            try context.save()
            let a = try TaskActions.addSubtask("Line a", to: task, in: context)
            let b = try TaskActions.addSubtask("Line b", to: task, in: context)
            let c = try TaskActions.addSubtask("Line c", to: task, in: context)
            TaskActions.toggleCompletion(c, in: context, now: now.addingTimeInterval(-90_000))
            TaskActions.toggleCompletion(task, in: context, now: now.addingTimeInterval(-86_400))
            XCTAssertTrue(task.isCompleted && a.isCompleted && b.isCompleted && c.isCompleted)
            let before = [task, a, b, c].map(Self.storedFields)

            let toggles = SearchToggles()
            toggles.toggle(task, in: context)
            XCTAssertFalse(task.isCompleted || a.isCompleted || b.isCompleted)
            XCTAssertTrue(c.isCompleted, "a line ticked before the task was done stays ticked")
            toggles.undo(in: context)
            XCTAssertEqual([task, a, b, c].map(Self.storedFields), before, "repeat \(recurrence != nil)")
        }
    }

    /// Every stored field of a task but `updatedAt`.
    private static func storedFields(_ t: TaskItem) -> [String] {
        [t.id.uuidString, t.title, t.notes, "\(t.priority)", "\(String(describing: t.dueDate))", "\(t.hasDueTime)",
         "\(t.isCompleted)", "\(String(describing: t.completedAt))", "\(t.recurrence ?? "-")", "\(t.sortOrder)",
         "\(t.createdAt)", t.project?.id.uuidString ?? "-", (t.labels ?? []).map(\.id.uuidString).sorted().joined(),
         "\(String(describing: t.reminderOffsetMinutes))", "\(String(describing: t.deadline))", t.locationName ?? "-",
         "\(t.flipTarget)", "\(t.flipCount)", "\(String(describing: t.flipPeriodStart))", t.parent?.id.uuidString ?? "-",
         "\(String(describing: t.reminderDate))", t.switchboard?.id.uuidString ?? "-", "\(t.overdueBecomesTask)",
         (t.subtasks ?? []).map(\.id.uuidString).sorted().joined()]
    }

    /// Item 6: a filter query is unchanged, and shows no Completed section of this kind.
    func testAFilterQueryHasNoCompletedSection() throws {
        done("Passport", minutesAgo: 1)
        open("Passport photos").priority = 1
        try context.save()
        let every = try context.fetch(FetchDescriptor<TaskItem>())
        let p1 = SearchResultsModel(text: "p1", tasks: every)
        XCTAssertEqual(p1.tasks.map(\.title), ["Passport photos"])
        XCTAssertTrue(p1.completed.isEmpty)
        XCTAssertEqual(p1.completedCount, 0)
        let named = SearchResultsModel(text: "completed", tasks: every)
        XCTAssertEqual(named.tasks.map(\.title), ["Passport"], "its words name completed tasks: they are its rows")
        XCTAssertTrue(named.completed.isEmpty)
    }

    // MARK: - Item 4: Completed narrowed by its own field

    /// Completed's rows, as its screen fetches and pages them (`TaskListView.tasks`, `CompletedPaging`), newest first.
    private func completedRows(words: [String], limit: Int?) throws -> [TaskItem] {
        let fetched = try context.fetch(TaskListView.tasks(for: .completed, showCompleted: false, completedLimit: limit,
                                                           completedWords: words))
        let page = limit.map { CompletedPaging.tasks(fetched: fetched, limit: $0, words: words, in: context) } ?? fetched
        return CompletedPaging.ordered(try FilterQuery("completed").apply(to: page))
    }

    func testCompletedNarrowsOverEveryCompletedTaskAcrossPages() throws {
        // 1,000 completed tasks, one in three a match, the matches spread over every age: the first page of 150 alone
        // holds 50 of them.
        for n in 0..<1_000 {
            done(n % 3 == 0 ? "Blue car \(n)" : "Errand \(n)", notes: n % 7 == 0 ? "car wash" : "", minutesAgo: Double(n))
        }
        try context.save()
        // Ties across the first page's edge: twenty matches completed at the moment of the 145th newest match.
        let before = CompletedPaging.ordered(try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
            .filter { $0.isCompleted && TaskOrdering.matchesSearch($0, words: ["car"]) })
        let tie = try XCTUnwrap(before[144].completedAt)
        for n in 0..<20 {
            let task = done("Blue car tie \(n)", minutesAgo: 0)
            task.completedAt = tie
            task.createdAt = now.addingTimeInterval(-7_200 - Double(n))
        }
        try context.save()
        let every = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
        let expected = CompletedPaging.ordered(every.filter { $0.isCompleted && TaskOrdering.matchesSearch($0, words: ["car"]) })
        XCTAssertGreaterThan(expected.count, CompletedPaging.page * 2, "more than two pages of matches")
        var limit = CompletedPaging.page
        var shown = try completedRows(words: ["car"], limit: limit)
        XCTAssertGreaterThanOrEqual(shown.count, limit)
        XCTAssertTrue(shown.allSatisfy { TaskOrdering.matchesSearch($0, words: ["car"]) }, "only matches")
        XCTAssertEqual(shown.map(\.id), expected.prefix(shown.count).map(\.id), "the newest matches, newest first")
        while shown.count < expected.count {
            limit = CompletedPaging.next(after: limit)
            shown = try completedRows(words: ["car"], limit: limit)
            XCTAssertEqual(shown.map(\.id), expected.prefix(shown.count).map(\.id), "page of \(limit)")
        }
        XCTAssertEqual(shown.count, expected.count, "every match, not only the first page's")
        // Two words, each in the title or the notes.
        let two = try completedRows(words: ["blue", "wash"], limit: nil)
        XCTAssertEqual(Set(two.map(\.id)),
                       Set(every.filter { $0.isCompleted && TaskOrdering.matchesSearch($0, words: ["blue", "wash"]) }.map(\.id)))
        XCTAssertFalse(two.isEmpty)
        XCTAssertTrue(two.allSatisfy { $0.title.hasPrefix("Blue car") && $0.notes == "car wash" })
    }

    func testAnEmptyFieldIsCompletedAsItWas() throws {
        for n in 0..<40 { done("Task \(n)", minutesAgo: Double(n)) }
        open("Open one")
        try context.save()
        let whole = try completedRows(words: [], limit: CompletedPaging.page)
        XCTAssertEqual(whole.count, 40)
        XCTAssertEqual(whole.first?.title, "Task 0")
        XCTAssertEqual(try completedRows(words: TaskOrdering.searchWords("   "), limit: CompletedPaging.page).count, 40)
    }

    /// Second review of 212, C2: the line quotes at most `completedSearchQuoted` (40) characters, then an ellipsis.
    func testTheLineQuotesAtMost40Characters() {
        XCTAssertEqual(EmptyListWords.completedSearchQuoted, 40)
        let long = String(repeating: "x", count: 5_000)
        XCTAssertEqual(EmptyListWords.completedSearch(long, card: false).title,
                       "No completed task matches ‘\(String(repeating: "x", count: 40))…’.")
        let forty = String(repeating: "y", count: 40)
        XCTAssertEqual(EmptyListWords.completedSearch(forty, card: true).detail, "No completed task matches ‘\(forty)’.")
    }

    func testAFieldThatFindsNothingSaysSo() {
        XCTAssertEqual(EmptyListWords.completedSearch(" zebra ", card: false).title, "No completed task matches ‘zebra’.")
        let card = EmptyListWords.completedSearch("zebra", card: true)
        XCTAssertEqual(card.title, "No matches")
        XCTAssertEqual(card.detail, "No completed task matches ‘zebra’.")
    }

    // MARK: - Item 7: the toast with Undo

    func testCompletingAResultShowsTheToastAndUndoReopensIt() throws {
        let task = open("Passport photos")
        try context.save()
        let toggles = SearchToggles()
        toggles.toggle(task, in: context)
        XCTAssertTrue(task.isCompleted)
        XCTAssertEqual(toggles.message, "Completed ‘Passport photos’")
        toggles.undo(in: context)
        XCTAssertFalse(task.isCompleted)
        XCTAssertNil(toggles.message)
    }

    func testReopeningAResultShowsTheToastAndUndoCompletesItAtItsMoment() throws {
        let task = done("Renew passport", minutesAgo: 600)
        try context.save()
        let moment = task.completedAt
        let toggles = SearchToggles()
        toggles.toggle(task, in: context)
        XCTAssertFalse(task.isCompleted)
        XCTAssertEqual(toggles.message, "Reopened ‘Renew passport’")
        toggles.undo(in: context)
        XCTAssertTrue(task.isCompleted)
        XCTAssertEqual(task.completedAt, moment, "back in its place in Completed")
    }

    func testTappingAToastedRowAgainIsItsUndo() throws {
        let task = open("Call the bank")
        let other = done("Renew passport", minutesAgo: 5)
        try context.save()
        let toggles = SearchToggles()
        toggles.toggle(task, in: context)
        toggles.toggle(other, in: context)
        XCTAssertEqual(toggles.message, "2 changed")
        toggles.toggle(task, in: context)
        XCTAssertFalse(task.isCompleted, "put back as it was")
        XCTAssertEqual(toggles.message, "Reopened ‘Renew passport’")
    }
}
