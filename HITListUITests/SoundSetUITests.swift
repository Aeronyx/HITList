import XCTest

/// Brief 245 on an iPhone: Settings → Extras → Sound set chooses both sounds, the rows under it say which they are, and a
/// sound chosen by itself leaves a mix that is neither set. Unheard (`-muteSounds YES`): the simulator plays through the Mac.
final class SoundSetUITests: XCTestCase {
    private var app: XCUIApplication!

    // What the two shots and the two loads are called now. `dev/sounds/cartoon.py --install` writes these four lines.
    private let shot = "Ricochet"
    private let whiz = "Bullseye"
    private let load = "Load"
    private let pump = "Double drop"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "sounds-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "-muteSounds", "YES", "-initialTab", "inbox"]
        app.launch()
    }

    func testTheSetChoosesBothSoundsAndTheRowsSayWhich() {
        let gear = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 15))
        gear.tap()
        let extras = app.descendants(matching: .any)["settings-page-extras"].firstMatch
        XCTAssertTrue(extras.waitForExistence(timeout: 5))
        extras.tap()

        let completing = app.buttons["settings-completionSound"].firstMatch, adding = app.buttons["settings-addSound"].firstMatch
        let flipping = app.buttons["settings-flipSound"].firstMatch
        let hitlist = segment("HITList"), classic = segment("Classic")
        XCTAssertTrue(completing.waitForExistence(timeout: 5))
        XCTAssertTrue(hitlist.isSelected, "HITList's own sounds are the default")
        XCTAssertFalse(classic.isSelected)
        says(completing, shot)
        says(adding, load)
        says(flipping, "Click")
        snapshot("1 The sound set")

        classic.tap()
        says(completing, "Bubble")
        says(adding, "Drop")
        says(flipping, "Click")
        XCTAssertTrue(classic.isSelected)
        snapshot("2 Classic")

        // One of them by itself: the list of its sounds, and neither set.
        completing.tap()
        let other = app.buttons[whiz].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Play \(whiz)"].firstMatch.exists)
        other.tap()
        says(completing, whiz)
        XCTAssertFalse(hitlist.isSelected || classic.isSelected, "\(whiz) with Drop is a mix")
        snapshot("3 A mix, with the list open")
        adding.tap()
        let otherLoad = app.buttons[pump].firstMatch
        XCTAssertTrue(otherLoad.waitForExistence(timeout: 3))
        otherLoad.tap()
        says(adding, pump)
        XCTAssertTrue(hitlist.isSelected, "\(whiz) and \(pump) are HITList's own as well")

        hitlist.tap()
        says(completing, shot)
        says(adding, load)
        flipping.tap()
        let safety = app.buttons["Safety catch"].firstMatch
        XCTAssertTrue(safety.waitForExistence(timeout: 3))
        safety.tap()
        says(flipping, "Safety catch")
        XCTAssertTrue(hitlist.isSelected, "the switch's click belongs to neither set")
        snapshot("4 HITList again, and the safety catch")
    }

    private func segment(_ name: String) -> XCUIElement {
        app.descendants(matching: .any)["settings-soundSet"].firstMatch.buttons[name].firstMatch
    }

    private func says(_ row: XCUIElement, _ sound: String, line: UInt = #line) {
        let said = expectation(for: NSPredicate(format: "label CONTAINS %@", sound), evaluatedWith: row)
        XCTAssertEqual(XCTWaiter().wait(for: [said], timeout: 5), .completed, "the row says \(sound), not \(row.label)", line: line)
    }

    private func snapshot(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
