import XCTest

/// Review of brief 212, A1: the Inbox and Today on the demo seed, saved as pictures for a pixel comparison between a build
/// of master and this branch on the same simulator (the comparison crops below the status bar). Runs only when asked:
/// `TEST_RUNNER_HITLIST_PIXELS_DIR=<folder>`. Companions off and calm motion, so nothing moves between the two runs.
final class ListPixelsUITests: XCTestCase {
    func testPhotographTheInboxAndToday() throws {
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_PIXELS_DIR"] else {
            throw XCTSkip("a picture for a comparison: TEST_RUNNER_HITLIST_PIXELS_DIR runs it")
        }
        let app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r212px-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedDemoData", "YES",
                                "-delight.companions", "NO", "-pref.reduceEffects", "YES"]
        app.launch()
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for tab in ["inbox", "today", "inbox", "today"].enumerated() {
            let button = app.buttons["tab-\(tab.element)"]
            XCTAssertTrue(button.waitForExistence(timeout: 30))
            button.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            // The second visit is the one compared: the first may still be settling the seed.
            guard tab.offset >= 2 else { continue }
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(tab.element).png"))
        }
    }
}
