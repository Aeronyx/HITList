import XCTest

/// Brief 242 on the iPhone (George: "simply changing the task to 'Tomorrow' requires the user to reach up and press a tiny button … the
/// calendar shouldn't even pop up initially"): the date menu, from the bottom of the screen, wherever a date is picked. Every screen is kept
/// as an attachment. On an iPad the same tests go through the popover; what only a sheet has is asked only where there is one.
final class DateMenuUITests: XCTestCase {
    private var app: XCUIApplication!

    private static let task = "Reply to Sam about the lease"

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "s242-\(UUID().uuidString.prefix(8))"
        app.launchArguments += ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES"]
        // A larger text size: TEST_RUNNER_HITLIST_DATE_TEXT_SIZE=UICTContentSizeCategoryAccessibilityXXXL
        if let size = ProcessInfo.processInfo.environment["HITLIST_DATE_TEXT_SIZE"] {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// A run that fails keeps its recording, the one way to see the motion: TEST_RUNNER_HITLIST_DATE_FILM=1.
    override func tearDown() {
        if ProcessInfo.processInfo.environment["HITLIST_DATE_FILM"] != nil { XCTFail("kept for its recording") }
    }

    // MARK: The editor

    /// The menu opens on its choices alone; a choice is one press; the calendar comes in the same place with a way back.
    func test1TheEditorsDate() throws {
        app.launch()
        go("today")
        openTask()
        let row = element("popoutDateRow")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.hasPrefix("Today"), row.label)
        row.tap()
        let menu = element("pickerCard")
        XCTAssertTrue(choice("today").waitForExistence(timeout: 5), "the menu")
        settle(menu)
        snapshot("editor 1 choices")
        XCTAssertFalse(element("datePickerBack").exists, "the choices and nothing else: no calendar")
        for name in ["today", "tomorrow", "weekend", "nextWeek", "none"] { XCTAssertTrue(choice(name).exists, name) }
        XCTAssertTrue(choice("today").isSelected, "the day in force")
        XCTAssertFalse(choice("tomorrow").isSelected)
        if isPhone {
            for id in ["dateChoice-today", "dateChoice-tomorrow", "datePickerCalendar", "datePickerRepeat"] {
                let frame = app.buttons[id].frame
                XCTAssertGreaterThanOrEqual(frame.height, 52, "\(id): a thumb's row")
                // On a folded Duo the sheet lies under the bar at its side too, and its rows end before it.
                XCTAssertGreaterThanOrEqual(frame.width, menu.frame.width - (isDuo ? 77 : 1), "\(id): across the whole width")
            }
            if !isLargeText { XCTAssertGreaterThan(choice("tomorrow").frame.minY, app.frame.height * (isDuo ? 0.3 : 0.39), "Tomorrow in the thumb's half") }
        }
        let choices = menu.frame

        app.buttons["datePickerCalendar"].tap()
        let back = element("datePickerBack")
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the calendar, with a way back")
        settle(menu)
        snapshot("editor 2 calendar")
        XCTAssertGreaterThanOrEqual(menu.frame.height, choices.height - 1, "never a smaller card")
        XCTAssertEqual(menu.frame.minX, choices.minX, accuracy: 1)
        XCTAssertEqual(menu.frame.width, choices.width, accuracy: 1)
        let days = app.buttons.matching(NSPredicate(format: "label MATCHES %@", "^[A-Z][a-z]+day, [A-Z][a-z]+ [0-9]+(, Today)?$")).allElementsBoundByIndex.map(\.frame)
        XCTAssertEqual(days.count, 42)
        if isPhone, days.count == 42 {
            XCTAssertGreaterThanOrEqual(days[7].midY - days[0].midY, 44, "from week to week")
            XCTAssertGreaterThanOrEqual(days[1].midX - days[0].midX, 44, "from day to day")
        }
        back.tap()
        XCTAssertTrue(choice("tomorrow").waitForExistence(timeout: 5), "the choices again")
        settle(menu)
        choice("tomorrow").tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5), "one press, and the menu has gone")
        XCTAssertTrue(row.label.hasPrefix("Tomorrow"), row.label)
        snapshot("editor 3 tomorrow")
    }

    /// A time, then a repeat, each in a step of its own, and both stay when only the day changes.
    func test2TimeAndRepeatStayWithANewDay() throws {
        app.launch()
        go("today")
        openTask()
        let row = element("popoutDateRow"), menu = element("pickerCard")
        row.tap()
        XCTAssertTrue(app.buttons["datePickerTime"].waitForExistence(timeout: 5))
        settle(menu)
        app.buttons["datePickerTime"].tap()
        XCTAssertTrue(app.buttons["dateTime-9"].waitForExistence(timeout: 5), "the four times")
        settle(menu)
        snapshot("editor 4 time")
        XCTAssertFalse(app.buttons["dateTime-none"].exists, "no time to take away yet")
        app.buttons["dateTime-9"].tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("9:00"), row.label)

        row.tap()
        XCTAssertTrue(app.buttons["datePickerRepeat"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["datePickerTime"].label.contains("9:00"), "the menu names the time")
        settle(menu)
        app.buttons["datePickerRepeat"].tap()
        XCTAssertTrue(app.buttons["repeatChoice-weekly"].waitForExistence(timeout: 5))
        settle(menu)
        snapshot("editor 5 repeat")
        app.buttons["repeatChoice-weekly"].tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))

        row.tap()
        XCTAssertTrue(app.buttons["dateChoice-nextWeek"].waitForExistence(timeout: 5))
        settle(menu)
        snapshot("editor 6 with a time and a repeat")
        choice("nextWeek").tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("9:00"), "the time stays: \(row.label)")
        XCTAssertTrue(row.label.contains("Every week"), "and the repeat: \(row.label)")

        // No time takes only the time.
        row.tap()
        XCTAssertTrue(app.buttons["datePickerTime"].waitForExistence(timeout: 5))
        settle(menu)
        app.buttons["datePickerTime"].tap()
        XCTAssertTrue(app.buttons["dateTime-none"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["dateTime-9"].isSelected)
        app.buttons["dateTime-none"].tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        XCTAssertFalse(row.label.contains("9:00"), row.label)
        XCTAssertTrue(row.label.contains("Every week"), row.label)
    }

    /// A time typed: the keyboard comes for the field, and the editor under the menu stands where it stood when both have gone.
    func test6ATimeIsTyped() throws {
        app.launch()
        go("today")
        openTask()
        let row = element("popoutDateRow"), menu = element("pickerCard"), editor = element("editorCard").frame
        row.tap()
        XCTAssertTrue(app.buttons["datePickerTime"].waitForExistence(timeout: 5))
        settle(menu)
        app.buttons["datePickerTime"].tap()
        let field = app.textFields["pickerTimeField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        settle(menu)
        // The edge of its box, over the clock: all of it takes the press.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: -20, dy: 0)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("7:45am")
        settle(menu)
        snapshot("editor 7 a time typed")
        if isPhone { XCTAssertTrue(field.isHittable, "the field stays in sight over the keyboard") }
        app.typeText("\n")
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("7:45"), row.label)
        settle(element("editorCard"))
        XCTAssertEqual(element("editorCard").frame.minY, editor.minY, accuracy: 1, "the editor did not rise for the menu's keyboard")
    }

    /// The deadline's is the same menu under its own name.
    func test3TheDeadline() throws {
        app.launch()
        go("today")
        openTask()
        let pill = element("popoutDeadlineChip"), menu = element("pickerCard")
        for _ in 0..<4 where !pill.isHittable { element("editorPills").swipeLeft() }
        pill.tap()
        XCTAssertTrue(choice("today").waitForExistence(timeout: 5))
        settle(menu)
        XCTAssertTrue(app.staticTexts["Deadline"].exists, "its name")
        XCTAssertFalse(choice("none").exists, "no deadline to take away")
        XCTAssertFalse(app.buttons["datePickerTime"].exists)
        snapshot("deadline 1 choices")
        app.buttons["datePickerCalendar"].tap()
        XCTAssertTrue(element("datePickerBack").waitForExistence(timeout: 5))
        settle(menu)
        snapshot("deadline 2 calendar")
        element("datePickerBack").tap()
        XCTAssertTrue(choice("weekend").waitForExistence(timeout: 5))
        choice("weekend").tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        // The pill itself, not the × it has now.
        app.buttons.matching(NSPredicate(format: "identifier == 'popoutDeadlineChip' AND label BEGINSWITH 'Deadline'")).firstMatch.tap()
        XCTAssertTrue(choice("none").waitForExistence(timeout: 5))
        XCTAssertTrue(choice("none").label.hasPrefix("No deadline"), choice("none").label)
        settle(menu)
        snapshot("deadline 3 with one")
        choice("none").tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
    }

    // MARK: Quick add

    /// The menu takes the keyboard's place and gives it back; the card stands above whichever is there, the words in it in sight.
    func test4QuickAdd() throws {
        app.launch()
        go("inbox")
        openQuickAdd()
        app.typeText("Water the plants")
        let card = element(isPhone ? "quickAddCard" : "quickAddTitle"), menu = element("pickerCard")
        settle(card)
        let onTheKeyboard = card.frame
        snapshot("quick add 1 keyboard")
        element("quickAddDateChip").tap()
        XCTAssertTrue(choice("tomorrow").waitForExistence(timeout: 5))
        settle(menu)
        settle(card)
        snapshot("quick add 2 choices")
        if isPhone {
            XCTAssertFalse(app.keyboards.firstMatch.exists, "the menu has the keyboard's place")
            // At the largest text the two are taller than the screen: the card stays on it, and the menu lies over its foot.
            if !isLargeText { XCTAssertLessThanOrEqual(card.frame.maxY, menu.frame.minY, "the card above it, whole") }
            XCTAssertGreaterThanOrEqual(card.frame.minY, isDuo ? 24 : 40, "and on the screen") // no status bar above it on a Duo
            app.buttons["datePickerCalendar"].tap()
            XCTAssertTrue(element("datePickerBack").waitForExistence(timeout: 5))
            settle(menu)
            settle(card)
            snapshot("quick add 3 calendar")
            if !isLargeText { XCTAssertLessThanOrEqual(card.frame.maxY, menu.frame.minY, "above the calendar too") }
            element("datePickerBack").tap()
            XCTAssertTrue(choice("tomorrow").waitForExistence(timeout: 5))
        }
        choice("tomorrow").tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard is back")
        settle(card)
        XCTAssertEqual(card.frame.minY, onTheKeyboard.minY, accuracy: 1, "and the card where it was")
        XCTAssertTrue(element("quickAddDateChip").label.contains("Tomorrow"), element("quickAddDateChip").label)
        app.typeText("please")
        XCTAssertTrue("\(element("quickAddTitle").value ?? "")".contains("please"), "typing goes on")
        snapshot("quick add 4 the keyboard again")
    }

    // MARK: The lists

    /// "Reschedule…" in a row's menu and the swipe in Upcoming open the same menu.
    func test5TheLists() throws {
        app.launch()
        go("today")
        let title = app.staticTexts[Self.task].firstMatch, menu = element("pickerCard")
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.press(forDuration: 0.9)
        let item = app.buttons["Reschedule…"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "the row's menu")
        item.tap()
        XCTAssertTrue(choice("tomorrow").waitForExistence(timeout: 6))
        settle(menu)
        snapshot("row 1 choices")
        XCTAssertTrue(choice("none").exists, "its date can go")
        XCTAssertFalse(app.buttons["datePickerTime"].exists, "a row moves the day alone")
        choice("tomorrow").tap()
        XCTAssertTrue(menu.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Moved to Tomorrow, Undo"].waitForExistence(timeout: 5))
        snapshot("row 2 moved")
    }

    /// A phone on its side is too short for all of the menu: it scrolls, and nothing in it is out of reach.
    func test7OnItsSide() throws {
        app.launch()
        try XCTSkipUnless(isPhone)
        go("today")
        openTask()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let row = element("popoutDateRow"), menu = element("pickerCard"), repeats = app.buttons["datePickerRepeat"].firstMatch
        settle(element("editorCard"))
        for _ in 0..<3 where !row.isHittable { element("editorCard").swipeUp() }
        row.tap()
        XCTAssertTrue(choice("today").waitForExistence(timeout: 5))
        settle(menu)
        snapshot("side 1 choices")
        for _ in 0..<3 where !repeats.isHittable { menu.swipeUp() }
        XCTAssertTrue(repeats.isHittable, "the last row, in reach")
        settle(menu)
        snapshot("side 2 the last rows")
        app.buttons["datePickerCalendar"].firstMatch.tap()
        XCTAssertTrue(element("datePickerBack").waitForExistence(timeout: 5))
        settle(menu)
        snapshot("side 3 calendar")
    }

    // MARK: Helpers

    private var isPhone: Bool { app.frame.width < 500 }
    /// Folded: wider than any iPhone, and as short as the smallest.
    private var isDuo: Bool { isPhone && app.frame.width > 450 }
    private var isLargeText: Bool { ProcessInfo.processInfo.environment["HITLIST_DATE_TEXT_SIZE"] != nil }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
    private func choice(_ name: String) -> XCUIElement { app.buttons["dateChoice-\(name)"].firstMatch }

    private func go(_ tab: String) {
        let button = app.buttons["tab-\(tab)"]
        guard button.waitForExistence(timeout: 20) else {
            // An iPad's sidebar.
            let row = app.staticTexts[tab.capitalized].firstMatch
            if row.waitForExistence(timeout: 5), row.isHittable { row.tap() }
            return
        }
        button.tap()
        _ = button.wait(for: \.isSelected, toEqual: true, timeout: 5)
    }

    private func openTask() {
        let title = app.staticTexts[Self.task].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the demo's task")
        for _ in 0..<4 where !title.isHittable { app.swipeUp() }
        title.tap()
        XCTAssertTrue(element("editorTitle").waitForExistence(timeout: 5), "the editor")
        settle(element("editorCard"))
    }

    private func openQuickAdd() {
        app.buttons["quickAddButton"].firstMatch.tap()
        XCTAssertTrue(element("quickAddTitle").waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
    }

    /// Until it stands still.
    private func settle(_ element: XCUIElement) {
        var last = CGRect.null
        for _ in 0..<30 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            guard element.exists else { continue }
            let now = element.frame
            if now == last { break }
            last = now
        }
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
