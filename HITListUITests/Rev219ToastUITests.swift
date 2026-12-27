import XCTest

/// Review of brief 219 (round 41): the toasts under a finger, on an iPhone, an iPad and an iPhone Duo. A failing test here
/// is a finding in the reviewer's report. The picture walks (`testPictures…`) judge nothing and run only on demand, on
/// whatever simulator they are given:
///
///     TEST_RUNNER_HITLIST_SHOTS=<folder> xcodebuild test-without-building -xctestrun <the .xctestrun> \
///       -destination 'platform=iOS Simulator,id=<UDID>' -only-testing:HITListUITests/Rev219ToastUITests/testPicturesAtTheUsualSize
final class Rev219ToastUITests: XCTestCase {
    private let app = XCUIApplication()
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// iPad: into the Inbox from the sidebar (it opens on Today).
    private var intoTheInbox = false

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev219-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    // MARK: Helpers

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

    /// To the Inbox, on the phone's tabs or the iPad's sidebar.
    private func launch(_ extra: [String] = []) {
        app.launchArguments += extra
        app.launch()
        if isPad {
            XCTAssertTrue(app.buttons["quickAddButton"].firstMatch.waitForExistence(timeout: 30))
            if intoTheInbox {
                let toggle = app.buttons.matching(NSPredicate(format: "label == 'Show Sidebar' OR identifier == 'ToggleSidebar'")).firstMatch
                if toggle.waitForExistence(timeout: 5) { toggle.tap(); pause() }
                let row = app.cells.containing(.staticText, identifier: "Inbox").firstMatch
                let inbox = row.waitForExistence(timeout: 5) ? row : app.staticTexts["Inbox"].firstMatch
                XCTAssertTrue(inbox.waitForExistence(timeout: 5), "the sidebar's Inbox")
                inbox.tap()
                pause()
                // Upright, the sidebar lies over the list: a tap beside it puts it away.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            }
        } else {
            let inbox = app.buttons["tab-inbox"]
            XCTAssertTrue(inbox.waitForExistence(timeout: 30))
            inbox.tap()
        }
        pause()
    }

    private func openCard() -> XCUIElement {
        app.buttons["quickAddButton"].firstMatch.tap()
        let field = element("quickAddTitle")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        return field
    }

    /// Adds `words` from the card; on the iPhone the card goes.
    private func addTask(_ words: String) {
        // The iPad's panel stays open for the next one.
        let field = element("quickAddTitle").exists ? element("quickAddTitle") : openCard()
        app.typeText(words)
        app.buttons["quickAddSave"].tap()
        if !isPad { XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the card goes") }
    }

    private func swipe(_ toast: XCUIElement, by move: CGVector, velocity: CGFloat = 600) {
        let frame = toast.frame
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(move), withVelocity: XCUIGestureVelocity(velocity), thenHoldForDuration: 0)
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return condition()
    }

    private func openReview(_ names: [String]) {
        intoTheInbox = isPad
        launch()
        for name in names { addTask(name) }
        if isPad { app.buttons["Close"].firstMatch.tap(); pause() }
        pause(5.5) // the last one's toast goes
        app.buttons["viewOptions"].firstMatch.tap()
        let item = app.buttons["Review \(names.count) unsorted…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        XCTAssertTrue(element("reviewCard").waitForExistence(timeout: 5))
        pause()
    }

    private var cardTitle: XCUIElement { app.buttons["reviewTitle"].firstMatch }
    private var undo: XCUIElement { app.buttons["reviewUndo"].firstMatch }

    /// The pill grew from the released toast's 40 pt to 48 in the 60 pt under the tiles, 12 from the foot: nothing is left
    /// between it and them. The app's floor between two neighbouring controls is 6 pt (round 22), and both are buttons.
    func testTheReviewsToastStandsClearOfTheTiles() throws {
        openReview(["Alpha idea", "Beta idea"])
        element("reviewCard").swipeLeft()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        pause(0.4)
        let toast = undo.frame, tile = app.buttons["reviewLater"].firstMatch.frame
        XCTAssertGreaterThanOrEqual(toast.minY - tile.maxY, 6, "\(toast.minY - tile.maxY) pt between the tiles and the toast")
    }

    // MARK: Review Inbox (a sheet, whose own swipe down closes it)

    /// "Outwards" from the sheet's foot is down: the toast goes, the delete is made, and the review stands where it was.
    func testSwipingTheReviewsToastAwayLeavesTheReviewOpen() throws {
        openReview(["Alpha idea", "Beta idea", "Gamma idea", "Delta idea", "Epsilon idea"])
        let order = ["Alpha idea", "Beta idea", "Gamma idea", "Delta idea", "Epsilon idea"]
        let moves: [(String, CGVector)] = [("down", CGVector(dx: 0, dy: 60)), ("up", CGVector(dx: 0, dy: -80)),
                                           ("left", CGVector(dx: -90, dy: 0)), ("right", CGVector(dx: 90, dy: 0))]
        let done = app.buttons["Done"].firstMatch
        let top = done.frame
        for (index, (name, move)) in moves.enumerated() {
            XCTAssertEqual(cardTitle.label, order[index], name)
            element("reviewCard").swipeLeft()
            XCTAssertTrue(undo.waitForExistence(timeout: 5), "\(name): deleting offers Undo")
            XCTAssertTrue(waitUntil { self.cardTitle.label == order[index + 1] }, name)
            pause(0.5)
            if index == 0 { shot("219 review toast") }
            swipe(undo, by: move)
            XCTAssertTrue(undo.waitForNonExistence(timeout: 1.5), "\(name): gone at once")
            pause(0.5)
            XCTAssertTrue(element("reviewCard").exists, "\(name): the review is still open")
            XCTAssertEqual(done.frame.minY, top.minY, accuracy: 1, "\(name): and where it was")
            XCTAssertEqual(cardTitle.label, order[index + 1], "\(name): on the next card")
        }
        done.tap()
        XCTAssertTrue(element("reviewCard").waitForNonExistence(timeout: 5))
        pause()
        for name in order.dropLast() {
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == %@", name)).firstMatch.exists, name)
        }
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Epsilon idea'")).firstMatch.exists,
                      "the one never deleted is there")
    }

    /// A slow, long drag down on the toast, as a hesitant finger does it.
    func testASlowDragDownOnTheReviewsToastLeavesTheReviewOpen() throws {
        openReview(["Alpha idea", "Beta idea"])
        element("reviewCard").swipeLeft()
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        pause(0.5)
        swipe(undo, by: CGVector(dx: 6, dy: 90), velocity: 120)
        pause(0.8)
        XCTAssertTrue(element("reviewCard").exists, "the review is still open")
        XCTAssertFalse(undo.exists)
        XCTAssertEqual(cardTitle.label, "Beta idea")
    }

    /// Review Inbox's own keys (its header: "Keys on macOS (and iPad with a keyboard): … ⌫ delete (undo with ⌘Z)").
    func testCommandZBringsBackADeletedTaskInTheReview() throws {
        openReview(["Alpha idea", "Beta idea", "Gamma idea"])
        XCTAssertEqual(cardTitle.label, "Alpha idea")
        // The keys reach the review: T is Today.
        app.typeKey("t", modifierFlags: [])
        XCTAssertTrue(waitUntil(3) { self.cardTitle.label == "Beta idea" }, "T gives Alpha today")
        element("reviewCard").swipeLeft()
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "deleted, with Undo")
        XCTAssertTrue(waitUntil { self.cardTitle.label == "Gamma idea" })
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitUntil(3) { self.cardTitle.label == "Beta idea" }, "⌘Z brings the task back")
        shot("219 review after command Z")
    }

    // MARK: The new task's toast beside a keyboard (iPad: the panel stays open for the next task, its keyboard up)

    func testTheToastCanBeSeenAndTappedWhileThePanelStaysOpen() throws {
        try XCTSkipUnless(isPad, "the iPad's panel")
        launch(["-seedDemoData", "YES"])
        _ = openCard()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "the software keyboard is up")
        app.typeText("Water the ferns #Home")
        app.buttons["quickAddSave"].tap()
        let toast = app.buttons["Added to Home, Open"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 3))
        pause(0.5)
        shot("219 iPad, the panel open")
        XCTAssertTrue(keyboard.exists)
        XCTAssertTrue(toast.frame.intersection(keyboard.frame).isEmpty, "not under the keyboard: \(toast.frame) and \(keyboard.frame)")
        XCTAssertTrue(toast.isHittable)
        toast.tap()
        let title = element("editorTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5), "its editor")
        XCTAssertEqual(title.value as? String, "Water the ferns")
    }

    private var discard: XCUIElement { app.buttons["quickAddDiscard"].firstMatch }

    /// The panel with the next task typed: Open asks Discard first; keeping on editing forgets the Open; Discard after Open
    /// opens that very task.
    func testOpenAsksOverTypingInThePanel() throws {
        try XCTSkipUnless(isPad, "the iPad's panel")
        launch(["-seedDemoData", "YES"])
        _ = openCard()
        let title = element("editorTitle"), field = element("quickAddTitle")
        for (words, keeps) in [("Sweep the yard", true), ("Water the ferns", true), ("Feed the cat", false)] {
            app.typeText(words)
            app.buttons["quickAddSave"].tap()
            let toast = app.buttons["Added to Inbox, Open"].firstMatch
            XCTAssertTrue(toast.waitForExistence(timeout: 3), words)
            app.typeText("Call the plumber")
            toast.tap()
            XCTAssertTrue(discard.waitForExistence(timeout: 3), "\(words): it asks")
            XCTAssertFalse(title.exists)
            pause(0.4)
            if keeps {
                // Its own words first, then the card's ground, between its chips and its foot.
                if words == "Sweep the yard" { field.tap() } else {
                    field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: 78)).tap()
                }
                XCTAssertTrue(discard.waitForNonExistence(timeout: 3), "kept")
                XCTAssertEqual(field.value as? String, "Call the plumber")
                app.buttons["Close"].firstMatch.tap()
                XCTAssertTrue(discard.waitForExistence(timeout: 3), "× asks for itself")
                discard.tap()
                XCTAssertTrue(field.waitForNonExistence(timeout: 3))
                pause(0.8)
                XCTAssertFalse(title.exists, "the Open given up before opens nothing now")
                _ = openCard()
            } else {
                shot("219 iPad, Open asks")
                discard.tap()
                XCTAssertTrue(title.waitForExistence(timeout: 5), "discarded: the task opens")
                XCTAssertEqual(title.value as? String, words)
                XCTAssertFalse(field.exists)
            }
        }
    }

    // MARK: Pictures

    private func pictures(_ tag: String, _ extra: [String] = []) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_SHOTS"] != nil, "pictures, on demand (TEST_RUNNER_HITLIST_SHOTS)")
        launch(["-seedDemoData", "YES"] + extra)
        addTask("Water the ferns tomorrow")
        let inbox = app.buttons["Added to Inbox, Open"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 4))
        shot("219 \(tag), added to Inbox")
        if isPad { app.buttons["Close"].firstMatch.tap(); pause(0.4); shot("219 \(tag), the panel closed") }
        pause(5)
        addTask("Ask the landlord #\"Everything about the flat on Rosenthaler Strasse and its landlord\"")
        let long = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Added to ' AND label ENDSWITH 'Open'")).firstMatch
        XCTAssertTrue(long.waitForExistence(timeout: 4))
        shot("219 \(tag), a long Group name")
        if isPad { app.buttons["Close"].firstMatch.tap() }
    }

    func testPicturesAtTheUsualSize() throws { try pictures("usual") }
    func testPicturesAtXXXL() throws {
        try pictures("XXXL", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"])
    }
    func testPicturesAtTheLargestSize() throws {
        try pictures("AX5", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    // MARK: Swipes that are not

    /// On a pushed screen a swipe right goes back, from anywhere in the list (iOS 26 on); one on the toast is the toast's. And
    /// a small drag, not far enough to send it away, does nothing: it does not open the task either.
    func testASwipeRightOnAPushedScreenDoesNotGoBackAndASmallDragDoesNothing() throws {
        launch(["-seedDemoData", "YES"])
        app.buttons["browseButton"].firstMatch.tap()
        let group = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Home'")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        group.tap()
        let heading = app.navigationBars["Home"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "in the Group")
        addTask("Water the ferns")
        let toast = app.buttons["Added to Home, Open"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 4))
        let frame = toast.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: frame.minX + 60, dy: frame.midY))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 18, dy: 2)), withVelocity: 60, thenHoldForDuration: 0.3)
        XCTAssertTrue(toast.exists, "a small drag: it came back")
        XCTAssertFalse(element("editorTitle").exists, "and opened nothing")
        start.press(forDuration: 0.03, thenDragTo: start.withOffset(CGVector(dx: 160, dy: 0)), withVelocity: 900, thenHoldForDuration: 0)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 1.5), "sent away")
        pause()
        XCTAssertTrue(heading.exists, "still in the Group")
    }

    /// A double tap (or a Mac's double click) on Open: the editor is there afterwards, not opened and shut again by the second.
    func testADoubleTapOnOpenLeavesTheEditorOpen() throws {
        launch(["-seedDemoData", "YES"])
        let title = element("editorTitle")
        // For comparison: a row, double tapped.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Reply to Sam about the lease'")).firstMatch
        if row.waitForExistence(timeout: 5) {
            row.doubleTap()
            pause(1.2)
            XCTAssertTrue(title.exists, "a row, double tapped, opens its editor and leaves it open")
            if title.exists { app.buttons["Close"].firstMatch.tap(); pause() }
        }
        addTask("Water the ferns")
        let toast = app.buttons["Added to Inbox, Open"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 4))
        toast.doubleTap()
        pause(1.2)
        XCTAssertTrue(title.exists, "the editor stays open")
    }

    // MARK: Shared Tasks

    /// A shared task's toast names Shared Tasks and opens that very task, in the shared editor.
    func testASharedTasksToastOpensThatTask() throws {
        launch(["-seedDemoData", "YES", "-seedSharedTasksSample", "YES"])
        addTask("Book the cabin by the lake #Shared")
        let toast = app.buttons["Added to Shared Tasks, Open"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 4), "where it went")
        toast.tap()
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Book the cabin by the lake'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "its editor, with its title")
        shot("219 shared task opened")
    }

    // MARK: Add to Calendar's

    /// Where it stands beside the others: level with the "+", as every toast on the iPhone is.
    func testTheCalendarsToastIsLevelWithThePlus() throws {
        launch(["-seedDemoData", "YES", "-seedDemoEvents", "YES"])
        app.buttons["tab-today"].tap()
        let task = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Reply to Sam about the lease'")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 10))
        task.press(forDuration: 1.0)
        app.buttons["Add to Calendar"].firstMatch.tap()
        let toast = element("calendarNotice")
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        let frame = toast.frame
        shot("219 calendar toast")
        let plus = app.buttons["quickAddButton"].firstMatch.frame
        XCTAssertEqual(frame.midY, plus.midY, accuracy: 1, "level with the +")
    }

    func testTheCalendarsToastGoesWithASwipeAndDoesNothing() throws {
        launch(["-seedDemoData", "YES", "-seedDemoEvents", "YES"])
        app.buttons["tab-today"].tap()
        let task = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Reply to Sam about the lease'")).firstMatch
        XCTAssertTrue(task.waitForExistence(timeout: 10))
        for (name, move) in [("left", CGVector(dx: -90, dy: 0)), ("up", CGVector(dx: 0, dy: -80)), ("down", CGVector(dx: 0, dy: 40))] {
            task.press(forDuration: 1.0)
            let item = app.buttons["Add to Calendar"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 3))
            item.tap()
            let toast = element("calendarNotice")
            XCTAssertTrue(toast.waitForExistence(timeout: 5), name)
            pause(0.4)
            swipe(toast, by: move)
            XCTAssertTrue(toast.waitForNonExistence(timeout: 1.5), "\(name): gone at once")
            pause(0.3)
        }
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "calendarEvent")
            .matching(NSPredicate(format: "label BEGINSWITH 'Reply to Sam about the lease'")).firstMatch.exists, "the event is still there: no Undo")
    }
}
