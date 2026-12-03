import XCTest

/// Review of brief 212 on the iPhone: the words "All N completed matches" carries to Completed
/// (`CompletedSearchHandoff`). The row offers its words when it comes on screen and withdraws them when it leaves; a row
/// that stays on screen while the search's words change keeps the words it first offered. The grown-store seed's 13
/// completed tasks are "Done task 1" to "Done task 13"; "task" is in all 13, "task 1" in five (1, 10, 11, 12, 13).
final class Review212HandoffUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev212-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedGrownStore", "2,13"]
    }

    private func pause(_ seconds: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func say(_ line: String) {
        print("REV212-UI \(line)")
    }

    private func openBrowseSearch() -> XCUIElement {
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        let field = app.textFields["browseSearch"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        return field
    }

    private var allRow: XCUIElement { app.descendants(matching: .any)["searchAllCompleted"].firstMatch }

    /// Refining the words while the row stays on screen: the row says the new count, and Completed opens with the old
    /// words.
    func testRefinedWordsReachCompleted() throws {
        app.launch()
        let field = openBrowseSearch()
        field.tap()
        app.typeText("task")
        XCTAssertTrue(allRow.waitForExistence(timeout: 10))
        pause(1)
        say("after 'task': \(allRow.label)")
        app.typeText(" 1")
        pause(1.5)
        say("after 'task 1': \(allRow.label)")
        XCTAssertEqual(allRow.label, "All 5 completed matches")
        allRow.tap()
        let completedField = app.textFields["completedSearchField"]
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1)
        let value = completedField.value as? String
        say("Completed's field: \(value ?? "nil")")
        XCTAssertEqual(value, "task 1", "the words the row was showing")
        saveShot("refined-words-in-completed")
    }

    /// Refine the words, then clear the field (the row leaves), then open Completed from Browse's own row: it must
    /// open empty.
    func testBrowsesOwnCompletedRowOpensEmptyAfterARefinedSearch() throws {
        app.launch()
        let field = openBrowseSearch()
        field.tap()
        app.typeText("task")
        XCTAssertTrue(allRow.waitForExistence(timeout: 10))
        pause(1)
        app.typeText(" 1")
        pause(1.5)
        // Clear the field: the results and the row go, Browse's sections come back.
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        pause(1)
        XCTAssertFalse(allRow.exists, "the row left with the results")
        app.swipeDown()
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        XCTAssertTrue(row.isHittable, "Browse's Completed row")
        row.tap()
        let completedField = app.textFields["completedSearchField"]
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1)
        let value = completedField.value as? String
        say("Completed from Browse's own row: field = \(value ?? "nil")")
        XCTAssertTrue(value == nil || value == "" || value == "Search completed", "Completed opened another way is empty, got \(value ?? "nil")")
        saveShot("browse-row-after-refined-search")
    }

    /// Two quick taps on the row.
    func testTwoQuickTapsOnTheRow() throws {
        app.launch()
        let field = openBrowseSearch()
        field.tap()
        app.typeText("task 1")
        XCTAssertTrue(allRow.waitForExistence(timeout: 10))
        pause(1)
        allRow.doubleTap()
        pause(2)
        let completedField = app.textFields["completedSearchField"]
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        let value = completedField.value as? String
        say("after a double tap: field = \(value ?? "nil"); back buttons: \(app.navigationBars.buttons.count)")
        XCTAssertEqual(value, "task 1")
        // One back should reach Browse's results.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        pause(1.5)
        say("after one back: browse field exists=\(app.textFields["browseSearch"].exists), completed field exists=\(completedField.exists)")
        // Known, left on purpose (the supervisor's message after the review of brief 212, C3: "two quick taps pushing
        // Completed twice" is left as it is). Browse's own Completed row, double-tapped, pushes once
        // (`SearchCompletedUITests.testBrowsesOwnCompletedRowOnADoubleTap`).
        XCTExpectFailure("C3, left as it is: two quick taps on the row push Completed twice", strict: false) {
            XCTAssertTrue(app.textFields["browseSearch"].exists, "one back reaches Browse")
        }
    }

    private func saveShot(_ name: String) {
        pause(0.5)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("rev212-\(name).png"))
    }
}
