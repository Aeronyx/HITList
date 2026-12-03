import XCTest

/// Briefs 83 and 209 on iPhone: the location question, once, a moment after the first task (never on an empty first
/// screen). A Debug build asks only with `-askLocationAtLaunch YES`, which these tests pass; the permission is reset
/// first, so the system's question shows on this simulator. Allowed: the weather starts and Extras shows Apple's
/// attribution. Refused: Extras says why, with the way to the system's settings. The second launch asks nothing.
/// `-askLocationAtLaunch dryrun` shows the moment with an alert of the app's own instead (no system dialog). Each test
/// has a store (and so an "asked" flag) of its own, sync off, no tips. Screenshots land in the .xcresult, and in
/// `HITLIST_SHOTS_DIR` when it is set (`TEST_RUNNER_HITLIST_SHOTS_DIR` in xcodebuild's environment).
final class LocationQuestionUITests: XCTestCase {
    private var app: XCUIApplication!
    private let store = "uitest-locq-\(UUID().uuidString.prefix(8))"

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = store
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-askLocationAtLaunch", "YES"]
    }

    func testTheFirstLaunchAsksNothingAndTheFirstTaskDoes() {
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15), "the first screen")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 10),
                       "an empty first launch asks nothing (brief 209)")
        keep(app.screenshot(), "0 The first launch, nothing asked")
        addTask("Water the plants")
        let alert = question()
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@",
                                                             "keep your companion on local time and dressed for the weather")).firstMatch.exists,
                      "the purpose string")
        keep(XCUIScreen.main.screenshot(), "1 The question, after the first task")
        alert.buttons.matching(NSPredicate(format: "label CONTAINS %@", "While Using")).firstMatch.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(8)) // one fix, one WeatherKit request, one geocode
        keep(app.screenshot(), "2 Allowed, the first screen with the companion")
        openExtras()
        XCTAssertEqual(weatherToggle.value as? String, "1")
        XCTAssertTrue(attribution.waitForExistence(timeout: 10), "allowed: on, with Apple's attribution")
        XCTAssertFalse(openSystemSettingsRow.exists)
        RunLoop.current.run(until: Date().addingTimeInterval(3)) // the mark loads from Apple
        keep(app.screenshot(), "3 Extras, Weather allowed")
    }

    func testRefusingLeavesTheScreenAndExtrasSaysWhy() {
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        addTask("Water the plants")
        let alert = question()
        alert.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Don")).firstMatch.tap()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 5), "nothing else changes on screen")
        keep(app.screenshot(), "4 Refused, the first screen")
        openExtras()
        XCTAssertEqual(weatherToggle.value as? String, "0", "refused: Weather is off")
        XCTAssertTrue(openSystemSettingsRow.waitForExistence(timeout: 5), "the way to the system's settings")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "isn't allowed to use your location")).firstMatch.exists)
        XCTAssertFalse(attribution.exists)
        keep(app.screenshot(), "5 Extras, Weather refused")
    }

    func testTheSecondLaunchAsksNothing() {
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        addTask("Water the plants")
        question().buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Don")).firstMatch.tap()
        app.terminate()
        // Asked and answered: even with the permission back to "not determined" (as Allow Once leaves it), the next
        // launch of the same store (which now holds a task) never asks by itself.
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 16), "the second launch asks nothing")
        keep(app.screenshot(), "6 The second launch, no question")
    }

    func testADebugLaunchWithoutTheArgumentNeverAsks() {
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips"]
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        addTask("Water the plants")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 8), "a Debug build never asks by itself")
    }

    // MARK: The moment, without the system's question (dry run)

    /// The first task added here: the moment comes a few seconds after the card closes, never before the task.
    func testADryRunShowsTheMomentAfterTheFirstTask() {
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-askLocationAtLaunch", "dryrun"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        XCTAssertFalse(dryRunAlert.waitForExistence(timeout: 12), "nothing on an empty first screen")
        addTask("Water the plants")
        let closed = Date()
        XCTAssertTrue(dryRunAlert.waitForExistence(timeout: 10), "the moment, after the first task")
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(closed), 2.5, "a moment after the card closed, not at once")
        XCTAssertFalse(springboard.alerts.firstMatch.exists, "never the system's question")
        keep(app.screenshot(), "7 Dry run, the moment after the first task")
        dryRunAlert.buttons["OK"].tap()
    }

    /// A store that already holds tasks (an update, a second device): the moment comes once the lists have been up
    /// a while, never in the first seconds.
    func testADryRunOnAStoreWithTasksWaitsForAMoment() {
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-askLocationAtLaunch", "dryrun", "-seedSampleData"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        XCTAssertFalse(dryRunAlert.waitForExistence(timeout: 6), "never in the first seconds")
        XCTAssertTrue(dryRunAlert.waitForExistence(timeout: 15), "once the lists have been up a moment")
        keep(app.screenshot(), "8 Dry run, a store that holds tasks")
        dryRunAlert.buttons["OK"].tap()
    }

    // MARK: Reviewer of brief 209 (uncommitted): what "covering the screen" misses

    /// A task's own card (the editor), opened with no keyboard, covers the screen as much as quick add does: the moment
    /// must wait for it to close.
    func testReview209ADryRunNeverComesOverAnOpenTask() {
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-askLocationAtLaunch", "dryrun", "-seedSampleData"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        app.buttons["tab-inbox"].tap()
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@", "Sample task (safe to delete)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editorTitle"].waitForExistence(timeout: 5), "the editor")
        let keyboardUp = app.keyboards.firstMatch.exists
        keep(app.screenshot(), "R1 an open task, keyboard \(keyboardUp ? "up" : "down")")
        let came = dryRunAlert.waitForExistence(timeout: 18)
        if came { keep(app.screenshot(), "R2 the dry run over an open task") }
        XCTAssertFalse(came, "the question came over the task's card (keyboard \(keyboardUp ? "up" : "down"))")
    }

    /// A row's context menu (a long press) is open: the question must not come over it.
    func testReview209ADryRunNeverComesOverAContextMenu() {
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-askLocationAtLaunch", "dryrun", "-seedSampleData"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 15))
        app.buttons["tab-inbox"].tap()
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@", "Sample task (safe to delete)")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1.2)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        keep(app.screenshot(), "R3 a context menu")
        let came = dryRunAlert.waitForExistence(timeout: 18)
        if came { keep(app.screenshot(), "R4 the dry run over a context menu") }
        XCTAssertFalse(came, "the question came over a context menu")
    }

    // MARK: Helpers

    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    private var dryRunAlert: XCUIElement { app.alerts["Location question (dry run)"] }
    private var weatherToggle: XCUIElement { app.descendants(matching: .any)["settings-weather"].firstMatch }
    private var attribution: XCUIElement { app.descendants(matching: .any)["settings-weather-attribution"].firstMatch }
    private var openSystemSettingsRow: XCUIElement {
        app.descendants(matching: .any)["settings-weather-open-settings"].firstMatch
    }

    /// The "+", a title, Add; the card closes.
    private func addTask(_ title: String) {
        let plus = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "the +")
        plus.tap()
        let field = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the card")
        app.typeText(title + " ")
        app.buttons["quickAddSave"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the card closes after Add")
    }

    /// The system's question, a moment after the first task.
    private func question() -> XCUIElement {
        let alert = springboard.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "the system's question")
        return alert
    }

    /// Settings → Extras → Weather, the switch in the middle of the screen (Extras is a page of Settings' first
    /// screen since brief 86).
    private func openExtras() {
        app.buttons["tab-inbox"].tap()
        app.buttons["browseButton"].firstMatch.tap()
        let gear = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        let extras = app.descendants(matching: .any)["settings-page-extras"].firstMatch
        XCTAssertTrue(extras.waitForExistence(timeout: 5))
        extras.tap()
        for _ in 0..<10 where !(weatherToggle.exists && weatherToggle.isHittable) { app.swipeUp() }
        XCTAssertTrue(weatherToggle.exists, "Extras has a Weather switch")
        let middle = app.frame.height * 0.45
        for _ in 0..<6 where abs(weatherToggle.frame.midY - middle) > 120 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let distance = max(-300, min(300, middle - weatherToggle.frame.midY))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: distance)))
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        }
    }

    private func keep(_ screenshot: XCUIScreenshot, _ name: String) {
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        if let folder = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"], !folder.isEmpty {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("location-\(name).png")
            try? screenshot.pngRepresentation.write(to: url)
        }
    }
}
