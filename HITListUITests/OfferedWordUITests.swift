import XCTest

/// A word the keyboard only offers, in gray after the caret, is not saved with a title, neither in quick add nor in the editor (round 45;
/// `OfferedWord.swift`). As `DescriptionEditorUITests.testAWordTheKeyboardOffersIsNotSaved` for descriptions: on the keys themselves, and
/// skipped where the keyboard offers nothing.
final class OfferedWordUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "offer-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
        app.launch()
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        let inbox = app.buttons["tab-inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The letters, and then a moment for the keyboard to make its offer, which stands in the field as if it were typed.
    private func type(_ text: String, into title: XCUIElement) throws {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        for letter in text {
            let key = letter == " " ? app.keys["space"] : app.keys[String(letter)].exists ? app.keys[String(letter)] : app.keys[letter.uppercased()]
            guard key.firstMatch.exists else { throw XCTSkip("no keys on the screen") }
            key.firstMatch.tap()
            pause(0.12)
        }
        pause(1.5)
        let words = title.value as? String ?? ""
        try XCTSkipIf(words.lowercased().hasSuffix(text), "this keyboard offers nothing: \(words)")
    }

    private func row(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label BEGINSWITH[c] %@", words)).firstMatch
    }

    func testInQuickAdd() throws {
        app.buttons["quickAddButton"].firstMatch.tap()
        let title = element("quickAddTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        try type("thank you very mu", into: title)
        shot("title offered in quick add")
        app.buttons["quickAddSave"].firstMatch.tap()
        let row = row("thank you very mu")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.label.lowercased(), "thank you very mu", "added as it was typed")
        shot("title added")
    }

    func testInTheEditor() throws {
        let task = row("Read the article Alex sent")
        XCTAssertTrue(task.waitForExistence(timeout: 30))
        for _ in 0..<3 where !task.isHittable || task.frame.maxY > app.frame.height - 160 { app.swipeUp(velocity: .slow); pause(0.6) }
        task.tap()
        let title = element("editorTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        pause(0.8)
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        try type(" thank you very mu", into: title)
        shot("title offered in the editor")
        app.buttons["editorConfirm"].firstMatch.tap()
        let row = row("Read the article Alex sent thank you very mu")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.label.lowercased(), "read the article alex sent thank you very mu", "saved as it was typed")
    }
}
