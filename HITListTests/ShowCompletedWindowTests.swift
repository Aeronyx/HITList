import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 211: with Show completed on, a list shows its open tasks as before and only its 100 most recently completed
/// tasks, in the places they had; a list that holds 100 or fewer shows every one, row for row as 0.9.21 did. The
/// rows are compared with 0.9.21's (each list's rules over every task) on random grown stores, the new way being what
/// the lists do: the open fetch, the store's newest completed page where it can say the list's completed tasks
/// (Today, the Inbox, a Group), the rules, then the window.
@MainActor
final class ShowCompletedWindowTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    func testTheNumberIsOneHundred() {
        XCTAssertEqual(ShowCompletedWindow.limit, 100)
        XCTAssertEqual(ShowCompletedFoot.words, "These are the 100 most recently completed tasks. Older ones are in Completed.")
    }

    // MARK: - Old beside new

    private func everyTask() throws -> [TaskItem] {
        try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    private func query(_ selection: SidebarItem) throws -> String? {
        switch selection {
        case .upcoming: return "due after: today"
        case .project(let id): return try context.fetch(FetchDescriptor<Project>()).first { $0.id == id }.map { "#\"\($0.name)\"" }
        case .label(let id): return try context.fetch(FetchDescriptor<TaskLabel>()).first { $0.id == id }.map { "@\"\($0.name)\"" }
        default: return nil
        }
    }

    /// A list's tasks by its rules (`TaskListView.listedTasks`, `InboxContent.matchedTasks`), from `tasks`.
    private func ruled(_ selection: SidebarItem, query: String?, tasks: [TaskItem], now: Date) throws -> [TaskItem] {
        switch selection {
        case .today: return tasks.filter { TaskOrdering.isInToday($0, now: now, includeCompleted: true) }
        case .inbox: return TaskOrdering.inbox(tasks, includeCompleted: true, now: now)
        default: return try FilterQuery("(\(query ?? "all")) & (completed | !completed)", now: now).apply(to: tasks, now: now)
        }
    }

    /// What the list shows with the switch on, as the lists work it out now, and whether its foot row shows.
    private func shown(_ selection: SidebarItem, query: String?, filterQuery: String? = nil, now: Date) throws
        -> (items: [TaskItem], leftOut: Bool) {
        let groups = try context.fetch(FetchDescriptor<Project>())
        let predicate = ShowCompletedWindow.completedPredicate(for: selection, day: now,
                                                               groupID: ShowCompletedWindow.groupID(for: selection, in: groups))
        let all = try context.fetch(TaskListView.tasks(for: selection, showCompleted: predicate == nil, today: now,
                                                       filterQuery: filterQuery))
        let fetched = try predicate.map {
            ShowCompletedWindow.candidates(open: all, page: try context.fetch(ShowCompletedWindow.completedPage($0)),
                                           predicate: $0, in: context)
        } ?? all
        let listed = try ruled(selection, query: query, tasks: fetched, now: now)
        return ShowCompletedWindow.cuts(selection, filterQuery: filterQuery) ? ShowCompletedWindow.window(listed) : (listed, false)
    }

    private func lists() throws -> [(SidebarItem, String?)] {
        var lists: [(SidebarItem, String?)] = [(.today, nil), (.inbox, nil)]
        for project in try context.fetch(FetchDescriptor<Project>()) { lists.append((.project(project.id), try query(.project(project.id)))) }
        for label in try context.fetch(FetchDescriptor<TaskLabel>()) { lists.append((.label(label.id), try query(.label(label.id)))) }
        for filter in ["p1", "@grown-1 | @grown-2", "next 7 days & !#\"Grown 3\"", "all", "no date", "#Grown*",
                       "completed | p1", "completed & #\"Grown 2\""] {
            lists.append((.filter(UUID()), filter))
        }
        return lists
    }

    /// The 100 most recently completed of `tasks`, by the rule (newest first, none last, ties by id).
    private func newest(_ tasks: [TaskItem], _ keep: Int = 100) -> Set<UUID> {
        Set(tasks.filter(\.isCompleted).sorted {
            ShowCompletedWindow.newerFirst(($0.completedAt, $0.id), ($1.completedAt, $1.id))
        }.prefix(keep).map(\.id))
    }

    /// Every list beside 0.9.21's: at or under the number, row for row the same; over it, the same rows without the
    /// completed ones older than the newest 100, in the same order, and the foot row.
    private func assertEveryListAgrees(now: Date, file: StaticString = #filePath, line: UInt = #line) throws {
        let every = try everyTask()
        var over = 0, under = 0
        for (selection, query) in try lists() {
            let filterQuery: String? = if case .filter = selection { query } else { nil }
            let old = try ruled(selection, query: query, tasks: every, now: now)
            let new = try shown(selection, query: query, filterQuery: filterQuery, now: now)
            let oldCompleted = old.filter(\.isCompleted)
            if !ShowCompletedWindow.cuts(selection, filterQuery: filterQuery) || oldCompleted.count <= 100 {
                under += 1
                XCTAssertEqual(new.items.map(\.id), old.map(\.id), "\(selection) \(query ?? "") row for row", file: file, line: line)
                XCTAssertFalse(new.leftOut, "\(selection): no foot row", file: file, line: line)
            } else {
                over += 1
                let keep = newest(oldCompleted)
                XCTAssertEqual(new.items.map(\.id), old.filter { !$0.isCompleted || keep.contains($0.id) }.map(\.id),
                               "\(selection) \(query ?? ""): the newest 100 in their places", file: file, line: line)
                XCTAssertEqual(new.items.filter(\.isCompleted).count, 100, file: file, line: line)
                XCTAssertTrue(new.leftOut, "\(selection): the foot row", file: file, line: line)
            }
        }
        XCTAssertGreaterThan(under, 0, "some lists at or under the number", file: file, line: line)
        _ = over
    }

    func testEveryListAgreesWithTheOldOneOnRandomGrownStores() throws {
        var overSeen = false
        for size in TestDepth.of([.init(open: 40, completed: 260)], whole: [TaskActions.GrownStoreSize(open: 40, completed: 160),
                                                                            .init(open: 90, completed: 700), .init(open: 150, completed: 60)]) {
            container = ModelContainerFactory.preview()
            let now = Date()
            try TaskActions.seedGrownStore(size, in: context, now: now)
            // Completed today, so Today has completed rows too (an import's are years old).
            for (i, task) in try everyTask().filter(\.isCompleted).prefix(130).enumerated() {
                task.dueDate = Calendar.current.startOfDay(for: now)
                task.completedAt = now.addingTimeInterval(-Double(i * 60))
            }
            try context.save()
            try assertEveryListAgrees(now: now)
            try assertEveryListAgrees(now: now.addingTimeInterval(5 * 3600))
            let inbox = try ruled(.inbox, query: nil, tasks: everyTask(), now: now).filter(\.isCompleted)
            overSeen = overSeen || inbox.count > 100
        }
        XCTAssertTrue(overSeen, "a list over the number was compared")
    }

    /// Ties of the completion moment across the 100th row, and completed tasks with no moment at all.
    func testTiesAndMissingMomentsAreCutByTheRule() throws {
        let now = Date()
        try TaskActions.seedGrownStore(.init(open: 30, completed: 400), in: context, now: now)
        let inboxCompleted = try ruled(.inbox, query: nil, tasks: everyTask(), now: now).filter(\.isCompleted)
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        XCTAssertGreaterThan(inboxCompleted.count, 130)
        // Rows 90 to 120 completed at one moment: the 100th row's moment is shared by 31 tasks.
        let moment = inboxCompleted[95].completedAt
        for task in inboxCompleted[90...120] { task.completedAt = moment }
        try context.save()
        try assertEveryListAgrees(now: now)
        // No moment at all: those count as the oldest, and a window that reaches them cuts them by id.
        for task in inboxCompleted.dropFirst(60) { task.completedAt = nil }
        try context.save()
        try assertEveryListAgrees(now: now)
        let shown = try shown(.inbox, query: nil, now: now)
        XCTAssertEqual(shown.items.filter { $0.isCompleted && $0.completedAt == nil }.count, 40)
    }

    func testOneMoreCompletedMovesTheWindowByOne() throws {
        let now = Date()
        try TaskActions.seedGrownStore(.init(open: 40, completed: 500), in: context, now: now)
        let before = try shown(.inbox, query: nil, now: now)
        let completedBefore = before.items.filter(\.isCompleted)
        XCTAssertEqual(completedBefore.count, 100)
        let oldest = try XCTUnwrap(completedBefore.min {
            ShowCompletedWindow.newerFirst(($1.completedAt, $1.id), ($0.completedAt, $0.id))
        })
        let task = try XCTUnwrap(before.items.first { !$0.isCompleted && $0.dueDate != nil && $0.recurrence == nil })
        task.isCompleted = true
        task.completedAt = now
        try context.save()
        let after = try shown(.inbox, query: nil, now: now)
        let completedAfter = Set(after.items.filter(\.isCompleted).map(\.id))
        XCTAssertEqual(completedAfter.count, 100)
        XCTAssertTrue(completedAfter.contains(task.id), "the newest is in")
        XCTAssertFalse(completedAfter.contains(oldest.id), "the oldest of the hundred is out")
        XCTAssertEqual(completedAfter.subtracting(completedBefore.map(\.id)), [task.id])
        // Taken back: an open row again, and the window takes the one it had let go.
        task.isCompleted = false
        task.completedAt = nil
        try context.save()
        let back = try shown(.inbox, query: nil, now: now)
        XCTAssertTrue(back.items.contains { $0.id == task.id && !$0.isCompleted })
        XCTAssertEqual(Set(back.items.filter(\.isCompleted).map(\.id)), Set(completedBefore.map(\.id)))
    }

    /// A Group's list reads only its newest completed tasks from the store; the Inbox and Today too.
    func testTheStoreBringsOnlyTheNewestCompletedTasks() throws {
        let now = Date()
        try TaskActions.seedGrownStore(.init(open: 20, completed: 3000), in: context, now: now)
        let groups = try context.fetch(FetchDescriptor<Project>())
        let group = try XCTUnwrap(groups.first { $0.name == "Grown 1" })
        for selection in [SidebarItem.inbox, .today, .project(group.id)] {
            let predicate = try XCTUnwrap(ShowCompletedWindow.completedPredicate(
                for: selection, day: now, groupID: ShowCompletedWindow.groupID(for: selection, in: groups)), "\(selection)")
            XCTAssertLessThanOrEqual(try context.fetch(ShowCompletedWindow.completedPage(predicate)).count, 101)
            XCTAssertTrue(try context.fetch(TaskListView.tasks(for: selection, showCompleted: false, today: now))
                .allSatisfy { !$0.isCompleted }, "\(selection): the open fetch holds no completed task")
        }
    }

    func testWhichListsAreCut() throws {
        XCTAssertTrue(ShowCompletedWindow.cuts(.inbox, filterQuery: nil))
        XCTAssertTrue(ShowCompletedWindow.cuts(.today, filterQuery: nil))
        XCTAssertTrue(ShowCompletedWindow.cuts(.project(UUID()), filterQuery: nil))
        XCTAssertTrue(ShowCompletedWindow.cuts(.label(UUID()), filterQuery: nil))
        XCTAssertTrue(ShowCompletedWindow.cuts(.filter(UUID()), filterQuery: "p1"))
        XCTAssertFalse(ShowCompletedWindow.cuts(.filter(UUID()), filterQuery: "completed & p1"), "the person's own words")
        XCTAssertFalse(ShowCompletedWindow.cuts(.completed, filterQuery: nil), "Completed pages instead")
    }

    /// A Group is named to the store by its id only when no other Group answers to its name.
    func testAGroupIsNamedByItsIdOnlyWhenItAloneHasItsName() throws {
        let a = Project(name: "Work"), b = Project(name: "Home"), c = Project(name: "home"), d = Project(name: "Side*")
        let e = Project(name: "Inbox")
        for project in [a, b, c, d, e] { context.insert(project) }
        let all = [a, b, c, d, e]
        XCTAssertEqual(ShowCompletedWindow.groupID(for: .project(a.id), in: all), a.id)
        XCTAssertNil(ShowCompletedWindow.groupID(for: .project(b.id), in: all), "another answers to Home")
        XCTAssertNil(ShowCompletedWindow.groupID(for: .project(d.id), in: all), "a wildcard")
        XCTAssertNil(ShowCompletedWindow.groupID(for: .project(e.id), in: all), "#Inbox also lists tasks in no Group")
        XCTAssertNil(ShowCompletedWindow.groupID(for: .inbox, in: all))
    }
}

/// Review of brief 211 (uncommitted): the edges of the number, Groups that share a name or change it, sub-tasks of a
/// completed task, Today's day edges and a sync that brings fifty completions at once, each beside 0.9.21's rows.
@MainActor
final class Review211WindowTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func everyTask() throws -> [TaskItem] {
        try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    private func query(_ selection: SidebarItem) throws -> String? {
        guard case .project(let id) = selection else { return nil }
        return try context.fetch(FetchDescriptor<Project>()).first { $0.id == id }.map { "#\"\($0.name)\"" } ?? "all"
    }

    private func ruled(_ selection: SidebarItem, _ tasks: [TaskItem], now: Date) throws -> [TaskItem] {
        switch selection {
        case .today: return tasks.filter { TaskOrdering.isInToday($0, now: now, includeCompleted: true) }
        case .inbox: return TaskOrdering.inbox(tasks, includeCompleted: true, now: now)
        default:
            let source = "(\(try query(selection) ?? "all")) & (completed | !completed)"
            return try FilterQuery(source, now: now).apply(to: tasks, now: now)
        }
    }

    /// What the list does now: the open fetch, the store's page where it has one, the rules, the window.
    private func new(_ selection: SidebarItem, now: Date) throws -> (items: [TaskItem], leftOut: Bool) {
        let groups = try context.fetch(FetchDescriptor<Project>())
        let predicate = ShowCompletedWindow.completedPredicate(for: selection, day: now,
                                                               groupID: ShowCompletedWindow.groupID(for: selection, in: groups))
        let open = try context.fetch(TaskListView.tasks(for: selection, showCompleted: predicate == nil, today: now))
        let fetched = try predicate.map {
            ShowCompletedWindow.candidates(open: open, page: try context.fetch(ShowCompletedWindow.completedPage($0)),
                                           predicate: $0, in: context)
        } ?? open
        return ShowCompletedWindow.window(try ruled(selection, fetched, now: now))
    }

    private func expected(_ old: [TaskItem]) -> [UUID] {
        let completed = old.filter(\.isCompleted)
        guard completed.count > 100 else { return old.map(\.id) }
        let keep = Set(completed.sorted { ShowCompletedWindow.newerFirst(($0.completedAt, $0.id), ($1.completedAt, $1.id)) }
            .prefix(100).map(\.id))
        return old.filter { !$0.isCompleted || keep.contains($0.id) }.map(\.id)
    }

    private func assertSame(_ selection: SidebarItem, now: Date, _ message: String,
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let was = try ruled(selection, try everyTask(), now: now)
        let shown = try new(selection, now: now)
        XCTAssertEqual(shown.items.map(\.id), expected(was), message, file: file, line: line)
        XCTAssertEqual(shown.leftOut, was.filter(\.isCompleted).count > 100, "\(message): the foot row", file: file, line: line)
    }

    @discardableResult
    private func completedTask(_ title: String, at moment: Date?, due: Date? = nil, in group: Project? = nil) -> TaskItem {
        let task = TaskItem(title: title, dueDate: due, project: group)
        task.isCompleted = true
        task.completedAt = moment
        task.createdAt = (moment ?? Date(timeIntervalSince1970: 1_700_000_000)).addingTimeInterval(-3600)
        context.insert(task)
        return task
    }

    /// 0, 1, 99, 100, 101 and 2,000 completed tasks in the Inbox, with ties at the hundredth row and some with no moment.
    func testTheEdgesOfTheNumber() throws {
        let now = Date()
        for n in [0, 1, 99, 100, 101, 2_000] {
            container = ModelContainerFactory.preview()
            try TaskActions.seedGrownStore(.init(open: 25, completed: 0), in: context, now: now)
            for i in 0..<n {
                let k = (98...104).contains(i) ? 98 : i
                completedTask("C\(i)", at: i >= 1_990 ? nil : now.addingTimeInterval(-Double(k) * 600))
            }
            try context.save()
            try assertSame(.inbox, now: now, "Inbox with \(n) completed")
            XCTAssertEqual(try new(.inbox, now: now).items.filter(\.isCompleted).count, min(n, 100), "\(n)")
        }
    }

    /// Two Groups of one name (any case), then one renamed apart, renamed onto the other's name, and one deleted.
    func testGroupsThatShareANameOrChangeIt() throws {
        let now = Date()
        let a = Project(name: "Home"), b = Project(name: "HOME")
        context.insert(a)
        context.insert(b)
        for i in 0..<130 {
            completedTask("A\(i)", at: now.addingTimeInterval(-Double(i) * 700), in: a)
            completedTask("B\(i)", at: now.addingTimeInterval(-Double(i) * 500), in: b)
        }
        context.insert(TaskItem(title: "open A", project: a))
        try context.save()
        try assertSame(.project(a.id), now: now, "Home beside HOME")
        try assertSame(.project(b.id), now: now, "HOME beside Home")
        b.name = "Away"
        try context.save()
        try assertSame(.project(a.id), now: now, "Home alone after the rename")
        try assertSame(.project(b.id), now: now, "Away after the rename")
        a.name = "away"
        try context.save()
        try assertSame(.project(a.id), now: now, "renamed onto the other's name")
        let gone = b.id
        context.delete(b)
        try context.save()
        try assertSame(.project(gone), now: now, "a deleted Group")
    }

    /// Sub-tasks, open and completed, of completed tasks never count and never show.
    func testSubtasksOfACompletedTask() throws {
        let now = Date()
        let group = Project(name: "Work")
        context.insert(group)
        for i in 0..<110 {
            let parent = completedTask("P\(i)", at: now.addingTimeInterval(-Double(i) * 60), in: group)
            let done = completedTask("S\(i)", at: now.addingTimeInterval(Double(i)), in: group)
            let open = TaskItem(title: "O\(i)", project: group)
            context.insert(open)
            done.parent = parent
            open.parent = parent
        }
        try context.save()
        try assertSame(.project(group.id), now: now, "a Group whose completed tasks have sub-tasks")
        try assertSame(.inbox, now: now, "the Inbox")
        XCTAssertFalse(try new(.project(group.id), now: now).items.contains { $0.parent != nil })
    }

    /// Today: completed tasks due today at every hour, tomorrow just after midnight, and yesterday just before it.
    func testTodaysEdges() throws {
        let cal = Calendar.current
        let now = Date()
        let start = cal.startOfDay(for: now)
        for i in 0..<120 {
            completedTask("T\(i)", at: now.addingTimeInterval(-Double(i) * 30),
                          due: start.addingTimeInterval(Double(i % 24) * 3600 + 59 * 60))
        }
        completedTask("tomorrow", at: now, due: start.addingTimeInterval(86_400 + 60))
        completedTask("yesterday", at: now, due: start.addingTimeInterval(-60))
        try context.save()
        try assertSame(.today, now: now, "Today")
    }

    /// A sync brings fifty completions at one moment, newer than all: they take fifty places of the hundred.
    func testFiftyCompletionsAtOnce() throws {
        let now = Date()
        try TaskActions.seedGrownStore(.init(open: 300, completed: 400), in: context, now: now.addingTimeInterval(-86_400))
        try assertSame(.inbox, now: now, "before the sync")
        let open = try everyTask().filter { !$0.isCompleted && $0.parent == nil && $0.project == nil && $0.recurrence == nil }
            .prefix(50)
        XCTAssertEqual(open.count, 50)
        for task in open {
            task.isCompleted = true
            task.completedAt = now
        }
        try context.save()
        try assertSame(.inbox, now: now, "after fifty at once")
        XCTAssertTrue(Set(open.map(\.id)).isSubset(of: Set(try new(.inbox, now: now).items.map(\.id))))
    }
}
