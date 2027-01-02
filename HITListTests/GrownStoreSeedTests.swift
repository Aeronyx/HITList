import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Brief 193: `-seedGrownStore open,completed` makes a store shaped like George's after his import of completed tasks,
/// the same store every time, and only into an empty side store.
@MainActor
final class GrownStoreSeedTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { container = nil }

    private func tasks(_ predicate: Predicate<TaskItem>? = nil) throws -> [TaskItem] {
        try context.fetch(FetchDescriptor<TaskItem>(predicate: predicate))
    }

    func testTheSizeIsReadFromTheArgument() {
        XCTAssertEqual(TaskActions.GrownStoreSize("600,4400"), TaskActions.GrownStoreSize(open: 600, completed: 4400))
        XCTAssertEqual(TaskActions.GrownStoreSize(" 10 , 0 "), TaskActions.GrownStoreSize(open: 10, completed: 0))
        XCTAssertNil(TaskActions.GrownStoreSize("600"))
        XCTAssertNil(TaskActions.GrownStoreSize("0,0"))
        XCTAssertNil(TaskActions.GrownStoreSize("-1,4"))
        XCTAssertNil(TaskActions.GrownStoreSize("40000,40000"))
        // Round 46: George's store has few Groups and labels, each with hundreds of tasks.
        XCTAssertEqual(TaskActions.GrownStoreSize("150,4800,8,5"), TaskActions.GrownStoreSize(open: 150, completed: 4800, groups: 8, labels: 5))
        for wrong in ["150,4800,8", "150,4800,0,5", "150,4800,8,1", "150,4800,8,5,2"] { XCTAssertNil(TaskActions.GrownStoreSize(wrong), wrong) }
    }

    func testTheStoreHasAsManyGroupsAndLabelsAsAsked() throws {
        try TaskActions.seedGrownStore(.init(open: 20, completed: 200, groups: 8, labels: 5), in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Project>()), 8)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskLabel>(predicate: #Predicate { $0.name != "flipboard" })), 5)
        XCTAssertEqual(Set(try tasks(#Predicate { $0.isCompleted }).compactMap(\.project?.id)).count, 8, "some in each Group")
    }

    func testTheStoreHasTheShapeAsked() throws {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        try TaskActions.seedGrownStore(.init(open: 200, completed: 600), in: context, now: now)
        let topLevel = try tasks(#Predicate { $0.parent == nil })
        let switches = topLevel.filter(Flipboard.isMember)
        let open = topLevel.filter { !$0.isCompleted && !Flipboard.isMember($0) }
        let completed = topLevel.filter(\.isCompleted)
        XCTAssertEqual(open.count, 200)
        XCTAssertEqual(completed.count, 600)
        XCTAssertEqual(switches.count, 8)
        XCTAssertEqual(try tasks(#Predicate { $0.parent != nil }).count, 20, "every twentieth open task has two sub-tasks")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Project>()), 30)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskLabel>(predicate: #Predicate { $0.name != "flipboard" })), 40)
        XCTAssertEqual(try context.fetch(FetchDescriptor<SavedFilter>()).filter { $0.name.hasPrefix("Grown") }.count, 3)
        // Open tasks: some in no Group, dated and undated, timed, repeating, with reminders and labels.
        XCTAssertTrue(open.contains { $0.project == nil })
        XCTAssertTrue(open.contains { $0.dueDate == nil })
        XCTAssertTrue(open.contains { $0.hasDueTime })
        XCTAssertTrue(open.contains { $0.recurrence != nil })
        XCTAssertTrue(open.contains { $0.reminderOffsetMinutes != nil || $0.reminderDate != nil })
        XCTAssertTrue(open.contains { !($0.labels ?? []).isEmpty })
        // Completed tasks over eight years, some in each Group and some in none.
        let moments = completed.compactMap(\.completedAt)
        XCTAssertEqual(moments.count, completed.count)
        let oldest = try XCTUnwrap(moments.min()), newest = try XCTUnwrap(moments.max())
        XCTAssertGreaterThan(now.timeIntervalSince(oldest), 7 * 365 * 86_400)
        XCTAssertLessThan(now.timeIntervalSince(newest), 60 * 86_400)
        XCTAssertLessThanOrEqual(now.timeIntervalSince(oldest), 8 * 365 * 86_400 + 60)
        XCTAssertEqual(Set(completed.compactMap(\.project?.id)).count, 30, "some in each Group")
        XCTAssertTrue(completed.contains { $0.project == nil })
        XCTAssertTrue(completed.allSatisfy { $0.createdAt <= ($0.completedAt ?? .distantFuture) })
    }

    func testTheSameArgumentsMakeTheSameStore() throws {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        func shape() throws -> [String] {
            try tasks(#Predicate { $0.parent == nil }).map {
                "\($0.title)|\($0.priority)|\($0.dueDate?.timeIntervalSince1970 ?? -1)|\($0.project?.name ?? "")|"
                    + "\($0.completedAt?.timeIntervalSince1970 ?? -1)|\($0.labelList.map(\.name))"
            }.sorted()
        }
        try TaskActions.seedGrownStore(.init(open: 50, completed: 80), in: context, now: now)
        let first = try shape()
        container = ModelContainerFactory.preview()
        try TaskActions.seedGrownStore(.init(open: 50, completed: 80), in: context, now: now)
        XCTAssertEqual(first, try shape())
    }

    func testOnlyAnEmptySideStoreIsSeeded() throws {
        let arguments = ["HITList", "-seedGrownStore", "5,5"]
        TaskActions.seedGrownStoreIfRequested(in: context, arguments: arguments, storeName: ModelContainerFactory.mainStoreName)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 0, "never the real store")
        TaskActions.seedGrownStoreIfRequested(in: context, arguments: arguments, storeName: "HITList-r193.store")
        let seeded = try context.fetchCount(FetchDescriptor<TaskItem>())
        XCTAssertGreaterThan(seeded, 10)
        TaskActions.seedGrownStoreIfRequested(in: context, arguments: arguments, storeName: "HITList-r193.store")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), seeded, "once")
    }
}

/// Review of brief 193, finding 3: the autopilot's `store` plan adds, completes and undoes tasks, forces Upcoming's
/// layout and switches Show completed; it runs only on a store the grown-store seed made, and gives Upcoming's
/// layout back at its end.
@MainActor
final class ProbeStorePlanTests: XCTestCase {
    func testThePlanRunsOnlyOnASeededStore() throws {
        let container = ModelContainerFactory.preview()
        let context = container.mainContext
        XCTAssertFalse(ResponseAutopilot.isSeededStore(context), "an empty store")
        // A store of somebody's that happens to have a Group of that name is not the seed's.
        context.insert(Project(name: "Grown 1"))
        try context.save()
        XCTAssertFalse(ResponseAutopilot.isSeededStore(context), "one Group of the name")
        let seeded = ModelContainerFactory.preview()
        try TaskActions.seedGrownStore(.init(open: 10, completed: 10), in: seeded.mainContext)
        XCTAssertTrue(ResponseAutopilot.isSeededStore(seeded.mainContext))
    }

    func testUpcomingsLayoutIsGivenBack() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ProbeStorePlan-\(UUID().uuidString)"))
        defaults.set(UpcomingLayout.week.rawValue, forKey: UpcomingLayout.key)
        let restore = ResponseAutopilot.keepUpcomingLayout(in: defaults)
        defaults.set(UpcomingLayout.tasks.rawValue, forKey: UpcomingLayout.key)
        restore()
        XCTAssertEqual(defaults.string(forKey: UpcomingLayout.key), UpcomingLayout.week.rawValue)
        defaults.removeObject(forKey: UpcomingLayout.key)
        let restoreNone = ResponseAutopilot.keepUpcomingLayout(in: defaults)
        defaults.set(UpcomingLayout.week.rawValue, forKey: UpcomingLayout.key)
        restoreNone()
        XCTAssertNil(defaults.string(forKey: UpcomingLayout.key), "none chosen, none left")
    }
}
