import XCTest

/// Brief 236: a task on the Lock Screen and in the Dynamic Island as iOS itself draws them, from the row's menu to its check on
/// the card. For an iPhone with an island. The pictures are kept in the .xcresult.
///
/// `testOnDemand…` take minutes or need a build of their own, and run only when asked (`TEST_RUNNER_HITLIST_LOCKSCREEN=1`). They
/// judge little: their pictures are what they are for.
final class LiveTaskUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private static let title = "Post the parcel"

    override func setUpWithError() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPad has no island, and its Lock Screen is another walk")
        continueAfterFailure = false
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-seedDemoData", "YES"]
    }

    override func tearDown() {
        // Nothing of a test's stays on the simulator's Lock Screen: a store without its task takes it away.
        app.terminate()
        super.tearDown()
    }

    // MARK: Helpers

    private func launch(suffix: String = "livetask-\(UUID().uuidString.prefix(8))") {
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = suffix
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 20))
        app.buttons["tab-inbox"].tap()
    }

    /// Tasks in no Group stand in the Inbox, whatever their date.
    private func add(_ text: String) {
        app.buttons["quickAddButton"].firstMatch.tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(text + " ")
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
    }

    private var row: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", Self.title)).firstMatch
    }

    private func openMenu() {
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.waitUntilStill()
        row.press(forDuration: 1)
    }

    private func showOnLockScreen(picture: String? = nil) {
        openMenu()
        let item = app.buttons["Show on Lock Screen"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the row's menu offers it")
        if let picture { pause(0.6); shot(picture) }
        item.tap()
        let toast = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'On Lock Screen'")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "and says that it is there")
    }

    private func goHome() {
        XCUIDevice.shared.press(.home)
        pause(2)
    }

    /// The simulator's own lock button, which XCUITest has no word for.
    private func lock() {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        pause(2)
        XCUIDevice.shared.press(.home) // wakes it, on its Lock Screen
        pause(2)
    }

    /// iOS asks under an app's first card whether it may have them, and under a later one whether it may go on. Until it is
    /// answered the card shows all the same.
    private func allow() {
        let button = springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Always Allow'}")).firstMatch
        if button.waitForExistence(timeout: 2) { button.tap(); pause(1.5) }
    }

    private var check: XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Complete \(Self.title)")).firstMatch
    }

    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: The walk

    func testFromTheMenuToTheLockScreenAndDoneThere() throws {
        launch()
        add("\(Self.title) in 2 hours p1")
        showOnLockScreen(picture: "1 the row's menu")
        shot("2 the toast")

        openMenu()
        XCTAssertTrue(app.buttons["Remove from Lock Screen"].firstMatch.waitForExistence(timeout: 5), "the menu knows it is there")
        pause(0.6)
        shot("3 the menu while it is there")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.72)).tap() // beside the menu: it goes
        XCTAssertTrue(app.buttons["Remove from Lock Screen"].firstMatch.waitForNonExistence(timeout: 5))

        goHome()
        shot("4 the island")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.03)).press(forDuration: 1.2)
        pause(1)
        shot("5 the island held open")
        XCTAssertTrue(check.exists, "with its check")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        pause(1)

        lock()
        shot("6 the Lock Screen, asked once")
        allow()
        XCTAssertTrue(check.waitForExistence(timeout: 5), "the card and its check on the Lock Screen")
        shot("7 the Lock Screen")
        check.tap()
        for step in 1...8 {
            pause(0.4)
            shot("8 checked \(step)")
        }
        XCTAssertTrue(check.waitForNonExistence(timeout: 10), "no check left to press")
        pause(6)
        shot("9 gone")

        app.activate()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 10))
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "and the task is done in HITList")
    }

    /// The editor's … has it too, and the toast stands over the editor's sheet, where one of the shell's would be hidden.
    func testFromTheEditorsMenu() throws {
        launch()
        add("\(Self.title) in 2 hours p1")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.waitUntilStill()
        row.tap()
        let more = app.descendants(matching: .any)["popoutMore"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        pause(1)
        more.tap()
        let item = app.buttons["Show on Lock Screen"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        pause(0.6)
        shot("1 the editor's menu")
        item.tap()
        let toast = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'On Lock Screen'")).firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        XCTAssertTrue(toast.isHittable)
        shot("2 the toast over the editor")
        toast.tap()
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.buttons["Show on Lock Screen"].firstMatch.waitForExistence(timeout: 5), "Undo took it off again")
    }

    /// With HITList asleep the card turns red at its time.
    func testOnDemandItTurnsRedAtItsTime() throws {
        try onDemand()
        launch()
        add("\(Self.title) in 2 minutes")
        showOnLockScreen()
        goHome()
        shot("1 before its time")
        for step in 1...7 {
            pause(20)
            shot("2 after \(step * 20) s")
        }
        lock()
        allow()
        shot("3 the card, late")
    }

    /// The check on the card with HITList not running: iOS launches it for the tap. The build's extension has to name the store
    /// (`hit build ui HITLIST_WIDGET_SUFFIX=livetask`), since an app that iOS launches is given no arguments.
    func testOnDemandDoneWithHITListNotRunning() throws {
        try onDemand()
        launch(suffix: "livetask")
        add("\(Self.title) in 2 hours p2")
        showOnLockScreen()
        app.terminate()
        goHome()
        lock()
        allow()
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()
        for step in 1...8 {
            pause(0.5)
            shot("checked \(step)")
        }
        XCTAssertTrue(check.waitForNonExistence(timeout: 20))
        pause(5)
        shot("gone")
        launch(suffix: "livetask")
        XCTAssertTrue(app.buttons["quickAddButton"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(row.waitForExistence(timeout: 3), "done in HITList")
    }

    /// Settings → Reminders → "Show on the Lock Screen first": an hour before its time, with HITList not in front.
    func testOnDemandItAppearsByItself() throws {
        try onDemand()
        app.launchArguments += ["-notifications.enabled", "YES", "-pref.reminders.lockScreenFirst", "<true/>"]
        launch()
        add("\(Self.title) in 62 minutes !15mb")
        let question = springboard.buttons["Allow"].firstMatch
        if question.waitForExistence(timeout: 5) { question.tap() }
        pause(3)
        goHome()
        shot("0 nothing yet")
        for step in 1...9 {
            pause(19)
            shot("after \(step * 20) s")
        }
        lock()
        shot("on the Lock Screen")
        XCTAssertTrue(check.exists, "it is there")
    }

    /// One after the other until iOS takes no more, which HITList says in its toast.
    func testOnDemandUntilTheLockScreenIsFull() throws {
        try onDemand()
        launch()
        let titles = ["Pay rent", "Finish the quarterly report", "Reply to Sam about the lease", "Call the dentist", "Gym", "Buy groceries",
                      "Book flights for the trip", "Read the article Alex sent"]
        let full = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lock Screen is full'")).firstMatch
        var taken = 0
        for title in titles {
            let row = app.staticTexts[title].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), title)
            row.press(forDuration: 1)
            let item = app.buttons["Show on Lock Screen"].firstMatch
            guard item.waitForExistence(timeout: 3) else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.72)).tap()
                continue
            }
            item.tap()
            pause(1)
            if full.exists { break }
            taken += 1
        }
        shot("full after \(taken)")
        XCTAssertTrue(full.exists, "iOS took \(taken) and said nothing")
        goHome()
        lock()
        shot("the Lock Screen with \(taken)")
    }

    private func onDemand() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_LOCKSCREEN"] == "1",
                          "minutes long, or a build of its own: TEST_RUNNER_HITLIST_LOCKSCREEN=1")
    }
}
