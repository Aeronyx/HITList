import XCTest

/// Brief 209 on iPhone: what a stranger's empty screens say. While the store holds no task, Today says what to do
/// first; the Inbox says "Nothing here yet" over a plain tray; an empty saved filter says no task matches it; Browse
/// says what the Inbox holds. A device still receiving its tasks from iCloud says so (`-demoFirstImport YES` stands in
/// for a first import: these runs have sync off). Each test has a store of its own, no tips. Pictures land in the
/// .xcresult, and in `HITLIST_SHOTS_DIR` when it is set (`TEST_RUNNER_HITLIST_SHOTS_DIR` in xcodebuild's environment).
final class EmptyStatesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-empty-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
    }

    func testAnEmptyStoreSaysWhatToDoFirst() {
        app.launch()
        go("today")
        XCTAssertTrue(emptyLine.waitForExistence(timeout: 10), "Today's empty line")
        XCTAssertEqual(emptyLine.label, "All clear for today")
        XCTAssertTrue(emptyDetail.waitForExistence(timeout: 3), "the second line")
        XCTAssertEqual(emptyDetail.label, "Tap + and type a task, like ‘Call mom tomorrow 5pm’.")
        keep("1 Today, an empty store")

        go("inbox")
        let inbox = text("Nothing here yet")
        XCTAssertTrue(inbox.waitForExistence(timeout: 5), "the Inbox congratulates nobody")
        XCTAssertFalse(text("Inbox zero").exists)
        keep("2 Inbox, an empty store")

        // A task for tomorrow: Today is empty again, with the one quiet line, and the hint is gone.
        addTask("Call the plumber tomorrow")
        go("today")
        XCTAssertTrue(emptyLine.waitForExistence(timeout: 5))
        XCTAssertEqual(emptyLine.label, "All clear for today")
        XCTAssertFalse(emptyDetail.exists, "the store holds a task now: one line")
        keep("3 Today, a store with a task for tomorrow")
    }

    func testAnEmptyFilterSaysNothingMatches() {
        app.launch()
        go("inbox")
        app.buttons["browseButton"].firstMatch.tap()
        let subtitle = text("Dated tasks, and tasks with no Group")
        XCTAssertTrue(subtitle.waitForExistence(timeout: 5), "Browse says what the Inbox holds")
        XCTAssertFalse(text("Default Group").exists)
        keep("4 Browse, the Inbox's line")
        let waiting = app.staticTexts["Waiting"].firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 5), "the seeded Waiting filter")
        waiting.tap()
        XCTAssertTrue(emptyLine.waitForExistence(timeout: 5))
        XCTAssertEqual(emptyLine.label, "No task matches this filter.")
        keep("5 An empty filter")
    }

    func testADeviceStillReceivingItsTasksSaysSo() {
        app.launchArguments += ["-demoFirstImport", "YES"]
        app.launch()
        go("today")
        XCTAssertTrue(emptyLine.waitForExistence(timeout: 10))
        XCTAssertEqual(emptyLine.label, "Bringing your tasks from iCloud. This can take a minute.")
        keep("6 Today, bringing your tasks from iCloud")
        go("inbox")
        XCTAssertTrue(text("Bringing your tasks from iCloud").waitForExistence(timeout: 5))
        keep("7 Inbox, bringing your tasks from iCloud")
    }

    // MARK: Helpers

    private var emptyLine: XCUIElement { app.descendants(matching: .any)["emptyListText"].firstMatch }
    private var emptyDetail: XCUIElement { app.descendants(matching: .any)["emptyListDetail"].firstMatch }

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
                .replacingOccurrences(of: ",", with: "") + ".png"
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(file))
        }
    }
}
