import XCTest

/// Round 45. George: switches that become tasks "should never actually become 'overdue tasks', just tasks that are always due 'today' until
/// you complete them/flip the switch". Four of them, due three days ago (`-seedSwitchesLeft`): in Today, in the editor and in Upcoming.
final class SwitchTodayUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "the iPhone's tabs")
        continueAfterFailure = false
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "switch-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-seedSwitchesLeft"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    func testSwitchesLeftForThreeDaysAreTodays() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 20))
        app.buttons["tab-today"].tap()
        XCTAssertTrue(row("Water the ferns").waitForExistence(timeout: 10))
        for title in ["Shave", "Take meds", "Vacuum"] { XCTAssertTrue(row(title).exists, title) }
        nothingIsOverdue()
        keep("1 Today")

        row("Take meds").tap()
        let date = app.descendants(matching: .any)["popoutDateRow"].firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        XCTAssertTrue(date.label.hasPrefix("Today"), date.label)
        pause(0.6)
        keep("2 The editor")
        let confirm = app.buttons["editorConfirm"].firstMatch
        if confirm.exists, confirm.isHittable { confirm.tap() } else { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(date.waitForNonExistence(timeout: 5))

        app.buttons["tab-upcoming"].tap()
        XCTAssertTrue(row("Water the ferns").waitForExistence(timeout: 10))
        nothingIsOverdue()
        keep("3 Upcoming")
        // Completing it there flips the switch, as on every list: gone until its repeat brings it back.
        app.buttons.matching(NSPredicate(format: "label IN {'Complete task', 'Flip switch'}")).firstMatch.tap()
        pause(0.6)
        keep("4 Flipped in Upcoming")
        pause(2)
        XCTAssertEqual(["Water the ferns", "Shave", "Take meds", "Vacuum"].filter { row($0).exists }.count, 3)
    }

    // MARK: Helpers

    private func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func nothingIsOverdue() {
        let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'overdue'"))
        XCTAssertEqual(words.count, 0, words.firstMatch.label)
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func keep(_ name: String) {
        pause(0.5)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
