import XCTest

/// Round 45: "HITList 99.0.1 is out", on the iPhone as on the Mac: one card, never over what somebody is writing; after "Not now" a dot
/// on Settings and a row at its top. The check reads a file of the test's own (`-appUpdateFeed`, Debug): nobody is asked anything.
final class UpdateCardUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "the iPad's Settings is another walk")
        continueAfterFailure = false
        let feed = FileManager.default.temporaryDirectory.appending(path: "version-\(UUID().uuidString).json")
        try Data(#"{"version": "99.0.1", "build": 9001, "released": "2026-12-01T12:00:00Z"}"#.utf8).write(to: feed)
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "update-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-appUpdateFeed", feed.absoluteString]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    func testOneCardThenADotAndARowUntilItIsIn() {
        app.launch()
        let plus = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 20))
        plus.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quickAddTitle"].firstMatch.waitForExistence(timeout: 5))
        app.typeText("Water the pl")
        XCTAssertFalse(card.waitForExistence(timeout: 9), "never over a card one is writing in")
        app.typeText("ants")
        app.buttons["quickAddSave"].tap()

        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["notice-title"].firstMatch.label, "HITList 99.0.1 is out")
        keep("1 The card")
        // The simulator has no TestFlight, and the card says so.
        app.buttons["notice-action"].tap()
        let words = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'TestFlight isn'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        keep("2 No TestFlight here")
        app.buttons["notice-later"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        keep("3 The dot")

        let gear = app.buttons["settingsButton"].firstMatch
        XCTAssertEqual(gear.value as? String, "An update is out")
        gear.tap()
        let row = app.descendants(matching: .any)["settings-update"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["HITList 99.0.1 is out"].firstMatch.exists)
        XCTAssertLessThan(row.frame.minY, app.descendants(matching: .any)["settings-page-general"].firstMatch.frame.minY, "at the top")
        pause(0.6)
        keep("4 Settings")
        app.terminate()

        app.launch()
        XCTAssertTrue(gear.waitForExistence(timeout: 20))
        XCTAssertFalse(card.waitForExistence(timeout: 12), "once for a version")
        XCTAssertEqual(gear.value as? String, "An update is out", "and the dot until it is in")
    }

    /// The file names this build or an older one: not a word.
    func testNothingIsSaidOfAVersionThatIsNotNewer() throws {
        let feed = FileManager.default.temporaryDirectory.appending(path: "version-\(UUID().uuidString).json")
        try Data(#"{"version": "0.9.1", "build": 1, "released": "2026-12-01T12:00:00Z"}"#.utf8).write(to: feed)
        app.launchArguments[app.launchArguments.count - 1] = feed.absoluteString
        app.launch()
        let gear = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 20))
        XCTAssertFalse(card.waitForExistence(timeout: 9))
        XCTAssertNotEqual(gear.value as? String, "An update is out")
    }

    // MARK: Helpers

    private var card: XCUIElement { app.descendants(matching: .any)["notice-card"].firstMatch }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func keep(_ name: String) {
        pause(0.5)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
