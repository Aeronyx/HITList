import XCTest

/// Brief 184 (George, 2026-12-01: "the top right button box on iOS should be a consistent width … standardize that
/// widget's width on all pages"): the pill at the top right is the same on every screen. It walks every screen that has
/// one (the four tabs, Upcoming in both layouts, Browse and every kind of list pushed from it) and measures the pill's
/// controls: exactly two on each, each in the same frame, the pill (their union) and the bolt where they are on every
/// other screen, to half a point. Upcoming had three (its Layout button beside the filter lines) and a wider pill.
///
/// With `HITLIST_SHOTS_DIR` set (a folder on the Mac, through `TEST_RUNNER_HITLIST_SHOTS_DIR`), it saves the top of each
/// screen and the frames it measured (`pill-frames.txt`) for the hand-over sheet.
final class ScreenPillUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Every control that may stand in the pill: the screen's own (the filter lines, the flip sound, Browse's New…,
    /// Upcoming's former Layout button) and the magnifying glass or gear.
    private static let pillControls = ["upcomingLayout", "viewOptions", "flipSound", "browseNew", "browseButton",
                                       "settingsButton"]

    private struct Measure: CustomStringConvertible {
        let screen: String
        let controls: [(id: String, frame: CGRect)]
        let bolt: CGRect

        var pill: CGRect { controls.map(\.frame).reduce(CGRect.null) { $0.union($1) } }

        var description: String {
            func f(_ r: CGRect) -> String {
                String(format: "x %.1f y %.1f w %.1f h %.1f", r.minX, r.minY, r.width, r.height)
            }
            let each = controls.map { "\($0.id) [\(f($0.frame))]" }.joined(separator: ", ")
            return "\(screen): pill [\(f(pill))] bolt [\(f(bolt))] controls \(controls.count): \(each)"
        }
    }

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-184-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedDemoData", "YES", "-upcomingLayout", "tasks"]
    }

    // MARK: - The walk

    func testThePillIsTheSameOnEveryScreen() throws {
        app.launch()
        var measures: [Measure] = []

        for tab in ["inbox", "today", "upcoming", "flipboard"] {
            go(tab)
            measures.append(measure(tab))
        }
        go("upcoming")
        chooseLayout("Week")
        XCTAssertTrue(element("upcomingWeek").waitForExistence(timeout: 5), "Upcoming shows the Week layout")
        measures.append(measure("upcoming-week"))
        chooseLayout("List")

        // Browse and the lists inside it, where the gear takes the magnifying glass's place.
        go("inbox")
        openBrowse()
        measures.append(measure("browse"))
        let pushed: [(String, XCUIElement)] = [
            ("browse-inbox", browseRow("Inbox")),
            ("group", browseRow("Work")),
            ("shared-tasks", app.buttons["browse-shared-tasks"].firstMatch),
            ("label", browseRow("waiting")),
            ("filter", app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Focus")).firstMatch),
            ("completed", browseRow("Completed")),
        ]
        for (name, row) in pushed {
            guard scrollTo(row) else { XCTFail("no row for \(name) in Browse"); continue }
            row.tap()
            pause()
            measures.append(measure(name))
            goBack()
        }

        save(measures.map(\.description).joined(separator: "\n") + "\n", as: "pill-frames.txt")
        print(measures.map(\.description).joined(separator: "\n"))

        // Two controls on every screen.
        for m in measures {
            XCTAssertEqual(m.controls.count, 2, "\(m.screen) has \(m.controls.count) controls in its pill: \(m)")
        }
        // The same pill, the same two frames and the same bolt on every screen.
        guard let first = measures.first else { return XCTFail("nothing measured") }
        for m in measures.dropFirst() {
            assertSame(m.pill, first.pill, "the pill on \(m.screen) against \(first.screen)")
            assertSame(m.bolt, first.bolt, "the bolt on \(m.screen) against \(first.screen)")
            for i in 0..<min(2, m.controls.count, first.controls.count) {
                assertSame(m.controls[i].frame, first.controls[i].frame,
                           "control \(i + 1) (\(m.controls[i].id)) on \(m.screen) against \(first.screen)'s \(first.controls[i].id)")
            }
        }
    }

    // MARK: - Upcoming's layout in its view options (item 1)

    /// Upcoming's layout is the first thing in the menu behind the filter lines, the current one ticked, and taking
    /// effect at once; nothing else in the bar chooses it.
    func testUpcomingsLayoutIsTheFirstChoiceInItsViewOptions() throws {
        app.launch()
        go("upcoming")
        XCTAssertFalse(app.buttons["upcomingLayout"].exists, "no layout button of its own in the bar")

        open("viewOptions")
        shot("menu-upcoming-list")
        let list = app.buttons["List"].firstMatch, week = app.buttons["Week"].firstMatch
        let overdue = app.buttons["Show overdue"].firstMatch, jump = app.buttons["Jump to today"].firstMatch
        for (item, name) in [(list, "List"), (week, "Week"), (overdue, "Show overdue"), (jump, "Jump to today")] {
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(name) in Upcoming's view options")
        }
        // Days shown, inline: its three lengths.
        XCTAssertTrue(app.buttons["1 month"].firstMatch.exists, "Days shown in the List layout")
        XCTAssertLessThan(list.frame.minY, overdue.frame.minY, "the layouts come first")
        XCTAssertLessThan(week.frame.minY, overdue.frame.minY, "the layouts come first")
        XCTAssertLessThan(overdue.frame.minY, jump.frame.minY, "the screen's own items come last")
        XCTAssertTrue(list.isSelected || (list.value as? String) == "1", "the current layout is ticked")
        week.tap()
        XCTAssertTrue(element("upcomingWeek").waitForExistence(timeout: 5), "Week takes effect at once")

        open("viewOptions")
        shot("menu-upcoming-week")
        XCTAssertTrue(app.buttons["Week"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["1 month"].firstMatch.exists, "Days shown only where it applies")
        app.buttons["List"].firstMatch.tap()
        XCTAssertTrue(element("upcomingWeek").waitForNonExistence(timeout: 5), "List takes effect at once")
    }

    // MARK: - Browse's last section (item 3)

    /// Completed, Quick add guide, Settings: Settings is the last row.
    func testBrowseEndsWithTheGuideThenSettings() throws {
        app.launch()
        go("inbox")
        openBrowse()
        let settings = app.buttons["browse-settings-row"].firstMatch
        // To the end of Browse.
        for _ in 0..<4 { app.collectionViews.firstMatch.swipeUp(velocity: .fast); pause(0.8) }
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "Settings in Browse")
        let guide = app.buttons["browse-quick-add-guide"].firstMatch, completed = browseRow("Completed")
        XCTAssertTrue(guide.exists && completed.exists, "the last section's rows")
        XCTAssertLessThan(completed.frame.minY, guide.frame.minY, "Completed first")
        XCTAssertLessThan(guide.frame.minY, settings.frame.minY, "the guide above Settings")
        shot("browse-last-section")
    }

    // MARK: - Helpers

    private func measure(_ screen: String) -> Measure {
        pause(0.6)
        let bolt = app.descendants(matching: .any)["syncBolt"].firstMatch
        XCTAssertTrue(bolt.waitForExistence(timeout: 10), "the bolt on \(screen)")
        var controls: [(id: String, frame: CGRect)] = []
        for id in Self.pillControls {
            let control = app.buttons.matching(identifier: id).allElementsBoundByIndex
                .first { $0.exists && $0.frame.minY < 140 && $0.frame.width > 0 }
            if let control { controls.append((id, control.frame)) }
        }
        controls.sort { $0.frame.minX < $1.frame.minX }
        shot("top-\(screen)")
        return Measure(screen: screen, controls: controls, bolt: bolt.frame)
    }

    private func assertSame(_ a: CGRect, _ b: CGRect, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let close = abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5
            && abs(a.width - b.width) <= 0.5 && abs(a.height - b.height) <= 0.5
        XCTAssertTrue(close, "\(message): \(a) against \(b)", file: file, line: line)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func go(_ tab: String) {
        let button = app.buttons["tab-\(tab)"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 20), "the \(tab) tab")
        button.tap()
        pause()
    }

    private func open(_ id: String) {
        let control = app.buttons[id].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5), id)
        control.tap()
        pause(0.8)
    }

    /// Upcoming's layout from wherever it is chosen: its own button before brief 184, the view options after.
    private func chooseLayout(_ name: String) {
        open(app.buttons["upcomingLayout"].exists ? "upcomingLayout" : "viewOptions")
        let option = app.buttons[name].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "\(name) in the menu")
        option.tap()
        pause()
    }

    private func openBrowse() {
        let browse = app.buttons["browseButton"].firstMatch
        XCTAssertTrue(browse.waitForExistence(timeout: 15))
        browse.tap()
        XCTAssertTrue(element("browseSearch").waitForExistence(timeout: 5), "Browse is open")
        pause()
    }

    private func goBack() {
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        (back.exists ? back : app.navigationBars.buttons.firstMatch).tap()
        XCTAssertTrue(element("browseSearch").waitForExistence(timeout: 5), "back on Browse")
        // Browse's own top, for the next row.
        app.collectionViews.firstMatch.swipeDown(velocity: .fast)
        pause()
    }

    private func browseRow(_ name: String) -> XCUIElement {
        app.collectionViews.firstMatch.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// Scrolls Browse a little at a time until `target` is on screen, under the bar and clear of the island.
    private func scrollTo(_ target: XCUIElement) -> Bool {
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        for _ in 0..<12 {
            let frame = target.exists ? target.frame : .null
            if !frame.isNull, frame.minY > 160, frame.maxY < app.frame.height - 160 { return true }
            // Above the bar: back down; below the fold or not built yet: up.
            let dy: CGFloat = !frame.isNull && frame.minY <= 160 ? 180 : -180
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: dy)))
            pause(0.6)
        }
        return false
    }

    private func pause(_ seconds: TimeInterval = 1) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// The screen as `<name>.png` in `HITLIST_SHOTS_DIR`, and on the result.
    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func save(_ text: String, as name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["HITLIST_SHOTS_DIR"] else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? text.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}
