import XCTest

/// The review of brief 237 (round 44) on the iPhone's card.
final class Review237UITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r237-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES"]
    }

    private func element(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }

    private func openCard() {
        app.launch()
        let inbox = app.buttons["tab-inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(element("quickAddTitle").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// Four lines wait for "Add 4 tasks" and a finger lands beside the card: it goes, and the lines with it, without the question that a
    /// single typed letter gets.
    func testTappingAwayFromPastedLinesAsksDiscard() {
        app.launchEnvironment["HITLIST_CLIPBOARD"] = "Lemons\nCandles\nNapkins\nCups"
        openCard()
        element("quickAddPlus").tap()
        let paste = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.4)
        paste.tap()
        XCTAssertTrue(element("quickAddSeveral").waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.5)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertTrue(element("quickAddTitle").exists, "the card and its four lines are gone without a word")
    }
}
