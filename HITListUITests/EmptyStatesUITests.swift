import XCTest

/// Brief 209 on iPhone: what a stranger's empty screens say. While the store holds no task, Today says what to do
/// first; the Inbox says "Nothing here yet" over a plain tray; an empty saved filter says no task matches it; Browse
/// says what the Inbox holds. A device still receiving its tasks from iCloud says so (`-demoFirstImport YES` stands in
/// for a first import: these runs have sync off). Each test has a store of its own, no tips. Pictures land in the
/// .xcresult, and in `HITLIST_SHOTS_DIR` when it is set (`TEST_RUNNER_HITLIST_SHOTS_DIR` in xcodebuild's environment).
final class EmptyStatesUITests: XCTestCase {
    private var app: XCUIApplication!
    private let firstTask = "Tap + and type a task, like ‘Call mom tomorrow 5pm’."
    private let bringing = "Bringing your tasks from iCloud. This can take a minute."

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-empty-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
    }

    func testAnEmptyStoreSaysWhatToDoFirst() {
        app.launch()
        go("today")
        XCTAssertTrue(line("All clear for today").waitForExistence(timeout: 10), "Today's empty line")
        XCTAssertTrue(line(firstTask).waitForExistence(timeout: 3), "the second line, on an empty store")
        XCTAssertFalse(line(bringing).exists, "sync is off: nothing is on its way")
        keep("1 Today, an empty store")

        go("inbox")
        XCTAssertTrue(text("Nothing here yet").waitForExistence(timeout: 5), "the Inbox congratulates nobody")
        XCTAssertFalse(text("Inbox zero").exists)
        keep("2 Inbox, an empty store")

        // A task for tomorrow: Today is empty again, with the one quiet line, and the hint is gone.
        addTask("Call the plumber tomorrow")
        go("today")
        XCTAssertTrue(line("All clear for today").waitForExistence(timeout: 5))
        XCTAssertFalse(line(firstTask).waitForExistence(timeout: 2), "the store holds a task now: one line")
        keep("3 Today, a store with a task for tomorrow")
    }

    func testAnEmptyFilterSaysNothingMatches() {
        app.launch()
        go("inbox")
        app.buttons["browseButton"].firstMatch.tap()
        XCTAssertTrue(text("Dated tasks, and tasks with no Group").waitForExistence(timeout: 5),
                      "Browse says what the Inbox holds")
        XCTAssertFalse(text("Default Group").exists)
        keep("4 Browse, the Inbox's line")
        let waiting = app.staticTexts["Waiting"].firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 5), "the seeded Waiting filter")
        waiting.tap()
        XCTAssertTrue(line("No task matches this filter.").waitForExistence(timeout: 5))
        XCTAssertFalse(text("Try:").exists, "no task suggested that would not match")
        keep("5 An empty filter")
    }

    func testADeviceStillReceivingItsTasksSaysSo() {
        // The engine's made-up status of a first fetch under way (`-syncEngineDemo checking`), so the bolt shows what
        // a device bringing its tasks shows rather than sync off's crossed-out bolt (review 7 of brief 209); the words
        // stand in for the account this run has not got.
        app.launchArguments += ["-demoFirstImport", "YES", "-syncEngineDemo", "checking"]
        app.launch()
        go("today")
        XCTAssertTrue(line(bringing).waitForExistence(timeout: 10))
        XCTAssertFalse(line("All clear for today").exists, "in place of the all-clear")
        keep("6 Today, bringing your tasks from iCloud")
        go("inbox")
        XCTAssertTrue(text("Bringing your tasks from iCloud").waitForExistence(timeout: 5))
        keep("7 Inbox, bringing your tasks from iCloud")
    }

    // MARK: Helpers

    private func line(_ words: String) -> XCUIElement { app.staticTexts[words].firstMatch }

    private func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func go(_ tab: String) {
        let button = app.buttons["tab-\(tab)"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "the \(tab) tab")
        button.tap()
        XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }

    private func addTask(_ title: String) {
        let plus = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "the +")
        plus.tap()
        let field = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the card")
        app.typeText(title + " ")
        app.buttons["quickAddSave"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the card closes after Add")
    }

    private func keep(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.8)) // let the line settle
        let screenshot = app.screenshot()
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        if let folder = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"], !folder.isEmpty {
            let file = "empty-" + name.lowercased().replacingOccurrences(of: " ", with: "-")
                .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "'", with: "") + ".png"
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
        }
    }
}
