import XCTest

/// The label that hides a task from Claude, on the iPhone (round 45, brief 244): told apart as it is typed in quick add and in the editor's
/// title, on its chip and in the labels card, a lock at the end of a row's title (round 46), and a label like any other while Claude
/// integration is off.
final class HiddenLabelUITests: XCTestCase {
    private let app = XCUIApplication()
    private let suffix = "label-\(UUID().uuidString.prefix(8))"

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = suffix
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    /// A chip by what VoiceOver says for it.
    private func chip(_ words: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", words)).firstMatch }
    private func pause(_ seconds: TimeInterval = 0.8) { Thread.sleep(forTimeInterval: seconds) }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The settings of a side store carry its name.
    private func launch(integration: String, voiceOverRows: String = "YES") {
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", voiceOverRows,
                               "-claude.allowed.\(suffix)", integration, "-claude.mode.\(suffix)", "allExcept"]
        app.launch()
        guard UIDevice.current.userInterfaceIdiom != .pad else { return }
        let inbox = app.buttons["tab-inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
    }

    private func typeIntoQuickAdd(_ words: String) {
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(element("quickAddTitle").waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(words)
        pause()
    }

    private func row(_ title: String) -> XCUIElement {
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), title)
        for _ in 0..<4 where !row.isHittable || row.frame.maxY > app.frame.height - 160 { app.swipeUp(velocity: .slow); pause() }
        return row
    }

    func testItIsToldApartWhereverItIsShown() {
        launch(integration: "YES")
        typeIntoQuickAdd("Call the doctor @errands @private")
        let hiding = chip("Labels: private, hidden from Claude"), bar = element("quickAddOptionBar")
        XCTAssertTrue(hiding.waitForExistence(timeout: 3), "a chip of its own")
        XCTAssertTrue(chip("Labels: errands").exists, "beside the other label's")
        XCTAssertGreaterThanOrEqual(hiding.frame.minX, bar.frame.minX - 0.5, "whole in the row")
        XCTAssertLessThanOrEqual(hiding.frame.maxX, bar.frame.maxX + 0.5)
        shot("label in quick add")
        app.buttons["quickAddSave"].firstMatch.tap()
        pause(1.5)

        let row = row("Call the doctor")
        XCTAssertTrue((row.value as? String ?? "").contains("hidden from Claude"), "\(row.value ?? "")")
        shot("label in a row")
        row.tap()
        XCTAssertTrue(element("editorTitle").waitForExistence(timeout: 5))
        pause()
        XCTAssertTrue(element("popoutHiddenLabelChip").exists, "and in the editor")
        shot("label in the editor")
        element("popoutLabelsChip").tap()
        pause()
        shot("label in the labels card")
    }

    /// The row has the lock and not the label: at the right end of the title's first line, in the same column whatever the row, and no title
    /// runs under it.
    func testTheLockEndsTheTitlesLine() {
        launch(integration: "YES", voiceOverRows: "NO")
        let titles = ["Write to the landlord", "Call the doctor", "Ask the clinic for the results of the last two visits and have them sent on"]
        for (title, rest) in zip(titles, ["@private p1", "@errands @private tomorrow 9am #Home p1", "@private today #Health p1"]) {
            typeIntoQuickAdd("\(title) \(rest)")
            let save = app.buttons["quickAddSave"].firstMatch
            save.waitUntilStill() // the keyboard may still be on its way up
            save.tap()
            XCTAssertTrue(element("quickAddTitle").waitForNonExistence(timeout: 5), title)
        }
        pause(5) // and the toast has gone
        shot("rows with the lock")
        let locks = app.images.matching(NSPredicate(format: "label == 'Hidden from Claude'")).allElementsBoundByIndex.map(\.frame)
        XCTAssertEqual(locks.count, 3, "one for each, and none on the others: \(locks)")
        XCTAssertFalse(app.staticTexts["@private"].exists, "the label is not written out")
        XCTAssertTrue(app.staticTexts["@errands"].firstMatch.exists, "another one is")
        for lock in locks { XCTAssertEqual(lock.midX, locks[0].midX, accuracy: 0.5, "one column") }
        for title in titles {
            let words = app.staticTexts[title].firstMatch.frame
            guard let lock = locks.first(where: { words.minY - 2 < $0.midY && $0.midY < words.minY + 24 }) else { XCTFail("\(title) \(words): \(locks)"); continue }
            XCTAssertLessThanOrEqual(words.maxX, lock.minX - 4, "\(title) ends before it")
            XCTAssertEqual(lock.midY, words.minY + 10.5, accuracy: 1, "\(title): level with its first line")
        }
        // Right above the Group's dot, whose name ends 4 pt and half a dot before it.
        let home = app.staticTexts.matching(identifier: "Home").allElementsBoundByIndex.map(\.frame).first { $0.minY > locks[1].minY - 200 }
        if let home { XCTAssertEqual(locks[0].midX, home.maxX + 4 + 6, accuracy: 1, "above the dot") }
    }

    func testTypedInTheEditorsTitle() {
        launch(integration: "YES")
        row("Read the article Alex sent").tap()
        let title = element("editorTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        pause()
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText(" @private")
        pause()
        XCTAssertTrue(chip("Labels: private, hidden from Claude").waitForExistence(timeout: 3))
        shot("label typed in the editor")
    }

    func testWithIntegrationOffItIsALabelLikeAnyOther() {
        launch(integration: "NO")
        typeIntoQuickAdd("Call the doctor @errands @private")
        XCTAssertTrue(chip("Labels: errands, private").waitForExistence(timeout: 3), "one chip for both")
        XCTAssertFalse(chip("Labels: private, hidden from Claude").exists)
        shot("label with integration off")
    }
}
