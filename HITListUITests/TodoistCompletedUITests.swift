import XCTest

/// Brief 188 on iPhone: completed tasks from Todoist, with `-todoistAPIFixture` (the bundled account and its completed
/// listing, read through the real client from a stand-in for api.todoist.com inside the app; no network). George's own
/// path: the open tasks imported first, then connected again, the switch off and on, the read in progress and its
/// Cancel, the preview's new lines, the import, the result, the Completed list, a Group, search and one task's card;
/// connected again (nothing new); Undo. With `HITLIST_SHOTS_DIR` set (a folder on the Mac) it saves the pictures there.
final class TodoistCompletedUITests: XCTestCase {
    private var app: XCUIApplication!
    private let store = "r188-\(UUID().uuidString.prefix(8))"

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = store
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-todoistAPIFixture", "-todoistAPIFixtureSlowCompleted"]
    }

    func testOpenFirstThenCompletedListsAgainAndUndo() {
        app.launch()
        openICloudAndData()

        // His open tasks, imported as 0.9.21 did.
        readWithAGoodToken()
        let first = element("todoist-import-confirm")
        scroll(to: first)
        XCTAssertTrue(first.label.contains("Import 52 tasks"), first.label)
        first.tap()
        XCTAssertTrue(element("todoist-undo-row").waitForExistence(timeout: 30))

        // Connected again: everything open is already here; the switch is off.
        readWithAGoodToken()
        let toggle = element("todoist-preview-completed-switch")
        scroll(to: toggle)
        XCTAssertTrue(toggle.label.contains("Bring completed tasks"), toggle.label)
        XCTAssertTrue(toggle.label.contains("169"), "Todoist's count beside it: \(toggle.label)")
        XCTAssertTrue(element("todoist-import-confirm").label.contains("Nothing new"), element("todoist-import-confirm").label)
        shot("01-switch-off")

        // On: the read, how far it got, then what will come.
        toggle.tap()
        let reading = element("todoist-completed-reading")
        XCTAssertTrue(reading.waitForExistence(timeout: 5), "the card says it is reading")
        scroll(to: reading)
        shot("02-reading")
        XCTAssertFalse(element("todoist-import-confirm").isEnabled, "no import while it reads")
        XCTAssertTrue(reading.waitForNonExistence(timeout: 60), "the read ends")
        let notes = element("todoist-preview-completed-notes")
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        XCTAssertTrue(notes.label.contains("22 completed tasks will come."), notes.label)
        XCTAssertTrue(notes.label.contains("7 of them are completions of a task that repeats"), notes.label)
        XCTAssertTrue(notes.label.contains("3 come without a Group"), notes.label)
        XCTAssertTrue(notes.label.contains("1 is already here."), notes.label)
        XCTAssertTrue(notes.label.contains("Comments on completed tasks stay in Todoist."), notes.label)
        XCTAssertTrue(notes.label.contains("1 completed task could not be read."), notes.label)
        XCTAssertTrue(notes.label.contains("Todoist counts 169 completed tasks in its active projects"), notes.label)
        scroll(to: toggle)
        shot("03-switch-on")
        scroll(to: notes)
        shot("04-completed-lines")
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        XCTAssertTrue(confirm.label.contains("Import 22 completed"), confirm.label)
        shot("05-import-button")

        confirm.tap()
        let message = element("todoist-message")
        XCTAssertTrue(message.waitForExistence(timeout: 30))
        scroll(to: message)
        XCTAssertTrue(message.label.contains("Imported 22 completed tasks from Todoist."), message.label)
        shot("06-imported")
        close()

        // The Completed list, a Group, search, one task's card.
        openBrowseRow("Completed")
        XCTAssertTrue(app.staticTexts["Water the plants"].firstMatch.waitForExistence(timeout: 5))
        shot("07-completed-list")
        // Newest completion first: a sub-task done two days ago, under its open parent, is near the top.
        app.staticTexts["Butter"].firstMatch.tap()
        pause(1.2)
        shot("08-completed-task-card")
        app.terminate()

        app.launch()
        openBrowseRow("Home")
        pause(1)
        shot("09-group-home")
        app.terminate()

        app.launch()
        search("Paint the fence")
        shot("10-search")
        app.terminate()

        // Connected again: nothing new.
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let again = element("todoist-preview-completed-switch")
        scroll(to: again)
        again.tap()
        let againNotes = element("todoist-preview-completed-notes")
        XCTAssertTrue(againNotes.waitForExistence(timeout: 60))
        XCTAssertTrue(againNotes.label.contains("No completed task will come."), againNotes.label)
        XCTAssertTrue(againNotes.label.contains("23 are already here."), againNotes.label)
        let nothing = element("todoist-import-confirm")
        scroll(to: nothing)
        XCTAssertTrue(nothing.label.contains("Nothing new"), nothing.label)
        XCTAssertFalse(nothing.isEnabled)
        scroll(to: againNotes)
        shot("11-connected-again-nothing-new")

        // Undo takes back exactly the completed run.
        let undoRow = element("todoist-undo-row")
        scroll(to: undoRow)
        XCTAssertTrue(undoRow.label.contains("22 completed tasks"), undoRow.label)
        undoRow.tap()
        let remove = app.buttons["Remove 22 tasks"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "the question names the count")
        shot("12-undo-question")
        remove.tap()
        let removed = element("todoist-message")
        // Undo says it is working first (data review 4), then what it removed, under the message's identifier.
        XCTAssertTrue(waitForLabel(removed, containing: "Removed 22 completed tasks from the last import."), removed.label)
        scroll(to: removed)
        shot("13-undone")
    }

    /// Data review 1 on screen: he imported before, and Todoist has 5 open tasks new since (`-todoistAPIFixtureGrows`):
    /// with the switch on only the completed tasks come, the open ones are one line, and the button names what it writes.
    func testConnectedAgainTheSwitchOnBringsOnlyCompletedTasks() {
        app.launchArguments += ["-todoistAPIFixtureGrows"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let first = element("todoist-import-confirm")
        scroll(to: first)
        XCTAssertTrue(first.label.contains("Import 47 tasks"), first.label)
        first.tap()
        XCTAssertTrue(element("todoist-undo-row").waitForExistence(timeout: 30))

        readWithAGoodToken()
        let toggle = element("todoist-preview-completed-switch")
        scroll(to: toggle)
        toggle.tap()
        let notes = element("todoist-preview-completed-notes")
        XCTAssertTrue(notes.waitForExistence(timeout: 60))
        XCTAssertTrue(notes.label.contains("5 open tasks are new in Todoist since your first import: switch completed tasks off to bring them."), notes.label)
        scroll(to: notes)
        shot("17-completed-only-line")
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        XCTAssertTrue(confirm.label.hasPrefix("Import ") && confirm.label.hasSuffix(" completed"), confirm.label)
        shot("18-completed-only-button")
        // Off: the open tasks new in Todoist come, as 0.9.21 brings them.
        scroll(to: toggle)
        toggle.tap()
        scroll(to: confirm)
        XCTAssertTrue(waitForLabel(confirm, containing: "Import 5 tasks"), confirm.label)
    }

    /// Cancel on the read stops it, and what it read can be imported.
    func testCancelTheReadPartWay() {
        app.launchArguments += ["-todoistAPIFixtureManyCompleted"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let toggle = element("todoist-preview-completed-switch")
        scroll(to: toggle)
        toggle.tap()
        let cancel = element("todoist-completed-cancel")
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        pause(2)
        scroll(to: cancel)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10), "it stopped")
        let notes = element("todoist-preview-completed-notes")
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        XCTAssertTrue(notes.label.contains("(you stopped it)"), notes.label)
        scroll(to: notes)
        shot("14-read-stopped")
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        // However far it got: the open tasks and what was read, together.
        XCTAssertTrue(confirm.label.hasPrefix("Import ") && confirm.label.hasSuffix(" tasks"), confirm.label)
        XCTAssertTrue(confirm.isEnabled, "what it read can be imported")
    }

    /// 5,022 completed tasks with the open ones in one run (`-todoistAPIFixtureManyCompleted`): the import's progress is
    /// caught from the Mac (`xcrun simctl io <device> screenshot` in a loop while this runs), as XCUITest waits for idle.
    func testFiveThousandInOneRun() throws {
        try OnDemand.whole("`TodoistCompletedScaleTests` holds the numbers")
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-todoistAPIFixture", "-todoistAPIFixtureManyCompleted"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let toggle = element("todoist-preview-completed-switch")
        scroll(to: toggle)
        toggle.tap()
        let notes = element("todoist-preview-completed-notes")
        XCTAssertTrue(notes.waitForExistence(timeout: 120))
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        XCTAssertTrue(confirm.label.contains("Import 5,074 tasks"), confirm.label)
        confirm.tap()
        let importing = element("todoist-importing")
        if importing.waitForExistence(timeout: 3) {
            shot("15a-importing")
            let first = importing.label
            pause(1.5)
            if importing.exists {
                shot("15b-importing-later")
                XCTAssertNotEqual(importing.label, first, "the progress moves: \(first)")
            }
        }
        let message = element("todoist-message")
        XCTAssertTrue(message.waitForExistence(timeout: 300))
        scroll(to: message)
        XCTAssertTrue(message.label.contains("Imported 52 tasks, 5,022 completed tasks"), message.label)
        shot("15-five-thousand-imported")
        close()
        openBrowseRow("Completed")
        pause(1.5)
        shot("16-completed-list-five-thousand")
    }

    // MARK: Steps

    private func readWithAGoodToken() {
        let field = element("todoist-token-field")
        if !field.exists {
            let row = element("todoist-import-row")
            scroll(to: row)
            row.tap()
            let way = element("todoist-way-token")
            XCTAssertTrue(way.waitForExistence(timeout: 5))
            way.tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        scroll(to: field)
        field.tap()
        field.typeText("fixture-token")
        element("todoist-token-read").tap()
        XCTAssertTrue(element("todoist-import-confirm").waitForExistence(timeout: 30), "the preview")
    }

    // MARK: Helpers

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Waits until the element's label holds the words (a message that replaces another under the same identifier).
    private func waitForLabel(_ element: XCUIElement, containing words: String, timeout: TimeInterval = 20) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", words)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: timeout) == .completed
    }

    private func tab(_ name: String) {
        let button = app.buttons["tab-\(name)"]
        XCTAssertTrue(button.waitForExistence(timeout: 15))
        button.tap()
        _ = button.wait(for: \.isSelected, toEqual: true, timeout: 5)
        pause()
    }

    private func openICloudAndData() {
        tab("inbox")
        let gear = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        let row = element("settings-page-iCloud")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings opened")
        row.tap()
        XCTAssertTrue(app.buttons["sheetBack"].firstMatch.waitForExistence(timeout: 5), "iCloud & data opened")
        pause()
    }

    private func openBrowseRow(_ name: String) {
        tab("inbox")
        let browse = app.buttons["tab-browse"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 15))
        browse.tap()
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        // From the top: Browse opens where one left it. And by where the row is: XCUITest finds no point to press of one now and then.
        for _ in 0..<2 { app.collectionViews.firstMatch.swipeDown(velocity: .fast); pause(0.6) }
        let sight = app.frame.insetBy(dx: 0, dy: 130)
        for _ in 0..<8 where !(row.exists && sight.contains(CGPoint(x: row.frame.midX, y: row.frame.midY))) {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
            pause(0.4)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), name)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        pause()
    }

    private func search(_ text: String) {
        tab("inbox")
        app.buttons["tab-browse"].firstMatch.tap()
        var field = app.textFields["browseSearch"]
        if !field.waitForExistence(timeout: 5) { field = app.searchFields.firstMatch }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the search field")
        field.tap()
        app.typeText(text)
        pause(1.5)
    }

    private func close() {
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(element("settings-profile").waitForNonExistence(timeout: 5), "Settings closed")
        pause(0.6)
    }

    private func scroll(to target: XCUIElement) {
        let top: CGFloat = 125
        let bottom = app.frame.height - 60
        for _ in 0..<24 {
            if target.exists, target.frame.minY > top, target.frame.maxY < bottom { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let up = !target.exists || target.frame.maxY >= bottom
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: up ? -320 : 220)))
            pause(0.5)
        }
    }

    private func shot(_ name: String) {
        pause(0.6)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("iphone-\(name).png"))
    }

    private func pause(_ seconds: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
