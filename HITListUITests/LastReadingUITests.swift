import XCTest

/// The editor's sheet in the three places the last readers of 1.0 could only wonder about (round 41): Review Inbox's Edit…, a
/// chip's card that brings the first keyboard, and an editor opened over a search that still has its keyboard.
final class LastReadingUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "last-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private var titleField: XCUIElement { app.descendants(matching: .any)["editorTitle"].firstMatch }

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

    private func pause(_ seconds: TimeInterval = 0.9) { Thread.sleep(forTimeInterval: seconds) }

    private func launchToInbox() {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
    }

    /// Review Inbox → Edit… is the same steady sheet as every other editor: until 1.0 it kept the old one, which fell with the
    /// keyboard for each chip's card and climbed at the next tap in the text.
    func testReviewInboxsEditorStandsStill() throws {
        launchToInbox()
        app.buttons["viewOptions"].firstMatch.tap()
        let review = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Review '")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        review.tap()
        let edit = app.buttons["reviewEdit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        pause()
        edit.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        pause()
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause()
        let place = titleField.frame
        app.buttons["popoutPriorityChip"].firstMatch.tap()
        pause()
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertEqual(titleField.frame.minY, place.minY, accuracy: 1, "the priority card up")
        shot("last review editor card")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'P2' OR label CONTAINS 'Priority 2'")).firstMatch.tap()
        pause()
        XCTAssertEqual(titleField.frame.minY, place.minY, accuracy: 1, "a priority picked")
        // One swipe closes it, and the review is still there.
        let top = titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -40))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 600)))
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 4), "closed by one swipe")
        XCTAssertTrue(edit.waitForExistence(timeout: 3), "back in the review")
    }

    /// Location's card brings the keyboard by itself, the first of this editor: the sheet climbs with the card open over it.
    func testAChipsCardThatBringsTheFirstKeyboardKeepsItsPlace() throws {
        launchToInbox()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Read the article Alex sent'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        pause()
        let chip = app.descendants(matching: .any)["popoutLocationChip"].firstMatch
        for _ in 0..<4 where !chip.isHittable {
            app.buttons["popoutPriorityChip"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)))
            pause(0.5)
        }
        shot("last location before")
        chip.tap()
        let field = app.descendants(matching: .any)["locationField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the card")
        pause(1.4)
        shot("last location card")
        let keyboard = app.keyboards.firstMatch, screen = app.frame
        print("LASTREADING chip \(chip.frame) field \(field.frame) title \(titleField.frame) keyboard \(keyboard.exists ? keyboard.frame : .zero)")
        XCTAssertTrue(field.isHittable, "the card's field is in sight")
        XCTAssertGreaterThan(field.frame.minY, 40)
        XCTAssertLessThan(field.frame.maxY, keyboard.exists ? keyboard.frame.minY : screen.maxY, "above the keyboard")
        XCTAssertLessThan(abs(field.frame.midY - chip.frame.midY), 260, "beside its chip")
        app.typeText("Main St")
        app.buttons["Done"].firstMatch.tap()
        pause()
        XCTAssertTrue(titleField.exists, "the editor is still there")
        XCTAssertTrue(chip.label.contains("Main St"), chip.label)
        shot("last location after")
    }

    /// A result opened from Browse's search while the search has the keyboard, and closed without typing: the search may take
    /// its keyboard back as the sheet leaves, and the leaving sheet must not climb for it.
    func testAnEditorOverASearchLeavesQuietly() throws {
        launchToInbox()
        app.buttons["browseButton"].firstMatch.tap()
        let search = app.textFields["browseSearch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        app.typeText("rent")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Pay rent'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        for _ in 0..<2 {
            row.tap()
            XCTAssertTrue(titleField.waitForExistence(timeout: 5))
            pause(1.2)
            shot("last search editor open")
            print("LASTREADING open title \(titleField.frame) keyboard \(app.keyboards.firstMatch.exists)")
            let top = titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -40))
            top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 520)))
            XCTAssertTrue(titleField.waitForNonExistence(timeout: 4), "closed by one swipe")
            pause(1.2)
            print("LASTREADING closed, keyboard \(app.keyboards.firstMatch.exists)")
            shot("last search closed")
            XCTAssertTrue(row.waitForExistence(timeout: 3), "the result still there")
        }
    }
}
