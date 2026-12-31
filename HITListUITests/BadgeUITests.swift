import XCTest

/// Round 45: the number of today's tasks on HITList's icon, as iOS shows it. A Debug build on a simulator plans the notifications of a
/// store of its own (`-ownReminders YES`), and is asked on its first launch (`-askBadge YES`). The first test must find a phone that
/// has never been asked: they run in this order, on one that has never seen HITList.
final class BadgeUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPad's Home Screen is another walk")
        continueAfterFailure = false
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "badge-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-ownReminders", "YES", "-askBadge", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    /// The card says it first; "Not now" brings no question of iOS's, and Settings still offers it.
    func test1NotNowAsksNothingAndSettingsStillOffersIt() throws {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 20))
        app.buttons["tab-today"].tap()
        XCTAssertFalse(card.waitForExistence(timeout: 8), "nothing is due today: there is no number to show")
        add("Water the plants today")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "HITList's own words, once there is a number")
        keep("1 The card")
        try XCTSkipIf(springboard.alerts.firstMatch.exists, "iOS had been asked here before")
        // The tabs and the "+" are in use under it.
        app.buttons["tab-inbox"].tap()
        XCTAssertTrue(card.exists)
        app.buttons["notice-later"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 3), "Not now is no question")
        openGeneral()
        XCTAssertEqual(app.descendants(matching: .any)["settings-badge"].firstMatch.value as? String, "1", "on, as it was")
        XCTAssertTrue(app.descendants(matching: .any)["settings-badge-standing"].firstMatch.waitForExistence(timeout: 5))
        keep("2 Settings, never asked")
        app.terminate()
        app.launch()
        XCTAssertFalse(card.waitForExistence(timeout: 12), "once")
    }

    /// Allowed: the number is there at once, follows what is done, changes by itself with HITList closed (a Switchboard resets: an hour
    /// on the wall as midnight is, and the same request), with nothing else on the screen, and goes with the switch in Settings.
    func test2TheNumberWithAndWithoutHITList() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 20))
        app.buttons["tab-today"].tap()
        add("Water the plants today")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        app.buttons["notice-action"].tap()
        let question = springboard.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 10), "iOS's own question, after the button")
        keep("3 iOS's question")
        question.buttons["Allow"].tap()
        pause(3)
        // A simulator on which HITList was allowed, deleted and put back draws only the second number it is given.
        add("Call Sam today")
        goHome()
        XCTAssertTrue(waitForNumber(2), "two tasks are due today: \(number)")
        keep("4 Two tasks due today")

        // A Switchboard that resets at the next whole minute but one: its switch, done until then, is a task again.
        app.terminate()
        app.launchArguments += ["-seedBoardReset", "60"]
        app.launch()
        let soon = Date().addingTimeInterval(59)
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 20))
        pause(5) // the pass that plans it
        goHome()
        XCTAssertTrue(waitForNumber(2), "not yet: \(number)")
        app.terminate() // closed: only what iOS was handed can change it now
        XCTAssertTrue(waitForNumber(3, within: 150), "the board has reset: \(number)")
        XCTAssertLessThan(Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60), 20, "on the minute")
        XCTAssertGreaterThan(Date(), soon.addingTimeInterval(-10), "and not before")
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "identifier CONTAINS 'NotificationShortLook'")).firstMatch
        XCTAssertFalse(banner.exists, "a number and nothing else")
        keep("5 The board reset with HITList closed")

        app.launch()
        app.buttons["tab-today"].tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Water the plants'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.buttons["Complete task"].firstMatch.tap()
        goHome()
        XCTAssertTrue(waitForNumber(2), "one is done: \(number)")

        app.activate()
        openGeneral()
        app.descendants(matching: .any)["settings-badge"].firstMatch.tap()
        pause(3)
        goHome()
        XCTAssertTrue(waitForNumber(0), "gone with the switch: \(number)")
        keep("6 Switched off")
    }

    // MARK: Helpers

    private var card: XCUIElement { app.descendants(matching: .any)["notice-card"].firstMatch }

    /// What VoiceOver says of the icon's number ("1 new item"); empty for none.
    private var number: String { springboard.icons["HITList"].firstMatch.value as? String ?? "" }

    private func waitForNumber(_ count: Int, within seconds: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            let shown = Int(number.prefix { $0.isNumber }) ?? 0
            if shown == count { return true }
            pause(0.5)
        } while Date() < deadline
        return false
    }

    private func add(_ text: String) {
        app.buttons["quickAddButton"].firstMatch.tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.typeText(text + " ")
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
    }

    private func openGeneral() {
        app.buttons["settingsButton"].firstMatch.tap()
        let general = app.descendants(matching: .any)["settings-page-general"].firstMatch
        XCTAssertTrue(general.waitForExistence(timeout: 5))
        general.tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings-badge"].firstMatch.waitForExistence(timeout: 5))
        pause(0.6)
    }

    /// The Home Screen page HITList's icon is on.
    private func goHome() {
        XCUIDevice.shared.press(.home)
        pause(1)
        let icon = springboard.icons["HITList"].firstMatch
        for _ in 0..<4 where !(icon.exists && icon.isHittable) {
            springboard.swipeLeft()
            pause(0.8)
        }
        XCTAssertTrue(icon.exists, "the icon")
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
