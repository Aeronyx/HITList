import XCTest

/// A friend's first run (brief 56), recorded: a fresh store with the first-run tips on, exactly as a friend
/// installing from TestFlight gets it (only iCloud is off). Launch, add "Call mom tomorrow 5pm p1",
/// complete a task and see the Undo toast, open Browse, Settings and Account, with a screenshot at each
/// step for George (`xcrun xcresulttool export attachments …`).
///
/// It also proves a tip never takes a tap: the very first tap goes to the "+" and opens the card, Add adds
/// with the quick-add tip showing, and Browse's tip, over its button in the bar, waits until the person comes back to the app.
final class FirstRunUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "firstrun-\(UUID().uuidString.prefix(8))"
        // Tips on (no -hideTips): this is the run a friend gets.
        app.launchArguments += ["-disableCloudKit", "YES"]
    }

    func testAFriendsFirstRun() throws {
        app.launch()
        let today = app.buttons["tab-today"]
        XCTAssertTrue(today.waitForExistence(timeout: 15), "the tabs")
        // Give TipKit a moment: a tip that was going to show on the first screen would be up by now.
        XCTAssertFalse(tip.waitForExistence(timeout: 2), "no tip on the very first screen")
        snapshot("01 First screen")

        // The first tap of all: the "+" opens the card with the keyboard in its title.
        app.buttons["quickAddButton"].firstMatch.tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the first tap opened the card")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "with the keyboard in the title")
        XCTAssertTrue(tip.waitForExistence(timeout: 3), "the quick-add tip, inside the card")
        snapshot("02 Card open")

        app.typeText("Call mom tomorrow 5pm p1 ")
        XCTAssertTrue(title.value.map { "\($0)".contains("Call mom tomorrow 5pm p1") } ?? false,
                      "every keystroke reached the title")
        snapshot("03 Card typed")

        let save = app.buttons["quickAddSave"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "the card closes after Add")
        XCTAssertFalse(tip.waitForExistence(timeout: 2), "no tip pops up as the first task lands")
        snapshot("04 Added")

        // A task for today to complete: the first one is tomorrow's.
        // One tap is enough (the swallowed first tap after an Add was fixed in 0.7.1; see
        // `HITListUITests.testPlusOpensTheNextCardRightAfterAnAdd`).
        let plus = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(plus.wait(for: \.isHittable, toEqual: true, timeout: 3), "the + is back")
        plus.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the card again")
        app.typeText("Water the plants today ")
        save.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "the card closes after Add")

        today.tap()
        XCTAssertTrue(today.wait(for: \.isSelected, toEqual: true, timeout: 5), "Today selected")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Water the plants")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "today's task on Today")
        snapshot("05 Today")

        app.buttons["Complete task"].firstMatch.tap()
        let undo = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Undo")).firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "the Undo toast")
        snapshot("06 Completed, Undo toast")

        let upcoming = app.buttons["tab-upcoming"]
        upcoming.tap()
        XCTAssertTrue(upcoming.wait(for: \.isSelected, toEqual: true, timeout: 5), "Upcoming selected")
        let call = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Call mom")).firstMatch
        XCTAssertTrue(call.waitForExistence(timeout: 5), "tomorrow's call on Upcoming")
        snapshot("07 Upcoming")

        // Away and back: now the person has settled in, and Browse's tip says what Browse is for.
        XCTAssertFalse(tip.exists, "still no tip in the first session")
        XCUIDevice.shared.press(.home)
        app.activate()
        let browse = app.buttons["tab-browse"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10), "Browse in the bar")
        XCTAssertTrue(tip.waitForExistence(timeout: 5), "Browse's tip, back in the app after the first task")
        snapshot("08 Back in the app, Browse tip")
        dismissTipIfShown()
        XCTAssertFalse(app.staticTexts["Find anything"].exists, "its × closed it")
        XCTAssertTrue(app.staticTexts["Your Flipboard"].waitForExistence(timeout: 5), "and the Flipboard's is next, which takes no press")
        browse.tap()
        XCTAssertTrue(app.textFields["browseSearch"].waitForExistence(timeout: 5), "Browse opened")
        snapshot("09 Browse")

        app.buttons["settingsButton"].firstMatch.tap()
        // Brief 86: Settings opens on one short screen, the profile first; Account and About are pages in it.
        let profile = app.descendants(matching: .any)["settings-profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 5), "Settings opened, the profile first")
        snapshot("10 Settings")

        profile.tap()
        let name = app.descendants(matching: .any)["settings-account-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "Account")
        snapshot("11 Settings, Account")
        app.buttons["sheetBack"].firstMatch.tap()

        let about = app.descendants(matching: .any)["settings-page-about"].firstMatch
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        // Account is still sliding away: on George's iPhone (round 35) the tap landed while the list moved and
        // opened nothing; a simulator had always been still by then.
        about.waitUntilStill()
        about.tap()
        let version = app.descendants(matching: .any)["settings-version"].firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 5) && version.isHittable, "About, with the version")
        snapshot("12 Settings, About")
    }

    /// The second launch of someone new, on Today: Browse's tip alone, the Flipboard's once that one is gone, and then the Calendar's (until
    /// 1.0.0 two came at once, one lying on the other). Closed with their ×, or left up when the app was closed.
    func testASecondLaunchShowsOneTipAtATime() {
        for closed in [true, false] {
            app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "firstrun-\(UUID().uuidString.prefix(8))"
            app.launch()
            XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 15), "the tabs")
            XCTAssertFalse(tip.waitForExistence(timeout: 2), "no tip on the very first screen")
            app.terminate()

            app.launch()
            XCTAssertTrue(app.staticTexts["Find anything"].waitForExistence(timeout: 8), "Browse's tip")
            XCTAssertFalse(app.staticTexts["See your calendar here"].waitForExistence(timeout: 2), "and no other under it")
            XCTAssertEqual(app.buttons.matching(identifier: "Dismiss tip").count, 1)
            snapshot("Second launch, one tip, \(closed ? "to be closed" : "left up")")
            XCTAssertTrue(tipPoints(at: app.buttons["tab-browse"].firstMatch), "it points at Browse")
            XCTAssertFalse(tipPoints(at: app.buttons["tab-inbox"].firstMatch), "and at nothing else")
            func closeIt() {
                guard !closed else { return app.buttons["Dismiss tip"].firstMatch.tap() }
                app.terminate()
                app.launch() // on Today again: a tap would close what is to be seen
            }
            closeIt()
            XCTAssertTrue(app.staticTexts["Your Flipboard"].waitForExistence(timeout: 8), "then the Flipboard's")
            XCTAssertFalse(app.staticTexts["See your calendar here"].waitForExistence(timeout: 2), "and no other under it")
            XCTAssertEqual(app.buttons.matching(identifier: "Dismiss tip").count, 1)
            snapshot("Then the Flipboard's, \(closed ? "after ×" : "on the next launch")")
            XCTAssertTrue(tipPoints(at: app.buttons["tab-today"].firstMatch), "it points at Today")
            closeIt()
            XCTAssertTrue(app.staticTexts["See your calendar here"].waitForExistence(timeout: 8), "then the Calendar's")
            XCTAssertFalse(app.staticTexts["Find anything"].exists || app.staticTexts["Your Flipboard"].exists)
            XCTAssertEqual(app.buttons.matching(identifier: "Dismiss tip").count, 1)
            snapshot("Then the Calendar's, \(closed ? "after ×" : "on the next launch")")
            app.terminate()
        }
    }

    /// The Flipboard's tip says to hold Today. The finger that does gets the Flipboard at once, no tip closed by it first; then it has been told.
    func testWhatTheFlipboardsTipSaysWorksWhileItIsUp() {
        app.launch()
        let today = app.buttons["tab-today"].firstMatch, told = app.staticTexts["Your Flipboard"]
        XCTAssertTrue(today.waitForExistence(timeout: 15))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Find anything"].waitForExistence(timeout: 8))
        app.buttons["Dismiss tip"].firstMatch.tap()
        XCTAssertTrue(told.waitForExistence(timeout: 8))
        today.press(forDuration: 1)
        XCTAssertTrue(app.navigationBars["Flipboard"].waitForExistence(timeout: 5))
        XCTAssertTrue(told.waitForNonExistence(timeout: 3))
        today.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["See your calendar here"].waitForExistence(timeout: 8), "the next one's turn")
        XCTAssertFalse(told.exists)
    }

    // MARK: Helpers

    /// Whether a tip's arrow ends over `control` in the bar at the bottom: just under the tip's edge the screen has its color
    /// there and not half a control's width to the left.
    private func tipPoints(at control: XCUIElement) -> Bool {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return false }
        let scale = CGFloat(image.width) / app.frame.width
        func brightness(_ x: CGFloat, _ y: CGFloat) -> Int {
            guard let pixel = image.cropping(to: CGRect(x: x * scale, y: y * scale, width: 1, height: 1)) else { return 0 }
            var rgba = [UInt8](repeating: 0, count: 4)
            CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(rgba[0]) + Int(rgba[1]) + Int(rgba[2])
        }
        // The arrow is the last 13 pt over the bar, which begins where its buttons do.
        let x = control.frame.midX, y = control.frame.minY - 7
        return brightness(x, y) > brightness(x - control.frame.width / 2, y) + 20
    }

    /// Any first-run tip on screen: its × ("Dismiss tip") or its title. (A popover tip's own identifier does
    /// not reach the accessibility tree; its contents do.)
    private var tip: XCUIElement {
        let titles = ["Type it naturally", "Keep words as text", "Find anything", "Flip it when done", "Add to a day",
                      "Swipe to sort", "Switches stay here", "See your calendar here", "Your Flipboard"]
        return app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Dismiss tip' OR label IN %@", titles)).firstMatch
    }

    /// Closes a tip with its own × (never by a tap elsewhere, which a popover tip swallows).
    private func dismissTipIfShown() {
        guard tip.exists else { return }
        let close = app.buttons["Dismiss tip"].firstMatch
        if close.exists { close.tap() }
        _ = tip.waitForNonExistence(timeout: 3)
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
