// AppIntentsTesting came with Xcode 27.
#if compiler(>=6.4) && targetEnvironment(simulator)
import AppIntentsTesting
import XCTest

/// Brief 238: the task said in one breath, through the system. The intents are run the way Siri runs them, by the system and out of
/// this process, against the installed app: what the app tells the system of itself is read, the parts are filled in, and the task
/// is on the screen. Only the understanding of the sentence, Siri's own part, is not in it.
///
/// Simulators only: the system starts whatever HITList is installed, and on an iPhone that is somebody's own.
@available(iOS 27, *)
final class SiriSchemaUITests: XCTestCase {
    private let hitlist = IntentDefinitions(bundleIdentifier: "com.trammells.hitlist")
    private var app: XCUIApplication!

    @MainActor
    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // The app stays in front, so its process, and this store of its own, is the one the intents run in.
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r238-siri"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 30), "the app is up")
    }

    /// The system reads what an app that was just installed has to tell a moment after it is on the screen.
    @MainActor
    private func waitUntilTheSystemKnowsTheApp() async throws {
        let deadline = Date().addingTimeInterval(60)
        while true {
            do { _ = try await hitlist.entities["SiriListEntity"].suggestedEntities(); return } catch {
                guard Date() < deadline else { throw error }
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Why it was refused, as Siri would say it; nil when it was not.
    private func refusal(_ intent: AnyAppIntent) async -> String? {
        do { _ = try await intent.run(); return nil } catch { return String(describing: error) + " " + error.localizedDescription }
    }

    @MainActor
    func testATaskIsAddedChangedAndDone() async throws {
        try await waitUntilTheSystemKnowsTheApp()
        let create = hitlist.intents["SiriCreateTaskIntent"], update = hitlist.intents["SiriUpdateTaskIntent"]

        // The words alone, as Siri has them of "Remind me to feed the robot in HITList".
        let word = String(Int.random(in: 1000...9999))
        let plain = try await create.makeIntent(title: "feed robot \(word)").run()
        XCTAssertEqual(try plain.value.title, "Feed robot \(word)")
        XCTAssertEqual(try plain.value.list.name, "Inbox")

        // The intent Shortcuts has answers as before, and makes the Group that Siri is asked for next.
        let old = try await hitlist.intents["AddTaskIntent"].makeIntent(text: "Wash robot \(word) #Workshop").run()
        XCTAssertEqual(try old.value.group, "Workshop")
        let groups = try await hitlist.entities["SiriListEntity"].entities(matching: "my workshop list")
        XCTAssertEqual(groups.count, 1)

        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: Date()))
        var due = Calendar.current.dateComponents([.year, .month, .day], from: tomorrow)
        due.hour = 16
        let full = try await create.makeIntent(title: "paint robot \(word)", list: groups[0], note: "two coats", tags: ["robots"], dueDate: due,
                                               recurrence: Calendar.RecurrenceRule.daily(calendar: .current)).run()
        XCTAssertEqual(try full.value.list.name, "Workshop")

        app.buttons["tab-upcoming"].tap()
        XCTAssertTrue(app.staticTexts["Paint robot \(word)"].firstMatch.waitForExistence(timeout: 10), "on the screen, under its day")
        let shot = XCTAttachment(screenshot: app.screenshot())
        (shot.name, shot.lifetime) = ("238 added by Siri's shape", .keepAlways)
        add(shot)

        // "Mark feed robot as done."
        let found = try await hitlist.entities["SiriTaskEntity"].entities(matching: "feed robot \(word)")
        XCTAssertEqual(found.count, 1)
        let done = try await update.makeIntent(target: found[0], isCompleted: true).run()
        XCTAssertEqual(try done.value.isCompleted, true)

        // What HITList can't hold is said, not dropped.
        let hourly = await refusal(create.makeIntent(title: "oil robot \(word)", recurrence: Calendar.RecurrenceRule.hourly(calendar: .current)))
        XCTAssertTrue(hourly?.contains("once a day at most") == true, hourly ?? "it was added")
        let left = try await hitlist.entities["SiriTaskEntity"].entities(matching: "oil robot \(word)")
        XCTAssertEqual(left.count, 0)
    }
}
#endif
