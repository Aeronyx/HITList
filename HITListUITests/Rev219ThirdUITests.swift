import XCTest

/// Third reading of brief 219 (round 41): the new task's toast and the board's card on an iPad, whose keyboard takes the lower
/// half of the window. A failing test here is a finding.
final class Rev219ThirdUITests: XCTestCase {
    private let app = XCUIApplication()
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = true
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev219c-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-voiceOverRows", "YES", "-seedDemoData", "YES"]
    }

    override func tearDown() {
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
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
    private var toast: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Added to'")).firstMatch }

    private func toTheBoard(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        app.launch()
        XCTAssertTrue(app.buttons["quickAddButton"].firstMatch.waitForExistence(timeout: 30))
        pause()
        let row = app.cells.containing(.staticText, identifier: "Upcoming").firstMatch
        if !row.exists || !row.isHittable {
            let toggle = app.buttons.matching(NSPredicate(format: "label == 'Show Sidebar' OR identifier == 'ToggleSidebar'")).firstMatch
            if toggle.exists { toggle.tap(); pause() }
        }
        (row.exists ? row : app.staticTexts["Upcoming"].firstMatch).tap()
        pause()
        if orientation.isPortrait { app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap(); pause() }
    }

    /// A task added in the day furthest to the right on screen, then the next one: with the keyboard up the toast is above it, off
    /// the card's own Add and ×, and goes with the next task's first letter.
    func testTheToastAndTheBoardsCardWithTheKeyboardUp() throws {
        try XCTSkipUnless(isPad, "the iPad's board")
        for (orientation, name) in [(UIDeviceOrientation.landscapeLeft, "on its side"), (.portrait, "upright")] {
            toTheBoard(orientation)
            let screen = app.windows.firstMatch.frame
            let adds = app.buttons.matching(identifier: "boardAddTask").allElementsBoundByIndex
                .filter { $0.frame.maxX <= screen.maxX && $0.frame.minX >= 0 && $0.isHittable }
            guard let last = adds.max(by: { $0.frame.maxX < $1.frame.maxX }) else { XCTFail("\(name): no Add task on the board"); continue }
            shot("219e board \(name), before")
            last.tap()
            // The card's own name takes the place of its parts' ("boardQuickAdd").
            let field = app.textViews["boardQuickAdd"].firstMatch
            let save = app.buttons.matching(NSPredicate(format: "label == 'Add task' AND identifier == 'boardQuickAdd'")).firstMatch
            guard field.waitForExistence(timeout: 15) else {
                shot("219e board \(name), no card")
                XCTFail("\(name): the card")
                continue
            }
            for words in ["Water the ferns", "Sweep the yard", "Feed the cat"] {
                app.typeText(words)
                save.tap()
                XCTAssertTrue(toast.waitForExistence(timeout: 4), "\(name), \(words): its toast")
                pause(0.5)
                let pill = toast.frame, add = save.frame, close = app.buttons["Close"].firstMatch.frame
                let keys = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame : .null
                shot("219e board \(name), \(words)")
                XCTAssertTrue(pill.intersection(add).isEmpty, "\(name), \(words): the toast \(pill) lies over Add \(add)")
                XCTAssertTrue(pill.intersection(close).isEmpty, "\(name), \(words): the toast \(pill) lies over × \(close)")
                if !keys.isNull { XCTAssertLessThanOrEqual(pill.maxY, keys.minY, "\(name), \(words): the toast is under the keyboard") }
                XCTAssertTrue(screen.contains(pill), "\(name), \(words): on the screen")
            }
            app.typeText("C")
            XCTAssertTrue(toast.waitForNonExistence(timeout: 2), "\(name): gone at the first letter")
            XCTAssertEqual(field.value as? String, "C")
            // Emptied and closed: a card with typing in it would come back at the next launch.
            app.typeText(XCUIKeyboardKey.delete.rawValue)
            app.buttons["Close"].firstMatch.tap()
            pause()
            app.terminate()
        }
    }
}
