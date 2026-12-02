import XCTest

/// Brief 194 through the real app on the iPhone: the same tasks typed into quick add, then Today, the Inbox, today in
/// Upcoming and a Group read top to bottom. His example: "Stretch", repeating daily at 1 PM with p3, is above the three
/// untimed p3 tasks of today (added before it) and below today's p2 tasks. A store of its own, sync off, no tips.
/// With `HITLIST_SHOTS_DIR` set (a folder on the Mac) the pictures are saved there too, named after
/// `HITLIST_SHOTS_PREFIX` ("before" or "after"): each picture is taken before its list is checked, so a build with the
/// old order still leaves its pictures.
final class TimedBeforeUntimedUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r194-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips"]
        XCUIDevice.shared.orientation = .portrait
    }

    private let lines = [
        "Water the fern today p3 #Home",
        "Sort the mail today p3 #Home",
        "Call the plumber today p3 #Home",
        "Stretch every day today 1pm p3 #Home",
        "Send the invoice today 4pm p2 #Home",
        "Pick up the parcel today p2 #Home",
        "Read a chapter today #Home",
        "Walk today 7am #Home",
    ]

    /// Priority leads; inside it, timed by time, then untimed in the order added.
    private let byPriority = ["Send the invoice", "Pick up the parcel",
                              "Stretch", "Water the fern", "Sort the mail", "Call the plumber",
                              "Walk", "Read a chapter"]

    func testTimedTasksComeFirstInsideTheirPriorityInEveryList() {
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 20), "the iPhone's tabs")
        pause(1.5)
        for line in lines { addTask(line) }

        go("today")
        shot("today")
        assertOrder(byPriority, "Today")

        go("inbox")
        shot("inbox")
        assertOrder(byPriority, "the Inbox")

        go("upcoming")
        shot("upcoming")
        assertOrder(byPriority, "today in Upcoming")

        openFromBrowse("Home")
        shot("group")
        // A Group's day reads as Today (the ruling on round 1): by priority, then timed before untimed.
        assertOrder(byPriority, "the Group")

        app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
        pause()
        openFromBrowse("This week")
        shot("filter")
        assertOrder(byPriority, "the saved filter This week")
    }

    // MARK: - Helpers

    /// The rows are on screen top to bottom in `titles`' order.
    private func assertOrder(_ titles: [String], _ list: String, file: StaticString = #filePath, line: UInt = #line) {
        let ys = titles.map { title -> CGFloat? in
            let text = app.staticTexts[title].firstMatch
            return text.waitForExistence(timeout: 3) ? text.frame.minY : nil
        }
        let found = zip(titles, ys).compactMap { title, y in y.map { (title, $0) } }
        XCTAssertEqual(found.count, titles.count, "\(list): every row on screen (\(found.map(\.0)))", file: file, line: line)
        let shown = found.sorted { $0.1 < $1.1 }.map(\.0)
        XCTAssertEqual(shown, titles, "\(list), top to bottom", file: file, line: line)
    }

    private func addTask(_ line: String) {
        let plus = app.buttons["quickAddButton"].firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 10), "the +")
        plus.tap()
        let title = element("quickAddTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.typeText(line + " ")
        app.buttons["quickAddSave"].firstMatch.tap()
        _ = title.waitForNonExistence(timeout: 5)
        pause(0.5)
    }

    private func go(_ tab: String) {
        let button = app.buttons["tab-\(tab)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the \(tab) tab")
        button.tap()
        _ = button.wait(for: \.isSelected, toEqual: true, timeout: 5)
        pause(1.2)
    }

    /// A Group or a saved filter, from Browse.
    private func openFromBrowse(_ name: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        if !(row.exists && row.isHittable) {
            let browse = app.buttons["browseButton"].firstMatch
            XCTAssertTrue(browse.waitForExistence(timeout: 3), "Browse")
            browse.tap()
            pause()
        }
        if !row.waitForExistence(timeout: 5) || !row.isHittable { app.swipeUp(); pause() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(name) in Browse")
        row.tap()
        pause(1.2)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func pause(_ seconds: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func shot(_ name: String) {
        pause()
        let screenshot = XCUIScreen.main.screenshot()
        let environment = ProcessInfo.processInfo.environment
        let full = [environment["HITLIST_SHOTS_PREFIX"], name].compactMap { $0 }.joined(separator: "-")
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = full
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("iphone-\(full).png"))
    }
}
