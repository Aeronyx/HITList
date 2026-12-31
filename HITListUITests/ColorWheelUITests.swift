import XCTest

/// Brief 245 on an iPhone (George: "provide a color wheel for Group colors"): the wheel opens under the dots in the Group's
/// editor, a finger on it moves the color and never the sheet, a hex value can be typed, and the Group keeps the color.
final class ColorWheelUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "wheel-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-muteSounds", "YES", "-seedDemoData", "YES"]
        app.launch()
    }

    func testAGroupsColorFromTheWheel() {
        openBrowse()
        let add = app.buttons["Add Group"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.staticTexts["New Group"].waitForExistence(timeout: 5))
        app.typeText("Workshop")
        snapshot("1 The dots, and the wheel after the last")

        // Open: the keyboard goes, and all of the wheel is on the screen without scrolling.
        let dot = app.buttons["colorWheelDot"].firstMatch
        XCTAssertTrue(dot.waitForExistence(timeout: 5))
        dot.tap()
        let disc = app.descendants(matching: .any)["colorWheelDisc"].firstMatch, hex = app.textFields["colorWheelHex"].firstMatch
        XCTAssertTrue(disc.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        still(disc)
        XCTAssertTrue(hex.isHittable)
        XCTAssertLessThan(hex.frame.maxY, app.frame.height - 34)
        XCTAssertGreaterThan(disc.frame.minX, 0)
        XCTAssertEqual(disc.frame.midX, app.frame.midX, accuracy: 1, "in the middle, for either thumb")
        snapshot("2 The wheel")

        // A finger on the disc: from its middle to the right edge is red, down along the edge turns to yellow and green. The
        // sheet stays where it is all the while, though a finger that goes down closes a sheet elsewhere.
        let before = disc.frame
        point(disc, 0.5, 0.5).press(forDuration: 0.05, thenDragTo: point(disc, 0.99, 0.5))
        XCTAssertTrue(says("Hue", "Red"), value("Hue"))
        XCTAssertEqual(value("Saturation"), "100%")
        point(disc, 0.5, 0.05).press(forDuration: 0.05, thenDragTo: point(disc, 0.5, 0.97))
        XCTAssertTrue(says("Hue", "Green"), value("Hue"))
        XCTAssertEqual(disc.frame, before, "neither scrolled nor closed")
        snapshot("3 A green from the disc")

        // The brightness.
        let bright = app.descendants(matching: .any)["Brightness"].firstMatch
        point(bright, 0.9, 0.5).press(forDuration: 0.05, thenDragTo: point(bright, 0.5, 0.5))
        XCTAssertTrue(["48%", "49%", "50%", "51%", "52%"].contains(value("Brightness")), value("Brightness"))

        // Typed, and the disc touched without Return: the color is taken, and the keyboard leaves the wheel.
        hex.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        app.typeText("f5d90a")
        XCTAssertTrue(says("Hue", "Yellow"), value("Hue"))
        point(disc, 0.9, 0.5).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(says("Hue", "Red"), value("Hue"))
        still(disc)

        // A dark one typed: the field takes it, and the note under it says how it will look.
        hex.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        app.typeText("241a4d\n")
        let typed = expectation(for: NSPredicate(format: "value == %@", "#241A4D"), evaluatedWith: hex)
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: 5), .completed, hex.value as? String ?? "nothing")
        XCTAssertTrue(says("Hue", "Purple") || says("Hue", "Blue"), value("Hue"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        snapshot("4 A color too dark for a list")

        app.buttons["Save"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Workshop")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the new Group is in Browse")
        snapshot("5 In Browse, drawn so that it can be read")

        // Opened again it has the very color that was typed, and the wheel's own dot shows it.
        row.press(forDuration: 1.0)
        let edit = app.buttons["Edit Group…"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(dot.waitForExistence(timeout: 5))
        XCTAssertEqual(dot.value as? String, "#241A4D")
        XCTAssertTrue(dot.isSelected)
        snapshot("6 Its editor again")
    }

    // MARK: Helpers

    private func openBrowse() {
        // Brief 243 gives Browse a tab of its own.
        let tab = app.buttons["tab-browse"].firstMatch, button = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(app.buttons["tab-inbox"].firstMatch.waitForExistence(timeout: 15))
        (tab.exists ? tab : button).tap()
        XCTAssertTrue(app.descendants(matching: .any)["browseSearch"].firstMatch.waitForExistence(timeout: 5))
    }

    private func value(_ name: String) -> String { app.descendants(matching: .any)[name].firstMatch.value as? String ?? "nothing" }

    private func says(_ name: String, _ word: String) -> Bool {
        let said = expectation(for: NSPredicate(format: "value CONTAINS %@", word), evaluatedWith: app.descendants(matching: .any)[name].firstMatch)
        return XCTWaiter().wait(for: [said], timeout: 3) == .completed
    }

    private func point(_ element: XCUIElement, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        element.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    /// Until it has stood in one place for a moment: the sheet comes up as the wheel opens.
    private func still(_ element: XCUIElement) {
        var last = CGRect.null
        for _ in 0..<30 {
            let now = element.frame
            if now == last { return }
            last = now
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    private func snapshot(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
