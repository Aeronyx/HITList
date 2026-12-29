import XCTest

/// Round 44, brief 233 (George: "my place on a given tab should be kept between moves, especially on the 'Today' tab … even after an app
/// restart"): Today opens at today, each tab comes back where it was left, and a press on the open tab goes to today and to the top.
/// In the app itself, with a store of some 450 overdue tasks and a dozen for today.
final class PagePlaceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedGrownStore", "3000,0"]
    }

    private var overdue: XCUIElement { app.buttons["overdueAbove"].firstMatch }

    /// The first row wholly under the day's header, or under the bar.
    private func firstRow() -> (label: String, y: CGFloat) {
        for cell in app.collectionViews.firstMatch.cells.allElementsBoundByIndex where cell.frame.minY > 170 && cell.frame.height > 20 {
            let text = cell.staticTexts.firstMatch
            return (text.exists ? text.label : cell.label, cell.frame.minY)
        }
        return ("", 0)
    }

    private func assertSamePlace(_ place: (label: String, y: CGFloat), _ message: String, line: UInt = #line) {
        let now = firstRow()
        XCTAssertEqual(now.label, place.label, message, line: line)
        XCTAssertEqual(now.y, place.y, accuracy: 1, message, line: line)
    }

    private func tab(_ name: String) {
        app.buttons["tab-\(name)"].tap()
        XCTAssertTrue(app.buttons["tab-\(name)"].wait(for: \.isSelected, toEqual: true, timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
    }

    func testTodayOpensAtTodayAndEveryTabKeepsItsPlace() {
        app.launch()
        XCTAssertTrue(overdue.waitForExistence(timeout: 60), "Today opens at the day, whose header says what is overdue")
        Thread.sleep(forTimeInterval: 1)
        let atTheDay = overdue.frame
        XCTAssertGreaterThanOrEqual(atTheDay.height, 44, "room for a finger")
        XCTAssertLessThan(atTheDay.minY, 130, "the day's header is at the top")
        snapshot("1 Today opens at today")

        app.swipeUp(velocity: .slow)
        Thread.sleep(forTimeInterval: 1.2)
        let inToday = firstRow()
        XCTAssertFalse(inToday.label.isEmpty)
        tab("inbox")
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1.5)
        let inInbox = firstRow()
        snapshot("2 The Inbox scrolled down")
        tab("today")
        assertSamePlace(inToday, "Today as it was left")
        snapshot("3 Today as it was left")
        tab("inbox")
        assertSamePlace(inInbox, "the Inbox too")
        tab("today")

        // Off to the Home Screen, ended there, and opened again.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["tab-today"].waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 1.5)
        assertSamePlace(inToday, "and after a restart")
        snapshot("4 After a restart")

        tab("today")
        XCTAssertEqual(overdue.frame.minY, atTheDay.minY, accuracy: 1, "a press on the open tab goes to today")
        tab("today")
        let title = app.staticTexts["Overdue"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3), "and the next one to the top, where Overdue begins")
        XCTAssertFalse(overdue.exists && overdue.isHittable)
        snapshot("5 The very top")
        tab("today")
        XCTAssertEqual(overdue.frame.minY, atTheDay.minY, accuracy: 1, "and back")
        overdue.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(title.isHittable, "the header's way up")
        snapshot("6 By the header's way up")
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
