import XCTest

/// The third reading of brief 220 (2026-12-27), on 5511c63b, on an iPhone 16 (iOS 27.2): both fail there.
final class Review220ThirdUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r220c-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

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

    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private var field: XCUIElement { app.descendants(matching: .any)["subtaskField"].firstMatch }

    /// Between the editor's own bar and its Confirm (off the screen a frame is infinite, or empty).
    private func isInSight(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return frame.minY.isFinite && frame.height > 1 && frame.minY > 100 && frame.maxY < app.buttons["editorConfirm"].firstMatch.frame.minY + 1
    }

    private func openEditorAndAdd(_ names: [String]) {
        app.launchArguments += ["-seedDemoData", "YES"]
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Read the article Alex sent'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["editorTitle"].firstMatch.waitForExistence(timeout: 5))
        pause(0.8)
        app.buttons["addSubtask"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(1)
        for name in names {
            app.typeText(name + "\n")
            pause(0.4)
        }
        pause(1)
    }

    /// Six sub-tasks added, the list pulled down to look at the title, and "+" beside "Sub-tasks" to go on adding. The field is
    /// open already and has the keyboard, out of sight below: nothing moves, and what is typed next goes where nobody sees it.
    /// `startAdding` sets `isAdding`, which is true already, so `onChange(of: isAdding)` does not run.
    func testThePlusBringsItsFieldIntoSight() throws {
        openEditorAndAdd(["Socks", "Charger", "Passport", "Book", "Umbrella", "Keys"])
        XCTAssertTrue(isInSight(field), "the field is in sight while adding")
        at(200, 150).press(forDuration: 0.05, thenDragTo: at(200, 400), withVelocity: 450, thenHoldForDuration: 0.4)
        pause(1.2)
        let plus = app.buttons["subtasksPlus"].firstMatch
        XCTAssertTrue(plus.isHittable)
        XCTAssertFalse(isInSight(field), "scrolled away")
        shot("r220c before the plus")
        plus.tap()
        pause(1.2)
        shot("r220c after the plus")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertTrue(isInSight(field), "the field the + is for: \(field.frame)")
    }

    /// Review Inbox, "Party friday": Backspace once by mistake, and Undo. The title is as it was, and leaving the field dates the
    /// task and takes the word out of its title. `guessesUndo` wants more than one letter to come back
    /// (`title.count > oldValue.count + 1`). v0.9.23 saw the same title and did nothing.
    func testUndoOfOneLetterInReviewInboxSetsNoDate() throws {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        app.buttons["quickAddButton"].firstMatch.tap()
        let quickAdd = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(0.6)
        app.typeText("Party friday")
        pause(0.4)
        app.typeText(XCUIKeyboardKey.delete.rawValue) // "friday" kept as a word
        pause(0.4)
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(quickAdd.waitForNonExistence(timeout: 5))
        pause(1)
        app.buttons["viewOptions"].firstMatch.tap()
        let item = app.buttons["Review 1 unsorted…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let title = app.buttons["reviewTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        pause(1.2)
        let field = [app.textViews.firstMatch, app.textFields.firstMatch].first { $0.exists } ?? app.textFields.firstMatch
        XCTAssertEqual(field.value as? String, "Party friday")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        pause(0.4)
        XCTAssertEqual(field.value as? String, "Party frida")
        for _ in 0..<4 where field.value as? String != "Party friday" {
            app.typeKey("z", modifierFlags: .command)
            pause(0.4)
        }
        XCTAssertEqual(field.value as? String, "Party friday", "Undo: as it was")
        app.buttons["reviewPickDate"].firstMatch.tap()
        pause(1.2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        pause(1)
        for done in app.buttons.matching(NSPredicate(format: "label == 'Done'")).allElementsBoundByIndex.prefix(1) { done.tap() }
        pause(1.2)
        let rows = app.descendants(matching: .any).matching(identifier: "taskRow").allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(rows, ["Party friday"], "the title it had, and no day")
    }
}
