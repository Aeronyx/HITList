import XCTest

/// Brief 220 (George, 2026-12-26): "editing a task was a bit frustrating; the keyboard kept bobbing up and down based on
/// the current focus, and selecting the text of the task to edit kept selecting a word instead of initially placing my
/// cursor somewhere that I wanted to edit."
///
/// A letter typed after a tap says where the caret was: nothing else about a caret can be read from outside.
final class EditorSteadyUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "steady-\(UUID().uuidString.prefix(8))"
        if ProcessInfo.processInfo.environment["HITLIST_CARET_LOG"] != nil { app.launchEnvironment["HITLIST_CARET_LOG"] = "1" }
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private static let title = "Read the article Alex sent"

    private var titleField: XCUIElement { app.descendants(matching: .any)["editorTitle"].firstMatch }
    private var description_: XCUIElement { app.descendants(matching: .any)["editorDescription"].firstMatch }

    private func openEditor(launching: Bool = true) {
        if launching {
            app.launch()
            let inbox = app.buttons["tab-inbox"]
            XCTAssertTrue(inbox.waitForExistence(timeout: 30))
            inbox.tap()
        }
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'taskRow' AND label == %@", Self.title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 5), "the editor")
        Thread.sleep(forTimeInterval: 0.7)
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

    /// Taps `field` at `x` (a share of its width) and types a mark there; the letters before the mark.
    private func mark(_ field: XCUIElement, at x: CGFloat, y: CGFloat = 0.4, with letter: String) -> Int? {
        field.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
        Thread.sleep(forTimeInterval: 0.7)
        app.typeText(letter)
        guard let text = field.value as? String, let place = text.range(of: letter) else { return nil }
        return text.distance(from: text.startIndex, to: place.lowerBound)
    }

    /// The caret lands under the finger on the first tap (the keyboard still down) and on the next ones, inside a word as
    /// well as at its ends.
    func testATapPutsTheCaretUnderTheFinger() throws {
        openEditor()
        var last = -1
        // Across "Read the article": each tap a little further along must land further along.
        for (x, letter) in [(0.10, "1"), (0.19, "2"), (0.29, "3"), (0.38, "4"), (0.47, "5")] as [(CGFloat, String)] {
            let place = try XCTUnwrap(mark(titleField, at: x, with: letter), "the mark \(letter)")
            XCTAssertGreaterThan(place, last, "the tap at \(x) lands after the one before it: \(titleField.value ?? "")")
            last = place
        }
        let text = try XCTUnwrap(titleField.value as? String)
        print("STEADY caret \(text)")
        // UIKit alone puts every one of these beside a space or at an end of the title.
        let letters = Array(text)
        let inside = letters.indices.filter { i in
            letters[i].isNumber && i > 0 && i < letters.count - 1 && letters[i - 1] != " " && letters[i + 1] != " "
        }.count
        XCTAssertGreaterThanOrEqual(inside, 3, "inside words, not only at their edges: \(text)")
        shot("220 marks where the taps landed")
    }

    /// The same in the description: inside a word, and at the end for a tap past the last one.
    func testATapInTheDescriptionPutsTheCaretUnderTheFinger() throws {
        openEditor()
        app.buttons["editorDescriptionPill"].firstMatch.tap()
        XCTAssertTrue(description_.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.8)
        app.typeText("Notes about the paper")
        XCTAssertEqual(description_.value as? String, "Notes about the paper")
        var last = -1
        for (x, letter) in [(0.06, "1"), (0.21, "2"), (0.43, "3")] as [(CGFloat, String)] {
            let place = try XCTUnwrap(mark(description_, at: x, y: 0.5, with: letter), "the mark \(letter)")
            XCTAssertGreaterThan(place, last, "the tap at \(x): \(description_.value ?? "")")
            last = place
        }
        _ = mark(description_, at: 0.95, y: 0.5, with: "4")
        let text = try XCTUnwrap(description_.value as? String)
        print("STEADY description \(text)")
        XCTAssertTrue(text.hasSuffix("4"), "a tap past the text is its end: \(text)")
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        Thread.sleep(forTimeInterval: 0.7)
        _ = mark(description_, at: 0.95, y: 0.5, with: "5")
        XCTAssertTrue((description_.value as? String ?? "").hasSuffix("5"), "coming from the title too: \(description_.value ?? "")")
    }

    /// A double tap still selects the word, and a tap on the caret still brings the menu with Paste in it.
    func testADoubleTapSelectsAndATapOnTheCaretBringsTheMenu() throws {
        openEditor()
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4)).tap()
        Thread.sleep(forTimeInterval: 1.2)
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.38, dy: 0.4)).doubleTap()
        Thread.sleep(forTimeInterval: 0.9)
        app.typeText("X")
        XCTAssertEqual(titleField.value as? String, "Read the X Alex sent", "the word was selected, and typing replaced it")

        UIPasteboard.general.string = "pasted"
        let spot = titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.4))
        spot.tap()
        Thread.sleep(forTimeInterval: 1.2)
        spot.tap()
        let command = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste' OR label == 'Select All'")).firstMatch
        let shown = command.waitForExistence(timeout: 3)
        shot("220 the menu on the caret")
        XCTAssertTrue(shown, "a second tap on the caret brings the edit menu")
    }

    /// The editor stands still from the moment the keyboard is up: the fields, the chips and their cards take turns, the
    /// title stays where it is, and each field keeps the keyboard it was given.
    func testTheEditorStandsStillWhileItIsEdited() throws {
        openEditor()
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        let place = titleField.frame
        func still(_ step: String) {
            Thread.sleep(forTimeInterval: 0.7)
            XCTAssertEqual(titleField.frame.minY, place.minY, accuracy: 1, "\(step): the title stays where it is")
            XCTAssertEqual(titleField.frame.minX, place.minX, accuracy: 1, "\(step): and the sheet as wide")
        }

        app.buttons["editorDescriptionPill"].firstMatch.tap()
        XCTAssertTrue(description_.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.8)
        app.typeText("Notes")
        XCTAssertEqual(description_.value as? String, "Notes", "typing after the Description pill lands in the description")
        XCTAssertEqual(titleField.value as? String, Self.title, "and not in the title")
        still("the description")

        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.4)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        app.typeText("!")
        XCTAssertEqual(titleField.value as? String, Self.title + "!", "back in the title by a tap")
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        description_.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        app.typeText("x")
        XCTAssertEqual(description_.value as? String, "Notesx", "and in the description by a tap")
        still("the fields in turn")

        app.buttons["popoutPriorityChip"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard steps aside for a chip's card")
        still("the priority card")
        shot("220 the priority card")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'P2' OR label CONTAINS 'Priority 2'")).firstMatch.tap()
        still("a priority picked")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "and does not come back by itself after the pick")

        // The date menu is a sheet of its own in front of the editor (brief 242): the editor is measured again once it has gone.
        app.descendants(matching: .any)["popoutDateRow"].firstMatch.tap()
        let tomorrow = app.buttons["dateChoice-tomorrow"].firstMatch
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5), "the date menu")
        Thread.sleep(forTimeInterval: 0.7)
        shot("220 the date menu")
        tomorrow.tap()
        XCTAssertTrue(tomorrow.waitForNonExistence(timeout: 5))
        still("a date picked")
        shot("220 after the picks")

        app.buttons["addSubtask"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the sub-task field brings the keyboard")
        // At a machine's speed: Return used to let the keyboard go for a moment, and "Charger" arrived as "er".
        app.typeText("Socks\nCharger\n")
        for name in ["Socks", "Charger"] {
            let line = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 3), "\(name), every letter of it")
        }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays for the next one")
        XCTAssertEqual(titleField.frame.minX, place.minX, accuracy: 1, "the sheet as wide; its list has scrolled to the field")
        shot("220 sub-tasks")
    }

    /// Waits until the keyboard is up and the editor at rest over it: a simulator that has seen a hardware keyboard puts its own
    /// away while a test types, and a tap aimed meanwhile lands a row off.
    private func settle() {
        var last = CGRect.zero
        for _ in 0..<40 {
            let now = app.buttons["editorConfirm"].firstMatch.frame
            if app.keyboards.firstMatch.exists, now == last { return }
            last = now
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    /// From one sub-task's title to another's: the second is the one being renamed, the keyboard still up. Until 1.0 leaving the
    /// first ended the second's rename too, and the keyboard dropped.
    func testATapOnAnotherSubtaskRenamesThatOne() throws {
        openEditor()
        app.buttons["addSubtask"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        settle()
        app.typeText("Alpha\nBeta\n")
        settle()
        app.buttons["Alpha"].firstMatch.tap()
        settle()
        app.typeText(" one")
        settle()
        app.buttons["Beta"].firstMatch.tap()
        settle()
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard is up for the second")
        app.typeText(" two\n")
        let names = app.descendants(matching: .any).matching(identifier: "subtaskRow").allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(app.buttons["Alpha one"].firstMatch.waitForExistence(timeout: 3), "the first landed whole: \(names)")
        XCTAssertTrue(app.buttons["Beta two"].firstMatch.waitForExistence(timeout: 3), "and so did the second: \(names)")
    }

    /// The editor raised by the keyboard still closes with one swipe down when nothing was typed.
    func testOneSwipeClosesTheRaisedEditor() throws {
        openEditor()
        titleField.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.buttons["popoutPriorityChip"].firstMatch.tap() // the keyboard goes, the sheet stays up
        Thread.sleep(forTimeInterval: 0.8)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)).tap() // the card goes
        Thread.sleep(forTimeInterval: 0.8)
        let top = titleField.frame.minY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: app.frame.midX, dy: top - 58))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.midX, dy: app.frame.height * 0.8)),
                   withVelocity: XCUIGestureVelocity(1200), thenHoldForDuration: 0)
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 3), "one swipe down closes it")
    }
}
