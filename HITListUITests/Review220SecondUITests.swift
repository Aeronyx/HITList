import XCTest

/// The second reading of brief 220 (2026-12-27), on 93384e99 and 9a04ac25, on an iPhone 16 (iOS 27.2): every test here fails there.
final class Review220SecondUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r220b-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-voiceOverRows", "YES"]
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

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

    /// Review Inbox, a title with a day in it that is a word. Its field opened, the day deleted by mistake and brought back with
    /// Undo, then Return. Nothing was changed, and nothing may come of it. SwiftUI's own field tells its owner about Undo as
    /// about any typing (`InboxProcessView.title`), so "friday" counts as typed: the task is dated Friday, called "Party", and
    /// gone from the review. 0.9.23 compared the two titles, found them the same and did nothing.
    func testUndoInReviewInboxSetsNoDate() throws {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        app.buttons["quickAddButton"].firstMatch.tap()
        let quickAdd = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(0.6)
        app.typeText("Party friday")
        pause(0.4)
        app.typeText(XCUIKeyboardKey.delete.rawValue) // "friday" kept as a word
        pause(0.4)
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(quickAdd.waitForNonExistence(timeout: 5))
        pause(1)
        app.buttons["viewOptions"].firstMatch.tap()
        let item = app.buttons["Review 1 unsorted…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let title = app.buttons["reviewTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Party friday")
        title.tap()
        pause(1.2)
        let field = [app.textViews.firstMatch, app.textFields.firstMatch].first { $0.exists } ?? app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "Party friday")
        for _ in "friday" { app.typeText(XCUIKeyboardKey.delete.rawValue) }
        pause(0.4)
        XCTAssertEqual(field.value as? String, "Party ")
        for _ in 0..<12 where field.value as? String != "Party friday" {
            app.typeKey("z", modifierFlags: .command)
            pause(0.3)
        }
        XCTAssertEqual(field.value as? String, "Party friday", "Undo: the title as it was")
        shot("r220b review inbox after undo")
        // Out of the field, to a button of the card, and out of the review.
        app.buttons["reviewPickDate"].firstMatch.tap()
        pause(1.2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        pause(1)
        shot("r220b review inbox left")
        for done in app.buttons.matching(NSPredicate(format: "label == 'Done'")).allElementsBoundByIndex.prefix(1) { done.tap() }
        pause(1.2)
        let rows = app.descendants(matching: .any).matching(identifier: "taskRow").allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(rows, ["Party friday"], "the title it had, and no day")
    }

    // MARK: The editor

    private var titleField: XCUIElement { app.descendants(matching: .any)["editorTitle"].firstMatch }
    private var notes: XCUIElement { app.descendants(matching: .any)["editorDescription"].firstMatch }
    private func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// The editor of a demo task.
    private func openEditor() {
        app.launchArguments += ["-seedDemoData", "YES"]
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'taskRow' AND label == 'Read the article Alex sent'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        pause(0.8)
    }

    /// The same, `words` written in its description, the caret at their end and the keyboard up.
    private func write(_ words: String) {
        openEditor()
        app.buttons["editorDescriptionPill"].firstMatch.tap()
        XCTAssertTrue(notes.waitForExistence(timeout: 3))
        pause(0.8)
        app.typeText(words)
        XCTAssertEqual(notes.value as? String, words)
        pause(1.5)
    }

    /// The caret taken by the finger and moved one letter, in a quarter of a second: a letter is 9 pt, so `Tap.wasATap` (10 pt,
    /// 0.4 s) calls it a tap, and `outcome` a tap on the caret: it goes back, and the menu opens. UIKit had moved it (the caret
    /// log: "uikit 44+0 before caret(…, 45) -> menu(at: 45)"); on v0.9.23 it stayed there.
    func testACaretMovedByOneLetterStaysWhereItWasPut() throws {
        write("alpha beta gamma delta epsilon zeta eta theta")
        let start = at(notes.frame.minX + 65, notes.frame.minY + 29) // the end of "eta theta", the second line
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: -9, dy: 0)), withVelocity: XCUIGestureVelocity(45),
                    thenHoldForDuration: 0)
        pause(1.2)
        app.typeText("|")
        XCTAssertEqual(notes.value as? String, "alpha beta gamma delta epsilon zeta eta thet|a", "one letter to the left")
    }

    /// A long description being written, its text flicked back, and a finger put on it to stop it. It stops, and nothing else: the
    /// caret stays at the end, where UIKit leaves it and v0.9.23 did. `CaretTaps` moves it under the finger (six of six, filmed:
    /// the text stood where the finger caught it), and the next letters land there. A finger that stops a scroll lasts less than
    /// 0.4 s and does not move, so `Tap.wasATap` takes it for a tap. Sent through XCTest's own event classes, a record for each
    /// finger: between two of XCUITest's gestures the text has always come to rest.
    func testAFingerThatStopsTheTextLeavesTheCaret() throws {
        write((101...360).map { "w\($0)" }.joined(separator: " ") + " end")
        try finger([(0, CGPoint(x: 230, y: 250))] + (1...8).map { (Double($0) / 60, CGPoint(x: 230, y: 250 + 12 * Double($0))) })
        pause(0.15)
        try finger([(0, CGPoint(x: 200, y: 260)), (0.06, CGPoint(x: 200, y: 260))])
        pause(1.3)
        shot("r220b after stopping the text")
        app.typeText("|")
        let text = notes.value as? String ?? ""
        XCTAssertTrue(text.hasSuffix("end|"), "at the end still, not \(text.range(of: "|").map { "after " + text[..<$0.lowerBound].suffix(9) } ?? "gone")")
    }

    /// Six sub-tasks added, "Add Sub-task" still with the keyboard, and the list pulled down to see the title again; then pulled a
    /// little further, as one does to be sure of the top, and let go. The editor jumps to its foot by itself and the title is out
    /// of sight (every pull that did not close the sheet, from 30 pt of a finger on). At the top a pull moves the sheet, the
    /// keyboard covers that much more of it, and `SubtaskChecklist` takes the smaller room (`new.seen < old.seen`, while
    /// `isAdding`) for a keyboard that comes up. On v0.9.23 the title stays in sight.
    func testTheTitleStaysInSightWhileAdding() throws {
        openEditor()
        app.buttons["addSubtask"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(1)
        for name in ["Socks", "Charger", "Passport", "Book", "Umbrella", "Keys"] {
            app.typeText(name + "\n")
            pause(0.4)
        }
        pause(1)
        try finger(pull(from: 150, by: 250, steps: 36, heldUntil: 1))
        pause(1.2)
        XCTAssertTrue(isTitleInSight, "the first pull brings the title into sight: \(titleField.frame)")
        // Slowly, and held before it is let go: a quick one closes the sheet, as it should.
        try finger(pull(from: 200, by: 60, steps: 24, heldUntil: 0.7))
        pause(1.5)
        shot("r220b pulled a little further at the top while adding")
        XCTAssertTrue(app.buttons["editorConfirm"].firstMatch.exists, "the editor is still open")
        XCTAssertTrue(isTitleInSight, "and its title still in sight: \(titleField.frame)")
    }

    /// A finger down the middle of the screen, a step every sixtieth of a second, held at the end.
    private func pull(from top: Double, by way: Double, steps: Int, heldUntil end: Double) -> [(Double, CGPoint)] {
        var path: [(Double, CGPoint)] = [(0, CGPoint(x: 200, y: top))]
        for step in 1...steps {
            let share = Double(step) / Double(steps)
            path.append((Double(step) / 60, CGPoint(x: 200, y: top + way * share)))
        }
        path.append((end, CGPoint(x: 200, y: top + way)))
        return path
    }

    /// Off the screen the title's frame is infinite, or empty.
    private var isTitleInSight: Bool {
        guard titleField.exists else { return false }
        let frame = titleField.frame
        return frame.minY.isFinite && frame.height > 1 && frame.minY > 100
    }

    /// The wrong name touched, and at once (within the quarter second the field left behind stays) the first one again: both
    /// renames end and the keyboard drops. The tap lands in the field left behind, whose focus ends the second name's rename
    /// (`SubtaskChecklist.onChange(of: focus)`), and `land()` then takes that field away too. From 0.36 s on it holds.
    func testBackAtOnceToTheNameJustLeft() throws {
        openEditor()
        app.buttons["addSubtask"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        pause(1)
        for name in ["Socks", "Charger", ""] {
            app.typeText(name + "\n")
            pause(0.5)
        }
        pause(1)
        app.buttons["Socks"].firstMatch.tap()
        pause(1.5)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        let first = app.buttons["Mark Socks done"].firstMatch.frame.midY, second = app.buttons["Mark Charger done"].firstMatch.frame.midY
        try finger([(0, CGPoint(x: 120, y: second)), (0.02, CGPoint(x: 120, y: second))])
        try finger([(0, CGPoint(x: 120, y: first)), (0.02, CGPoint(x: 120, y: first))])
        pause(1.5)
        shot("r220b back at once")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard is up for the name touched last")
    }

    /// Quick add's sub-task lines typed as fast as XCTest types, some 60 keys a second: "Socks", "HatChar", "gerBo", "okKeys".
    /// After Return the next line has the keyboard about 40 ms later (simulator, Debug), and the letters struck meanwhile stay in
    /// the line that was left. Four of four, on v0.9.23 too. The editor's "Add Sub-task" keeps the keyboard at Return and has all
    /// of them right. No hand types this fast; a phone that is busy for a moment does the same to one that does not.
    func testQuickAddsSubtaskLinesTypedFastStayWhole() throws {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["quickAddTitle"].firstMatch.waitForExistence(timeout: 5))
        pause(0.8)
        app.typeText("Pack")
        app.descendants(matching: .any)["quickAddPlus"].firstMatch.tap()
        pause(0.6)
        app.buttons["Sub-tasks"].firstMatch.tap()
        pause(1.2)
        app.typeText("Socks\nHat\nCharger\nBook\nKeys")
        pause(0.8)
        // Left for after 1.0 by the supervisor: the line with the keyboard would have to become the next one, as the editor's does,
        // which gives the card's lines an identity of their own (in the stored draft too).
        XCTExpectFailure("quick add's sub-task lines at a machine's speed", strict: false)
        XCTAssertEqual(app.textFields.allElementsBoundByIndex.map { $0.value as? String }, ["Socks", "Hat", "Charger", "Book", "Keys"])
    }

    /// One finger: where it is when, from coming down to lifting.
    private func finger(_ points: [(TimeInterval, CGPoint)]) throws {
        typealias InitPath = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias InitRecord = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>
        typealias Send = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
        typealias Alloc = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>
        func method<T>(_ of: AnyClass, _ name: String, _ type: T.Type) throws -> (Selector, T) {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(of, selector) else { throw XCTSkip("XCTest has no \(name) here") }
            return (selector, unsafeBitCast(method_getImplementation(method), to: type))
        }
        guard let pathClass = NSClassFromString("XCPointerEventPath"), let recordClass = NSClassFromString("XCSynthesizedEventRecord") else {
            throw XCTSkip("XCTest has no event classes here")
        }
        let alloc = NSSelectorFromString("alloc")
        func new(_ kind: AnyClass) -> AnyObject {
            unsafeBitCast(method_getImplementation(class_getClassMethod(kind, alloc)!), to: Alloc.self)(kind, alloc).takeUnretainedValue()
        }
        let start = try method(pathClass, "initForTouchAtPoint:offset:", InitPath.self)
        let move = try method(pathClass, "moveToPoint:atOffset:", Move.self), lift = try method(pathClass, "liftUpAtOffset:", Lift.self)
        let make = try method(recordClass, "initWithName:interfaceOrientation:", InitRecord.self)
        let send = try method(recordClass, "synthesizeWithError:", Send.self)
        let record = make.1(new(recordClass), make.0, "finger", 1).takeUnretainedValue()
        let path = start.1(new(pathClass), start.0, points[0].1, points[0].0).takeUnretainedValue()
        for (time, point) in points.dropFirst() { move.1(path, move.0, point, time) }
        lift.1(path, lift.0, points[points.count - 1].0)
        _ = record.perform(NSSelectorFromString("addPointerEventPath:"), with: path)
        var error: NSError?
        XCTAssertTrue(send.1(record, send.0, &error), String(describing: error))
    }
}
