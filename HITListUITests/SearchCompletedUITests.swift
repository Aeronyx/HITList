import XCTest

/// Brief 212 on the iPhone: a search with five completed matches shows three of them and the row to the rest; the row
/// opens Completed with the words in its own field and all five listed; clearing the field shows Completed whole; a field
/// that finds nothing says so. The grown-store seed's 13 completed tasks are "Done task 1" to "Done task 13": "task 1"
/// is in five of them (1, 10, 11, 12, 13) and in one open task ("Grown task 1"). Run with
/// `SIMULATOR=<your simulator> scripts/test.sh ui`; `TEST_RUNNER_HITLIST_SHOTS_DIR` saves its pictures there too.
final class SearchCompletedUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r212-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedGrownStore", "2,13"]
    }

    private func doneRows() -> XCUIElementQuery {
        app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Done task"))
    }

    func testSearchShowsThreeCompletedAndTheWayToTheRest() throws {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        let field = app.textFields["browseSearch"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the search field")
        field.tap()
        app.typeText("task 1")

        // The open match under its count, then "Completed" with three rows and the row to all five.
        let section = app.descendants(matching: .any)["searchCompletedSection"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 10), "the Completed section")
        XCTAssertTrue(app.staticTexts["1 task"].exists, "the open match's count")
        let all = app.descendants(matching: .any)["searchAllCompleted"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5), "the row to the rest")
        XCTAssertEqual(all.label, "All 5 completed matches")
        XCTAssertEqual(doneRows().count, 3, "three completed matches shown")
        // The keyboard down, for the picture.
        app.swipeDown()
        pause()
        shot("search-results-completed-section")

        all.tap()
        let completedField = app.textFields["completedSearchField"]
        XCTAssertTrue(completedField.waitForExistence(timeout: 10), "Completed opened, with its field")
        XCTAssertTrue(app.navigationBars["Completed"].exists || app.staticTexts["Completed"].exists)
        XCTAssertEqual(completedField.value as? String, "task 1", "the search's words in Completed's own field")
        pause(1)
        XCTAssertEqual(doneRows().count, 5, "all five completed matches")
        XCTAssertFalse(app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Done task 2")).firstMatch.exists,
                       "a completed task that does not match is not listed")
        shot("completed-narrowed")

        // Cleared: Completed whole.
        completedField.tap()
        completedField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        let two = app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Done task 2")).firstMatch
        XCTAssertTrue(two.waitForExistence(timeout: 5), "Completed whole: a task the words left out is back")
        XCTAssertGreaterThan(doneRows().count, 5)

        // Nothing found says so.
        completedField.typeText("zebra")
        let nothing = app.staticTexts["No completed task matches ‘zebra’."]
        XCTAssertTrue(nothing.waitForExistence(timeout: 5), "a field that finds nothing says so")
        XCTAssertEqual(doneRows().count, 0)
        app.swipeDown()
        pause()
        shot("completed-nothing-found")
    }

    /// Completed at rest, opened both ways: from Browse's own row (empty field) and from the search's row (its words).
    /// The large title is drawn in both, over the field.
    func testCompletedAtRestBothWays() throws {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        app.buttons["browseButton"].firstMatch.tap()
        let field = app.textFields["browseSearch"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        row.tap()
        XCTAssertTrue(app.textFields["completedSearchField"].waitForExistence(timeout: 10))
        pause(2)
        shot("completed-rest-from-browse")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.swipeDown()
        pause(1)
        field.tap()
        app.typeText("task 1")
        let all = app.descendants(matching: .any)["searchAllCompleted"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        all.tap()
        XCTAssertTrue(app.textFields["completedSearchField"].waitForExistence(timeout: 10))
        pause(2)
        shot("completed-rest-from-search")
    }

    /// Review of 212, C3 (left as it is): two quick taps on "All N completed matches" may push Completed twice. Is that so
    /// for Browse's own rows too (unchanged from master)? This says how many Backs lead from a double-tapped Completed row
    /// back to Browse, and asserts nothing about it.
    func testBrowsesOwnCompletedRowOnADoubleTap() throws {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        app.buttons["browseButton"].firstMatch.tap()
        XCTAssertTrue(app.textFields["browseSearch"].waitForExistence(timeout: 10))
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        row.doubleTap()
        pause(2)
        XCTAssertTrue(app.textFields["completedSearchField"].waitForExistence(timeout: 10))
        var backs = 0
        while !app.textFields["browseSearch"].exists, backs < 4 {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            backs += 1
            pause(1.2)
        }
        print("REV212-C3 Browse's own Completed row, double-tapped: \(backs) Back(s) to Browse")
    }

    private func shot(_ name: String) {
        pause(0.6)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("iphone-\(name).png"))
    }

    private func pause(_ seconds: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
