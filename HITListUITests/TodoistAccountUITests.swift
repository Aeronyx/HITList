import XCTest

/// Brief 187 on iPhone: Settings → iCloud & data → Import from Todoist… with `-todoistAPIFixture`, which reads the bundled
/// account through the real client and a stand-in for api.todoist.com inside the app (no network): the two ways in, the
/// token's card empty and refusing a wrong token, the preview scrolled through, the import, the lists afterwards (Today,
/// Upcoming, a Group, a saved filter, a task's card with its reminder), Undo's question, then the import twice in a row
/// (the second brings nothing). With `HITLIST_SHOTS_DIR` set (a folder on the Mac) it saves the pictures there too.
final class TodoistAccountUITests: XCTestCase {
    private var app: XCUIApplication!
    private let store = "r187-\(UUID().uuidString.prefix(8))"

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = store
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-todoistAPIFixture"]
    }

    func testTokenPreviewImportListsUndoAndTwiceInARow() {
        app.launch()
        openICloudAndData()

        // The fixture opens the token's card; the row above offers the two ways in.
        let field = element("todoist-token-field")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the token's card is open")
        let row = element("todoist-import-row")
        scroll(to: row)
        row.tap()
        let tokenWay = element("todoist-way-token")
        XCTAssertTrue(tokenWay.waitForExistence(timeout: 5))
        XCTAssertTrue(element("todoist-way-file").exists)
        shot("01-two-ways-in")
        tokenWay.tap()
        scroll(to: field)
        XCTAssertFalse(element("todoist-token-read").isEnabled, "nothing to read without a token")
        shot("02-token-card-empty")

        // A token Todoist refuses: one plain sentence.
        field.tap()
        field.typeText("wrong")
        element("todoist-token-read").tap()
        let error = element("todoist-token-error")
        XCTAssertTrue(error.waitForExistence(timeout: 15))
        XCTAssertTrue(error.label.contains("Todoist did not accept that token"), error.label)
        scroll(to: error)
        shot("03-token-card-error")

        // A token it takes: the preview.
        readWithAGoodToken()
        let confirm = element("todoist-import-confirm")
        XCTAssertTrue(confirm.label.contains("Import 52 tasks"), confirm.label)
        shotsThroughThePreview()

        // The import.
        scroll(to: confirm)
        confirm.tap()
        if element("todoist-importing").waitForExistence(timeout: 2) { shot("09-importing") }
        let undo = element("todoist-undo-row")
        XCTAssertTrue(undo.waitForExistence(timeout: 30), "the import finished and offers its undo")
        let message = element("todoist-message")
        scroll(to: message)
        XCTAssertTrue(message.label.contains("Imported 52 tasks, 11 Groups, 9 labels, 6 filters"), message.label)
        shot("10-imported")
        close()

        // The lists.
        tab("today")
        XCTAssertTrue(app.staticTexts["Water the plants"].waitForExistence(timeout: 5), "overdue stays overdue")
        shot("11-today")
        tab("upcoming")
        pause(1)
        shot("12-upcoming")
        tab("inbox")
        XCTAssertTrue(app.staticTexts["Call the dentist"].waitForExistence(timeout: 5))
        shot("13-inbox")
        openBrowseRow("Work")
        XCTAssertTrue(app.staticTexts["Standup"].waitForExistence(timeout: 5))
        shot("14-group-work")
        app.staticTexts["Standup"].firstMatch.tap()
        pause(1.2)
        shot("15-task-card-standup")
        app.terminate()

        app.launch()
        openBrowseFilter("Urgent work")
        XCTAssertTrue(app.staticTexts["Finish the quarterly report"].waitForExistence(timeout: 5), "a p1 task in Work")
        pause(1)
        shot("16-saved-filter")
        app.terminate()

        // Undo last import, after its question.
        app.launch()
        openICloudAndData()
        let undoRow = element("todoist-undo-row")
        scroll(to: undoRow)
        undoRow.tap()
        let remove = app.buttons["Remove 52 tasks"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "the question names the count")
        shot("17-undo-question")
        remove.tap()
        XCTAssertTrue(undoRow.waitForNonExistence(timeout: 10))
        let removed = element("todoist-message")
        scroll(to: removed)
        XCTAssertTrue(removed.label.contains("Removed 52 tasks"), removed.label)
        shot("18-undone")

        // Twice in a row: the second brings nothing.
        readWithAGoodToken()
        let again = element("todoist-import-confirm")
        scroll(to: again)
        again.tap()
        XCTAssertTrue(element("todoist-undo-row").waitForExistence(timeout: 30))
        readWithAGoodToken()
        let nothing = element("todoist-import-confirm")
        scroll(to: nothing)
        XCTAssertTrue(nothing.label.contains("Nothing new"), nothing.label)
        XCTAssertFalse(nothing.isEnabled)
        let skipped = element("todoist-preview-skipped")
        scroll(to: skipped)
        XCTAssertTrue(skipped.exists, "the preview says how many are already here")
        shot("19-second-import-nothing-new")
    }

    /// The import running: the fixture with 3,000 tasks more (`-todoistAPIFixtureMany`), so its batches of fifty show.
    func testTheImportRunning() {
        app.launchArguments += ["-todoistAPIFixtureMany"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        XCTAssertTrue(confirm.label.contains("Import 3052 tasks"), confirm.label)
        // XCUITest waits for the app to be idle after a tap, so the progress line itself is caught from the Mac
        // (`xcrun simctl io <device> screenshot` in a loop while this runs).
        confirm.tap()
        XCTAssertTrue(element("todoist-undo-row").waitForExistence(timeout: 120))
        let message = element("todoist-message")
        scroll(to: message)
        XCTAssertTrue(message.label.contains("Imported 3052 tasks"), message.label)
    }

    /// Brief 187, round 2: two runs (Todoist gains the Reading list's tasks between them), two undos, one run at a time
    /// and the one before becoming the last, then connected again: everything comes in again.
    func testTwoRunsTwoUndosAndConnectedAgain() {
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
        let second = element("todoist-import-confirm")
        scroll(to: second)
        XCTAssertTrue(second.label.contains("Import 5 tasks"), second.label)
        shot("20-second-run-preview")
        second.tap()
        let message = element("todoist-message")
        XCTAssertTrue(message.waitForExistence(timeout: 30))
        XCTAssertTrue(message.label.contains("Imported 5 tasks"), message.label)

        // Undo names the last run and says the one before follows.
        let undoRow = element("todoist-undo-row")
        scroll(to: undoRow)
        XCTAssertTrue(undoRow.label.contains("5 tasks. Then the import before it"), undoRow.label)
        shot("21-undo-row-two-runs")
        undoRow.tap()
        let removeFive = app.buttons["Remove 5 tasks"].firstMatch
        XCTAssertTrue(removeFive.waitForExistence(timeout: 5))
        shot("22-undo-question")
        removeFive.tap()
        // Undo says it is working first (brief 188, data review 4), then what it removed.
        XCTAssertTrue(waitForLabel(element("todoist-message"), containing: "Removed 5 tasks"), element("todoist-message").label)
        scroll(to: undoRow)
        XCTAssertTrue(undoRow.label.contains("47 tasks"), "the run before is the last now: \(undoRow.label)")
        XCTAssertFalse(undoRow.label.contains("Then"), undoRow.label)
        shot("23-undo-row-first-run")
        undoRow.tap()
        let removeAll = app.buttons["Remove 47 tasks"].firstMatch
        XCTAssertTrue(removeAll.waitForExistence(timeout: 5))
        removeAll.tap()
        XCTAssertTrue(undoRow.waitForNonExistence(timeout: 10))
        let removed = element("todoist-message")
        scroll(to: removed)
        XCTAssertTrue(removed.label.contains("Removed 47 tasks"), removed.label)
        shot("24-both-undone")

        // Connected again: what both runs brought comes in again.
        readWithAGoodToken()
        let again = element("todoist-import-confirm")
        scroll(to: again)
        XCTAssertTrue(again.label.contains("Import 52 tasks"), again.label)
        shot("25-connected-again")
    }

    /// Brief 187, round 2: a device with no record of an import, where the tasks are already here by title, says so in
    /// one line at the top of the preview; and the preview's new lines.
    func testASecondDeviceSeesItsLine() {
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        confirm.tap()
        XCTAssertTrue(element("todoist-undo-row").waitForExistence(timeout: 30))
        let notes = element("todoist-preview-notes")
        app.terminate()

        app.launchArguments += ["-todoistAPIFixtureOtherDevice"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let line = element("todoist-preview-second-device")
        scroll(to: line)
        XCTAssertTrue(line.label.contains("This device has not imported from Todoist before"), line.label)
        XCTAssertTrue(line.label.contains("import on one device"), line.label)
        shot("26-second-device-line")
        scroll(to: notes)
        shot("27-preview-new-lines")
        let copy = element("todoist-preview-copy")
        scroll(to: copy)
        XCTAssertTrue(copy.label.contains("Never the token"), copy.label)
        shot("28-copy-caption")
    }

    /// Brief 187, round 3: the first device, with two tasks already here from an earlier import of the files: a plain line
    /// says they are skipped, their titles on a tap, and no warning about another device.
    func testAPlainLineForTasksAlreadyHereByTitle() {
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-todoistImportFixture"]
        app.launch()
        openICloudAndData()
        let files = element("todoist-import-confirm")
        XCTAssertTrue(files.waitForExistence(timeout: 10), "the files' preview")
        scroll(to: files)
        files.tap()
        XCTAssertTrue(element("todoist-undo-row").waitForExistence(timeout: 30))
        app.terminate()

        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-todoistAPIFixture"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let line = element("todoist-preview-same-title")
        scroll(to: line)
        XCTAssertTrue(line.label.contains("already here under the same title and Group"), line.label)
        XCTAssertFalse(element("todoist-preview-second-device").exists, "one or two of his tasks never raise the warning")
        shot("29-same-title-line")
        line.tap()
        let list = element("todoist-preview-same-title-list")
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(list.label.contains("Call the dentist"), list.label)
        scroll(to: list)
        shot("30-same-title-titles")
    }

    /// Brief 218: the account read again after an import, three of its tasks completed in Todoist since: the orange line at the
    /// top of the preview says what stays and what to press. Undo, pressed with the preview open, says it saves a backup
    /// first; the line goes and the preview is made again as a first import.
    func testAnEarlierImportSaysWhatStaysAndUndoStartsOver() {
        app.launchArguments += ["-todoistAPIFixtureGrows", "-todoistAPIFixtureMovesOn"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let line = element("todoist-preview-earlier-import")
        XCTAssertFalse(line.exists, "nothing came before the first import")
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        XCTAssertTrue(confirm.label.contains("Import 47 tasks"), confirm.label)
        confirm.tap()
        let undoRow = element("todoist-undo-row")
        XCTAssertTrue(undoRow.waitForExistence(timeout: 30))

        readWithAGoodToken()
        scroll(to: line)
        XCTAssertTrue(line.label.contains("47 open tasks from your import on"), line.label)
        XCTAssertTrue(line.label.contains("stay as they are here, though 3 are no longer open in Todoist."), line.label)
        XCTAssertTrue(line.label.contains("first press “Undo last import” above."), line.label)
        shot("31-earlier-import-line")

        scroll(to: undoRow)
        shot("32-undo-row-above-the-line")
        undoRow.tap()
        let remove = app.buttons["Remove 47 tasks"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        let question = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Importing again brings its tasks back as Todoist has them; the backup saved first is only for something lost.")).firstMatch
        XCTAssertTrue(question.exists, "the question says so")
        XCTAssertTrue(question.label.contains("Wait for the filled bolt on your other devices first"), "no engine runs here: \(question.label)")
        shot("33-undo-question-with-the-backup")
        remove.tap()
        XCTAssertTrue(waitForLabel(element("todoist-message"), containing: "Removed 47 tasks"), element("todoist-message").label)
        XCTAssertTrue(line.waitForNonExistence(timeout: 5), "nothing of an earlier import is left")
        shot("34-undone-with-the-preview-open")
        scroll(to: confirm)
        XCTAssertTrue(confirm.label.contains("Import 49 tasks"), confirm.label)
        confirm.tap()
        XCTAssertTrue(waitForLabel(element("todoist-message"), containing: "Imported 49 tasks"), element("todoist-message").label)
    }

    /// Brief 218, second round: where iCloud is checked before Undo and cannot be reached, the row says it is checking, nothing
    /// is removed, and one sentence asks once more: Cancel leaves everything, Undo Anyway goes on.
    func testUndoAsksOnceMoreWhereICloudCannotBeChecked() {
        app.launchArguments += ["-todoistAPIFixtureUnheard"]
        app.launch()
        openICloudAndData()
        readWithAGoodToken()
        let confirm = element("todoist-import-confirm")
        scroll(to: confirm)
        confirm.tap()
        let undoRow = element("todoist-undo-row")
        XCTAssertTrue(undoRow.waitForExistence(timeout: 30))
        for goesOn in [false, true] {
            scroll(to: undoRow)
            undoRow.tap()
            let remove = app.buttons["Remove 52 tasks"].firstMatch
            XCTAssertTrue(remove.waitForExistence(timeout: 5))
            XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Wait for the filled bolt")).firstMatch.exists,
                           "it is checked, so the question does not say to wait")
            remove.tap()
            XCTAssertTrue(element("todoist-undo-hearing").waitForExistence(timeout: 2), "Checking iCloud first…")
            if !goesOn { shot("35-checking-icloud-first") }
            let anyway = app.buttons["Undo Anyway"].firstMatch
            XCTAssertTrue(anyway.waitForExistence(timeout: 10), "asked once more")
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "HITList couldn’t check iCloud: what you added on another device under these tasks")).firstMatch.exists)
            if goesOn {
                shot("36-asked-once-more")
                anyway.tap()
            } else {
                // Cancel, as the popover takes it: a tap beside it.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.96)).tap()
                XCTAssertTrue(anyway.waitForNonExistence(timeout: 5))
                XCTAssertTrue(undoRow.exists, "nothing was undone")
            }
        }
        XCTAssertTrue(waitForLabel(element("todoist-message"), containing: "Removed 52 tasks"), element("todoist-message").label)
    }

    // MARK: Steps

    /// Opens the token's card from the two ways in, types a token the stand-in takes, and waits for the preview.
    private func readWithAGoodToken() {
        let field = element("todoist-token-field")
        if !field.exists {
            let row = element("todoist-import-row")
            scroll(to: row)
            row.tap()
            let way = element("todoist-way-token")
            XCTAssertTrue(way.waitForExistence(timeout: 5))
            way.tap()
        } else {
            // A refused token is still in the field: Cancel forgets it, the way in opens an empty card.
            let cancel = element("todoist-token-cancel")
            scroll(to: cancel)
            cancel.tap()
            let row = element("todoist-import-row")
            scroll(to: row)
            row.tap()
            element("todoist-way-token").tap()
        }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        scroll(to: field)
        field.tap()
        field.typeText("fixture-token")
        element("todoist-token-read").tap()
        XCTAssertTrue(element("todoist-import-confirm").waitForExistence(timeout: 20), "the preview")
        XCTAssertFalse(field.exists, "the token's card closes once read")
    }

    private func shotsThroughThePreview() {
        let tasks = element("todoist-preview-tasks")
        scroll(to: tasks)
        shot("04-preview-projects")
        let repeats = element("todoist-preview-repeats")
        scroll(to: repeats)
        repeats.tap()
        pause()
        shot("05-preview-repeats")
        let left = element("todoist-preview-filters-left")
        scroll(to: left)
        left.tap()
        pause()
        shot("06-preview-filters-not-brought")
        let notes = element("todoist-preview-notes")
        scroll(to: notes)
        shot("07-preview-notes")
        let copy = element("todoist-preview-copy")
        scroll(to: copy)
        copy.tap()
        pause()
        shot("08-preview-copied")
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
        app.buttons["browseButton"].firstMatch.tap()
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
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 15))
        browse.tap()
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        for _ in 0..<6 where !row.isHittable {
            app.collectionViews.firstMatch.swipeUp()
            pause(0.4)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), name)
        row.tap()
        pause()
    }

    /// A saved filter is a chip under Browse's search field (brief 61), outside the list.
    private func openBrowseFilter(_ name: String) {
        tab("inbox")
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 15))
        browse.tap()
        let chip = app.buttons["\(name) filter"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), name)
        chip.tap()
        pause()
    }

    private func close() {
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(element("settings-profile").waitForNonExistence(timeout: 5), "Settings closed")
        pause(0.6)
    }

    /// Drags the open page until `target` is on screen and clear of the sheet's bar and the screen's foot.
    private func scroll(to target: XCUIElement) {
        let top: CGFloat = 125
        let bottom = app.frame.height - 60
        for _ in 0..<20 {
            if target.exists, target.frame.minY > top, target.frame.maxY < bottom { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let up = !target.exists || target.frame.maxY >= bottom
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: up ? -320 : 220)))
            pause(0.5)
        }
    }

    /// The screen into the result, and into `HITLIST_SHOTS_DIR` (on the Mac) when it is set.
    private func shot(_ name: String) {
        pause(0.6)
        save(XCUIScreen.main.screenshot(), name)
    }

    private func save(_ screenshot: XCUIScreenshot, _ name: String) {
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
