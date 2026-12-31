import XCTest

/// Writing in a description on the iPhone and the iPad with the keyboard itself (round 44, brief 232): lists that go on by themselves,
/// the formatting buttons above the keyboard, Undo, and nothing that jumps. A shown list's line is "•", a tab and its words.
///
/// The pictures of `testPictures` are what the supervisor looks at: run it on an iPhone 16, the smallest iPhone and an iPad.
final class DescriptionEditorUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "notes-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// An undated task of the Inbox; on the iPad, which opens on Today with its sidebar put away, one of today's.
    private var title: String { isPad ? "Buy groceries" : "Read the article Alex sent" }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private var field: XCUIElement { element("editorDescription") }
    private var words: String { field.value as? String ?? "" }
    /// In its words: the element is wider than they are.
    private func tap(_ field: XCUIElement) { field.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap() }
    private func pause(_ seconds: TimeInterval = 0.6) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launch() {
        app.launch()
        guard !isPad else { return }
        let inbox = app.buttons["tab-inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
    }

    private func openEditor() {
        launch()
        openTask()
    }

    private func openTask() {
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        // On the smallest iPhone it begins under the tab bar.
        for _ in 0..<3 where !row.isHittable || row.frame.maxY > app.frame.height - 160 { app.swipeUp(velocity: .slow); pause() }
        row.tap()
        XCTAssertTrue(element("editorTitle").waitForExistence(timeout: 5), "the editor")
        pause(0.8)
    }

    private func beginDescription() {
        app.buttons["editorDescriptionPill"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(0.9)
    }

    func testListsGoOnByThemselvesAndEnd() throws {
        openEditor()
        beginDescription()
        app.typeText("Before we go\n- Passport\nShirts\n\nand water")
        pause()
        XCTAssertEqual(words, "Before we go\n•\tPassport\n•\tShirts\nand water")
        // A number, and a level in and out by the buttons.
        app.typeText("\n1. Taxi\n")
        element("notes-indent").tap()
        app.typeText("Book it")
        pause()
        XCTAssertEqual(words, "Before we go\n•\tPassport\n•\tShirts\nand water\n1.\tTaxi\n\t1.\tBook it")
        app.typeText("\n")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        app.typeText("Train")
        pause()
        XCTAssertEqual(words, "Before we go\n•\tPassport\n•\tShirts\nand water\n1.\tTaxi\n\t1.\tBook it\n2.\tTrain", "Backspace in an empty item: a level out")
        shot("list")
    }

    func testUndoAndRedoWithTheKeyboardItself() throws {
        // An iPad takes a made-up key for a keyboard plugged in, and its own goes and comes with each: a minute's wait for every one.
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad)
        openEditor()
        beginDescription()
        app.typeText("Bring\n- milk\neggs")
        pause()
        let whole = words
        XCTAssertEqual(whole, "Bring\n•\tmilk\n•\teggs")
        element("notes-bold").tap()
        app.typeText(" now")
        pause()
        let last = words
        var seen = [last]
        for _ in 0..<20 where !words.isEmpty {
            app.typeKey("z", modifierFlags: .command)
            pause(0.25)
            seen.append(words)
        }
        XCTAssertEqual(words, "", "all the way back: \(seen)")
        XCTAssertTrue(seen.contains(whole), "through each state: \(seen)")
        XCTAssertTrue(seen.contains("Bring\n- "), "the typed letters before they became a list: \(seen)")
        for _ in 0..<20 where words != last {
            app.typeKey("z", modifierFlags: [.command, .shift])
            pause(0.25)
        }
        XCTAssertEqual(words, last, "and all the way forward")
    }

    /// The styles in the edit menu of a selection, and a tap on a link of a description at rest.
    func testTheEditMenuHasTheStyles() throws {
        openEditor()
        beginDescription()
        app.typeText("Remember milk")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).doubleTap()
        pause(1)
        shot("menu")
        let format = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Format'")).firstMatch
        for _ in 0..<4 where !format.exists || !format.isHittable {
            // The menu's own arrow to what does not fit.
            let more = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'next' OR label CONTAINS[c] 'forward' OR label CONTAINS[c] 'more'")).firstMatch
            guard more.exists else { break }
            more.tap()
            pause()
        }
        XCTAssertTrue(format.exists, app.debugDescription)
        format.tap()
        pause()
        shot("menu format")
        let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", ["Bold", "Italic", "Underline", "Strikethrough"]))
        XCTAssertEqual(Set(shown.allElementsBoundByIndex.map(\.label)), ["Bold", "Italic", "Underline", "Strikethrough"])
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Strikethrough'")).firstMatch.tap()
        pause()
        shot("menu struck through")
        XCTAssertEqual(words, "Remember milk")
    }

    /// A tap on a link of a description at rest opens it and brings no keyboard; beside it a tap writes. The link is one into HITList itself,
    /// so the test needs no other app.
    func testATapOnALinkOpensIt() throws {
        openEditor()
        beginDescription()
        app.typeText("Go to [Today](hitlist://today) and see")
        pause()
        XCTAssertEqual(words, "Go to Today and see", "written by hand, the marks go")
        app.buttons["editorConfirm"].firstMatch.tap()
        pause(1.2)
        openTask()
        shot("link")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 62, dy: 0)).tap()
        pause(1.5)
        shot("link opened")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Today'")).firstMatch.exists)
        XCTAssertTrue(isPad || !field.exists || app.buttons["tab-today"].firstMatch.isSelected, "Today is open")
    }

    /// The keyboard's own correction, on the keys themselves.
    func testACorrectedWordIsOneStep() throws {
        openEditor()
        beginDescription()
        for key in ["t", "e", "h"] {
            let upper = app.keys[key.uppercased()], lower = app.keys[key]
            if lower.exists { lower.tap() } else if upper.exists { upper.tap() } else { throw XCTSkip("no keys on the screen") }
        }
        app.keys["space"].firstMatch.tap()
        pause()
        print("NOTES corrected: \(words)")
        let corrected = words
        try XCTSkipIf(corrected.lowercased() != "the ", "this keyboard corrects nothing: \(corrected)")
        var seen = [corrected]
        for _ in 0..<5 where words.lowercased() != "teh" {
            app.typeKey("z", modifierFlags: .command)
            pause(0.5)
            seen.append(words)
        }
        XCTAssertEqual(words.lowercased(), "teh", "the space, then the correction, and the letters as they were typed: \(seen)")
        print("NOTES undone: \(seen)")
    }

    /// The keyboard offers the rest of a word in gray, and it stands in the text as if it were typed: until 1.0.3 Confirm saved it. Return over
    /// it goes on with the list, and Confirm saves what was typed and no more (review 247).
    func testAWordTheKeyboardOffersIsNotSaved() throws {
        /// On the keys themselves, and then a moment for the keyboard to make its offer: the letters typed, and more.
        func type(_ text: String) throws {
            for letter in text {
                let key = letter == " " ? app.keys["space"] : app.keys[String(letter)].exists ? app.keys[String(letter)] : app.keys[letter.uppercased()]
                guard key.firstMatch.exists else { throw XCTSkip("no keys on the screen") }
                key.firstMatch.tap()
                pause(0.12)
            }
            pause(1.5)
            try XCTSkipIf(words.lowercased().hasSuffix(text), "this keyboard offers nothing: \(words)")
        }
        openEditor()
        beginDescription()
        element("notes-bullets").tap()
        pause(0.4)
        try type("thank you very mu")
        shot("offered")
        (app.buttons["Return"].exists ? app.buttons["Return"] : app.buttons["return"]).firstMatch.tap()
        pause()
        XCTAssertTrue(words.hasSuffix("\n•\t"), "Return makes the next item: \(words.debugDescription)")
        try type("thank you very mu")
        app.buttons["editorConfirm"].firstMatch.tap()
        pause(1.2)
        openTask()
        XCTAssertTrue(words.lowercased().hasSuffix("•\tthank you very mu"), "saved as it was typed: \(words.debugDescription)")
        shot("saved")
    }

    private static let buttons = ["bold", "italic", "underline", "bullets", "numbers", "outdent", "indent"]

    /// All seven beside one another, each as large as a finger wants it, and none out of sight.
    private func checkTheSeven(file: StaticString = #filePath, line: UInt = #line) {
        let wide: CGFloat = app.frame.width >= 393 ? 43.5 : 40
        for id in Self.buttons {
            let button = element("notes-\(id)")
            XCTAssertTrue(button.exists && button.isHittable, id, file: file, line: line)
            XCTAssertGreaterThanOrEqual(button.frame.width, wide, id, file: file, line: line)
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, id, file: file, line: line)
        }
    }

    /// The buttons stand in the description's own box, under its words, and come and go with the writing. The title, the words, the pill and
    /// the keyboard stay where they are for them, and what is under the box moves by their height.
    func testNothingJumps() throws {
        openEditor()
        let title = element("editorTitle"), confirm = app.buttons["editorConfirm"].firstMatch, bar = element("notesFormatBar"), group = element("editorGroupRow")
        tap(title)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(1)
        XCTAssertFalse(bar.exists, "no buttons for the title")
        let keyboard = app.keyboards.firstMatch.frame, pill = confirm.frame, top = title.frame.minY
        app.buttons["editorDescriptionPill"].firstMatch.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 3))
        pause(0.8)
        XCTAssertEqual(app.keyboards.firstMatch.frame.minY, keyboard.minY, accuracy: 0.5, "the keyboard is as high")
        // The iPad's panel is as tall as what is in it, and its foot with it.
        if !isPad { XCTAssertEqual(confirm.frame, pill, "the pill stays") }
        XCTAssertEqual(title.frame.minY, top, accuracy: 0.5, "the title too")
        app.typeText("Passport")
        pause()
        XCTAssertGreaterThanOrEqual(bar.frame.minY, field.frame.maxY, "under the words")
        XCTAssertLessThanOrEqual(bar.frame.minY - field.frame.maxY, 10, "and right under them")
        XCTAssertLessThanOrEqual(bar.frame.maxY, group.frame.minY, "over the Group")
        checkTheSeven()
        let words = field.frame, under = group.frame.minY
        for turn in 1...2 {
            tap(title)
            pause()
            XCTAssertFalse(bar.exists, "gone with the description's writing")
            XCTAssertEqual(app.keyboards.firstMatch.frame.minY, keyboard.minY, accuracy: 0.5)
            XCTAssertEqual(field.frame.minY, words.minY, accuracy: 0.4, "turn \(turn): the words stay")
            XCTAssertEqual(under - group.frame.minY, 40, accuracy: 0.5, "what is under them comes up by the buttons' height")
            tap(field)
            XCTAssertTrue(bar.waitForExistence(timeout: 3))
            pause()
            XCTAssertEqual(field.frame.minY, words.minY, accuracy: 0.4, "turn \(turn): and as they come back")
            XCTAssertEqual(group.frame.minY, under, accuracy: 0.5)
        }
        // A press on one, or beside one, does not end the writing.
        for id in Self.buttons {
            element("notes-\(id)").tap()
            XCTAssertTrue(app.keyboards.firstMatch.exists, id)
        }
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }

    /// Long: the line being written stays in sight over the buttons, and they over the card's foot, at the edge of what one sees of the box.
    func testInALongDescriptionTheButtonsStayInSight() throws {
        openEditor()
        beginDescription()
        let bar = element("notesFormatBar"), confirm = app.buttons["editorConfirm"].firstMatch, pill = confirm.frame
        for line in 1...16 {
            app.typeText("line \(line)\n")
            pause(0.15)
        }
        pause()
        if !isPad { XCTAssertEqual(confirm.frame, pill, "however long it is") }
        XCTAssertLessThanOrEqual(field.frame.maxY, bar.frame.minY, "the description ends above them")
        XCTAssertLessThanOrEqual(bar.frame.maxY, confirm.frame.minY, "and they above the foot")
        checkTheSeven()
        shot("long")
        // Back to its beginning: first the words in their box, then the page (drawn by the box's icon), so that the box goes on under the
        // foot. The buttons do not.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3)).press(forDuration: 0.05, thenDragTo: field.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.95)))
        pause(1)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays while one scrolls")
        let icon = field.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.3)).withOffset(CGVector(dx: -26, dy: 0))
        icon.press(forDuration: 0.05, thenDragTo: icon.withOffset(CGVector(dx: 0, dy: 120)))
        pause(1)
        shot("long from its beginning")
        XCTAssertTrue(element("editorTitle").isHittable, "the title is in sight again")
        if app.frame.height < 900 { XCTAssertGreaterThan(field.frame.maxY, bar.frame.minY, "the words go on under them") }
        XCTAssertLessThanOrEqual(bar.frame.maxY, confirm.frame.minY)
        checkTheSeven()
        element("notes-bold").tap()
        XCTAssertTrue(element("notes-bold").isSelected, "and they work there")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }

    /// Quick add stands on the keyboard and can only grow upward. Its title, its words, the × and the pill keep their places all the same.
    func testInQuickAddNothingJumps() throws {
        launch()
        app.buttons["quickAddButton"].firstMatch.tap()
        let title = element("quickAddTitle"), notes = element("quickAddDescription"), bar = element("notesFormatBar")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Pack for the trip")
        pause()
        let save = app.buttons["quickAddSave"].firstMatch, pill = save.frame
        element("quickAddPlus").tap()
        app.buttons["Description"].firstMatch.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        pause(1)
        if !isPad { XCTAssertEqual(save.frame, pill, "the pill stays") }
        app.typeText("Passport")
        pause()
        checkTheSeven()
        shot("quick add")
        XCTAssertGreaterThanOrEqual(bar.frame.minY, notes.frame.maxY)
        XCTAssertLessThanOrEqual(bar.frame.minY - notes.frame.maxY, 11)
        let writing = (title: title.frame, notes: notes.frame, pill: save.frame)
        for turn in 1...2 {
            tap(title)
            pause()
            XCTAssertFalse(bar.exists)
            XCTAssertEqual(title.frame.minY, writing.title.minY, accuracy: 0.4, "turn \(turn): the title")
            XCTAssertEqual(notes.frame.minY, writing.notes.minY, accuracy: 0.4, "turn \(turn): the description")
            if !isPad { XCTAssertEqual(save.frame, writing.pill) }
            if turn == 1 { shot("quick add, the title again") }
            tap(notes)
            XCTAssertTrue(bar.waitForExistence(timeout: 3))
            pause()
            XCTAssertEqual(title.frame.minY, writing.title.minY, accuracy: 0.4, "turn \(turn): and back")
            XCTAssertEqual(notes.frame.minY, writing.notes.minY, accuracy: 0.4)
        }
        element("notes-bold").tap()
        app.typeText(" now")
        pause()
        XCTAssertEqual(notes.value as? String, "Passport now", "the writing goes on")
    }

    /// A shared task's editor is a card of its own, with the same box.
    func testASharedTasksDescriptionHasTheSameBox() throws {
        app.launchArguments += ["-seedSharedTasksSample", "YES"]
        app.launch()
        if !isPad { app.buttons["tab-today"].firstMatch.tap() }
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label BEGINSWITH 'Oat milk'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        for _ in 0..<4 where !row.isHittable || row.frame.maxY > app.frame.height - 160 { app.swipeUp(velocity: .slow); pause() }
        row.tap()
        XCTAssertTrue(element("editorTitle").waitForExistence(timeout: 5))
        pause(0.8)
        let title = element("editorTitle").frame
        beginDescription()
        app.typeText("Two cartons, from the shop\n- the blue one\nif they have it")
        pause()
        let bar = element("notesFormatBar"), group = element("editorGroupRow")
        XCTAssertGreaterThanOrEqual(bar.frame.minY, field.frame.maxY)
        XCTAssertLessThanOrEqual(bar.frame.maxY, group.frame.minY)
        // A sheet that doesn't take the whole height floats 8 pt off the screen's edges, a little smaller; with the keyboard it is whole.
        XCTAssertEqual(element("editorTitle").frame.minX, title.minX, accuracy: 5.5)
        checkTheSeven()
        shot("shared writing")
        app.buttons["editorConfirm"].firstMatch.tap()
        pause(1.2)
        row.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        pause(0.8)
        XCTAssertEqual(words, "Two cartons, from the shop\n•\tthe blue one\n•\tif they have it")
        XCTAssertFalse(bar.exists)
        shot("shared resting")
    }

    /// A description with everything in it, being written in and at rest, in the editor and in quick add.
    func testPictures() throws {
        openEditor()
        beginDescription()
        shot("editor empty")
        write()
        shot("editor writing")
        let written = words
        app.buttons["editorConfirm"].firstMatch.tap()
        pause(1.2)
        shot("the row")
        openTask()
        shot("editor resting")
        XCTAssertEqual(words, written.trimmingCharacters(in: .whitespaces), "all of it was saved")
        app.buttons["Close"].firstMatch.tap()
        pause(1)
        XCTAssertTrue(app.buttons["quickAddButton"].firstMatch.isHittable, "opened and closed: nothing to ask about")
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(element("quickAddTitle").waitForExistence(timeout: 5))
        pause()
        app.typeText("Pack for the trip")
        element("quickAddPlus").tap()
        app.buttons["Description"].firstMatch.tap()
        XCTAssertTrue(element("quickAddDescription").waitForExistence(timeout: 5))
        pause(1)
        shot("quick add empty")
        write()
        shot("quick add writing")
    }

    /// Typed as a person would, the styles by the buttons.
    private func write() {
        app.typeText("The plan for ")
        element("notes-bold").tap()
        app.typeText("Saturday")
        element("notes-bold").tap()
        app.typeText(", as ")
        element("notes-italic").tap()
        app.typeText("agreed")
        element("notes-italic").tap()
        app.typeText(":\n- Tickets, printed, for all four of us and the two who come later\n")
        app.typeText("The cooler\n\n1. Meet at the station\n")
        element("notes-underline").tap()
        app.typeText("Be on time")
        element("notes-underline").tap()
        app.typeText("\n\nMap: https://example.org/map ")
        pause()
    }
}
