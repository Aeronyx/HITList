import XCTest

/// Review of brief 213 (round 40): a person swipes one row to Tomorrow and, at once, the next one. Does the move's toast
/// beside the "+" block or mis-aim the second swipe? A failing test here is a finding in the reviewer's report.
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

    func testASecondSwipeAtOnceAfterAMove() throws {
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "rev213-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES", "-voiceOverRows", "YES"]
        app.launch()
        let inbox = app.buttons["tab-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 30))
        inbox.tap()
        Thread.sleep(forTimeInterval: 1.2)

        // Every row on the Inbox, top to bottom, with its frame.
        let rows = app.descendants(matching: .any).matching(identifier: "taskRow").allElementsBoundByIndex
            .filter { $0.exists && $0.frame.height > 0 }
            .sorted { $0.frame.minY < $1.frame.minY }
        for row in rows { print("REV213 row \(row.label) \(row.frame)") }
        let plus = app.buttons["quickAddButton"].firstMatch
        print("REV213 plus \(plus.exists ? "\(plus.frame)" : "none") tab \(inbox.frame) screen \(app.frame)")

        let first = "Read the article Alex sent", next = "Birthday present ideas for Mum"
        XCTAssertTrue(row(first).waitForExistence(timeout: 10))
        swipeToTomorrow(row(first))
        XCTAssertTrue(waitUntil { self.value(first).hasPrefix("Tomorrow") }, "the first moved")
        let toast = app.buttons["Moved to Tomorrow, Undo"]
        XCTAssertTrue(toast.waitForExistence(timeout: 3), "the toast")
        let target = row(next)
        XCTAssertTrue(target.exists)
        print("REV213 toast \(toast.frame) next row \(target.frame) overlap \(toast.frame.intersection(target.frame))")
        shot("rev213-toast-over-the-next-row")

        // At once: the next row, a full swipe across its middle, as a thumb would.
        let before = value(next)
        swipeToTomorrow(target)
        let moved = waitUntil(3) { self.value(next).hasPrefix("Tomorrow") }
        shot("rev213-after-the-second-swipe") // the builder's picture: the second row moved, the toast still showing
        print("REV213 second swipe: \(moved ? "moved" : "did not move") (before \(before), now \(value(next))); toast still \(toast.exists)")
        XCTAssertTrue(moved, "a second swipe at once moves the next row: the toast must not take it")
        XCTAssertEqual(value(first).hasPrefix("Tomorrow"), true, "the first stays moved (the swipe did not Undo it)")
    }
}
