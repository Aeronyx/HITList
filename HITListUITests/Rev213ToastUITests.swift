import XCTest

/// Review of brief 213 (round 40): a person swipes one row to Tomorrow and, at once, the next one. Does the move's toast
/// block or mis-aim the second swipe? A failing test here is a finding in the reviewer's report.
final class Rev213ToastUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        app.terminate()
        super.tearDown()
    }

    private func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == %@", title)).firstMatch
    }

    private func value(_ title: String) -> String {
        let element = row(title)
        return element.exists ? (element.value as? String) ?? "" : ""
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    /// A full swipe right across the row, as `RowSwipeUITests.drag(_:.leading,.fast)` makes it.
    private func swipeToTomorrow(_ row: XCUIElement) {
        let width = app.frame.width, y = row.frame.midY
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: width * 0.05, dy: y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: width * 0.98, dy: y)),
                   withVelocity: XCUIGestureVelocity(2500), thenHoldForDuration: 0.05)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["HITLIST_REV213_SHOTS"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    /// The accepted behaviour (the supervisor's ruling after the second review of brief 213): the move's toast is the
    /// completion toast in the hand, its whole pill the Undo and a swipe on it puts it away (George's rule since build 13:
    /// "entirely clickable"). It lies over a row of the Inbox, above the "+", so a swipe at once that starts on that
    /// row starts on the toast: it puts the toast away and does not undo the first move, and it does not move the row.
    /// The swipe after it, the toast gone, moves the row.
    func testASwipeOnTheCoveredRowPutsTheToastAwayAndTheNextMovesIt() throws {
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev213-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        Thread.sleep(forTimeInterval: 1.2)

        let first = "Read the article Alex sent"
        XCTAssertTrue(row(first).waitForExistence(timeout: 10))
        swipeToTomorrow(row(first))
        XCTAssertTrue(waitUntil { self.value(first).hasPrefix("Tomorrow") }, "the first moved")
        let toast = app.buttons["Moved to Tomorrow, Undo"]
        XCTAssertTrue(toast.waitForExistence(timeout: 3), "the toast")
        // The row whose middle the toast covers, whichever it is.
        let lies = toast.frame
        let covered = app.descendants(matching: .any).matching(identifier: "taskRow").allElementsBoundByIndex
            .first { lies.minY < $0.frame.midY && $0.frame.midY < lies.maxY && $0.label != first }
        let next = try XCTUnwrap(covered?.label, "the toast \(lies) lies over a row"), target = row(next)
        print("REV213 toast \(lies) next row \(next) \(target.frame)")
        shot("rev213-toast-over-the-next-row")

        // At once: the covered row, a full swipe across its middle, starting on the toast.
        let before = value(next)
        swipeToTomorrow(target)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 3), "the swipe put the toast away")
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(value(next), before, "and did not move the row under it")
        XCTAssertTrue(value(first).hasPrefix("Tomorrow"), "nor undo the first move")
        shot("rev213-after-the-swipe-on-the-toast")

        // The next swipe, the toast gone, moves the row.
        swipeToTomorrow(row(next))
        XCTAssertTrue(waitUntil(3) { self.value(next).hasPrefix("Tomorrow") }, "the swipe after it moves the row")
        XCTAssertTrue(value(first).hasPrefix("Tomorrow"))
    }
}
