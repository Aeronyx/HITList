import XCTest

/// The review of brief 220 (2026-12-27): what changed for the worse under a finger. Every test here failed on 3c4f284e and
/// passed on v0.9.23, on an iPhone 16 (iOS 27.2). A letter typed after a gesture says where the caret was.
final class Review220UITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r220-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private var titleField: XCUIElement { app.descendants(matching: .any)["editorTitle"].firstMatch }
    private var notes: XCUIElement { app.descendants(matching: .any)["editorDescription"].firstMatch }
    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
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

    private func openEditor() {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Read the article Alex sent'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 5), "the editor")
        pause(0.8)
    }

    /// The description holds `words`, the caret at their end.
    private func write(_ words: String) {
        app.buttons["editorDescriptionPill"].firstMatch.tap()
        XCTAssertTrue(notes.waitForExistence(timeout: 3))
        pause(0.8)
        app.typeText(words)
        XCTAssertEqual(notes.value as? String, words)
        pause(1.5)
    }

    /// How many letters stand before a "|" typed now.
    private func caret() throws -> Int {
        app.typeText("|")
        let text = try XCTUnwrap(notes.value as? String), mark = try XCTUnwrap(text.firstIndex(of: "|"), text)
        return text.distance(from: text.startIndex, to: mark)
    }

    /// The sub-task field, and where the footer begins (the top of its button), read from one picture of the screen with the
    /// keyboard up and everything at rest: a simulator that has seen a hardware keyboard puts its own away while the test types,
    /// and the footer and the list move with it.
    private func fieldOverKeyboard() throws -> (CGRect, CGFloat) {
        func find(_ snapshot: XCUIElementSnapshot, _ isIt: (XCUIElementSnapshot) -> Bool) -> CGRect? {
            if isIt(snapshot) { return snapshot.frame }
            for child in snapshot.children { if let found = find(child, isIt) { return found } }
            return nil
        }
        var last: (CGRect, CGFloat)?
        for _ in 0..<40 {
            let screen = try app.snapshot()
            if let keyboard = find(screen, { $0.elementType == .keyboard }), keyboard.minY < screen.frame.height - 200,
               let field = find(screen, { $0.identifier == "subtaskField" }), let foot = find(screen, { $0.identifier == "editorConfirm" }),
               foot.maxY < keyboard.minY + 60 {
                if let last, last == (field, foot.minY) { return last }
                last = (field, foot.minY)
            } else {
                last = nil
            }
            pause(0.15)
        }
        return try XCTUnwrap(last, "the field over the keyboard, at rest")
    }

    /// Sub-tasks added one after another: the field is in sight for each. Return keeps the keyboard now, so nothing scrolls
    /// the list to the field any more: from the third on it is under the footer and the keyboard, and one types blind.
    /// (`SubtaskChecklist.addRow` on iOS, `SubtaskLineField`; 0.9.23's field took the keyboard again at each Return, and
    /// SwiftUI scrolled to it.)
    func testTheSubtaskFieldStaysInSightAsSubtasksAreAdded() throws {
        openEditor()
        app.buttons["addSubtask"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(1)
        for name in ["Socks", "Charger", "Passport", "Book"] {
            app.typeText(name)
            let (line, foot) = try fieldOverKeyboard()
            XCTAssertLessThan(line.maxY, foot, "“\(name)” is typed in sight: above the footer, not under it or the keyboard")
            if name == "Book" { shot("r220 the fourth sub-task being typed") }
            app.typeText("\n")
            pause(0.6)
        }
        // An empty Return closes the field; opened again on the longer list, it comes up over the keyboard.
        app.typeText("\n")
        pause(1.2)
        let add = app.buttons["addSubtask"].firstMatch
        if !add.isHittable { app.swipeUp(velocity: .slow); pause(0.6) }
        add.tap()
        pause(1.5)
        app.typeText("Umbrella")
        let (line, foot) = try fieldOverKeyboard()
        XCTAssertLessThan(line.maxY, foot, "opened again: in sight")
        shot("r220 the field opened again")
        app.typeText("\n")
        pause(0.6)
        for name in ["Socks", "Charger", "Passport", "Book", "Umbrella"] {
            XCTAssertTrue(app.buttons[name].firstMatch.exists, "“\(name)” was added whole")
        }
    }

    /// A word underlined in red: one tap puts the caret at the letter, as anywhere else, and two offer its spelling. UIKit
    /// offers it at the first tap by selecting the whole word, which is what George asked not to have ("selecting the text of
    /// the task to edit kept selecting a word instead of initially placing my cursor", 2026-12-26). (The review of brief 220
    /// wanted the offer at the first tap; the supervisor ruled for the caret.)
    func testAMisspelledWordTakesTheCaretAndOffersItsSpellingAtTwoTaps() throws {
        openEditor()
        write("alpha recieve and more words")
        pause(1.5)
        let word = at(notes.frame.minX + 75, notes.frame.minY + 10)
        word.tap()
        pause(1.5)
        let place = try caret()
        XCTAssertTrue((7...12).contains(place), "one tap: a caret inside “recieve”, not the word selected: \(notes.value ?? "")")
        XCTAssertEqual((notes.value as? String)?.count, "alpha recieve and more words".count + 1, "and nothing replaced")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(notes.value as? String, "alpha recieve and more words")
        pause(2)
        word.doubleTap()
        // Over the text, not in the keyboard's bar of suggestions.
        let offer = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'receive'"))
        pause(1.5)
        shot("r220 two taps on a misspelled word")
        let top = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : app.frame.maxY
        let offers = offer.allElementsBoundByIndex.filter { $0.frame.maxY < top - 50 }
        XCTAssertFalse(offers.isEmpty, "“receive” is offered beside the word")
    }

    /// The loupe: held still until it shows, moved a few letters along, lifted. The caret is where the finger left it, which
    /// is what the loupe is for. The tap recognizer takes the whole gesture for a tap (it has no time limit and allows some
    /// 40 pt), and `settle` puts the caret back where the finger first came down.
    func testTheLoupeLeavesTheCaretWhereTheFingerLeftIt() throws {
        openEditor()
        write("alpha beta gamma delta epsilon zeta eta theta")
        let start = at(notes.frame.minX + 40, notes.frame.minY + 10) // the end of "alpha"
        start.press(forDuration: 1.0, thenDragTo: start.withOffset(CGVector(dx: 30, dy: 0)), withVelocity: XCUIGestureVelocity(200),
                    thenHoldForDuration: 0.1)
        pause(1)
        shot("r220 after the loupe")
        XCTAssertGreaterThan(try caret(), 6, "inside “beta”, 30 pt on: \(notes.value ?? "")")
    }

    /// The caret taken by the finger and moved a few letters (Apple's own way to put it between two letters): it stays where
    /// it was let go. `outcome` calls it a tap on the caret (the finger came down on it), so the caret goes back to where it
    /// was and the edit menu opens on it.
    func testACaretMovedByTheFingerStaysWhereItWasPut() throws {
        openEditor()
        write("alpha beta gamma delta epsilon zeta eta theta")
        // The end of the second line, "eta theta": where the caret is after typing.
        let start = at(notes.frame.minX + 65, notes.frame.minY + 29)
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: -30, dy: 0)), withVelocity: XCUIGestureVelocity(150),
                    thenHoldForDuration: 0.1)
        pause(1.2)
        shot("r220 after moving the caret")
        XCTAssertLessThan(try caret(), 44, "30 pt to the left of the end (45): \(notes.value ?? "")")
    }

    /// The description written, then two taps on one of its words, to put another in its place: the word is selected, and
    /// typing replaces it. The first tap's turn (`tapped`, `DispatchQueue.main.async`) comes only after UIKit has selected the
    /// word with the second, and `settle` puts a caret inside it: "alpha beXta" (every one of five runs; the caret log says
    /// "uikit 6+4 before caret(…, 22) -> place(8)"). A single tap in the text first hides it, and the title did not show it,
    /// which is why `testADoubleTapSelectsAndATapOnTheCaretBringsTheMenu` passes.
    func testTwoTapsRightAfterTypingSelectTheWord() throws {
        openEditor()
        write("alpha beta gamma delta")
        at(notes.frame.minX + 60, notes.frame.minY + 10).doubleTap()
        pause(1.2)
        shot("r220 two taps on beta after typing")
        app.typeText("X")
        XCTAssertEqual(notes.value as? String, "alpha X gamma delta", "“beta” was selected, and X took its place")
    }
}
