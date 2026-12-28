import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// Claude's tools on a store the size of George's (brief 222): 600 open tasks and 4,800 completed ones, in a file as his is.
@MainActor
final class ClaudeGrownStoreTests: XCTestCase {
    private var folder: URL!
    private var held: [ModelContainer] = []
    private let now = Date()

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ClaudeGrownStore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = opened()
        try TaskActions.seedGrownStore(.init(open: 600, completed: 4_800), in: context, now: now)
        // One in forty has the label that shares it, one in forty the one that hides it.
        let secret = try TaskActions.findOrCreateLabel(named: "private", in: context), shared = try TaskActions.findOrCreateLabel(named: "claude", in: context)
        for (index, task) in try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).enumerated() where index % 20 == 0 {
            task.labels = (task.labels ?? []) + [index % 40 == 0 ? secret : shared]
        }
        try context.save()
    }

    override func tearDown() async throws {
        held = []
        try FileManager.default.removeItem(at: folder)
    }

    /// The store as a launch opens it: nothing read yet.
    private func opened() -> ModelContext {
        let container = ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList.store"), useCloudKit: false).container
        held.append(container)
        return container.mainContext
    }

    private func handler(_ context: ModelContext, _ mode: ClaudeAccessRule.Mode = .allExceptHidden) -> ClaudeToolHandler {
        ClaudeToolHandler(context: context, rule: ClaudeAccessRule(mode: mode), now: now, mayOrganize: true,
                          deleted: ClaudeDeletedTasks(url: folder.appending(path: "deleted.json"), account: nil))
    }

    private func json(_ result: MCPToolResult) -> JSONValue { (try? JSONValue.decode(Data(result.text.utf8))) ?? .null }

    /// To list ten open tasks no completed one is read, and to show a page of completed ones no more than that page.
    func testNoToolReadsCompletedTasksItDoesNotShow() throws {
        let asked: [(String, [String: JSONValue], Int)] = [
            ("find_tasks", ["limit": 10], 0), ("find_tasks", ["filter": "today | overdue"], 0), ("find_tasks", ["filter": "#\"Grown 3\" & p1"], 0), ("find_tasks", ["search": "ordinary"], 0),
            ("find_tasks", ["completed": "completed", "limit": 10], 10), ("find_tasks", ["completed": "completed", "offset": 4_000, "limit": 25], 25),
            ("find_tasks", ["completed": "any", "search": "done task 12", "limit": 200], 200), ("find_tasks", ["completed_from": "yesterday"], 200),
            ("add_tasks", ["tasks": [["title": "New", "group": "Grown 2", "labels": ["grown-1"]]]], 0),
        ]
        for (tool, arguments, most) in asked {
            let context = opened()
            var wanted = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted })
            wanted.includePendingChanges = false
            let ids = try context.fetchIdentifiers(wanted)
            XCTAssertEqual(ids.count, 4_800)
            let result = handler(context).call(tool, arguments)
            XCTAssertFalse(result.isError, result.text)
            // The tasks of the rule's own label among them (one in forty here): by those the rest are known to be seen, or hidden.
            let read = ids.filter { (context.registeredModel(for: $0) as TaskItem?) != nil }.count
            XCTAssertLessThanOrEqual(read, most + 200, "\(tool) \(arguments) read \(read) completed tasks")
        }
    }

    /// The totals and the first page of each question are those of every task judged one by one.
    func testTheAnswersAreThoseOfEveryTaskJudged() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            let context = opened(), handler = handler(context, mode)
            let visible = try handler.visibleTasks().filter { !$0.isSubtask }
            let done = visible.filter(\.isCompleted).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            let calendar = Calendar.current, week = try XCTUnwrap(calendar.date(byAdding: .day, value: -400, to: calendar.startOfDay(for: now)))
            func ids(_ arguments: [String: JSONValue]) -> (Int?, [String]) {
                let answer = json(handler.call("find_tasks", arguments))
                return (answer["total"]?.intValue, answer["tasks"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? [])
            }
            func check(_ arguments: [String: JSONValue], _ expected: [TaskItem]) {
                let (total, page) = ids(arguments.merging(["limit": 200]) { $1 })
                XCTAssertEqual(total, expected.count, "\(mode) \(arguments)")
                XCTAssertEqual(page, expected.prefix(200).map { $0.id.uuidString }, "\(mode) \(arguments)")
            }
            check(["completed": "completed"], done)
            check(["completed_from": .string(ClaudeDates.day(week, calendar: calendar))], done.filter { ($0.completedAt ?? .distantPast) >= week })
            check(["completed": "completed", "filter": "#\"Grown 3\" & (p1 | p2)"], done.filter { $0.project?.name == "Grown 3" && $0.priority <= 2 })
            check(["completed": "completed", "search": "task 77"], done.filter { TaskOrdering.matchesSearch($0, words: ["task", "77"]) })
            let open = visible.filter { !$0.isCompleted }
            check(["filter": "p1 & 7 days"], try FilterQuery("p1 & 7 days", now: now).apply(to: open, now: now))
        }
    }

    // MARK: Times, on demand

    /// What each tool takes in a Debug build (`TEST_RUNNER_HITLIST_MEASURE=1`): the first call after the store is opened, and the
    /// median of five after it. It prints and judges nothing.
    func testTimes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MEASURE"] == "1", "on demand: HITLIST_MEASURE=1")
        func ms(_ body: () -> MCPToolResult) -> (Double, MCPToolResult) {
            let start = DispatchTime.now().uptimeNanoseconds, result = body()
            return (Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000, result)
        }
        for mode in ClaudeAccessRule.Mode.allCases {
            func time(_ what: String, _ tool: String, _ arguments: (ModelContext, Int) throws -> [String: JSONValue]) throws {
                let context = opened(), handler = handler(context, mode)
                var times: [Double] = [], last = MCPToolResult(text: "")
                for round in 0..<6 {
                    let given = try arguments(context, round)
                    let (time, result) = ms { handler.call(tool, given) }
                    times.append(time)
                    last = result
                }
                let median = times.dropFirst().sorted()[2]
                print(String(format: "TIMES %@ | %@ | first %.0f ms | then %.0f ms | %d characters%@", mode.rawValue, what, times[0], median, last.text.utf16.count, last.isError ? " (error)" : ""))
            }
            func open(_ context: ModelContext, _ round: Int, _ count: Int, _ filter: (TaskItem) -> Bool = { _ in true }) throws -> [String] {
                let handler = handler(context, mode)
                let tasks = try handler.visibleTasks(openOnly: true).filter { !$0.isSubtask && !Flipboard.isMember($0) && filter($0) }
                return Array(tasks.map(\.id.uuidString).sorted().dropFirst(round * count).prefix(count))
            }
            try time("get_overview", "get_overview") { _, _ in [:] }
            try time("find_tasks, every open one, 50 shown", "find_tasks") { _, _ in [:] }
            try time("find_tasks, today | overdue", "find_tasks") { _, _ in ["filter": "today | overdue"] }
            try time("find_tasks, search", "find_tasks") { _, _ in ["search": "ordinary note"] }
            try time("find_tasks, 200 open", "find_tasks") { _, _ in ["limit": 200] }
            try time("find_tasks, completed, 50 shown", "find_tasks") { _, _ in ["completed": "completed"] }
            try time("find_tasks, completed with a filter", "find_tasks") { _, _ in ["completed": "completed", "filter": "#\"Grown 3\" & p1"] }
            try time("find_tasks, completed in a month", "find_tasks") { _, _ in ["completed_from": "30 days ago"] }
            try time("find_tasks, completed, search", "find_tasks") { _, _ in ["completed": "any", "search": "task 12"] }
            // What a batch of fifty takes, or of as many as Claude sees in the mode that shows few.
            let batch = mode == .onlyShared ? 2 : 50
            try time("get_tasks, \(batch)", "get_tasks") { ["ids": .array(try open($0, 0 * $1, batch).map { .string($0) })] }
            try time("add_tasks, 50 with a Group, a label and a date", "add_tasks") { _, round in
                ["tasks": .array((0..<50).map { ["title": .string("New \(round) \($0)"), "group": "Trip", "labels": ["grown-1"], "due": "tomorrow 9am"] })]
            }
            try time("add_tasks, one", "add_tasks") { _, round in ["tasks": [["text": .string("One \(round) tomorrow p1 #Trip")]]] }
            try time("update_tasks, \(batch) to tomorrow", "update_tasks") { context, round in
                ["tasks": .array(try open(context, 0, batch).map { ["id": .string($0), "due": .string("in \(round + 2) days")] })]
            }
            try time("complete_tasks, \(batch)", "complete_tasks") { ["ids": .array(try open($0, 0 * $1, batch).map { .string($0) })] }
            try time("reopen_tasks, \(batch)", "reopen_tasks") { context, round in
                let done = try handler(context, mode).visibleTasks().filter { $0.isCompleted && !$0.isSubtask }.map(\.id.uuidString).sorted()
                return ["ids": .array(done.prefix(batch).map { .string($0) })]
            }
            try time("delete_tasks, \(batch)", "delete_tasks") { ["ids": .array(try open($0, 0 * $1, batch).map { .string($0) })] }
            try time("restore_tasks, \(batch)", "restore_tasks") { context, _ in
                let kept = json(handler(context, mode).call("restore_tasks", ["ids": []]))["tasks"]?.arrayValue ?? []
                return ["ids": .array(kept.prefix(batch).compactMap { $0["id"] })]
            }
            try time("save_lists, 10 Groups", "save_lists") { _, round in ["items": .array((0..<10).map { ["kind": "group", "name": .string("Made \(mode) \(round) \($0)"), "position": 1] })] }
            try time("delete_lists, a Group", "delete_lists") { context, round in
                let group = try handler(context, mode).groups().first { $0.name == "Made \(mode) \(round) 1" }
                return ["items": [["kind": "group", "id": .string(group?.id.uuidString ?? "")]]]
            }
        }
    }
}
