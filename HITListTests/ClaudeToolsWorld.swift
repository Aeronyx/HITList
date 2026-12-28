import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// A store of its own with Claude's eleven tools on it (brief 222), and what they told the app. The clock is Wednesday
/// 2026-11-04 10:00 on this device, whose calendar the app's own code goes by, unless a test brings another.
@MainActor
final class ClaudeToolsWorld {
    static let calendar = Calendar.current
    static let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    let container = ModelContainerFactory.preview()
    var context: ModelContext { container.mainContext }
    var rule: ClaudeAccessRule
    var mayOrganize = true
    var now = ClaudeToolsWorld.now
    var calendar = ClaudeToolsWorld.calendar
    let deletedURL = FileManager.default.temporaryDirectory.appending(path: "ClaudeToolsWorld-\(UUID().uuidString)/deleted.json")
    var account: String?
    /// When the call came, for one asked earlier: then `now` is when it was asked.
    var cameAt: Date?

    private(set) var late: [NotificationPlan.Arrival] = []
    private(set) var logged: [(message: String, fields: [String: String])] = []
    private(set) var completed: [CompletedTask] = []
    private(set) var writes = 0
    private var created = 0

    init(_ mode: ClaudeAccessRule.Mode = .allExceptHidden) { rule = ClaudeAccessRule(mode: mode) }

    deinit { try? FileManager.default.removeItem(at: deletedURL.deletingLastPathComponent()) }

    var handler: ClaudeToolHandler {
        ClaudeToolHandler(context: context, rule: rule, now: now, calendar: calendar, weekStart: 2,
                          log: { [unowned self] in logged.append(($0, $1)) },
                          didWrite: { [unowned self] in writes += 1 },
                          didComplete: { [unowned self] in completed.append($0) },
                          mayOrganize: mayOrganize, deleted: ClaudeDeletedTasks(url: deletedURL, account: account), cameAt: cameAt,
                          remindLate: { [unowned self] in late.append($0) })
    }

    // MARK: Calls

    struct Answer {
        let text: String
        let isError: Bool
        let json: JSONValue

        subscript(name: String) -> JSONValue? { json[name] }
        /// The rows of a list of tasks, or of items.
        var rows: [JSONValue] { json["tasks"]?.arrayValue ?? json["items"]?.arrayValue ?? [] }
        var titles: [String] { rows.compactMap { $0["title"]?.stringValue } }
        func error(_ index: Int = 0) -> String { rows.indices.contains(index) ? rows[index]["error"]?.stringValue ?? "" : text }
    }

    @discardableResult
    func call(_ tool: String, _ arguments: [String: JSONValue] = [:]) -> Answer {
        let result = handler.call(tool, arguments)
        return Answer(text: result.text, isError: result.isError, json: (try? JSONValue.decode(Data(result.text.utf8))) ?? .null)
    }

    @discardableResult
    func add(_ tasks: JSONValue...) -> Answer { call(ClaudeTools.addTasks, ["tasks": .array(tasks)]) }

    /// Changes one task.
    @discardableResult
    func update(_ task: TaskItem, _ fields: [String: JSONValue]) -> Answer {
        call(ClaudeTools.updateTasks, ["tasks": [.object(fields.merging(["id": .string(task.id.uuidString)]) { $1 })]])
    }

    @discardableResult
    func call(_ tool: String, on tasks: TaskItem...) -> Answer { call(tool, ["ids": .array(tasks.map { .string($0.id.uuidString) })]) }

    // MARK: The store

    func day(_ offset: Int, hour: Int? = nil, minute: Int = 0) -> Date {
        let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        return hour.map { calendar.date(bySettingHour: $0, minute: minute, second: 0, of: start)! } ?? start
    }

    @discardableResult
    func insert(_ title: String, _ labels: [String] = [], due: Date? = nil, timed: Bool = false, group: String? = nil, priority: Int = 4,
                repeats: RecurrenceRule? = nil, notes: String = "", doneAt: Date? = nil, under parent: TaskItem? = nil) throws -> TaskItem {
        let task = TaskItem(title: title, notes: notes, priority: priority, dueDate: due, hasDueTime: timed,
                            project: try group.map { try TaskActions.findOrCreateProject(named: $0, in: context) } ?? parent?.project,
                            labels: try labels.map { try TaskActions.findOrCreateLabel(named: $0, in: context) }, recurrence: repeats)
        created += 1
        task.createdAt = now.addingTimeInterval(Double(created) * 60 - 1_000_000)
        task.updatedAt = task.createdAt
        if let doneAt { task.isCompleted = true; task.completedAt = doneAt }
        context.insert(task)
        if let parent {
            task.sortOrder = parent.subtasks?.count ?? 0
            task.parent = parent
        }
        try context.save()
        return task
    }

    func task(_ title: String) throws -> TaskItem {
        try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == title })).first, title)
    }

    func task(_ row: JSONValue?) throws -> TaskItem {
        let id = try XCTUnwrap(row?["id"]?.stringValue.flatMap(UUID.init(uuidString:)))
        return try XCTUnwrap(TaskActions.task(withID: id, in: context))
    }

    func titles() throws -> [String] { try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted() }
    func groups() throws -> [String] { try handler.groups().map(\.name) }
    func labels() throws -> [String] { try handler.labels().map(\.name) }
}
