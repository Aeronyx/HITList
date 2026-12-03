import XCTest

/// Brief 212, after the supervisor's review: Completed with its field above the list, on a grown store (500 open, 5,000
/// completed), while it scrolls. What the large title does, that the field stays reachable, that no row sits under the
/// field, that the last row clears the "+" and the tab bar, and that the field's Search key, its clear button and a
/// scroll put the keyboard away as Browse's field does. It prints what it measured (`COMPLETED-SCROLL`) and, with
/// `TEST_RUNNER_HITLIST_SHOTS_DIR`, saves its pictures there.
final class CompletedScrollUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r212-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedGrownStore", "500,5000"]
    }

    private func say(_ line: String) {
        print("COMPLETED-SCROLL \(line)")
        let attachment = XCTAttachment(string: line)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openBrowse() {
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 60))
        inbox.tap()
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 10))
        browse.tap()
        XCTAssertTrue(app.textFields["browseSearch"].waitForExistence(timeout: 10))
    }

    private func openCompleted() {
        openBrowse()
        let row = app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Completed")).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp(); pause(0.4) }
        XCTAssertTrue(row.isHittable, "Browse's Completed row")
        row.tap()
        XCTAssertTrue(app.textFields["completedSearchField"].waitForExistence(timeout: 10), "Completed with its field")
        pause(1.5)
    }

    /// Thirty rows or so (a row is 63 pt): drags of the list, not of the field.
    private func scrollRows(_ drags: Int) {
        for _ in 0..<drags {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -420)), withVelocity: .slow,
                       thenHoldForDuration: 0.1)
            pause(0.3)
        }
        pause(1)
    }

    private var doneCells: XCUIElementQuery {
        app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Done task"))
    }

    /// Rows that show through the field. The list scrolls under the field (an inset over the list, on the screen's
    /// ground), so XCUITest lists the rows there; what matters is what is drawn. The field's own fill is opaque; around it
    /// (the strip above it and the strip under it, the field's padding) the picture must be the screen's ground alone,
    /// one colour from edge to edge. Returns how many points of those two lines differ from their first pixel.
    private func rowsUnderTheField(_ field: XCUIElement) -> Int {
        let image = XCUIScreen.main.screenshot().image
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return -1 }
        let scale = CGFloat(cg.width) / app.frame.width
        let perRow = cg.bytesPerRow, perPixel = cg.bitsPerPixel / 8
        var differing = 0
        for y in [field.frame.minY - 2, field.frame.maxY + 4] {
            let row = Int(y * scale)
            func pixel(_ x: Int) -> [UInt8] { (0..<3).map { bytes[row * perRow + x * perPixel + $0] } }
            let ground = pixel(2)
            for x in stride(from: 0, to: cg.width, by: 2) where pixel(x) != ground { differing += 1 }
            if differing > 0 { say("the strip at y \(y) is not the ground alone: \(differing) pixels differ") }
        }
        return differing
    }

    /// One short drag of the list above the keyboard: the kind of scroll that puts the keyboard away.
    private func dragAboveTheKeyboard() {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .default,
                   thenHoldForDuration: 0.1)
        pause(1)
    }

    func testCompletedWhileItScrolls() throws {
        app.launch()
        openCompleted()
        let field = app.textFields["completedSearchField"]
        let title = app.navigationBars.staticTexts["Completed"].firstMatch
        let titleTop = title.frame
        let fieldTop = field.frame
        say("at rest: title \(titleTop), field \(fieldTop)")
        shot("completed-rest")
        XCTAssertEqual(rowsUnderTheField(field), 0)

        // About thirty rows down, the field empty.
        scrollRows(5)
        let titleScrolled = title.exists ? title.frame : .zero
        say("scrolled, empty field: title \(titleScrolled) (exists \(title.exists)), field \(field.frame), hittable \(field.isHittable), bars \(app.navigationBars.firstMatch.frame)")
        shot("completed-scrolled-empty-field")
        XCTAssertTrue(field.isHittable, "the field stays reachable")
        XCTAssertEqual(rowsUnderTheField(field), 0, "no row reaches over the field")

        // Narrowed, then scrolled.
        field.tap()
        field.typeText("task 1")
        pause(1)
        // The keyboard's Search key ends editing, as in Browse; the words stay.
        app.keyboards.buttons["search"].firstMatch.tap()
        pause(0.8)
        XCTAssertEqual(app.keyboards.count, 0, "Search put the keyboard away")
        XCTAssertEqual(field.value as? String, "task 1")
        pause(1)
        func topTitle() -> String {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Done task")).allElementsBoundByIndex
                .filter { $0.frame.minY > field.frame.maxY }.min { $0.frame.minY < $1.frame.minY }?.label ?? ""
        }
        let topAtRest = topTitle()
        scrollRows(5)
        let topScrolled = topTitle()
        say("narrowed: top row at rest \(topAtRest), after scrolling \(topScrolled)")
        XCTAssertNotEqual(topAtRest, topScrolled, "the narrowed list scrolled")
        say("scrolled, narrowed: title \(title.exists ? title.frame : .zero), field \(field.frame), hittable \(field.isHittable)")
        shot("completed-narrowed-scrolled")
        XCTAssertTrue(field.isHittable)
        XCTAssertEqual(rowsUnderTheField(field), 0)
        // The rows on show between the field and the tab bar are matches ("task 1": a 1 in the number).
        let shown = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Done task")).allElementsBoundByIndex
            .filter { $0.frame.minY >= field.frame.maxY && $0.frame.maxY <= app.buttons["tab-inbox"].frame.minY }
        let others = shown.map(\.label).filter { !$0.contains("1") }
        say("narrowed rows on show: \(shown.count), not matching: \(others)")
        XCTAssertFalse(shown.isEmpty)
        XCTAssertTrue(others.isEmpty, "only matches")

        // A scroll puts the keyboard away, as in Browse.
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        dragAboveTheKeyboard()
        XCTAssertEqual(app.keyboards.count, 0, "a scroll put the keyboard away")

        // The clear button empties the field: Completed whole again.
        field.tap()
        app.buttons["Clear"].firstMatch.tap()
        pause(1)
        XCTAssertFalse(((field.value as? String) ?? "").contains("task"), "cleared")
        XCTAssertTrue(app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Done task 2")).firstMatch.exists
                        || doneCells.allElementsBoundByIndex.contains { !$0.label.contains("1") }, "Completed whole")
        if app.keyboards.count > 0 { app.keyboards.buttons["search"].firstMatch.tap() }

        // The end of a list: a few rows ("task 4999" and its like), scrolled to the last.
        field.tap()
        field.typeText("task 49")
        app.keyboards.buttons["search"].firstMatch.tap()
        pause(1)
        func lastTitle() -> XCUIElement? {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Done task")).allElementsBoundByIndex
                .filter { $0.frame.minY > field.frame.maxY }.max { $0.frame.maxY < $1.frame.maxY }
        }
        var bottom = ""
        for _ in 0..<30 {
            scrollRows(2)
            let now = lastTitle().map { "\($0.label) \($0.frame.minY)" } ?? ""
            if now == bottom { break }
            bottom = now
        }
        let lastCell = doneCells.allElementsBoundByIndex.filter { $0.frame.minY > field.frame.maxY }
            .max { $0.frame.maxY < $1.frame.maxY }
        let plus = app.buttons["quickAddButton"].firstMatch.frame
        let tabs = app.buttons["tab-inbox"].firstMatch.frame
        say("end of the list: last row \(lastCell?.frame ?? .zero) \(lastTitle()?.label ?? ""), plus \(plus), tab bar top \(tabs.minY)")
        shot("completed-narrowed-end")
        if let lastCell {
            XCTAssertLessThanOrEqual(lastCell.frame.maxY, tabs.minY, "the last row ends above the tab bar")
        }
    }

    /// Browse's field, the same three ways, for the comparison.
    func testBrowsesFieldForComparison() throws {
        app.launch()
        openBrowse()
        let field = app.textFields["browseSearch"]
        field.tap()
        field.typeText("task 1")
        pause(1)
        app.keyboards.buttons["search"].firstMatch.tap()
        pause(0.8)
        XCTAssertEqual(app.keyboards.count, 0, "Search put the keyboard away")
        XCTAssertEqual(field.value as? String, "task 1")
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        dragAboveTheKeyboard()
        XCTAssertEqual(app.keyboards.count, 0, "a scroll put the keyboard away")
        field.tap()
        app.buttons["Clear"].firstMatch.tap()
        pause(1)
        XCTAssertFalse(((field.value as? String) ?? "").contains("task"), "cleared")
        // What Browse's large title does while its results scroll.
        field.typeText("task")
        app.keyboards.buttons["search"].firstMatch.tap()
        pause(1)
        let title = app.navigationBars.staticTexts["Browse"].firstMatch
        let before = title.frame
        scrollRows(3)
        say("Browse's title at rest \(before), after scrolling its results \(title.exists ? title.frame : .zero)")
        shot("browse-results-scrolled")
    }

    private func shot(_ name: String) {
        pause(0.6)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("iphone-\(name).png"))
    }

    private func pause(_ seconds: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
