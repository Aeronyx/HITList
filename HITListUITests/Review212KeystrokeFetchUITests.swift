import XCTest

/// Review of brief 212: how many store fetches a burst of keystrokes in Completed's field and in Browse's field makes,
/// on a grown store (500 open, 5,000 completed). Launched with Core Data's SQL log on; the reviewer counts the SELECTs
/// the app logs between the marks this test prints (`REV212-MARK`, wall-clock seconds).
final class Review212KeystrokeFetchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev212-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedGrownStore", "500,5000",
                                "-com.apple.CoreData.SQLDebug", "1"]
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func mark(_ name: String) {
        print(String(format: "REV212-MARK %@ %.3f", name, Date().timeIntervalSince1970))
    }

    func testKeystrokeFetches() throws {
        try OnDemand.whole("it prints marks for somebody who counts the fetches in the log")
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 90))
        inbox.tap()
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        let field = app.textFields["browseSearch"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        pause(3)
        mark("browse-start")
        app.typeText("qqqqqqqqqqqq")
        mark("browse-typed")
        pause(3)
        mark("browse-end")
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        pause(1)
        app.swipeDown()
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        row.tap()
        let completedField = app.textFields["completedSearchField"]
        XCTAssertTrue(completedField.waitForExistence(timeout: 20))
        pause(3)
        completedField.tap()
        pause(3)
        mark("completed-start")
        app.typeText("qqqqqqqqqqqq")
        mark("completed-typed")
        pause(3)
        mark("completed-end")
        // Words that match: then each keystroke after.
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        pause(3)
        mark("completed-match-start")
        app.typeText("done task")
        mark("completed-match-typed")
        pause(3)
        mark("completed-match-end")
    }
}
