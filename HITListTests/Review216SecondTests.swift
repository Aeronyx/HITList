import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// The second reading of brief 216: what still goes wrong after the first one's findings were taken in, worst first. Every
/// test here failed on the builder's branch (8ccb3b2d). The clock is Wednesday 2026-11-04 10:00 on this device.
@MainActor
final class Review216SecondTests: XCTestCase {
    /// A store of its own with its own settings, so that two can be asked the same.
    @MainActor
    private final class World {
        let suite = "Review216Second-\(UUID().uuidString)"
        let settings: ClaudeSettings
        let container = ModelContainerFactory.preview()
        var context: ModelContext { container.mainContext }
        private var created = 0

        init(_ mode: ClaudeAccessRule.Mode = .allExceptHidden) {
            settings = ClaudeSettings(defaults: UserDefaults(suiteName: suite)!, storeSuffix: nil)
            settings.isAllowed = true
            settings.rule = ClaudeAccessRule(mode: mode)
        }

        deinit { UserDefaults().removePersistentDomain(forName: suite) }

        func ask(_ text: String) -> String {
            ClaudeAsk(settings: settings) { [unowned self] rule in
                ClaudeToolHandler(context: context, rule: rule, now: Review216SecondTests.now, calendar: Review216SecondTests.calendar, weekStart: 2)
            }.answer(text)
        }

        /// A task Claude sees in this mode.
        @discardableResult
        func insert(_ title: String, due: Date? = nil, timed: Bool = false, doneSince: TimeInterval? = nil) throws -> TaskItem {
            let task = TaskItem(title: title, dueDate: due, hasDueTime: timed)
            created += 1
            task.createdAt = Review216SecondTests.now.addingTimeInterval(Double(created) * 60 - 1_000_000)
            if let doneSince { task.isCompleted = true; task.completedAt = Review216SecondTests.now.addingTimeInterval(-doneSince) }
            context.insert(task)
            if settings.rule.mode == .onlyShared { try label(task, "claude") }
            try context.save()
            return task
        }

        func label(_ task: TaskItem, _ name: String) throws {
            task.labels = (task.labels ?? []) + [try TaskActions.findOrCreateLabel(named: name, in: context)]
            try context.save()
        }

        func tasks() throws -> [TaskItem] { try context.fetch(FetchDescriptor<TaskItem>()) }
    }

    private static let calendar = Calendar.current
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    private func day(_ offset: Int, hour: Int? = nil) -> Date {
        let start = Self.calendar.date(byAdding: .day, value: offset, to: Self.calendar.startOfDay(for: Self.now))!
        return hour.map { Self.calendar.date(bySettingHour: $0, minute: 0, second: 0, of: start)! } ?? start
    }

    private static let changes = ["done Buy the ring", "move Buy the ring to friday", "rename \"Buy the ring\" to \"Fetch the ring\""]

    // MARK: Private since

    /// Claude moved a task, the person made it @private, and Claude sees another of that title. Asked for it, the answer is
    /// "A task of that title was done or changed less than an hour ago … This is another one": there is one it may not see.
    /// The other one stays as it is, and why is not said.
    func testATaskPrivateSinceItWasChangedIsNotSpokenOf() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            for change in Self.changes {
                let world = World(mode), ring = try world.insert("Buy the ring")
                _ = world.ask(change)
                try world.label(ring, "private")
                let other = try world.insert("Buy the ring", due: day(5))
                let answer = world.ask("done Buy the ring")
                XCTAssertFalse(other.isCompleted, "\(mode), \(change)")
                XCTAssertFalse(answer.contains("less than an hour ago") || answer.contains("another one"), "\(mode), after “\(change)”: \(answer)")
            }
        }
    }

    /// The same when the person chose "Only tasks with @claude" in between.
    func testWhatWasDoneUnderTheOtherRuleIsNotSpokenOf() throws {
        let world = World(.allExceptHidden)
        try world.insert("Pay rent")
        _ = world.ask("done Pay rent")
        world.settings.rule = ClaudeAccessRule(mode: .onlyShared)
        let next = try world.insert("Pay rent", due: day(5))
        let answer = world.ask("done Pay rent")
        XCTAssertFalse(next.isCompleted)
        XCTAssertFalse(answer.contains("less than an hour ago") || answer.contains("another one"), answer)
    }

    /// "Hidden since, it is one that never was" (`ClaudeSettings.lastWrites`). It isn't: titles that come close are no longer
    /// offered, and one Claude sees, done and of that very title, is said not to be there.
    func testATitlePrivateSinceIsAnsweredForAsOneThatNeverWas() throws {
        for mode in ClaudeAccessRule.Mode.allCases {
            for change in Self.changes {
                for beside in ["Buy the ring for the bath curtain", "Buy the ring"] {
                    let since = World(mode), never = World(mode)
                    let ring = try since.insert("Buy the ring")
                    _ = since.ask(change)
                    try since.label(ring, "private")
                    for world in [since, never] { try world.insert(beside, doneSince: beside == "Buy the ring" ? 100_000 : nil) }
                    for text in ["done Buy the ring", "move Buy the ring to monday", "show Buy the ring"] {
                        XCTAssertEqual(since.ask(text), never.ask(text), "\(mode), after “\(change)”, beside “\(beside)”: \(text)")
                    }
                }
            }
        }
    }

    // MARK: Asked politely

    /// "Can you …?" is taken for the request, and its question mark for a part of it: the task has no date, or no time and no
    /// reminder, and a title like "Call Sam at 5pm?".
    func testAPoliteQuestionIsTheRequestItself() throws {
        for (text, title, due) in [("Can you remind me to call Sam tomorrow at 5pm?", "Call Sam", day(1, hour: 17)), ("Could you add Buy milk tomorrow?", "Buy milk", day(1)),
                                   ("Can you add Buy milk to my list?", "Buy milk", nil)] as [(String, String, Date?)] {
            let world = World(), answer = world.ask(text), made = try XCTUnwrap(world.tasks().first, answer)
            XCTAssertEqual(made.title, title, "\(text): \(answer)")
            XCTAssertEqual(made.dueDate, due, "\(text): \(answer)")
        }
        let world = World(), milk = try world.insert("Buy milk")
        let renamed = world.ask("Can you rename \"Buy milk\" to \"Buy oat milk\"?")
        XCTAssertTrue(["Buy milk", "Buy oat milk"].contains(milk.title), "“\(milk.title)”: \(renamed)")
        let moved = world.ask("Can you move \(milk.title) to friday?")
        XCTAssertEqual(milk.dueDate, day(2), moved)
    }

    // MARK: What is said

    /// A time that has gone by is "overdue since 9:00 AM" in its row and in "overdue", and the line above counts none.
    func testTodaysFirstLineCountsTheLateOnesItsRowsShow() throws {
        let world = World()
        try world.insert("Pay rent", due: day(-1))
        try world.insert("Stand-up", due: day(0, hour: 9), timed: true)
        try world.insert("Fetch parcel", due: day(0))
        let answer = world.ask("today"), late = answer.split(separator: "\n").dropFirst().filter { $0.contains("(overdue since") }.count
        XCTAssertEqual(late, 2, answer)
        XCTAssertTrue(answer.hasPrefix("Today, Wed Nov 4: 3 tasks, \(late) overdue."), answer)
        XCTAssertTrue(world.ask("overdue").hasPrefix("Overdue: \(late) tasks."))
    }
}
