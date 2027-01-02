import XCTest

/// The Flipboard's two ways in on the iPhone (round 46; George: "do both Behind Today via force touch as well as Top Left above Today so we
/// don't hide it from users who don't know about the force touch option"): the round button at the top left of Inbox, Today and Upcoming, and
/// Today's button in the bar, held.
final class FlipboardButtonUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-249-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-muteSounds", "YES", "-seedDemoData", "YES", "-forgetPlaces"]
    }

    private var corner: XCUIElement { app.buttons["tab-flipboard"].firstMatch }
    private var today: XCUIElement { app.buttons["tab-today"].firstMatch }

    // MARK: At the top left

    /// Level with Filter and Settings, as tall as their pill, round, as far from its edge as the pill from the other; it stays while the list
    /// scrolls. Browse has the person's name there, a pushed list Back.
    func testItStandsAcrossFromFilterAndSettings() throws {
        app.launch()
        XCTAssertTrue(corner.waitForExistence(timeout: 20))
        // A folded Duo has its bars in a column (`DuoColumnUITests`).
        try XCTSkipIf(app.frame.width > 450)
        for tab in ["inbox", "today", "upcoming", "browse", "flipboard"] {
            XCTAssertEqual(app.buttons.matching(identifier: "tab-\(tab)").count, 1, "one button for \(tab), for VoiceOver too")
        }
        for tab in ["inbox", "today", "upcoming"] {
            press(tab)
            let button = corner.frame, options = app.buttons["viewOptions"].firstMatch.frame, gear = app.buttons["settingsButton"].firstMatch.frame
            XCTAssertEqual(button.midY, gear.midY, accuracy: 0.5, "\(tab): level with Settings")
            XCTAssertEqual(button.height, gear.height, accuracy: 0.5, "\(tab): as tall as the pill")
            XCTAssertEqual(button.width, button.height, accuracy: 1, "\(tab): round")
            XCTAssertEqual(button.midY, options.midY, accuracy: 0.5)
            XCTAssertEqual(button.minX, app.frame.width - gear.maxX, accuracy: 0.5, "\(tab): as far in as the pill is")
            XCTAssertTrue(corner.isHittable, tab)
            XCTAssertEqual(corner.label, "Flipboard", tab)
            shot("249 \(tab)")
            app.swipeUp(velocity: .slow)
            pause()
            XCTAssertEqual(corner.frame, button, "\(tab): it stays while the list scrolls")
            shot("249 \(tab) scrolled")
        }
        press("browse")
        XCTAssertFalse(corner.exists, "Browse: who this is stands there")
        XCTAssertTrue(app.buttons["browse-flipboard"].firstMatch.exists, "and the Flipboard has its row")
        shot("249 browse")
        app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Work'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5))
        XCTAssertFalse(corner.exists, "a Group: Back stands there")
        shot("249 a Group")
    }

    /// The same spot leads there and back, to the page one came from.
    func testThereAndBackWithTheFingerInOnePlace() throws {
        app.launch()
        XCTAssertTrue(corner.waitForExistence(timeout: 20))
        for (tab, title) in [("upcoming", "Upcoming"), ("inbox", "Inbox"), ("today", "Today")] {
            press(tab)
            let spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: corner.frame.midX, dy: corner.frame.midY)), place = corner.frame
            spot.tap()
            XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5), "there from \(title)")
            pause()
            XCTAssertEqual(corner.frame, place, "at the same spot")
            XCTAssertEqual(corner.label, "Back", "what a press does now")
            assertTheBarShowsTheFlipboard("from \(title)")
            shot("249 flipboard from \(title)")
            spot.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "and back to \(title)")
            XCTAssertTrue(app.buttons["tab-\(tab)"].firstMatch.wait(for: \.isSelected, toEqual: true, timeout: 5))
            pause()
            XCTAssertEqual(corner.label, "Flipboard")
            XCTAssertEqual(today.label, "Today")
        }
    }

    // MARK: Behind Today

    /// From any page, a pushed list too. The Flipboard is there while the finger is still down; lifting it presses nothing. A press on the
    /// button then is Today again.
    func testHoldingTodayOpensTheFlipboard() throws {
        app.launch()
        XCTAssertTrue(today.waitForExistence(timeout: 20))
        for tab in ["today", "inbox", "upcoming", "browse"] {
            press(tab)
            if tab == "browse" {
                app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Work'")).firstMatch.tap()
                XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5))
            }
            today.press(forDuration: 1.2)
            XCTAssertTrue(app.navigationBars["Flipboard"].exists, "held on \(tab)")
            pause()
            XCTAssertTrue(app.navigationBars["Flipboard"].exists, "and the finger's lift was no press")
            assertTheBarShowsTheFlipboard("held on \(tab)")
            shot("249 held on \(tab)")
            if tab == "browse" {
                // Back with what was open there.
                corner.tap()
                XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5), "the list one came from")
                XCTAssertTrue(app.buttons["BackButton"].firstMatch.exists)
                today.press(forDuration: 1.2)
                XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5))
            }
            today.tap()
            XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5), "a press turns it back")
            XCTAssertEqual(today.label, "Today")
            XCTAssertTrue(today.isSelected)
        }
    }

    /// A press is a press at once, a slow one too, and on Today it still goes up and back as it did.
    func testAPlainPressOnTodayIsWhatItWas() throws {
        app.launch()
        XCTAssertTrue(today.waitForExistence(timeout: 20))
        for duration in [0.0, 0.1, 0.25] {
            press("inbox")
            today.press(forDuration: duration)
            XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5), "\(duration) s")
            pause()
            XCTAssertFalse(app.navigationBars["Flipboard"].exists, "\(duration) s")
        }
        // Held and then slid off it: nothing but the Flipboard, and the next press is its own.
        today.press(forDuration: 0.9, thenDragTo: app.navigationBars["Today"])
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5))
        today.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        // Slid off in time: nothing at all.
        today.press(forDuration: 0.05, thenDragTo: app.navigationBars["Today"])
        pause()
        XCTAssertTrue(app.navigationBars["Today"].exists)
    }

    /// Whoever opens the Flipboard, the bar shows it; another page turns Today's button back, unlit.
    func testTheBarShowsTheFlipboardHoweverItWasOpened() throws {
        app.launch()
        press("browse")
        app.buttons["browse-flipboard"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5), "by its row in Browse")
        pause()
        assertTheBarShowsTheFlipboard("by its row")
        corner.tap()
        XCTAssertTrue(app.textFields["browseSearch"].waitForExistence(timeout: 5), "back to Browse")
        app.buttons["browse-flipboard"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5))
        press("upcoming")
        XCTAssertEqual(today.label, "Today")
        XCTAssertFalse(today.isSelected, "unlit")
        shot("249 on to Upcoming")
    }

    /// The start screen still can be the Flipboard: then it lies behind Today, where its button leads.
    func testTheFlipboardAsStartScreen() throws {
        app.launchArguments += ["-pref.startTab", "flipboard"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 20))
        assertTheBarShowsTheFlipboard("from the start")
        corner.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
    }

    /// At the accessibility text sizes a finger that stays is the system's: it shows large what is under it.
    func testAtTheLargestTextAHoldShowsTheButtonLarge() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        press("inbox")
        shot("249 inbox, large text")
        today.press(forDuration: 1.5)
        pause()
        XCTAssertFalse(app.navigationBars["Flipboard"].exists)
        corner.tap()
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5), "the other way is open")
        pause()
        shot("249 flipboard, large text")
    }

    // MARK: The toasts

    /// Where they stood in 1.0.3: on the line of the "+", before it.
    func testAToastStandsBesideThePlus() throws {
        app.launch()
        press("today")
        app.buttons["Complete task"].firstMatch.tap()
        let toast = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Completed'")).firstMatch, plus = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "the toast")
        pause(0.4)
        shot("249 toast")
        XCTAssertEqual(toast.frame.midY, plus.frame.midY, accuracy: 1)
        XCTAssertLessThan(toast.frame.maxX, plus.frame.minX)
    }

    // MARK: Helpers

    /// Today's button, turned over: the Flipboard's name, lit, and nothing else in the bar is.
    private func assertTheBarShowsTheFlipboard(_ what: String, line: UInt = #line) {
        XCTAssertEqual(today.label, "Flipboard", what, line: line)
        XCTAssertTrue(today.isSelected, what, line: line)
        for tab in ["inbox", "upcoming", "browse"] { XCTAssertFalse(app.buttons["tab-\(tab)"].firstMatch.isSelected, "\(what): \(tab)", line: line) }
    }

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
