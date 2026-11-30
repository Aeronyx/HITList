import XCTest

/// Brief 175 on the iPhone (George, 2026-11-23, after Todoist's: "when the user types an exclamation point … it pops up
/// with recommendations"): "!" in quick add opens a list above the card, never under the keyboard or off the top of the
/// screen. "Call mom 9am !" offers At time of task first, and a tap writes "!At time of task " lit, the Reminder chip
/// says At time, and Add saves a reminder at 9:00. "Buy milk !1" narrows to In 15 minutes and In 1 hour; In 15 minutes
/// saves a reminder fifteen minutes on. Pictures land in the .xcresult, and in `TEST_RUNNER_HITLIST_SHOTS_DIR` when set.
/// Each launch has a store and settings of its own, sync off, no tips.
final class ReminderListUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r36-175-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
        app.launch()
        if name.contains("IPad") {
            try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "the iPad's panel")
            return
        }
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "the phone's oval card")
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 30), "the app is up")
    }

    /// The iPad: the card is the panel near the top of the window, and the list hangs under its title, over the panel,
    /// clear of the keyboard; a pick writes the words as on the iPhone.
    func testTheIPadPanelHangsTheListUnderTheTitle() {
        let add = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30), "the iPad's +")
        add.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the panel")
        pause(1)
        app.typeText("Call mom 9am !")
        let list = element("reminderSuggestions")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list opens on \"!\"")
        list.waitUntilStill()
        XCTAssertGreaterThanOrEqual(list.frame.minY, title.frame.maxY, "under the title: \(list.frame) / \(title.frame)")
        XCTAssertLessThanOrEqual(list.frame.minY - title.frame.maxY, 30, "right under it")
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, keyboard.frame.height > 100 {
            XCTAssertLessThanOrEqual(list.frame.maxY, keyboard.frame.minY, "clear of the keyboard")
        }
        XCTAssertTrue(row("before-0").exists, "At time of task first")
        shot("10 iPad panel's list")
        row("before-0").tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Call mom 9am !At time of task ")
        shot("11 iPad after the pick")
    }

    func testATimedTaskOffersAtTimeOfTaskFirstAndSavesIt() {
        openQuickAdd()
        app.typeText("Call mom 9am !")
        let list = element("reminderSuggestions")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list opens on \"!\"")
        list.waitUntilStill()
        let first = row("before-0")
        XCTAssertTrue(first.exists, "At time of task")
        XCTAssertTrue(first.label.hasPrefix("At time of task"), first.label)
        XCTAssertTrue(first.label.contains("exclamation 0 m b"), "read with its code: \(first.label)")
        XCTAssertLessThan(first.frame.minY, row("before-10").frame.minY, "first, above 10 minutes before")
        assertPlaced(list)
        shot("01 timed list")

        first.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3), "a pick closes the list")
        XCTAssertEqual(title.value as? String, "Call mom 9am !At time of task ", "the words and a space, written in")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays")
        let chip = app.buttons["quickAddReminderChip"].firstMatch
        XCTAssertTrue(chip.label.contains("At time"), "the Reminder chip: \(chip.label)")
        XCTAssertTrue(chip.label.contains("9:00"), "and the time: \(chip.label)")
        shot("02 after the pick")

        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Add closes the card")
        let saved = app.staticTexts.matching(NSPredicate(format: "label == %@", "Call mom")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5), "saved with the words out of its title")
        saved.tap()
        let pill = app.buttons["popoutReminderChip"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the editor")
        XCTAssertTrue(pill.label.contains("9:00"), "a reminder at 9:00: \(pill.label)")
        XCTAssertFalse(pill.label.contains("before"), "at the time, not before it: \(pill.label)")
        shot("03 saved, in its editor")
    }

    func testTypingNarrowsAndInFifteenMinutesSavesIt() {
        openQuickAdd()
        app.typeText("Buy milk !1")
        let list = element("reminderSuggestions")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list")
        list.waitUntilStill()
        XCTAssertTrue(row("in-15").exists, "In 15 minutes")
        XCTAssertTrue(row("in-60").exists, "In 1 hour")
        XCTAssertFalse(row("in-5").exists, "narrowed: In 5 minutes is gone")
        XCTAssertFalse(row("before-10").exists, "no time: no before rows")
        assertPlaced(list)
        shot("04 narrowed by 1")

        let picked = Date()
        row("in-15").tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Buy milk !In 15 minutes ")
        shot("05 In 15 minutes picked")

        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Add closes the card")
        let saved = app.staticTexts.matching(NSPredicate(format: "label == %@", "Buy milk")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        let pill = app.buttons["popoutReminderChip"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the editor")
        // Fifteen minutes on from the pick (the minute may turn while the test runs).
        let times = (14...16).map { picked.addingTimeInterval(TimeInterval($0 * 60)).formatted(date: .omitted, time: .shortened) }
        XCTAssertTrue(times.contains { pill.label.contains($0) }, "a reminder fifteen minutes on (\(times)): \(pill.label)")
        shot("06 saved, in its editor")
    }

    func testAnUntimedTaskOffersFromNowAndLaterAndASpaceClosesIt() {
        openQuickAdd()
        app.typeText("Water the plants !")
        let list = element("reminderSuggestions")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list")
        list.waitUntilStill()
        for id in ["in-5", "in-15", "in-30", "in-60", "later"] { XCTAssertTrue(row(id).exists, id) }
        XCTAssertFalse(row("before-0").exists, "no time: no At time of task")
        assertPlaced(list)
        shot("07 untimed list")
        app.typeText("in")
        XCTAssertTrue(row("in-5").waitForExistence(timeout: 2))
        XCTAssertFalse(row("later").exists, "\"!in\": the In rows")
        app.typeText(" ")
        XCTAssertTrue(list.waitForNonExistence(timeout: 3), "a space closes it")
        app.typeText("!x")
        XCTAssertFalse(list.waitForExistence(timeout: 1.5), "nothing matches: no list")
    }

    /// A keystroke that leaves the rows as they were still hands the list the word as it now stands (the review of brief
    /// 175, finding 5): "!a" then "t" shows At time of task both times, and a tap replaces all of "!at", not "!a" with the
    /// "t" left after it; "!i" then "n", and In 15 minutes leaves no "n".
    func testATapAfterAKeystrokeThatKeptTheRowsReplacesTheWholeWord() {
        openQuickAdd()
        app.typeText("Call mom 9am !a")
        let list = element("reminderSuggestions")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list")
        XCTAssertTrue(row("before-0").waitForExistence(timeout: 2), "At time of task")
        pause(0.5)
        app.typeText("t")
        pause(0.8)
        XCTAssertTrue(row("before-0").exists, "still At time of task")
        row("before-0").tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Call mom 9am !At time of task ")
        shot("12 !at picked")

        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Add closes the card")
        openQuickAdd()
        app.typeText("Buy milk !i")
        XCTAssertTrue(row("in-15").waitForExistence(timeout: 5), "the In rows")
        pause(0.5)
        app.typeText("n")
        pause(0.8)
        row("in-15").tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Buy milk !In 15 minutes ")
        shot("13 !in picked")
    }

    /// Brief 180, item 1: the caret moved back into a reminder already whole as typed ("Call mom 5pm !1| hour before")
    /// shows that reminder's own row alone, never "10 minutes before" first, and a tap on it leaves the words as typed;
    /// right after its "!" the same, never every row ("!At time of task 1 hour before" was the old tap).
    func testTheCaretMovedBackIntoAWholeReminderOffersOnlyItsOwnRow() {
        openQuickAdd()
        app.typeText("Call mom 5pm !1 hour before")
        let list = element("reminderSuggestions")
        XCTAssertFalse(list.exists, "the caret after \"before\": no list")
        // Back over "hour before" and its space: the caret after "!1".
        for _ in 0..<12 { app.typeKey(.leftArrow, modifierFlags: []) }
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list, for the reminder the caret is in")
        list.waitUntilStill()
        XCTAssertTrue(row("before-60").exists, "1 hour before, its own row")
        XCTAssertFalse(row("before-10").exists, "never 10 minutes before")
        XCTAssertFalse(row("before-0").exists)
        XCTAssertFalse(row("in-15").exists)
        shot("16 caret inside a whole reminder")
        row("before-60").tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3), "the pick closes the list")
        XCTAssertEqual(title.value as? String, "Call mom 5pm !1 hour before ", "as typed, with the one space that lights it")
        let chip = app.buttons["quickAddReminderChip"].firstMatch
        XCTAssertTrue(chip.label.contains("1 hr") || chip.label.contains("1 hour"), "lit: the chip shows it: \(chip.label)")
        shot("17 its own row tapped: as typed")

        // Right after the "!": its own row too, and the tap writes nothing in front of it.
        for _ in 0..<14 { app.typeKey(.leftArrow, modifierFlags: []) }
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list, caret right after the !")
        list.waitUntilStill()
        XCTAssertTrue(row("before-60").exists)
        XCTAssertFalse(row("before-0").exists, "not every row: At time of task is not offered")
        shot("18 caret right after the bang")
        row("before-60").tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(title.value as? String, "Call mom 5pm !1 hour before ", "never !At time of task 1 hour before")

        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Add closes the card")
        let saved = app.staticTexts.matching(NSPredicate(format: "label == %@", "Call mom")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5), "saved with the words out of its title")
        saved.tap()
        let pill = app.buttons["popoutReminderChip"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the editor")
        XCTAssertTrue(pill.label.contains("1 hour before"), "1 hour before was saved: \(pill.label)")
        shot("19 saved, 1 hour before")
    }

    /// The Reminder card's "At time" chip writes "!At time of task", as the list does: a reminder at the time of the
    /// task's own, which a default reminder in Settings does not replace (the supervisor, after the review of brief 175:
    /// it wrote nothing).
    func testTheReminderCardsAtTimeChipWritesTheWords() {
        openQuickAdd()
        app.typeText("Call mom 5pm ")
        let chip = app.buttons["quickAddReminderChip"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the Reminder chip")
        chip.tap()
        let atTime = element("reminderOffset0")
        XCTAssertTrue(atTime.waitForExistence(timeout: 5), "the card's At time")
        shot("14 the Reminder card")
        atTime.tap()
        pause(0.8)
        XCTAssertEqual(title.value as? String, "Call mom 5pm !At time of task ")
        shot("15 At time tapped")
    }

    /// The task editor's title is the same field: "!" there opens the same list, under the title, for the task's own
    /// time; a pick lights at once and the Reminder pill reads it before Confirm, and Confirm saves it.
    func testTheEditorsTitleOffersTheListToo() {
        openQuickAdd()
        app.typeText("Call the dentist 5pm")
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Add closes the card")
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@", "Call the dentist")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let editorTitle = element("editorTitle")
        let pill = app.buttons["popoutReminderChip"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "the editor")
        // A tap at the title's right end puts the caret after its last letter and brings the keyboard.
        editorTitle.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard")
        // "!1hb", 1 hour before ("!1h" is In 1 hour since the review of brief 175, finding 1: no row of a timed list).
        editorTitle.typeText(" !1hb")
        let list = element("reminderSuggestions")
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the list in the editor")
        list.waitUntilStill()
        let hour = self.row("before-60")
        XCTAssertTrue(hour.exists, "the task has a time: 1 hour before")
        XCTAssertLessThanOrEqual(list.frame.maxY, app.keyboards.firstMatch.frame.minY, "clear of the keyboard")
        XCTAssertGreaterThanOrEqual(list.frame.minY, editorTitle.frame.maxY, "under the title")
        XCTAssertLessThanOrEqual(list.frame.minY - editorTitle.frame.maxY, 30,
                                 "right under it, wherever the sheet went: \(list.frame) / \(editorTitle.frame)")
        shot("08 editor's list")
        hour.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 3))
        XCTAssertEqual(editorTitle.value as? String, "Call the dentist !1 hour before ")
        XCTAssertTrue(pill.label.contains("1 hour before"), "the pill reads it before Confirm: \(pill.label)")
        shot("09 editor after the pick")
        app.buttons["editorConfirm"].firstMatch.tap()
        XCTAssertTrue(editorTitle.waitForNonExistence(timeout: 5), "Confirm closes the editor")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the title without the words")
        row.tap()
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        XCTAssertTrue(pill.label.contains("1 hour before"), "saved: \(pill.label)")
    }

    // MARK: Helpers

    private var title: XCUIElement { element("quickAddTitle") }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func row(_ id: String) -> XCUIElement { app.buttons["reminderSuggestion-\(id)"].firstMatch }

    /// The Inbox's quick-add card (no day of its own), the keyboard up.
    private func openQuickAdd() {
        app.buttons["tab-inbox"].firstMatch.tap()
        pause(1)
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the card")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard")
        pause(0.8)
    }

    /// Above the card, under the screen's top (its status bar), clear of the keyboard; its rows' words 12 pt from its
    /// edges at the least.
    private func assertPlaced(_ list: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let frame = list.frame, card = element("quickAddCard").frame, keyboard = app.keyboards.firstMatch.frame
        let window = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(frame.maxY, card.minY + 0.5, "above the card: \(frame) / \(card)", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, keyboard.minY, "never under the keyboard", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, window.minY + 20, "never off the top: \(frame)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX + 8, "inside the screen", file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX - 8, "inside the screen", file: file, line: line)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "reminderSuggestion-"))
        XCTAssertGreaterThan(rows.count, 0, file: file, line: line)
        for index in 0..<rows.count {
            let r = rows.element(boundBy: index)
            guard r.frame.minY >= frame.minY, r.frame.maxY <= frame.maxY else { continue }
            for text in r.staticTexts.allElementsBoundByIndex where !text.label.isEmpty {
                XCTAssertGreaterThanOrEqual(text.frame.minX - frame.minX, 12, "\(text.label) clear of the edge", file: file, line: line)
                XCTAssertGreaterThanOrEqual(frame.maxX - text.frame.maxX, 12, "\(text.label) clear of the edge", file: file, line: line)
            }
        }
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    private func shot(_ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appending(path: "\(name).png"))
        }
    }
}
