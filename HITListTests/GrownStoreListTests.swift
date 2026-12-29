import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 193: what the lists fetch on a grown store (most of it completed), and that every list still shows the same
/// rows in the same order. The rows are compared by each list's own rules over every task (what the lists read before
/// round 32) and over the list's own fetch, on grown stores of several sizes (`TaskActions.seedGrownStore`, a fixed
/// generator per size, so each size is a different random store), at several moments, Show completed off and on.
@MainActor
final class GrownStoreListTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func everyTask() throws -> [TaskItem] {
        try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    /// The tasks a list shows, by `TaskListView`'s rules, from `tasks`.
    private func matched(_ selection: SidebarItem, query: String?, showCompleted: Bool, tasks: [TaskItem],
                         now: Date) throws -> [UUID] {
        switch selection {
        case .today:
            return tasks.filter { TaskOrdering.isInToday($0, now: now, includeCompleted: showCompleted) }.map(\.id)
        case .inbox:
            return TaskOrdering.inbox(tasks, includeCompleted: showCompleted, now: now).map(\.id)
        default:
            var source = query ?? "all"
            if showCompleted, selection != .completed { source = "(\(source)) & (completed | !completed)" }
            return try FilterQuery(source, now: now).apply(to: tasks, now: now).map(\.id)
        }
    }

    private static let filterQueries = ["p1", "@grown-1 | @grown-2", "next 7 days & !#\"Grown 3\"", "all", "completed",
                                        "!completed", "completed & #\"Grown 2\"", "overdue | today", "no date",
                                        "recurring", "@flipboard", "search: task", "#Grown*", "(", "7 days & p2"]

    private func lists() throws -> [(SidebarItem, String?)] {
        var lists: [(SidebarItem, String?)] = [(.today, nil), (.inbox, nil), (.upcoming, "due after: today"),
                                               (.completed, "completed")]
        for project in try context.fetch(FetchDescriptor<Project>()) { lists.append((.project(project.id), "#\"\(project.name)\"")) }
        for label in try context.fetch(FetchDescriptor<TaskLabel>()) { lists.append((.label(label.id), "@\"\(label.name)\"")) }
        for query in Self.filterQueries { lists.append((.filter(UUID()), query)) }
        return lists
    }

    func testEveryListShowsTheSameRowsOnGrownStores() throws {
        for size in TestDepth.of([.init(open: 40, completed: 160)], whole: [TaskActions.GrownStoreSize(open: 40, completed: 160),
                                                                            .init(open: 90, completed: 350), .init(open: 150, completed: 60)]) {
            container = ModelContainerFactory.preview()
            let now = Date()
            try TaskActions.seedGrownStore(size, in: context, now: now)
            let every = try everyTask()
            for (selection, query) in try lists() {
                for showCompleted in [false, true] {
                    for moment in [now, now.addingTimeInterval(7 * 3600), now.addingTimeInterval(3 * 86_400)] {
                        // Built on the moment's day, as the list builds Today's query again when the day changes.
                        let own = try context.fetch(TaskListView.tasks(for: selection, showCompleted: showCompleted,
                                                                       today: moment, filterQuery: query))
                        let before = try? matched(selection, query: query, showCompleted: showCompleted, tasks: every, now: moment)
                        let after = try? matched(selection, query: query, showCompleted: showCompleted, tasks: own, now: moment)
                        XCTAssertEqual(before, after, "\(size) \(selection) \(query ?? "") completed \(showCompleted)")
                    }
                }
            }
        }
    }

    /// Completed a page at a time shows the newest rows of the old list, in its order: every page size, ties of the
    /// completion moment cut by a page's edge, and completed tasks with no moment at all.
    func testCompletedPagesAreTheOldListsNewestRows() throws {
        for size in [TaskActions.GrownStoreSize(open: 20, completed: 260), .init(open: 10, completed: 41)] {
            container = ModelContainerFactory.preview()
            let now = Date()
            try TaskActions.seedGrownStore(size, in: context, now: now)
            // Ties: runs of tasks completed at one moment (an import can give many the same second), and a few with none.
            let completed = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted },
                                                                        sortBy: [SortDescriptor(\.createdAt)]))
            for (i, task) in completed.enumerated() where i % 7 < 3 {
                task.completedAt = completed[i - i % 7].completedAt
            }
            for task in completed.suffix(3) { task.completedAt = nil }
            try context.save()
            // The old list: every completed task, through the list's rules, newest completion first.
            let every = try everyTask()
            let old = CompletedPaging.ordered(try FilterQuery("completed", now: now).apply(to: every, now: now)).map(\.id)
            XCTAssertGreaterThan(old.count, 30)
            for limit in [1, 2, 7, 10, 25, 150, 1000] {
                let fetched = try context.fetch(TaskListView.tasks(for: .completed, showCompleted: false,
                                                                   completedLimit: limit))
                let page = CompletedPaging.tasks(fetched: fetched, limit: limit, in: context)
                let rows = CompletedPaging.ordered(try FilterQuery("completed", now: now).apply(to: page, now: now)).map(\.id)
                XCTAssertGreaterThanOrEqual(rows.count, min(limit, old.count), "\(size) limit \(limit)")
                XCTAssertEqual(rows, Array(old.prefix(rows.count)), "\(size) limit \(limit)")
            }
        }
    }

    /// A filter whose query drops completed tasks no longer fetches them; one that names completion, an unknown one
    /// and an invalid one do, as before, and so does any filter with Show completed on.
    func testAFilterFetchesCompletedTasksOnlyWhenItCanListThem() throws {
        try TaskActions.seedGrownStore(.init(open: 30, completed: 200), in: context)
        func fetchesCompleted(_ query: String?, showCompleted: Bool = false) throws -> Bool {
            try context.fetch(TaskListView.tasks(for: .filter(UUID()), showCompleted: showCompleted, filterQuery: query))
                .contains(where: \.isCompleted)
        }
        XCTAssertFalse(try fetchesCompleted("p1"))
        XCTAssertFalse(try fetchesCompleted("@grown-1 | #\"Grown 2\""))
        XCTAssertTrue(try fetchesCompleted("p1", showCompleted: true))
        XCTAssertTrue(try fetchesCompleted("completed & p1"))
        XCTAssertTrue(try fetchesCompleted("!completed"), "names completion")
        XCTAssertTrue(try fetchesCompleted(nil), "not known")
        XCTAssertTrue(try fetchesCompleted("p1 & ("), "not valid")
    }
}

/// The review of brief 193 (its tests, taken as written): more filter queries, and Completed read to its very end page by page.
@MainActor
final class Review193ListTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func everyTask() throws -> [TaskItem] {
        try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    private func rows(_ query: String, showCompleted: Bool, tasks: [TaskItem], now: Date) -> [UUID]? {
        var source = query
        if showCompleted { source = "(\(source)) & (completed | !completed)" }
        return try? FilterQuery(source, now: now).apply(to: tasks, now: now).map(\.id)
    }

    /// Queries that name completion in another spelling or depth, or need completed tasks in another way, or name the
    /// word inside a search: each saved filter shows the rows it showed on the released build.
    func testFiltersNamingCompletionAnyWayShowTheSameRows() throws {
        try TaskActions.seedGrownStore(.init(open: 60, completed: 240), in: context)
        let now = Date()
        // Some completed tasks with words a search could find.
        for (i, task) in try everyTask().filter(\.isCompleted).prefix(20).enumerated() {
            task.title = i % 2 == 0 ? "done with the taxes" : "Completed draft"
        }
        try context.save()
        let every = try everyTask()
        let queries = ["Done", "DONE", "Completed", "COMPLETED", "!done", "!(!done)", "(p1 | (done & #\"Grown 2\"))",
                       "search: done", "search: completed", "\"done\"", "q: taxes", "no date", "created before: today",
                       "created after: -3650 days", "recurring", "#Inbox", "no project", "done & no date", "p4 & !p4 | done",
                       "all", "view all", "done | all", "@grown-1 & done", "(((completed)))", "!completed & completed",
                       "completed before: today", "done before: today"]
        for query in queries {
            for showCompleted in [false, true] {
                let own = try context.fetch(TaskListView.tasks(for: .filter(UUID()), showCompleted: showCompleted,
                                                               filterQuery: query))
                XCTAssertEqual(rows(query, showCompleted: showCompleted, tasks: every, now: now),
                               rows(query, showCompleted: showCompleted, tasks: own, now: now),
                               "\(query) show completed \(showCompleted)")
            }
        }
    }

    /// Completed read as the list reads it, page after page (150, 300, 600, …) until a page comes back short: the
    /// rows at each step are the old list's first rows, and at the end the whole old list, with a task completed and a
    /// task taken back between pages.
    func testCompletedReadToItsEndIsTheOldList() throws {
        try TaskActions.seedGrownStore(.init(open: 30, completed: 1_000), in: context)
        let now = Date()
        func old() throws -> [UUID] {
            CompletedPaging.ordered(try FilterQuery("completed", now: now).apply(to: try everyTask(), now: now)).map(\.id)
        }
        var limit = CompletedPaging.page
        var step = 0
        while true {
            let fetched = try context.fetch(TaskListView.tasks(for: .completed, showCompleted: false, completedLimit: limit))
            let page = CompletedPaging.tasks(fetched: fetched, limit: limit, in: context)
            let shown = CompletedPaging.ordered(try FilterQuery("completed", now: now).apply(to: page, now: now)).map(\.id)
            let all = try old()
            XCTAssertEqual(shown, Array(all.prefix(shown.count)), "limit \(limit)")
            if fetched.count < limit {
                XCTAssertEqual(shown, all, "the end of the list is the whole old list")
                break
            }
            // Between pages: one task completed now (it goes on top), one of the shown taken back.
            step += 1
            if let open = try everyTask().first(where: { !$0.isCompleted && $0.parent == nil && !Flipboard.isMember($0) }) {
                TaskActions.toggleCompletion(open, in: context)
            }
            if let shownTask = try everyTask().first(where: { $0.id == shown[shown.count / 2] }) {
                TaskActions.toggleCompletion(shownTask, in: context)
            }
            try context.save()
            limit = CompletedPaging.next(after: limit)
            guard step < 20 else { return XCTFail("Completed never reached its end: the page does not grow") }
        }
    }
}
