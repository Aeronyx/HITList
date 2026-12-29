import XCTest

/// Brief 184 (George, 2026-12-01: "the top right button box on iOS should be a consistent width … standardize that
/// widget's width on all pages"): the pill at the top right is the same on every screen. It walks every screen that has
/// one (the four tabs, Upcoming in both layouts, Browse and every kind of list pushed from it) and measures the pill's
/// controls: exactly three on each (brief 234), the screen's own, Browse and Settings, each in the same frame, the pill
/// (their union) and the bolt where they are on every other screen, to half a point.
///
/// With `HITLIST_SHOTS_DIR` set (a folder on the Mac, through `TEST_RUNNER_HITLIST_SHOTS_DIR`), it saves the top of each
/// screen and the frames it measured (`pill-frames.txt`) for the hand-over sheet.
final class ScreenPillUITests: XCTestCase {
    private var app: XCUIApplication!

    /// Every control that may stand in the pill: the screen's own (the filter lines, the flip sound, Browse's New…,
    /// Upcoming's former Layout button), the magnifying glass and the gear.
    private static let pillControls = ["upcomingLayout", "viewOptions", "flipSound", "browseNew", "browseButton",
                                       "settingsButton"]

    private struct Measure: CustomStringConvertible {
        let screen: String
        let controls: [(id: String, frame: CGRect)]
        let bolt: CGRect
        /// Each control's glyph as drawn (`GlyphLook`), by identifier.
        var looks: [String: GlyphLook] = [:]

        var pill: CGRect { controls.map(\.frame).reduce(CGRect.null) { $0.union($1) } }

        var description: String {
            func f(_ r: CGRect) -> String {
                String(format: "x %.1f y %.1f w %.1f h %.1f", r.minX, r.minY, r.width, r.height)
            }
            let each = controls.map { "\($0.id) [\(f($0.frame))] \(looks[$0.id].map(\.description) ?? "")" }
                .joined(separator: ", ")
            return "\(screen): pill [\(f(pill))] bolt [\(f(bolt))] controls \(controls.count): \(each)"
        }
    }

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "uitest-184-\(UUID().uuidString.prefix(8))"
        // Upcoming as it is on a new store, in its list. Not by `-upcomingLayout tasks`: an argument beats what the menu writes, and Week
        // showed all the same only as long as the page was drawn again for nothing (until 1.0.2).
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "-seedDemoData", "YES"]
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

        // Browse and the lists inside it.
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

        // Every glyph as 0.9.20 drew it: its weight (ink) and its colour. Not on Upcoming's list, whose week strip is a
        // lighter band behind the glass (the capsule's fill there takes about 5% off the ink; its glyphs are the Inbox's).
        for m in measures where m.screen != "upcoming" {
            for (id, look) in m.looks {
                guard let reference = GlyphLook.references[id] else { continue }
                XCTAssertEqual(look.ink, reference.ink, accuracy: reference.ink * 0.04,
                               "\(id) on \(m.screen) is drawn at 0.9.20's weight: \(look) against \(reference)")
                XCTAssertTrue(look.peakMatches(reference), "\(id) on \(m.screen) in 0.9.20's colour: \(look) against \(reference)")
            }
        }
        // Three controls on every screen, Settings always the last and Browse always before it.
        for m in measures {
            XCTAssertEqual(m.controls.count, 3, "\(m.screen) has \(m.controls.count) controls in its pill: \(m)")
            XCTAssertEqual(m.controls.suffix(2).map(\.id), ["browseButton", "settingsButton"], m.screen)
            // Each 36 pt, the narrowest the system's group makes one, and 52 pt from glyph to glyph.
            for control in m.controls {
                XCTAssertEqual(control.frame.width, 36, accuracy: 0.5, "\(control.id) on \(m.screen)")
            }
            for (a, b) in zip(m.controls, m.controls.dropFirst()) {
                XCTAssertEqual(b.frame.midX - a.frame.midX, 52, accuracy: 0.5, "\(a.id) to \(b.id) on \(m.screen)")
            }
        }
        // The same pill, the same three frames and the same bolt on every screen.
        guard let first = measures.first else { return XCTFail("nothing measured") }
        for m in measures.dropFirst() {
            assertSame(m.pill, first.pill, "the pill on \(m.screen) against \(first.screen)")
            assertSame(m.bolt, first.bolt, "the bolt on \(m.screen) against \(first.screen)")
            for i in 0..<min(m.controls.count, first.controls.count) {
                assertSame(m.controls[i].frame, first.controls[i].frame,
                           "control \(i + 1) (\(m.controls[i].id)) on \(m.screen) against \(first.screen)'s \(first.controls[i].id)")
            }
        }
    }

    // MARK: - Upcoming's layout in its view options (item 1)

    /// Upcoming's layout is the first thing in the menu behind the filter lines, under its heading, the current one ticked
    /// and taking effect at once; then Show overdue, then Days shown under its heading (List only), then Jump to today.
    /// Nothing else in the bar chooses it. iOS gives a menu's rows no identifiers of their own (an identifier on the
    /// picker or on a choice is not in the menu's accessibility tree), so the rows are found by their words: "Layout",
    /// "List", "Week", "Show overdue", "Days shown", "2 weeks", "1 month", "2 months", "Jump to today".
    func testUpcomingsLayoutIsTheFirstChoiceInItsViewOptions() throws {
        app.launch()
        go("upcoming")
        XCTAssertFalse(app.buttons["upcomingLayout"].exists, "no layout button of its own in the bar")

        open("viewOptions")
        shot("menu-upcoming-list")
        let layoutHeading = app.staticTexts["Layout"].firstMatch, daysHeading = app.staticTexts["Days shown"].firstMatch
        let list = app.buttons["List"].firstMatch, week = app.buttons["Week"].firstMatch
        let overdue = app.buttons["Show overdue"].firstMatch, jump = app.buttons["Jump to today"].firstMatch
        let lengths = ["2 weeks", "1 month", "2 months"].map { app.buttons[$0].firstMatch }
        let order: [(XCUIElement, String)] = [(layoutHeading, "Layout"), (list, "List"), (week, "Week"),
                                              (overdue, "Show overdue"), (daysHeading, "Days shown"),
                                              (lengths[0], "2 weeks"), (lengths[1], "1 month"), (lengths[2], "2 months"),
                                              (jump, "Jump to today")]
        for (item, name) in order {
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(name) in Upcoming's view options")
        }
        for (above, below) in zip(order, order.dropFirst()) {
            XCTAssertLessThan(above.0.frame.minY, below.0.frame.minY, "\(above.1) above \(below.1)")
        }
        XCTAssertTrue(ticked(list), "the current layout, List, is ticked")
        XCTAssertFalse(ticked(week), "Week is not")
        week.tap()
        XCTAssertTrue(element("upcomingWeek").waitForExistence(timeout: 5), "Week takes effect at once")

        open("viewOptions")
        shot("menu-upcoming-week")
        XCTAssertTrue(app.buttons["Week"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(ticked(app.buttons["Week"].firstMatch), "the tick moved to Week")
        XCTAssertFalse(ticked(app.buttons["List"].firstMatch), "and left List")
        XCTAssertTrue(app.staticTexts["Layout"].firstMatch.exists, "the layouts keep their heading")
        XCTAssertFalse(app.buttons["1 month"].firstMatch.exists, "Days shown only where it applies")
        XCTAssertFalse(app.staticTexts["Days shown"].firstMatch.exists, "and its heading with it")
        app.buttons["List"].firstMatch.tap()
        XCTAssertTrue(element("upcomingWeek").waitForNonExistence(timeout: 5), "List takes effect at once")
    }

    // MARK: - The controls themselves

    /// The pill is the system's toolbar group, so no tap on it is lost: one beside a control or in the gap between two
    /// still reaches a control, the nearer one or the one after the gap.
    func testATapAroundTheControlsReachesOne() throws {
        app.launch()
        go("inbox")
        let options = app.buttons["viewOptions"].firstMatch, browse = app.buttons["browseButton"].firstMatch
        let settings = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 10) && browse.exists && settings.exists)
        let first = options.frame, second = browse.frame, third = settings.frame
        let y = first.midY
        enum Opens { case menu, browse, settings }
        let taps: [(String, CGFloat, [Opens])] = [
            ("2 pt left of the filter lines", first.minX - 2, [.menu]),
            ("4 pt right of the filter lines", first.maxX + 4, [.menu]),
            ("the first gap's middle", (first.maxX + second.minX) / 2, [.menu, .browse]),
            ("4 pt left of the magnifying glass", second.minX - 4, [.browse]),
            ("4 pt right of the magnifying glass", second.maxX + 4, [.browse]),
            ("the second gap's middle", (second.maxX + third.minX) / 2, [.browse, .settings]),
            ("4 pt left of the gear", third.minX - 4, [.settings]),
            ("2 pt right of the gear", third.maxX + 2, [.settings]),
        ]
        for (name, x, allowed) in taps {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
            pause(1)
            let opened: Opens?
            if app.buttons["Show completed"].firstMatch.exists {
                opened = .menu
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 60, dy: 400)).tap()
            } else if element("settings-profile").exists {
                opened = .settings
                app.buttons["Done"].firstMatch.tap()
            } else if element("browseSearch").exists {
                opened = .browse
                app.navigationBars.buttons["BackButton"].firstMatch.tap()
            } else {
                opened = nil
            }
            XCTAssertTrue(opened.map(allowed.contains) ?? false, "\(name) opened \(String(describing: opened))")
            pause()
        }
    }

    /// The magnifying glass on every screen of a tab (brief 234): from a Group it goes back to the one Browse there is, and on
    /// Browse it puts the caret in the search field, each time it is tapped.
    func testTheMagnifyingGlassLeadsBackToBrowseAndToItsSearch() throws {
        app.launch()
        go("today")
        openBrowse()
        let work = browseRow("Work")
        XCTAssertTrue(work.waitForExistence(timeout: 5))
        work.tap()
        XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5), "a Group")
        XCTAssertFalse(element("browseSearch").exists)
        open("browseButton")
        let search = app.textFields["browseSearch"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "back on Browse")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "and no more than that")
        XCTAssertEqual(app.buttons["browseButton"].firstMatch.label, "Search")

        open("browseButton")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard, for the search field")
        app.typeText("lease")
        XCTAssertEqual(search.value as? String, "lease", "typing goes into the search field")
        shot("browse-search-from-the-glass")
        app.buttons["Clear"].firstMatch.tap()
        app.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        open("browseButton")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "a second time too")
        app.typeText("\n")
        pause()

        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5), "one Back from there is the tab: no second Browse")
        XCTAssertFalse(element("browseSearch").exists)
    }

    /// Each control is one accessibility element, as the system's bar items were in 0.9.20: a button with the control's
    /// name and no button inside it.
    func testEachControlIsOneButtonWithItsName() throws {
        app.launch()
        let expected: [(screen: String?, id: String, label: String)] = [
            ("inbox", "viewOptions", "View options"), ("inbox", "browseButton", "Browse"),
            ("inbox", "settingsButton", "Settings"), ("flipboard", "flipSound", "Flip sound"),
        ]
        for (screen, id, label) in expected {
            if let screen { go(screen) }
            let control = app.buttons.matching(identifier: id).allElementsBoundByIndex.first { $0.frame.minY < 140 }
            XCTAssertNotNil(control, id)
            guard let control else { continue }
            XCTAssertTrue(control.label.hasPrefix(label), "\(id): \(control.label)")
            XCTAssertEqual(control.descendants(matching: .button).count, 0, "\(id) holds no second button")
        }
        go("inbox")
        openBrowse()
        for (id, label) in [("browseNew", "New"), ("browseButton", "Search"), ("settingsButton", "Settings")] {
            let control = app.buttons.matching(identifier: id).allElementsBoundByIndex.first { $0.frame.minY < 140 }
            XCTAssertNotNil(control, id)
            XCTAssertEqual(control?.label, label, id)
            XCTAssertEqual(control?.descendants(matching: .button).count, 0, "\(id) holds no second button")
        }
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
        let screenshot = XCUIScreen.main.screenshot()
        var looks: [String: GlyphLook] = [:]
        if let image = screenshot.image.cgImage, let last = controls.last {
            // The capsule's own fill, inside its right end, a little under the control's top: taken from the control's
            // frame, so the bar may sit anywhere (3 pt lower on an iPhone 17 than on a 16).
            let fillAt = CGPoint(x: last.frame.maxX - 2.3, y: last.frame.minY + 3.7)
            for control in controls {
                looks[control.id] = GlyphLook(in: image, scale: CGFloat(image.width) / app.frame.width, around: control.frame,
                                               fillAt: fillAt)
            }
        }
        shot("top-\(screen)")
        return Measure(screen: screen, controls: controls, bolt: bolt.frame, looks: looks)
    }

    /// Whether a menu row carries its tick.
    private func ticked(_ row: XCUIElement) -> Bool { row.isSelected || (row.value as? String) == "1" }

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

/// A pill glyph as drawn: its ink (each bluish pixel's blue above the capsule's fill, summed, in 3x pixels; it follows
/// the stroke's weight) and its brightest pixel's colour.
struct GlyphLook: CustomStringConvertible {
    let ink: Double
    let peak: (r: Int, g: Int, b: Int)

    /// 0.9.20's, measured on an iPhone 16 (3x) in the Slate theme: the menus' glyphs at medium weight in the system's
    /// paler tint, the magnifying glass and gear at regular weight in the accent.
    /// The references for this run: 0.9.20's under Bold Text when the simulator has it on (the walk is told with
    /// `HITLIST_BOLD_TEXT=1`, through `TEST_RUNNER_HITLIST_BOLD_TEXT`; a UI test cannot switch Bold Text itself).
    static var references: [String: GlyphLook] {
        ProcessInfo.processInfo.environment["HITLIST_BOLD_TEXT"] == "1" ? reference0920Bold : reference0920
    }

    /// 0.9.20's under Bold Text, measured the same way on the review's pictures (iPhone 16): the menus' glyphs heavier
    /// (the filter lines' stroke 3.10 pt), the magnifying glass and gear a semibold. The flip speaker was not pictured.
    static let reference0920Bold: [String: GlyphLook] = [
        "viewOptions": GlyphLook(ink: 1082, peak: (141, 192, 255)),
        "browseNew": GlyphLook(ink: 1966, peak: (141, 192, 255)),
        "browseButton": GlyphLook(ink: 833, peak: (108, 158, 255)),
        "settingsButton": GlyphLook(ink: 1225, peak: (108, 158, 255)),
    ]

    static let reference0920: [String: GlyphLook] = [
        "viewOptions": GlyphLook(ink: 570, peak: (141, 192, 255)),
        "flipSound": GlyphLook(ink: 830, peak: (141, 192, 255)),
        "browseNew": GlyphLook(ink: 1370, peak: (141, 192, 255)),
        "browseButton": GlyphLook(ink: 585, peak: (108, 158, 255)),
        "settingsButton": GlyphLook(ink: 935, peak: (108, 158, 255)),
    ]

    init(ink: Double, peak: (Int, Int, Int)) {
        self.ink = ink
        self.peak = peak
    }

    /// The glyph inside `frame` (points), on the screenshot `image` at `scale`.
    init(in image: CGImage, scale: CGFloat, around frame: CGRect, fillAt: CGPoint) {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let i = (y * width + x) * 4
            return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
        }
        let fill = pixel(Int(fillAt.x * scale), Int(fillAt.y * scale))
        var ink = 0.0, peak = (0, 0, 0)
        let x0 = max(0, Int((frame.minX - 3) * scale)), x1 = min(width, Int((frame.maxX + 3) * scale))
        // From 3 pt above the control's frame to 4.3 below it (60 to 103.3 pt on an iPhone 16).
        let y0 = max(0, Int((frame.minY - 3) * scale)), y1 = min(height, Int((frame.maxY + 4.3) * scale))
        for y in y0..<y1 {
            for x in x0..<x1 {
                let (r, g, b) = pixel(x, y)
                guard b - r > 40, b > 120 else { continue }
                ink += Double(max(0, b - fill.2)) / 255
                if b + g > peak.2 + peak.1 { peak = (r, g, b) }
            }
        }
        self.ink = ink
        self.peak = peak
    }

    func peakMatches(_ other: GlyphLook) -> Bool {
        abs(peak.r - other.peak.r) <= 6 && abs(peak.g - other.peak.g) <= 6 && abs(peak.b - other.peak.b) <= 6
    }

    var description: String { String(format: "ink %.0f peak (%d,%d,%d)", ink, peak.r, peak.g, peak.b) }
}
