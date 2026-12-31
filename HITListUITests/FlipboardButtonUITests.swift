import XCTest

/// The Flipboard's round button on the iPhone (round 45), across from the "+": where it stands on every page and every pushed screen, what
/// a press does, and that no toast ever lies over it. George: "easily accessible from another place that isn't the home bar and is easy
/// to click on the iPhone screen".
final class FlipboardButtonUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-243-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedDemoData", "YES"]
    }

    private var flipboard: XCUIElement { app.buttons["tab-flipboard"].firstMatch }
    private var plus: XCUIElement { app.buttons["quickAddButton"].firstMatch }

    /// On the "+"'s line, its left edge the island's, a circle as tall as the "+", and never over a button of the bar.
    private func assertItsPlace(_ screen: String, line: UInt = #line) {
        XCTAssertTrue(flipboard.waitForExistence(timeout: 5) && plus.exists, screen, line: line)
        let button = flipboard.frame, plus = plus.frame, inbox = app.buttons["tab-inbox"].firstMatch.frame
        XCTAssertEqual(button.midY, plus.midY, accuracy: 0.5, "\(screen): on the +'s line", line: line)
        XCTAssertEqual(button.height, plus.height, accuracy: 0.5, "\(screen): as tall", line: line)
        XCTAssertEqual(button.width, button.height, accuracy: 0.5, "\(screen): round", line: line)
        XCTAssertEqual(button.minX, inbox.minX - 6, accuracy: 0.5, "\(screen): its left edge is the island's", line: line)
        XCTAssertEqual(button.minX, app.frame.width - plus.maxX, accuracy: 0.5, "\(screen): as far in as the +", line: line)
        XCTAssertLessThan(button.maxY, inbox.minY - 6, "\(screen): above the island", line: line)
        XCTAssertTrue(flipboard.isHittable, screen, line: line)
    }

    func testItStandsAcrossFromThePlusOnEveryScreen() throws {
        app.launch()
        XCTAssertTrue(flipboard.waitForExistence(timeout: 20))
        // On a folded Duo it stands beside the "+", away from the bar's column (`DuoColumnUITests`).
        try XCTSkipIf(app.frame.width > 450)
        for tab in ["inbox", "today", "upcoming", "browse", "flipboard"] {
            XCTAssertEqual(app.buttons.matching(identifier: "tab-\(tab)").count, 1, "one button for \(tab), for VoiceOver too")
        }
        for tab in ["inbox", "today", "upcoming", "browse"] {
            press(tab)
            assertItsPlace(tab)
            XCTAssertFalse(flipboard.isSelected, tab)
            shot("243 \(tab)")
        }
        let work = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Work'")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 5))
        work.tap()
        XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5))
        assertItsPlace("a Group")
        shot("243 a Group")

        // From a pushed screen straight to the Flipboard, and by the bar away from it.
        press("flipboard")
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars.buttons["BackButton"].exists, "a page, not a pushed screen")
        assertItsPlace("the Flipboard")
        for tab in ["inbox", "today", "upcoming", "browse"] { XCTAssertFalse(app.buttons["tab-\(tab)"].isSelected, "the bar shows no page") }
        shot("243 flipboard")
        press("browse")
        XCTAssertFalse(flipboard.isSelected)
        XCTAssertTrue(app.textFields["browseSearch"].waitForExistence(timeout: 5), "Browse at its first screen")

        // Browse's row is the same page.
        app.buttons["browse-flipboard"].firstMatch.tap()
        XCTAssertTrue(flipboard.wait(for: \.isSelected, toEqual: true, timeout: 5), "by its row in Browse")
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5))
    }

    /// Pressed on its own page it goes to the top, as the bar's button did.
    func testPressedAgainTheFlipboardGoesToItsTop() throws {
        app.launchArguments += ["-seedFlipboardStates"]
        app.launch()
        press("flipboard")
        let heading = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ungrouped'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        let top = heading.frame.minY
        app.swipeUp(velocity: .fast)
        pause()
        XCTAssertNotEqual(heading.exists ? heading.frame.minY : -999, top, accuracy: 40, "farther down")
        flipboard.tap()
        pause(1.5)
        XCTAssertEqual(heading.frame.minY, top, accuracy: 1, "at its top")
        XCTAssertTrue(flipboard.isSelected)
    }

    /// The undo toast says its words above the line of the two buttons: neither is ever under it, and both take a tap meanwhile.
    func testAToastLeavesBothButtonsAlone() throws {
        app.launch()
        press("today")
        app.buttons["Complete task"].firstMatch.tap()
        let toast = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Completed'")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "the toast")
        shot("243 toast")
        for (name, button) in [("the Flipboard's button", flipboard), ("the +", plus)] {
            XCTAssertFalse(toast.frame.intersects(button.frame), "\(toast.frame) lies over \(name) \(button.frame)")
        }
        XCTAssertGreaterThanOrEqual(toast.frame.minX, 0)
        XCTAssertLessThanOrEqual(toast.frame.maxX, app.frame.width)
        press("flipboard")
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5), "the press went through")
    }

    /// Away while a card is open, and back with the "+".
    func testItGoesAndComesWithThePlus() throws {
        app.launch()
        press("inbox")
        plus.tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertFalse(flipboard.exists && flipboard.isHittable, "out of reach under the card")
        // The card's own ×: the dimmed page behind it is a "Close" too, and on an iPhone SE its middle lies under the card.
        app.buttons.matching(NSPredicate(format: "identifier == 'xmark' AND label == 'Close'")).firstMatch.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(flipboard.wait(for: \.isHittable, toEqual: true, timeout: 5))
        press("flipboard")
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5), "and its first press is heard")
    }

    // MARK: Helpers

    private func press(_ tab: String) {
        let button = app.buttons["tab-\(tab)"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), tab)
        button.tap()
        XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 5), "\(tab) is lit")
        pause()
    }

    private func pause(_ seconds: TimeInterval = 0.8) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
