import XCTest
import UIKit

/// Brief 185 on the iPhone (George, 2026-12-01: "I said 'tomorrow at four' to my Stream ring and it got the 'Tomorrow' part
/// but it didn't give the task a time"): in the quick-add card, "Call mom tomorrow at four thirty" lights "at four thirty"
/// and the Reminder chip shows the time; a tap on the highlight makes the words plain again and the time goes; Add saves the
/// words in the title, due tomorrow with no time. Pictures land in the .xcresult, and in `TEST_RUNNER_HITLIST_SHOTS_DIR` when
/// set. Each launch has a store and settings of its own, sync off, no tips.
final class SpokenHourUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r185-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
        app.launch()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "the phone's card")
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 30), "the app is up")
    }

    func testAnHourSaidInWordsLights() {
        openQuickAdd()
        let typed = "Call mom tomorrow at four thirty"
        app.typeText(typed)
        let chip = app.buttons["quickAddReminderChip"].firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the Reminder chip")
        XCTAssertTrue(chip.wait(for: \.label, toEqual: "Reminder: \(time(16, 30))", timeout: 5), "lit: the time \(chip.label)")
        XCTAssertTrue(element("quickAddDateChip").label.contains("Tomorrow"), element("quickAddDateChip").label)
        shot("185-1 at four thirty lit")
    }

    /// A time with no day beside it is a highlight of its own (a day right beside it shares its box, and a tap on the box
    /// switches both off, as with digits).
    func testATapMakesTheWordsPlainAgain() {
        openQuickAdd()
        let typed = "Call mom at four thirty"
        app.typeText(typed)
        let chip = app.buttons["quickAddReminderChip"].firstMatch
        XCTAssertTrue(chip.wait(for: \.label, toEqual: "Reminder: \(time(16, 30))", timeout: 5), "lit: the time \(chip.label)")

        // The highlight is the text's last words: a tap on them, from their end back, until the time goes.
        XCTAssertTrue(tapHighlight(endingText: typed, words: "at four thirty", until: { chip.label == "Reminder: none" }),
                      "a tap on the highlight makes the words plain: \(chip.label)")
        XCTAssertEqual(title.value as? String, typed, "the words as typed, nothing deleted")
        shot("185-2 tapped plain")

        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Add closes the card")
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@", "Call mom at four thirty")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the words kept in the title")
    }

    func testTheTimeSaidInWordsIsSaved() {
        openQuickAdd()
        app.typeText("Call the dentist tomorrow at four")
        let chip = app.buttons["quickAddReminderChip"].firstMatch
        XCTAssertTrue(chip.wait(for: \.label, toEqual: "Reminder: \(time(16, 0))", timeout: 5), chip.label)
        app.buttons["quickAddSave"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "Add closes the card")
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@", "Call the dentist")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the title without \"at four\"")
        shot("185-3 saved")
    }

    // MARK: Helpers

    private var title: XCUIElement { element("quickAddTitle") }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// The time as this device writes it ("4:30 PM" or "16:30"), as the Reminder chip does.
    private func time(_ hour: Int, _ minute: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Taps the field over `words`, which end `text`, at points from their end back to their start (the field's font
    /// measured here is close, not exact), until `done`; whether it came.
    private func tapHighlight(endingText text: String, words: String, until done: () -> Bool) -> Bool {
        let font = UIFont(name: "Inter-Bold", size: 15) ?? .boldSystemFont(ofSize: 15)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        let lead = width - (words as NSString).size(withAttributes: [.font: font]).width
        let frame = title.frame
        for fraction in stride(from: 0.92, through: 0.2, by: -0.12) {
            let x = 5 + lead + (width - lead) * fraction
            title.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: frame.height / 2)).tap()
            pause(0.6)
            if done() { return true }
        }
        return false
    }

    /// The Inbox's quick-add card (no day of its own), the keyboard up.
    private func openQuickAdd() {
        app.buttons["tab-inbox"].firstMatch.tap()
        pause(1)
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the card")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard")
        pause(0.8)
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
