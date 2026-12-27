import XCTest

/// Second reading of brief 219 (round 41), of the mends alone: Review Inbox's toast by finger, leaving the review and the app
/// with one up and the larger text sizes.
/// A failing test here is a finding.
final class Rev219SecondUITests: XCTestCase {
    private let app = XCUIApplication()
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev219b-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private func pause(_ seconds: TimeInterval = 0.8) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ name: String) {
        let picture = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: picture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["HITLIST_SHOTS"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private var cardTitle: XCUIElement { app.buttons["reviewTitle"].firstMatch }
    private var undo: XCUIElement { app.buttons["reviewUndo"].firstMatch }

    private func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == %@", title)).firstMatch
    }

    private func toTheInbox() {
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        pause()
    }

    private func addTask(_ words: String) {
        let plus = app.buttons["quickAddButton"].firstMatch, field = element("quickAddTitle")
        XCTAssertTrue(plus.waitForExistence(timeout: 15))
        plus.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.typeText(words)
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 15))
    }

    private func openReview(_ names: [String]) {
        app.launch()
        toTheInbox()
        for name in names { addTask(name) }
        app.buttons["viewOptions"].firstMatch.tap()
        let item = app.buttons["Review \(names.count) unsorted…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        XCTAssertTrue(element("reviewCard").waitForExistence(timeout: 5))
        pause()
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    // MARK: Review Inbox

    /// Two deletes, then Undo: the last one comes back and only it.
    func testDeleteDeleteUndo() throws {
        try XCTSkipIf(isPad, "the iPhone's swipes")
        openReview(["Alpha idea", "Beta idea", "Gamma idea"])
        element("reviewCard").swipeLeft()
        XCTAssertTrue(waitUntil { self.cardTitle.label == "Beta idea" })
        element("reviewCard").swipeLeft()
        XCTAssertTrue(waitUntil { self.cardTitle.label == "Gamma idea" })
        XCTAssertEqual(undo.label, "Deleted ‘Beta idea’, Undo", "the last one's words")
        undo.tap()
        XCTAssertTrue(waitUntil { self.cardTitle.label == "Beta idea" }, "Beta is back")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(element("reviewCard").waitForNonExistence(timeout: 5))
        pause()
        XCTAssertFalse(row("Alpha idea").exists)
        XCTAssertTrue(row("Beta idea").exists)
        XCTAssertTrue(row("Gamma idea").exists)
    }

    /// The review closed with a toast up makes that delete, and it is still made after a relaunch.
    func testClosingTheReviewWithAToastUpMakesTheDelete() throws {
        try XCTSkipIf(isPad, "the iPhone's swipes")
        openReview(["Alpha idea", "Beta idea"])
        element("reviewCard").swipeLeft()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(element("reviewCard").waitForNonExistence(timeout: 5))
        pause()
        XCTAssertFalse(row("Alpha idea").exists)
        XCTAssertTrue(row("Beta idea").exists)
        app.terminate()
        app.launch()
        toTheInbox()
        XCTAssertTrue(row("Beta idea").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Alpha idea").exists, "and stays deleted")
    }

    /// Out of the app with a toast up, and back: the delete is made once its time is up, or Undo still brings the task back;
    /// the next card is untouched either way.
    func testLeavingTheAppWithTheReviewsToastUp() throws {
        try XCTSkipIf(isPad, "the iPhone's swipes")
        openReview(["Alpha idea", "Beta idea"])
        element("reviewCard").swipeLeft()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        pause(7)
        app.activate()
        XCTAssertTrue(element("reviewCard").waitForExistence(timeout: 5), "the review as it was")
        XCTAssertTrue(undo.waitForNonExistence(timeout: 6), "the toast goes")
        XCTAssertEqual(cardTitle.label, "Beta idea")
        app.buttons["Done"].firstMatch.tap()
        pause()
        XCTAssertFalse(row("Alpha idea").exists)
        XCTAssertTrue(row("Beta idea").exists)
    }

    /// At the first accessibility size, where the review still fits the screen, the toast has two lines: it has to stay clear of
    /// the tiles then too (their room is one line's, 48 pt).
    func testTheReviewsToastStandsClearOfTheTilesAtTheFirstAccessibilitySize() throws {
        try XCTSkipIf(isPad, "the iPhone's swipes")
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        openReview(["Read the long article about the harbour", "Beta idea"])
        element("reviewCard").swipeLeft()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        pause(0.4)
        let toast = undo.frame, tile = app.buttons["reviewLater"].firstMatch.frame
        shot("219b first accessibility size, review toast")
        XCTAssertGreaterThanOrEqual(toast.minY, tile.maxY, "the toast lies \(tile.maxY - toast.minY) pt over the tiles")
    }
}
