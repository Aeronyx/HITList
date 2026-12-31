import XCTest

/// Brief 219: "Added to Inbox · Open" after a task is added, and every toast sent away by a swipe while a tap does what it
/// says (George, 2026-12-26).
final class ToastUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "toast-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private func launch() {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        Thread.sleep(forTimeInterval: 0.8)
    }

    private func shot(_ name: String) {
        let picture = app.screenshot()
        let attachment = XCTAttachment(screenshot: picture)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["HITLIST_SHOTS"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    private func add(_ words: String) {
        app.buttons["quickAddButton"].firstMatch.tap()
        let field = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(words)
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the card goes")
    }

    private func toast(_ label: String) -> XCUIElement { app.buttons[label].firstMatch }

    private func swipe(_ toast: XCUIElement, by move: CGVector) {
        let frame = toast.frame
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(move), withVelocity: XCUIGestureVelocity(600), thenHoldForDuration: 0)
    }

    func testAddingATaskOffersToOpenIt() throws {
        launch()
        add("Water the ferns tomorrow #Home")
        let home = toast("Added to Home, Open")
        XCTAssertTrue(home.waitForExistence(timeout: 3), "where it went, and Open")
        Thread.sleep(forTimeInterval: 0.5)
        shot("219 added to Home")
        let plus = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 2))
        let flipboard = app.buttons["tab-flipboard"].firstMatch
        XCTAssertEqual(plus.frame.minY - home.frame.maxY, 12, accuracy: 1, "above the \"+\" and the Flipboard's button, the island's gap over them")
        XCTAssertEqual(home.frame.minX, flipboard.frame.minX, accuracy: 1, "it begins where the Flipboard's button does")
        XCTAssertLessThan(home.frame.maxX, plus.frame.minX, "and ends before the creature on the \"+\"")
        home.tap()
        let title = app.descendants(matching: .any)["editorTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "its editor")
        XCTAssertEqual(title.value as? String, "Water the ferns")
        XCTAssertFalse(home.exists, "the toast has done its work")
        shot("219 opened from the toast")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
    }

    /// Any way it is swiped, the toast goes and nothing opens; left alone, it goes by itself.
    func testASwipeSendsTheNewTasksToastAway() throws {
        launch()
        let title = app.descendants(matching: .any)["editorTitle"].firstMatch
        for (name, move) in [("left", CGVector(dx: -90, dy: 0)), ("up", CGVector(dx: 0, dy: -80)), ("down", CGVector(dx: 0, dy: 40))] {
            add("Task \(name)")
            let inbox = toast("Added to Inbox, Open")
            XCTAssertTrue(inbox.waitForExistence(timeout: 3), name)
            Thread.sleep(forTimeInterval: 0.4)
            swipe(inbox, by: move)
            XCTAssertTrue(inbox.waitForNonExistence(timeout: 1.5), "\(name): gone at once")
            XCTAssertFalse(title.exists, "\(name): and nothing opened")
        }
    }

    /// The Undo toasts too, up as well as sideways; a tap still undoes.
    func testASwipeSendsUndoAwayAndATapUndoes() throws {
        launch()
        func row(_ title: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == %@", title)).firstMatch
        }
        func complete(_ title: String) {
            let r = row(title)
            XCTAssertTrue(r.waitForExistence(timeout: 5), title)
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: r.frame.minX + 14, dy: r.frame.minY + 22)).tap()
        }
        for (title, move) in [("Finish the quarterly report", CGVector(dx: 0, dy: -80)), ("Reply to Sam about the lease", CGVector(dx: -90, dy: 0))] {
            complete(title)
            let undo = toast("Completed ‘\(title)’, Undo")
            XCTAssertTrue(undo.waitForExistence(timeout: 3), title)
            Thread.sleep(forTimeInterval: 0.4)
            swipe(undo, by: move)
            XCTAssertTrue(undo.waitForNonExistence(timeout: 1.5), "\(title): sent away")
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertFalse(row(title).exists, "\(title): still done")
        }
        complete("Call the dentist")
        let undo = toast("Completed ‘Call the dentist’, Undo")
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(row("Call the dentist").waitForExistence(timeout: 3), "a tap undoes")
    }
}
