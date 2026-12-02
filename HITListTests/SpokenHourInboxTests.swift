import XCTest
import SwiftData
import HITListCore
@testable import HITList

/// A time said in words, end to end (brief 185, George 2026-12-01: "I said 'tomorrow at four' to my Stream ring and it got
/// the 'Tomorrow' part but it didn't give the task a time"): the ring's capture as Stream sends it, through the device's
/// inbox (`StreamInbox`, against the relay in this process), and Siri's phrase through `IntentActions.addTask`, get the
/// hour "at 4" gives.
@MainActor
final class SpokenHourInboxTests: XCTestCase {
    private var container: ModelContainer!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        suite = "SpokenHourInboxTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        container = nil
    }

    private func tasks() throws -> [TaskItem] {
        try container.mainContext.fetch(FetchDescriptor<TaskItem>()).sorted { $0.title < $1.title }
    }

    /// Tomorrow at `hour`:`minute` from `date`, on this device's calendar.
    private func tomorrow(from date: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date))!
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    func testTheRingsCaptureGetsTheHourSaidInWords() async throws {
        let relay = StreamInboxFakeRelay()
        let said = Date().addingTimeInterval(-90)
        relay.add("georges", "Task, call the dentist tomorrow at four.", said: said)
        relay.add("digits", "Task, call the plumber tomorrow at 4.", said: said)
        relay.add("name", "Task, dinner at Five Guys tomorrow.", said: said)
        let inbox = StreamInbox(container: container, defaults: defaults, keyStore: MemoryInboxKey(), client: relay.client,
                                storeIsReal: { true }, isActive: { true }, pushEnvironment: { .development },
                                log: { _, _ in })
        let problem = await inbox.connect(linkText: relay.link, checkAfter: false)
        XCTAssertNil(problem)
        let result = await inbox.check(.checkNow)
        XCTAssertEqual(result.added, 3)

        let all = try tasks()
        let dentist = try XCTUnwrap(all.first { $0.title == "Call the dentist" }, "the title without \"at four\"")
        let plumber = try XCTUnwrap(all.first { $0.title == "Call the plumber" })
        XCTAssertTrue(dentist.hasDueTime)
        XCTAssertEqual(dentist.dueDate, tomorrow(from: said, 16), "tomorrow at 4 pm, as \"at 4\" beside a day is")
        XCTAssertEqual(dentist.dueDate, plumber.dueDate)
        let dinner = try XCTUnwrap(all.first { $0.title == "Dinner at Five Guys" }, "a name stays a name")
        XCTAssertFalse(dinner.hasDueTime)
    }

    /// Siri's phrase: the same road, the words as Siri writes them.
    func testSirisPhraseGetsTheHourSaidInWords() throws {
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 4, hour: 10))!
        let added = try IntentActions.addTask("Call the dentist tomorrow at four thirty", group: nil, in: container.mainContext, now: now)
        let task = try XCTUnwrap(try tasks().first)
        XCTAssertEqual(task.title, "Call the dentist")
        XCTAssertEqual(task.dueDate, tomorrow(from: now, 16, 30))
        XCTAssertTrue(task.hasDueTime)
        XCTAssertEqual(added.title, "Call the dentist")

        _ = try IntentActions.addTask("Pick up Sam four p.m. tomorrow", group: nil, in: container.mainContext, now: now)
        let sam = try XCTUnwrap(try tasks().first { $0.title == "Pick up Sam" })
        XCTAssertEqual(sam.dueDate, tomorrow(from: now, 16))
        XCTAssertEqual(StreamInbox.expectedTitle("Call mom at half past four", now: now, in: container.mainContext), "Call mom")
    }
}
