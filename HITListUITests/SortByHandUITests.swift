import XCTest

/// Round 44, brief 230: a list sorted by hand on the iPhone and iPad. Held and moved, a row goes where it is let go, and stays there
/// after a relaunch; held still it opens its menu as before, swiped it does what it did, and a list that is sorted lets nothing be moved.
final class SortByHandUITests: XCTestCase {
    private var app: XCUIApplication!
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private let store = "r230-\(UUID().uuidString.prefix(8))"

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
        app = XCUIApplication()
    }

    private func launch(seeds: Bool = true) {
        app.terminate()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = store
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-voiceOverRows", "YES", "-delight.companions", "NO"]
            + (seeds ? ["-seedDemoData", "YES"] : [])
        app.launch()
        openInbox()
    }

    private func openInbox() {
        let inbox = isPad ? app.staticTexts["Inbox"].firstMatch : app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30), "the app is up")
        inbox.tap()
        XCTAssertTrue(app.descendants(matching: .any)["taskRow"].firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
    }

    /// The rows on screen, clear of the bars, from the top.
    private func rows() -> [XCUIElement] {
        app.descendants(matching: .any).matching(identifier: "taskRow").allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY > 120 && $0.frame.maxY < app.frame.height - 130 }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func titles() -> [String] { rows().map(\.label) }

    private func sort(by name: String) {
        app.buttons["viewOptions"].firstMatch.tap()
        let sortBy = app.buttons["Sort by"].firstMatch
        XCTAssertTrue(sortBy.waitForExistence(timeout: 5), "Sort by in the view options")
        sortBy.tap()
        let choice = app.buttons[name].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), name)
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 5), "the menu closes")
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// Held until the row lifts, then moved to just past the row at `to`. (Held on for longer the menu opens, and a finger that goes
    /// on over it chooses from it: measured, from 0.45 to 0.6 s every row went where it was let go, at 300 and at 900 pt/s.)
    private func drag(_ from: Int, past to: Int, at x: CGFloat = 0.5) {
        let rows = rows(), down = to > from
        let start = rows[from].coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5))
        let end = rows[to].coordinate(withNormalizedOffset: CGVector(dx: x, dy: down ? 0.95 : 0.05))
        start.press(forDuration: 0.5, thenDragTo: end, withVelocity: 300, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 1)
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testARowHeldAndMovedStaysWhereItIsLetGo() throws {
        launch()
        let sorted = titles()
        XCTAssertGreaterThan(sorted.count, 5)
        drag(0, past: 2, at: 0.95) // clear of its menu, which opens
        dismissMenu()
        XCTAssertEqual(titles(), sorted, "sorted by priority nothing moves")

        sort(by: "By hand")
        XCTAssertEqual(titles(), sorted, "choosing it moves nothing")
        drag(0, past: 2)
        var expected = sorted
        expected.insert(expected.remove(at: 0), at: 2)
        XCTAssertEqual(titles(), expected, "down two places")
        snapshot("by hand, the first moved down two")
        drag(4, past: 1)
        expected.insert(expected.remove(at: 4), at: 1)
        XCTAssertEqual(titles(), expected, "and one up three")
        snapshot("by hand, another moved up three")

        launch(seeds: false)
        XCTAssertEqual(titles(), expected, "kept after a relaunch")
        sort(by: "Priority")
        XCTAssertEqual(titles(), sorted, "by priority as it was")
    }

    /// The row's menu and its swipes are what they were.
    func testTheMenuAndTheSwipesStay() throws {
        launch()
        sort(by: "By hand")
        let before = titles(), row = rows()[1]
        row.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Reschedule…"].waitForExistence(timeout: 5), "held still: the menu")
        snapshot("by hand, the menu")
        dismissMenu()
        XCTAssertEqual(titles(), before)
        let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)), end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.buttons["Delete"].firstMatch.waitForExistence(timeout: 5), "swiped: Delete")
        snapshot("by hand, swiped")
    }

    private func dismissMenu() {
        guard app.buttons["Reschedule…"].waitForExistence(timeout: 1) else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap()
        Thread.sleep(forTimeInterval: 1)
    }
}
