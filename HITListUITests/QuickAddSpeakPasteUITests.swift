import XCTest

/// Brief 237 (round 44) on the iPhone's card: the pill as a microphone, with a script in the microphone's place (`-speechScript`; a
/// simulator would ask for the Mac's), and several pasted lines (`HITLIST_CLIPBOARD`).
final class QuickAddSpeakPasteUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "s237-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES"]
    }

    private func element(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openCard(_ script: String? = nil) {
        if let script { app.launchArguments += ["-speechScript", script] }
        app.launch()
        let inbox = app.buttons["tab-inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(element("quickAddTitle").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
    }

    func testATaskIsSpokenAndThePillAddsIt() {
        openCard("Buy|Buy milk|Buy milk tomorrow at 4 PM")
        let pill = element("quickAddSpeak"), height = element("quickAddCard").frame.height
        XCTAssertEqual(pill.label, "Speak a task")
        XCTAssertFalse(element("quickAddSave").exists)
        shot("phone 1 resting")
        pill.tap()
        XCTAssertTrue(pill.wait(for: \.label, toEqual: "Stop listening", timeout: 3))
        shot("phone 2 listening")
        XCTAssertTrue(element("quickAddTitle").wait(for: \.valueText, toEqual: "Buy milk tomorrow at 4 PM", timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays")
        shot("phone 3 words")
        XCTAssertEqual(element("quickAddCard").frame.height, height, accuracy: 0.5, "the card is no taller")
        pill.tap()
        let add = element("quickAddSave")
        XCTAssertTrue(add.waitForExistence(timeout: 3), "the arrow again")
        shot("phone 4 stopped")
        add.tap()
        XCTAssertTrue(app.buttons["Added to Inbox, Open"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Buy milk'")).firstMatch.exists)
    }

    func testItStopsByItself() {
        openCard("Buy milk")
        element("quickAddSpeak").tap()
        XCTAssertTrue(element("quickAddSave").waitForExistence(timeout: 6), "2.5 s after the last word")
        XCTAssertEqual(element("quickAddTitle").valueText, "Buy milk")
    }

    func testARefusedMicrophoneAndOneThatGetsReady() {
        openCard("refused")
        element("quickAddSpeak").tap()
        XCTAssertTrue(app.staticTexts["HITList isn’t allowed to use the microphone."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Settings…"].exists)
        shot("phone 5 refused")
        app.terminate()
        openCard("preparing")
        element("quickAddSpeak").tap()
        Thread.sleep(forTimeInterval: 0.6)
        shot("phone 6 getting ready")
        app.terminate()
        // A voice without a word yet.
        openCard(".")
        element("quickAddSpeak").tap()
        XCTAssertTrue(element("quickAddSpeak").wait(for: \.label, toEqual: "Stop listening", timeout: 3))
        Thread.sleep(forTimeInterval: 0.3)
        shot("phone 6 listening")
    }

    func testSeveralPastedLinesBecomeTasks() {
        app.launchEnvironment["HITLIST_CLIPBOARD"] = "- [ ] Lemons tomorrow\n- [ ] Call the plumber about the kitchen sink, the one that has been dripping since the summer\n- [ ] Candles\n- [ ] Napkins\n- [x] Rice"
        openCard()
        paste()
        let add = element("quickAddSeveral")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertEqual(add.label, "Add 4 tasks")
        Thread.sleep(forTimeInterval: 0.5)
        shot("phone 7 several")
        let card = element("quickAddCard").frame
        XCTAssertTrue(app.buttons["Don’t paste"].firstMatch.isHittable)
        for button in [add, element("quickAddKeepAsOne")] {
            XCTAssertTrue(button.isHittable, button.label)
            XCTAssertGreaterThanOrEqual(button.frame.minX - card.minX, 12)
            XCTAssertGreaterThanOrEqual(card.maxX - button.frame.maxX, 12)
        }
        add.tap()
        let undo = app.buttons["Added 4 tasks to Inbox, Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        shot("phone 8 added")
        let lemons = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lemons'")).firstMatch
        XCTAssertTrue(lemons.exists)
        undo.tap()
        XCTAssertTrue(lemons.waitForNonExistence(timeout: 5), "Undo")
    }

    func testKeepAsOne() {
        app.launchEnvironment["HITLIST_CLIPBOARD"] = "Lemons\nCandles\n"
        openCard()
        paste()
        XCTAssertTrue(element("quickAddKeepAsOne").waitForExistence(timeout: 5))
        element("quickAddKeepAsOne").tap()
        XCTAssertTrue(element("quickAddTitle").wait(for: \.valueText, toEqual: "Lemons Candles", timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertTrue(element("quickAddSave").exists, "the arrow: there is something to add")
    }

    /// The clipboard itself, as another app left it. Only where the simulator lets HITList paste: it answers the system's question with no
    /// before anybody sees it, and then the card says so.
    func testOneLineFromAnotherApp() throws {
        UIPasteboard.general.string = "Lemons tomorrow\n"
        openCard()
        paste()
        if element("quickAddNotice").waitForExistence(timeout: 2) {
            XCTAssertTrue(app.staticTexts["HITList can’t paste from other apps."].exists)
            shot("phone 9 paste refused")
            throw XCTSkip("this simulator lets nobody paste")
        }
        XCTAssertTrue(element("quickAddTitle").wait(for: \.valueText, toEqual: "Lemons tomorrow", timeout: 3))
    }

    private func paste() {
        element("quickAddPlus").tap()
        let paste = app.buttons["Paste"].firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 3), "the menu's first item")
        Thread.sleep(forTimeInterval: 0.4)
        shot("phone menu")
        paste.tap()
    }
}

private extension XCUIElement {
    var valueText: String { value as? String ?? "" }
}
