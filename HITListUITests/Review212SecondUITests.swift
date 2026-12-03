import XCTest

/// Review of brief 212, second reading, on the iPhone. The row's words after it scrolls off screen and back and after
/// Completed is visited twice with the same words; the keyboard when Completed opens either way; Completed at the
/// largest text size; and pictures of lists built by `TaskListView` (Today, a Group), scrolled, for a pixel comparison
/// with a build of the branch's base (`TEST_RUNNER_HITLIST_PIXELS_DIR`).
final class Review212SecondUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev212b-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-delight.companions", "NO",
                                "-pref.reduceEffects", "YES"]
    }

    private func pause(_ seconds: TimeInterval = 0.8) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
    private func say(_ line: String) { print("REV212-B \(line)") }
    private var allRow: XCUIElement { app.descendants(matching: .any)["searchAllCompleted"].firstMatch }
    private var completedField: XCUIElement { app.textFields["completedSearchField"] }

    private func openBrowse() -> XCUIElement {
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        let field = app.textFields["browseSearch"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        return field
    }

    private func drag(_ dy: CGFloat) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy < 0 ? 0.75 : 0.3))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: dy)), withVelocity: .slow,
                   thenHoldForDuration: 0.3)
        pause(0.8)
    }

    private func back() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        pause(1.2)
    }

    private func fieldValue() -> String {
        let value = completedField.value as? String ?? ""
        return value == "Search completed" ? "" : value
    }

    /// 40 open "Grown task" rows push the row below the screen: it is offered only once it is scrolled to.
    func testRefinedWhileTheRowIsOffScreen() throws {
        app.launchArguments += ["-seedGrownStore", "40,13"]
        app.launch()
        let field = openBrowse()
        field.tap()
        app.typeText("task")
        pause(1.5)
        say("row hittable after 'task': \(allRow.exists && allRow.isHittable)")
        // Down to the row (it says 13), then back up past it.
        for _ in 0..<12 where !(allRow.exists && allRow.isHittable) { drag(-400) }
        say("at the row: \(allRow.exists ? allRow.label : "none")")
        for _ in 0..<12 { drag(500) }
        // Refine while the row is off screen.
        field.tap()
        app.typeText(" 1")
        pause(1.5)
        app.swipeDown()
        for _ in 0..<12 where !(allRow.exists && allRow.isHittable) { drag(-400) }
        say("at the row again: \(allRow.exists ? allRow.label : "none")")
        XCTAssertEqual(allRow.label, "All 5 completed matches")
        allRow.tap()
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1)
        say("Completed's field: '\(fieldValue())'")
        XCTAssertEqual(fieldValue(), "task 1")
    }

    /// The same words twice through the row, then Browse's own row, and the keyboard each time.
    func testTheSameWordsTwiceThenBrowsesOwnRow() throws {
        app.launchArguments += ["-seedGrownStore", "2,13"]
        app.launch()
        let field = openBrowse()
        field.tap()
        app.typeText("task 1")
        XCTAssertTrue(allRow.waitForExistence(timeout: 10))
        pause(1)
        say("keyboard before the row: \(app.keyboards.count)")
        allRow.tap()
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1.5)
        say("first visit: field '\(fieldValue())', keyboard \(app.keyboards.count)")
        saveShot("completed-from-row-keyboard")
        XCTAssertEqual(fieldValue(), "task 1")
        back()
        saveShot("browse-after-back")
        say("after back: browse field exists \(app.textFields["browseSearch"].exists) value '\(app.textFields["browseSearch"].value as? String ?? "nil")', completed field exists \(completedField.exists), row exists \(allRow.exists)")
        XCTAssertTrue(allRow.waitForExistence(timeout: 10))
        allRow.tap()
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1.5)
        say("second visit: field '\(fieldValue())', keyboard \(app.keyboards.count)")
        XCTAssertEqual(fieldValue(), "task 1", "the same words again")
        back()
        // Clear Browse's field; open Completed by Browse's own row.
        field.tap()
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        pause(1)
        app.swipeDown()
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        row.tap()
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1.5)
        say("Browse's own row: field '\(fieldValue())', keyboard \(app.keyboards.count)")
        XCTAssertEqual(fieldValue(), "")
        XCTAssertEqual(app.keyboards.count, 0, "Completed opened by its own row does not take the keyboard")
    }

    /// Completed at the largest accessibility text size: at rest, scrolled, and with the keyboard up over a short list.
    func testCompletedAtTheLargestTextSize() throws {
        app.launchArguments += ["-seedGrownStore", "2,40", "-UIPreferredContentSizeCategoryName",
                                "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        _ = openBrowse()
        app.swipeDown()
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        for _ in 0..<20 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        row.tap()
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1.5)
        say("XXXL at rest: field \(completedField.frame), hittable \(completedField.isHittable)")
        saveShot("completed-xxxl-rest")
        completedField.tap()
        pause(1)
        say("XXXL at rest, tapped: keyboard \(app.keyboards.count)")
        app.typeText("task")
        pause(1)
        say("XXXL at rest, typed: '\(fieldValue())'")
        saveShot("completed-xxxl-typed-at-rest")
        app.buttons["Clear"].firstMatch.exists ? app.buttons["Clear"].firstMatch.tap() : ()
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6))
        drag(-300)
        say("XXXL scrolled: field \(completedField.frame), hittable \(completedField.isHittable)")
        saveShot("completed-xxxl-scrolled")
        completedField.tap()
        pause(1)
        say("XXXL scrolled, tapped: keyboard \(app.keyboards.count), hittable \(completedField.isHittable), frame \(completedField.frame)")
        saveShot("completed-xxxl-tapped-scrolled")
        if app.keyboards.count == 0 { completedField.tap(); pause(1); say("second tap: keyboard \(app.keyboards.count)") }
        app.typeText("task 3")
        pause(1.5)
        say("XXXL short list, keyboard \(app.keyboards.count): field \(completedField.frame)")
        saveShot("completed-xxxl-keyboard")
        // Pull down at the top: the rubber band.
        app.swipeDown()
        drag(250)
        saveShot("completed-xxxl-after-pull")
    }

    /// Today and a Group, at rest and scrolled, for a comparison of pixels with the base build.
    func testPhotographListsForAComparison() throws {
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_PIXELS_DIR"] else {
            throw XCTSkip("TEST_RUNNER_HITLIST_PIXELS_DIR runs it")
        }
        app.launchArguments += ["-seedGrownStore", "500,50"]
        app.launch()
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func photo(_ name: String) throws {
            pause(2.5)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        let today = app.buttons["tab-today"]
        XCTAssertTrue(today.waitForExistence(timeout: 60))
        today.tap()
        pause(3)
        app.buttons["tab-inbox"].tap()
        pause(1)
        today.tap()
        try photo("today-rest")
        drag(-300)
        try photo("today-scrolled")
        drag(-300)
        try photo("today-scrolled-more")
        // A Group: Browse, then the first Grown Group.
        _ = openBrowse()
        let group = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Grown 1")).firstMatch
        for _ in 0..<10 where !(group.exists && group.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        group.tap()
        try photo("group-rest")
        drag(-300)
        try photo("group-scrolled")
    }

    /// How many Backs lead from Completed to Browse's field.
    private func backsToBrowse() -> Int {
        var backs = 0
        while !app.textFields["browseSearch"].exists, backs < 5 {
            say("  back \(backs): Completed's field '\(fieldValue())', rows \(app.cells.count)")
            back()
            backs += 1
        }
        return backs
    }

    /// One tap on "All N completed matches": with the search's keyboard up, and with it put away first. Then Browse's own
    /// Completed row with the field focused and empty (the keyboard up), which is master's.
    func testOneTapOnTheRowPushesOnce() throws {
        app.launchArguments += ["-seedGrownStore", "2,13"]
        app.launch()
        let field = openBrowse()
        field.tap()
        app.typeText("task 1")
        XCTAssertTrue(allRow.waitForExistence(timeout: 10))
        pause(1.5)
        say("keyboard up: \(app.keyboards.count)")
        allRow.tap()
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1.5)
        let up = backsToBrowse()
        say("row tapped with the keyboard up: \(up) Back(s) to Browse")
        XCTAssertEqual(up, 1, "one tap, one Completed (keyboard up)")
        pause(1)
        app.swipeDown()
        pause(1)
        say("keyboard after swipe: \(app.keyboards.count)")
        XCTAssertTrue(allRow.waitForExistence(timeout: 10))
        allRow.tap()
        XCTAssertTrue(completedField.waitForExistence(timeout: 10))
        pause(1.5)
        let down = backsToBrowse()
        say("row tapped with the keyboard down: \(down) Back(s) to Browse")
        XCTAssertEqual(down, 1, "one tap, one Completed (keyboard down)")
        // Browse's own row with the field focused and empty.
        field.tap()
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        pause(1)
        say("keyboard up, field empty: \(app.keyboards.count)")
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        if row.exists && row.isHittable {
            row.tap()
            XCTAssertTrue(completedField.waitForExistence(timeout: 10))
            pause(1.5)
            say("Browse's own row tapped with the keyboard up: \(backsToBrowse()) Back(s) to Browse")
        } else {
            say("Browse's own Completed row not hittable with the keyboard up")
        }
    }

    private func saveShot(_ name: String) {
        pause(0.5)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("rev212b-\(name).png"))
    }
}
