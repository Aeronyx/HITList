import SwiftData
import XCTest
import HITListCore
@testable import HITList

/// Round 45: whatever completes a task without HITList on the screen changes the number on the icon. Each road is walked as the app
/// walks it (the widget's button and the Lock Screen's check, Siri, Claude, a reminder's Complete, the sync engine's save from another
/// device), and each ends in a save that has the scheduler plan again; the plan it then makes is one fewer.
@MainActor
final class BadgeRoadsTests: XCTestCase {
    private var world: ClaudeToolsWorld!
    private var context: ModelContext { world.context }
    private var folder: URL!

    override func setUp() async throws {
        world = ClaudeToolsWorld()
        folder = FileManager.default.temporaryDirectory.appending(path: "BadgeRoadsTests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        world = nil
    }

    /// The number as the scheduler counts it.
    private func number() throws -> Int {
        let open = try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted }))
        let items = NotificationPlan.todayItems(own: open.map { NotificationPlan.Item($0, now: world.now, calendar: world.calendar) }, shared: [])
        return BadgePlan.make(tasks: items, now: world.now, includingOverdue: false, calendar: world.calendar).count
    }

    /// `walk` is heard by the scheduler's own ears, and leaves one task fewer due today.
    private func assertOneFewer(_ road: String, reason: String = "local change", _ walk: () throws -> Void) throws {
        var heard: [String] = []
        let ears = NotificationScheduler.observeTriggers { heard.append($0) }
        defer { ears.forEach(NotificationCenter.default.removeObserver) }
        let before = try number()
        try walk()
        XCTAssertTrue(heard.contains(reason), "\(road): \(heard)")
        XCTAssertEqual(try number(), before - 1, road)
    }

    func testEveryRoadThatCompletesATaskChangesTheNumber() throws {
        let w = world!
        let names = ["widget", "Siri", "Claude", "reminder", "another device"]
        let tasks = try names.map { try w.insert($0, due: w.day(0)) }
        let floss = try Flipboard.createSwitch(title: "Floss", rule: .daily, overdueBecomesTask: true, in: context, now: w.now)
        XCTAssertEqual(try number(), names.count + 1, "a switch that has become a task is one of them")

        try assertOneFewer("the widget's button, and the Lock Screen's check") {
            let outbox = WidgetOutbox(folder: folder.appending(path: "outbox"))
            let center = WidgetCompletionCenter(outbox: outbox, ledgerURL: folder.appending(path: "ledger.json"), container: w.container,
                                                sync: WidgetCompletionTests.FakeSync(), storeIsReal: { true }, clock: { w.now },
                                                snapshot: { _ in }, log: { _, _ in })
            let row = WidgetSnapshotBuilder.task(tasks[0], weekStart: 2)
            try outbox.record(try XCTUnwrap(WidgetCompletionIntent(task: row, action: .complete, widget: "today").request(at: w.now)))
            center.drain()
        }
        try assertOneFewer("Siri") { _ = try IntentActions.complete(tasks[1].id, in: context, now: w.now) }
        try assertOneFewer("Claude") { w.call(ClaudeTools.completeTasks, on: tasks[2]) }
        try assertOneFewer("a reminder's Complete") { NotificationResponder.complete(tasks[3], in: context) }
        try assertOneFewer("another device", reason: "sync save") {
            let author = context.author
            context.author = SwiftDataSyncStore.author
            defer { context.author = author }
            tasks[4].isCompleted = true
            try context.save()
        }
        try assertOneFewer("a flip") { _ = try IntentActions.complete(floss.id, in: context, now: w.now) }
        XCTAssertEqual(try number(), 0)
    }

    /// Another zone, another day, a clock that was set: heard as well (`TimeZoneCatchUpTests` has the source).
    func testAChangeOfTheCalendarIsHeard() async throws {
        var heard: [String] = []
        let ears = NotificationScheduler.observeTriggers { heard.append($0) }
        defer { ears.forEach(NotificationCenter.default.removeObserver) }
        NotificationCenter.default.post(name: CalendarChange.didChange, object: nil, userInfo: [CalendarChange.reasonKey: "time zone"])
        NotificationCenter.default.post(name: .cloudKitImportSucceeded, object: nil)
        for _ in 0..<200 where heard.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(heard, ["time zone", "import"])
    }
}
