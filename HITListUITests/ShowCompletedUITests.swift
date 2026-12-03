import XCTest

/// Brief 211: Show completed on a grown store (600 completed tasks, about 400 of them the Inbox's) shows the Inbox's
/// open tasks within reach and only its 100 most recently completed tasks; the foot row says older ones are in
/// Completed and opens it. Run with `SIMULATOR=<your simulator> scripts/test.sh ui`.
final class ShowCompletedUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedGrownStore", "60,600"]
    }

    func testTheInboxShowsItsNewestCompletedAndTheWayToTheRest() throws {
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        XCTAssertTrue(inbox.wait(for: \.isSelected, toEqual: true, timeout: 10))
        app.buttons["viewOptions"].firstMatch.tap()
        let item = app.buttons["Show completed"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "Show completed in the view options")
        item.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 10), "the menu closes")
        // A completed row (the seed's are "Done task N") is listed, and an open one ("Grown task N") is within reach:
        // before brief 211 the open tasks sat under every completed task the Inbox had ever held.
        let done = app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Done task")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 20), "completed rows are shown")
        let open = app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Grown task")).firstMatch
        var swipes = 0
        while !open.exists, swipes < 4 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(open.exists, "an open task near the top")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Inbox with Show completed on"
        shot.lifetime = .keepAlways
        add(shot)
        // At the foot: the row that leads to the rest.
        let foot = app.descendants(matching: .any)["showCompletedFoot"].firstMatch
        swipes = 0
        while !(foot.exists && foot.isHittable), swipes < 60 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(foot.exists && foot.isHittable, "the foot row at the end of the list")
        XCTAssertEqual(foot.label, "These are the 100 most recently completed tasks. Older ones are in Completed.")
        let footShot = XCTAttachment(screenshot: app.screenshot())
        footShot.name = "The foot row"
        footShot.lifetime = .keepAlways
        add(footShot)
        foot.tap()
        XCTAssertTrue(app.navigationBars["Completed"].waitForExistence(timeout: 10)
                          || app.staticTexts["Completed"].waitForExistence(timeout: 2), "the foot row opened Completed")
    }
}
