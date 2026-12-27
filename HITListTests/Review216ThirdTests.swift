import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// The third reading of brief 216, on master: what still goes wrong. Every test here failed at c79d0691. The clock is
/// Wednesday 2026-11-04 10:00 on this device.
@MainActor
final class Review216ThirdTests: XCTestCase {
    private var suite = "", settings: ClaudeSettings!, container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private static let calendar = Calendar.current
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!

    override func setUp() async throws {
        suite = "Review216Third-\(UUID().uuidString)"
        settings = ClaudeSettings(defaults: UserDefaults(suiteName: suite)!, storeSuffix: nil)
        settings.isAllowed = true
        settings.rule = ClaudeAccessRule(mode: .allExceptHidden)
        container = ModelContainerFactory.preview()
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        settings = nil
        container = nil
    }

    private func ask(_ text: String) -> String {
        ClaudeAsk(settings: settings) { [unowned self] rule in
            ClaudeToolHandler(context: context, rule: rule, now: Self.now, calendar: Self.calendar, weekStart: 2)
        }.answer(text)
    }

    /// An empty store, and nothing remembered of the last one.
    private func startAfresh() {
        container = ModelContainerFactory.preview()
        settings.lastWrites = []
        settings.lastList = nil
    }

    @discardableResult
    private func insert(_ title: String) throws -> TaskItem {
        let task = TaskItem(title: title)
        context.insert(task)
        try context.save()
        return task
    }

    /// Two requests on one line, the first with its titles in quotes, which say where it ends. The second is written into the
    /// title, quotes and all, and a rename has no Undo.
    func testWhatFollowsATitleInQuotesIsNotWrittenIntoIt() throws {
        for more in [" and mark it done", ", then move it to friday", " and add Buy eggs"] {
            for asked in ["rename \"Buy milk\" to \"Buy oat milk\"", "rename Buy milk to \"Buy oat milk\"", "rename “Buy milk” to “Buy oat milk”"] {
                startAfresh()
                let milk = try insert("Buy milk"), answer = ask(asked + more)
                XCTAssertTrue(["Buy milk", "Buy oat milk"].contains(milk.title), "“\(asked + more)” made “\(milk.title)”: \(answer)")
            }
        }
    }

    /// The same with "add": the second request is not done, and stands in the title of the first.
    func testASecondRequestOnTheLineIsNotATitle() throws {
        for text in ["add Buy milk; add Buy eggs", "add Buy milk and mark Call Sam as done", "add Buy milk, then move Call Sam to friday",
                     "Can you add Buy milk? Also mark Call Sam as done"] {
            startAfresh()
            let sam = try insert("Call Sam"), answer = ask(text)
            for task in try context.fetch(FetchDescriptor<TaskItem>()) where task.id != sam.id {
                XCTAssertTrue(["Buy milk", "Buy eggs"].contains(task.title), "“\(text)” made “\(task.title)”: \(answer)")
            }
        }
    }

    /// "Is Buy milk done?" looks. "Done with Buy milk?" asks the same, and completes it.
    func testAskingWhetherATaskIsDoneDoesNotCompleteIt() throws {
        let milk = try insert("Buy milk"), answer = ask("Done with Buy milk?")
        XCTAssertFalse(milk.isCompleted, answer)
    }
}
