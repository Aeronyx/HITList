import XCTest
import UIKit

/// Brief 183 on the iPhone: a task row's swipes and its menu's calendar.
///
/// George, 2026-12-01: "Swiping far enough left on a task should move it without an extra button press, and same thing
/// for far enough right to delete (except a confirmation prompt/box should pop up to confirm deletions)." The sides stay
/// as they are: carried through on the leading side, a swipe moves the task to tomorrow; on the trailing side it asks to
/// delete (the one question every delete asks) and deletes on its yes.
///
/// Everything runs on a store of its own with the demo week (`-seedDemoData`), no iCloud, nothing that needs a
/// permission, so the supervisor can run it on a phone too:
///
///     xcodebuild test -project HITList.xcodeproj -scheme HITListUITests -destination 'platform=iOS,name=<phone>' \
///       -allowProvisioningUpdates -only-testing:HITListUITests/RowSwipeUITests
///
/// Rows are found as VoiceOver reads them (`-voiceOverRows YES`: one element per row, its title the label and the rest of
/// the row its value), and dragged by screen coordinates, as a finger would, never with `swipeLeft()`.
final class RowSwipeUITests: XCTestCase {
    private var app: XCUIApplication!
    /// What each drag did, one line each, kept as a text attachment ("What a full swipe does").
    private var findings: [String] = []

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        // An iPad on its side, where the split view keeps the sidebar beside the list (as `SweepPolishUITests` holds it).
        XCUIDevice.shared.orientation = isPad ? .landscapeLeft : .portrait
    }

    /// An iPad: the sidebar instead of the tabs (brief 196 runs the calendar's tests there too).
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func tearDown() {
        if !findings.isEmpty {
            let report = XCTAttachment(string: findings.joined(separator: "\n"))
            report.name = "What a full swipe does"
            report.lifetime = .keepAlways
            add(report)
            print("RowSwipe findings:\n" + findings.joined(separator: "\n"))
        }
        super.tearDown()
    }

    private func launch(extra: [String] = []) {
        app.terminate()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r183-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES",
                               "-voiceOverRows", "YES"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 30)
                          || (isPad && app.staticTexts["Inbox"].firstMatch.waitForExistence(timeout: 10)), "the app is up")
        pause(1.5)
    }

    // MARK: The rules (always run, one or two launches each)

    /// Rows of the demo week by title, mid-screen on an iPhone 16 and larger: no walk over every row.
    private enum Demo {
        static let undated = "Read the article Alex sent"
        static let alsoUndated = "Birthday present ideas for Mum"
        static let deletable = ["Gym", "Buy groceries", "Book flights for the trip"]
        static let today = "Buy groceries"
        static let todayMenu = "Reply to Sam about the lease"
        static let upcoming = "Reply to Sam about the lease"
        static let upcomingMenu = "Call the dentist"
    }

    /// Carried through to the right, a swipe moves the task to tomorrow with no press (Inbox, then once on Today); a short
    /// one shows Tomorrow and a tap on it moves the task; carried through to the left it asks (once on Upcoming, Cancel
    /// keeps the row at rest). Every row function shares one modifier: Inbox proves the system's swipe.
    func test1AFullSwipeDoesItsAction() throws {
        launch()
        open(.inbox)
        let undated = row(titled: Demo.undated)
        XCTAssertTrue(undated.waitForExistence(timeout: 10))
        drag(undated, .leading, .fast)
        XCTAssertTrue(waitUntil { self.value(of: Demo.undated).hasPrefix("Tomorrow") },
                      "a full swipe right moves it to tomorrow, no press: \(value(of: Demo.undated))")
        XCTAssertFalse(swipeButton("Tomorrow").isHittable, "and leaves no button showing")
        // The move's toast (brief 213) sits beside the "+", over the list's last row, which is the next one dragged. The
        // whole toast is its Undo and a swipe on it puts it away (George's rule), so a finger waits for it to go, as it
        // does after a completion (`Rev213ToastUITests` holds what a swipe on it does).
        XCTAssertTrue(app.buttons["Moved to Tomorrow, Undo"].waitForNonExistence(timeout: 10), "the move's toast goes by itself")

        let other = row(titled: Demo.alsoUndated)
        drag(other, .leading, .short)
        let tomorrow = swipeButton("Tomorrow")
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 3), "a short swipe shows Tomorrow")
        XCTAssertFalse(value(of: Demo.alsoUndated).hasPrefix("Tomorrow"), "and moves nothing by itself")
        snapshot("Inbox, half swiped toward Tomorrow")
        tomorrow.tap()
        XCTAssertTrue(waitUntil { self.value(of: Demo.alsoUndated).hasPrefix("Tomorrow") }, "Tomorrow moves it")

        open(.today)
        let today = row(titled: Demo.today)
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        drag(today, .leading, .fast)
        XCTAssertTrue(today.waitForNonExistence(timeout: 5), "Today: a full swipe right moves it out of Today")

        open(.upcoming)
        let upcoming = row(titled: Demo.upcoming)
        XCTAssertTrue(upcoming.waitForExistence(timeout: 5))
        let rest = upcoming.frame.minX
        drag(upcoming, .trailing, .fast)
        XCTAssertTrue(app.staticTexts[Self.question(Demo.upcoming)].waitForExistence(timeout: 5), "Upcoming: a full swipe left asks")
        cancelQuestion()
        XCTAssertTrue(app.staticTexts[Self.question(Demo.upcoming)].waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitUntil { upcoming.exists && abs(upcoming.frame.minX - rest) < 2 }, "Cancel: the row back at rest")
    }

    /// The row's menu on Today and Upcoming (Upcoming had a menu of its own until brief 183): Priority, Reschedule (Today,
    /// Tomorrow, Next Week, Pick Date…; no Remove Date), and Pick Date… opens the app's calendar on the row with the
    /// task's day ringed; on Today a tap on a day moves the task there (it leaves Today).
    func test4RescheduleEndsInACalendar() throws {
        launch()
        for (screen, title) in [(Screen.today, Demo.todayMenu), (.upcoming, Demo.upcomingMenu)] {
            open(screen)
            let target = row(titled: title)
            XCTAssertTrue(target.waitForExistence(timeout: 10), "\(screen): \(title)")
            openMenu(on: target)
            XCTAssertTrue(app.buttons["Priority"].exists, "\(screen): Priority in the menu")
            XCTAssertFalse(app.buttons["Remove Date"].exists, "\(screen): no Remove Date in the menu")
            XCTAssertFalse(app.buttons["Pick Date…"].exists, "\(screen): the dates are under Reschedule, not loose in the menu")
            app.buttons["Reschedule"].firstMatch.tap()
            for word in ["Tomorrow", "Next Week", "Pick Date…"] {
                XCTAssertTrue(menuItem(word).waitForExistence(timeout: 3), "\(screen): \(word) under Reschedule")
            }
            XCTAssertFalse(app.buttons["Remove Date"].exists, "\(screen): no Remove Date under Reschedule")
            let ys = ["Tomorrow", "Next Week", "Pick Date…"].map { menuItem($0).frame.midY }
            XCTAssertEqual(ys, ys.sorted(), "\(screen): Tomorrow, Next Week, Pick Date… in order")
            let todayItem = app.buttons.matching(NSPredicate(format: "label == 'Today' AND NOT (identifier BEGINSWITH 'tab-')"))
                .allElementsBoundByIndex.map(\.frame.midY).filter { $0 < ys[0] && ys[0] - $0 < 80 }
            XCTAssertFalse(todayItem.isEmpty, "\(screen): Today just above Tomorrow")
            if screen == .today { snapshot("Today, the row's menu with Reschedule open") }
            menuItem("Pick Date…").tap()
            let card = app.descendants(matching: .any)["pickDateCard"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 5), "\(screen): Pick Date… opens our calendar")
            XCTAssertFalse(app.datePickers.firstMatch.exists, "\(screen): never the system's date picker")
            snapshot("\(screen): the calendar on a row")
            if screen == .today {
                let ringed = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', Today'")).firstMatch
                XCTAssertTrue(ringed.waitForExistence(timeout: 3) && ringed.isSelected, "the task's day (today) is ringed")
                let later = try XCTUnwrap(dayButton(daysFromNow: 2), "a day two days on")
                later.tap()
                XCTAssertTrue(card.waitForNonExistence(timeout: 5), "a day applies at once")
                XCTAssertTrue(target.waitForNonExistence(timeout: 5), "the task moved off Today")
            } else {
                dismissPopover()
                XCTAssertTrue(card.waitForNonExistence(timeout: 5))
            }
        }
    }

    // MARK: A Flipboard switch's row moves no date (brief 196)

    /// A red switch opted in to Today ("Overdue becomes task", from its card on the Flipboard): carried through to the
    /// right its row moves nothing and stays red in Today; a short swipe shows no Tomorrow; its menu has no Reschedule
    /// (Priority, Delete stay); the trailing side still offers Delete. An ordinary row beside it keeps its Tomorrow.
    func test6ASwitchsRowMovesNoDate() throws {
        launch()
        let water = "Water the plants"
        optInToToday(water)
        open(.today)
        let target = row(titled: water)
        XCTAssertTrue(target.waitForExistence(timeout: 10), "the opted-in switch is in Today")
        XCTAssertTrue(value(of: water).contains("Flipboard switch"), "and reads as a switch: \(value(of: water))")

        // An ordinary row on the same list keeps its Tomorrow.
        let ordinary = row(titled: Demo.today)
        XCTAssertTrue(ordinary.waitForExistence(timeout: 5))
        drag(ordinary, .leading, .short)
        XCTAssertTrue(swipeButton("Tomorrow").waitForExistence(timeout: 3), "an ordinary row still shows Tomorrow")
        putAway()

        drag(target, .leading, .fast)
        pause(1.2)
        XCTAssertFalse(swipeButton("Tomorrow").isHittable, "no Tomorrow")
        closeCardIfADragOpenedIt("a full swipe right")
        XCTAssertTrue(target.exists, "a full swipe right leaves the switch in Today")
        XCTAssertTrue(value(of: water).contains("Flipboard switch"), "still red: \(value(of: water))")
        putAway()

        drag(target, .leading, .short)
        pause(0.8)
        XCTAssertFalse(swipeButton("Tomorrow").isHittable, "a short swipe right shows no Tomorrow")
        closeCardIfADragOpenedIt("a short swipe right")
        snapshot("A switch's row, after a swipe right: nothing to move it, still red")
        putAway()

        drag(target, .trailing, .short)
        XCTAssertTrue(swipeButton("Delete").waitForExistence(timeout: 3), "a short swipe left still shows Delete")
        snapshot("A switch's row, swiped left: Delete")
        putAway()

        target.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Priority"].waitForExistence(timeout: 5), "the switch's menu: Priority")
        XCTAssertTrue(menuItem("Delete").exists, "the switch's menu: Delete")
        XCTAssertFalse(app.buttons["Reschedule"].exists, "the switch's menu: no Reschedule")
        XCTAssertFalse(app.buttons["Pick Date…"].exists, "the switch's menu: no Pick Date…")
        snapshot("A switch's row, its menu")
        dismissMenu()
    }

    /// The Flipboard tab, the switch's tile → Edit switch… → Overdue becomes task on → Save (as `HITListUITests` does).
    private func optInToToday(_ title: String) {
        let tab = app.buttons["tab-flipboard"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "the Flipboard tab")
        tab.tap()
        let tile = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10), "\(title) on the Flipboard")
        IdleWaits.offWhileAMenuIsOpen()
        tile.press(forDuration: 1.0)
        let edit = app.buttons["Edit switch…"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "the tile's menu")
        edit.tap()
        let toggle = app.switches["switchOverdueToggle"].exists ? app.switches["switchOverdueToggle"]
            : app.descendants(matching: .any)["switchOverdueToggle"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Overdue becomes task")
        toggle.tap()
        app.buttons["switchSave"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["switchName"].firstMatch.waitForNonExistence(timeout: 5))
        pause()
    }

    /// A drag across a row with nothing on that side is an ordinary touch: where it lifted as a tap, the switch's card
    /// opened (as a tap on the row does). Noted as a finding, and the card closed so the next step starts from the list.
    private func closeCardIfADragOpenedIt(_ what: String) {
        let editor = app.descendants(matching: .any)["editorTitle"].firstMatch
        guard editor.waitForExistence(timeout: 1.5) else {
            findings.append("A switch's row, \(what): nothing happened")
            return
        }
        findings.append("A switch's row, \(what): the switch's card opened, as a tap on the row does")
        let close = app.buttons["Close"].firstMatch
        if close.exists, close.isHittable { close.tap() } else { app.swipeDown() }
        _ = editor.waitForNonExistence(timeout: 5)
        pause()
    }

    /// Closes an open row menu: a tap high on the screen, clear of the menu and the lifted row.
    private func dismissMenu() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        pause()
    }

    // MARK: Pick Date… opens, and the calendar fits (brief 196)

    /// Pick Date… opens the calendar every time it is chosen, and the calendar fits the room the row has: whole on the
    /// screen, no wider than it, with today's day reachable inside the card (scrolled to where the room is short). Run at
    /// the largest text size and, on an iPhone, on its side, from a row in Today; the pictures are the brief's. With
    /// `TEST_RUNNER_HITLIST_ROWCAL_SHOTS=<folder>` each case also writes its screen there.
    func test7TheRowsCalendarFitsTheLargestText() throws {
        launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openRowCalendar(on: .today, title: Demo.todayMenu, case: "largest text")
    }

    func test8TheRowsCalendarFitsOnItsSide() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPhone held on its side")
        launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        pause(1.5)
        openRowCalendar(on: .today, title: Demo.todayMenu, case: "on its side")
    }

    /// The same at the default text size on whatever this runs on: the Duo's outer display (its own simulator, upright),
    /// an iPad, an iPhone. A row low on the screen, so the card has the less room of the two sides to choose from too.
    func test11TheRowsCalendarFitsThisScreen() throws {
        launch()
        openRowCalendar(on: .today, title: Demo.todayMenu, case: "default size, \(Int(app.windows.firstMatch.frame.width)) pt across")
        openRowCalendar(on: .today, title: Demo.today, case: "default size, a lower row")
    }

    /// Pick Date… twice on the same row, and once from Upcoming: the calendar opens each time (the flag never sticks).
    func test9PickDateOpensEveryTime() throws {
        launch()
        for (screen, title) in [(Screen.today, Demo.todayMenu), (.today, Demo.todayMenu), (.upcoming, Demo.upcomingMenu)] {
            open(screen)
            let target = row(titled: title)
            XCTAssertTrue(target.waitForExistence(timeout: 10), "\(screen): \(title)")
            openMenu(on: target)
            app.buttons["Reschedule"].firstMatch.tap()
            XCTAssertTrue(menuItem("Pick Date…").waitForExistence(timeout: 3))
            menuItem("Pick Date…").tap()
            let card = app.descendants(matching: .any)["pickDateCard"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 5), "\(screen): Pick Date… opens the calendar")
            dismissPopover()
            XCTAssertTrue(card.waitForNonExistence(timeout: 5), "\(screen): a tap outside closes it")
        }
        // Upcoming's swipe sets the flag itself (no menu, no opener), twice on a row that never had its calendar. An
        // iPad's Upcoming is the board, whose cards have no swipes.
        guard !isPad else { return }
        let other = row(titled: Demo.upcoming)
        XCTAssertTrue(other.waitForExistence(timeout: 5), "Upcoming: \(Demo.upcoming)")
        for pass in 1...2 {
            drag(other, .leading, .short)
            let pick = swipeButton("Pick Date")
            XCTAssertTrue(pick.waitForExistence(timeout: 3), "Upcoming's swipe shows Pick Date (\(pass))")
            pick.tap()
            let card = app.descendants(matching: .any)["pickDateCard"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 6), "the swipe's Pick Date opens the calendar (\(pass))")
            dismissPopover()
            XCTAssertTrue(card.waitForNonExistence(timeout: 5))
            putAway()
        }
    }

    private func openRowCalendar(on screen: Screen, title: String, case name: String) {
        open(screen)
        let target = row(titled: title)
        XCTAssertTrue(target.waitForExistence(timeout: 10), "\(name): \(title)")
        for _ in 0..<4 where !target.isHittable { app.swipeUp(); pause(0.5) }
        openMenu(on: target)
        app.buttons["Reschedule"].firstMatch.tap()
        XCTAssertTrue(menuItem("Pick Date…").waitForExistence(timeout: 3), "\(name): Pick Date…")
        menuItem("Pick Date…").tap()
        let card = app.descendants(matching: .any)["pickDateCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "\(name): the calendar opens")
        pause(1)
        keep(name)
        let window = app.windows.firstMatch.frame
        let popover = app.popovers.firstMatch.exists ? app.popovers.firstMatch.frame : card.frame
        XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(popover), "\(name): the card \(popover) inside \(window)")
        XCTAssertLessThanOrEqual(card.frame.width, window.width - 2 * 10 + 1, "\(name): no wider than the screen")
        let preset = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Today, ")).firstMatch
        assertWhole(preset, "\(name): the first preset")
        // Today's day in the month: on screen, or scrolled to inside the card.
        let today = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', Today'")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 3), "\(name): today's day")
        for _ in 0..<4 where !(today.isHittable && popover.contains(today.frame)) {
            scrollCard(up: false)
        }
        assertWhole(today, "\(name): today's day, inside the card")
        XCTAssertTrue(popover.insetBy(dx: -1, dy: -1).contains(today.frame), "\(name): today's day \(today.frame) in the card \(popover)")
        // The month's last day, on the grid's last rows: reached inside the card, never cut off below it.
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .month, for: Date())!
        let last = calendar.date(byAdding: .day, value: -1, to: start.end)!
        let lastDay = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@",
                                                       last.formatted(.dateTime.weekday(.wide).month(.wide).day()))).firstMatch
        XCTAssertTrue(lastDay.waitForExistence(timeout: 3), "\(name): the month's last day")
        for _ in 0..<6 where !(lastDay.isHittable && popover.contains(lastDay.frame)) {
            scrollCard(up: false)
        }
        XCTAssertTrue(lastDay.isHittable && popover.insetBy(dx: -1, dy: -1).contains(lastDay.frame),
                      "\(name): the month's last day \(lastDay.frame) reached inside the card \(popover)")
        // The size cap (`HITType.controlSizeCap`, the first accessibility size): the month's name in the card's headline
        // at that size is about 40 pt tall; at the largest size it was over 60, and the days' numbers ran into each other.
        let month = app.staticTexts[Date().formatted(.dateTime.month(.wide).year())].firstMatch
        if month.exists {
            XCTAssertLessThan(month.frame.height, 52, "\(name): the card's text stops at the cap (\(month.frame.height) pt)")
        }
        dismissPopover()
    }

    /// Upcoming's Week layout → Overdue (a popover on iPad, a sheet on iPhone) → a row's menu → Pick Date…: the calendar
    /// shows, never nothing (brief 196, item 4), and a day picked there moves the task out of Overdue.
    func test10ACalendarFromTheOverdueList() throws {
        launch(extra: ["-upcomingLayout", "week"])
        let late = "Pay the plumber"
        addTask("\(late) yesterday p1")
        open(.upcoming)
        let overdue = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Overdue")).firstMatch
        XCTAssertTrue(overdue.waitForExistence(timeout: 10), "Overdue in the Week layout's header")
        overdue.tap()
        let list = app.descendants(matching: .any)["weekOverdueList"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the Overdue list")
        let target = app.staticTexts[late].firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 5), "\(late) in it")
        target.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Reschedule"].waitForExistence(timeout: 5), "the row's menu")
        app.buttons["Reschedule"].firstMatch.tap()
        XCTAssertTrue(menuItem("Pick Date…").waitForExistence(timeout: 3))
        menuItem("Pick Date…").tap()
        let card = app.descendants(matching: .any)["pickDateCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 6), "the calendar shows from inside the Overdue list")
        pause(0.8)
        keep("from the Overdue list")
        let later = try XCTUnwrap(dayButton(daysFromNow: 2), "a day two days on")
        later.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "a day applies at once")
        XCTAssertTrue(waitUntil { !self.app.staticTexts[late].exists || !list.exists }, "the task left Overdue")
    }

    /// Quick add from the +: the line as typed, saved.
    private func addTask(_ line: String) {
        let island = app.buttons["quickAddButton"].firstMatch, toolbar = app.buttons["toolbarAddTask"].firstMatch
        XCTAssertTrue(island.waitForExistence(timeout: 10) || toolbar.exists, "the +")
        (island.exists ? island : toolbar).tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        if !app.keyboards.firstMatch.waitForExistence(timeout: 5) { title.tap() }
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        app.typeText(line + " ")
        let save = app.buttons["quickAddSave"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        // The line's p1 is on its chip until the line is saved; a busy machine may drop the first tap.
        let unsaved = app.buttons.matching(NSPredicate(format: "identifier == 'quickAddPriorityChip' AND label == 'Priority: P1'"))
            .firstMatch
        pause(3)
        if unsaved.exists, save.exists, save.isHittable { save.tap(); pause(3) }
        let close = app.buttons["xmark"].firstMatch
        if close.exists, close.isHittable { close.tap() }
        _ = title.waitForNonExistence(timeout: 5)
        pause()
    }

    /// A finger inside the open card, dragged a third of its height (toward its top unless `up`), as a person scrolls it.
    private func scrollCard(up: Bool) {
        let frame = app.popovers.firstMatch.exists ? app.popovers.firstMatch.frame
            : app.descendants(matching: .any)["pickerCard"].firstMatch.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let low = origin.withOffset(CGVector(dx: frame.midX, dy: frame.maxY - frame.height * 0.2))
        let high = origin.withOffset(CGVector(dx: frame.midX, dy: frame.minY + frame.height * 0.35))
        (up ? high : low).press(forDuration: 0.05, thenDragTo: up ? low : high, withVelocity: XCUIGestureVelocity(300),
                                thenHoldForDuration: 0.2)
        pause(0.6)
    }

    /// On screen, tappable and inside the window.
    private func assertWhole(_ control: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard control.waitForExistence(timeout: 3) else { return XCTFail("\(what): not there", file: file, line: line) }
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(control.isHittable, "\(what): tappable", file: file, line: line)
        XCTAssertTrue(window.contains(control.frame), "\(what): \(control.frame) inside \(window)", file: file, line: line)
    }

    /// The screen as it is, attached, and written to `HITLIST_ROWCAL_SHOTS` when that is set.
    private func keep(_ name: String) {
        // The screen's, which is drawn the way the device is held (the app's came back half black on its side).
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "The row's calendar, \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["HITLIST_ROWCAL_SHOTS"] {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    // MARK: Brief 213: the menu's Delete asks; a move shows its toast with Undo

    /// A long press on a row of Today, then Delete: the one question, saying it can't be undone; Cancel keeps the task.
    func test7TheMenusDeleteAsks() throws {
        launch()
        open(.today)
        let title = Demo.todayMenu
        let target = row(titled: title)
        XCTAssertTrue(target.waitForExistence(timeout: 10), title)
        openMenu(on: target)
        let delete = menuItem("Delete")
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "the row's menu: Delete")
        delete.tap()
        let question = app.staticTexts[Self.question(title)]
        XCTAssertTrue(question.waitForExistence(timeout: 5), "the menu's Delete asks")
        XCTAssertTrue(app.staticTexts["This can’t be undone."].exists, "and says it can't be undone")
        XCTAssertTrue(target.exists, "nothing goes before the answer")
        pause()
        snapshot("213 The delete question from a row's menu")
        cancelQuestion()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row(titled: title).waitForExistence(timeout: 5), "Cancel keeps the task")
    }

    /// Today: a swipe to Tomorrow shows "Moved to Tomorrow · Undo" beside the "+"; Undo puts the task back under Today. A
    /// second move replaces the toast, and its Undo puts back only the second.
    func test8AMovesToastUndoes() throws {
        launch()
        open(.today)
        let title = Demo.today
        let target = row(titled: title)
        XCTAssertTrue(target.waitForExistence(timeout: 10), title)
        let heading = Self.heading(above: target.frame, in: app)
        drag(target, .leading, .fast)
        XCTAssertTrue(target.waitForNonExistence(timeout: 5), "moved out of Today")
        let toast = app.buttons["Moved to Tomorrow, Undo"]
        XCTAssertTrue(toast.waitForExistence(timeout: 3), "the move's toast")
        pause()
        snapshot("213 The toast after a swipe to Tomorrow")
        toast.tap()
        let back = row(titled: title)
        XCTAssertTrue(back.waitForExistence(timeout: 5), "Undo: back in Today")
        XCTAssertEqual(Self.heading(above: back.frame, in: app), heading, "under the same heading as before")
        XCTAssertTrue(toast.waitForNonExistence(timeout: 3), "the toast goes with its Undo")

        // Two moves: one toast, the second's.
        drag(row(titled: title), .leading, .fast)
        XCTAssertTrue(toast.waitForExistence(timeout: 3))
        let second = row(titled: Demo.todayMenu)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        drag(second, .leading, .fast)
        XCTAssertTrue(second.waitForNonExistence(timeout: 5), "the second moved out of Today")
        let toasts = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', Undo'"))
        XCTAssertTrue(waitUntil { toasts.count == 1 }, "one toast at a time: \(toasts.count)")
        toasts.firstMatch.tap()
        XCTAssertTrue(row(titled: Demo.todayMenu).waitForExistence(timeout: 5), "the second move undone")
        XCTAssertFalse(row(titled: title).exists, "the first stays on tomorrow")
    }

    /// At the largest text size (Accessibility XXXL): the move's toast leaves out its glyph and its words take two lines
    /// rather than being cut to a letter (brief 213's second review, C2); a completion's toast at the same size beside it,
    /// for comparison.
    func test10TheToastsAtTheLargestTextSize() throws {
        launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        open(.today)
        // The first row: at this size the screen holds two.
        let title = Demo.todayMenu
        let target = row(titled: title)
        XCTAssertTrue(target.waitForExistence(timeout: 10), title)
        drag(target, .leading, .fast)
        let toast = app.buttons["Moved to Tomorrow, Undo"]
        XCTAssertTrue(toast.waitForExistence(timeout: 5), "the move's toast")
        pause()
        snapshot("213 The move toast at the largest text size")
        XCTAssertTrue(toast.waitForNonExistence(timeout: 10))
        let gym = row(titled: "Gym")
        XCTAssertTrue(gym.waitForExistence(timeout: 5))
        gym.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.12)).tap()
        let completed = app.buttons["Completed ‘Gym’, Undo"]
        XCTAssertTrue(completed.waitForExistence(timeout: 5), "the completion's toast")
        pause()
        snapshot("213 The completion toast at the largest text size")
    }

    /// Settings → General has no "Confirm before deleting" any more.
    func test9GeneralHasNoConfirmBeforeDeleting() throws {
        launch()
        open(.inbox)
        app.buttons["browseButton"].firstMatch.tap()
        let gear = app.buttons["settingsButton"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 5))
        gear.tap()
        let general = app.descendants(matching: .any)["settings-page-general"].firstMatch
        XCTAssertTrue(general.waitForExistence(timeout: 5), "Settings opened")
        general.tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings-badge"].firstMatch.waitForExistence(timeout: 5), "General")
        XCTAssertFalse(app.descendants(matching: .any)["settings-confirm-delete"].firstMatch.exists, "no Confirm before deleting")
        XCTAssertFalse(app.staticTexts["Confirm before deleting"].exists)
        pause()
        snapshot("213 Settings → General")
    }

    // MARK: The swipe's Delete always asks, however it is reached (round 38's ruling)

    /// The three ways a finger reaches the swipe's Delete (every Delete asks since brief 213, which took the setting
    /// Confirm before deleting away): the question shows;
    /// Cancel leaves the row at rest and the task in place; Delete removes that task and no other. The third way is the
    /// review's finding 1: a touch that begins on the system's red button, dragged on across the row.
    func test5TheSwipesDeleteAlwaysAsks() throws {
        launch()
        open(.inbox)
        var left = Demo.deletable
        for (way, title) in zip(DeleteWay.allCases, Demo.deletable) {
            let target = row(titled: title)
            XCTAssertTrue(target.waitForExistence(timeout: 10), "\(way): \(title)")
            let rest = target.frame.minX
            let question = app.staticTexts[Self.question(title)]

            reach(target, way)
            XCTAssertTrue(question.waitForExistence(timeout: 5), "\(way): it asks")
            XCTAssertTrue(target.exists, "\(way): nothing goes before the answer")
            if way == .dragTheButton { snapshot("\(way): the question") }
            cancelQuestion()
            XCTAssertTrue(question.waitForNonExistence(timeout: 5))
            XCTAssertTrue(waitUntil { target.exists && abs(target.frame.minX - rest) < 2 }, "\(way): Cancel, the row at rest")
            XCTAssertTrue(waitUntil { !self.swipeButton("Delete").isHittable }, "\(way): no Delete left showing")

            reach(target, way)
            XCTAssertTrue(question.waitForExistence(timeout: 5), "\(way): it asks again")
            confirmQuestion()
            XCTAssertTrue(target.waitForNonExistence(timeout: 5), "\(way): Delete removes it")
            left.removeAll { $0 == title }
            for kept in left + [Demo.undated] {
                XCTAssertTrue(row(titled: kept).exists, "\(way): and no other (\(kept) is there)")
            }
        }
    }

    enum DeleteWay: CaseIterable, CustomStringConvertible {
        /// Carried through from the row.
        case fullSwipe
        /// A short swipe, a pause, a tap on the red Delete.
        case revealThenTap
        /// A short swipe, a pause, then the red Delete itself dragged on across the row.
        case dragTheButton

        var description: String {
            switch self {
            case .fullSwipe: "a full swipe from the row"
            case .revealThenTap: "revealed, then a tap on Delete"
            case .dragTheButton: "revealed, then the red button dragged across"
            }
        }
    }

    private func reach(_ target: XCUIElement, _ way: DeleteWay) {
        switch way {
        case .fullSwipe:
            drag(target, .trailing, .fast)
        case .revealThenTap, .dragTheButton:
            let y = target.frame.midY
            drag(target, .trailing, .short)
            let delete = swipeButton("Delete")
            XCTAssertTrue(delete.waitForExistence(timeout: 3), "a short swipe shows Delete")
            pause(0.8) // the button settles in; a person's finger comes back to it
            if way == .revealThenTap {
                delete.tap()
            } else {
                let origin = app.coordinate(withNormalizedOffset: .zero)
                origin.withOffset(CGVector(dx: delete.frame.midX, dy: y))
                    .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.width * 0.03, dy: y)),
                           withVelocity: XCUIGestureVelocity(1200), thenHoldForDuration: 0.05)
            }
        }
    }


    // MARK: On demand: what a swipe carried through does (item 1 of the brief, for George's phone)

    /// On Today, Inbox, Upcoming and a Group pushed from Browse, each side dragged slowly and fast across most of the row,
    /// and flicked across half of it; every line of what happened is kept as the attachment "What a full swipe does". A
    /// measurement, not a rule: the rules are the tests above. On demand:
    ///
    ///     TEST_RUNNER_HITLIST_SWIPE_PROBE=1 xcodebuild test … -only-testing:HITListUITests/RowSwipeUITests/testProbeWhatASwipeCarriedThroughDoes
    func testProbeWhatASwipeCarriedThroughDoes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_SWIPE_PROBE"] == "1",
                          "the swipe probe runs on demand (TEST_RUNNER_HITLIST_SWIPE_PROBE=1)")
        // Four screens, six drags each, a fresh launch per screen: about a quarter of an hour on a simulator.
        executionTimeAllowance = 1800
        for screen in Screen.allCases {
            launch()
            open(screen)
            var moved: Set<String> = []
            for side in [Side.trailing, .leading] {
                for speed in [Speed.slow, .fast, .flick] {
                    let judged = speed != .flick
                    guard let target = pickRow(on: screen, avoiding: side == .leading ? moved : [],
                                               forMove: side == .leading) else {
                        findings.append("\(screen) \(side) \(speed): no row left to drag")
                        if judged { XCTFail("\(screen): no row to drag") }
                        continue
                    }
                    let before = RowState(target, in: app)
                    drag(target, side, speed)
                    pause(1.2)
                    let outcome = observe(before, side: side, on: screen)
                    snapshot("\(screen) \(side) \(speed): after the drag")
                    findings.append("\(screen) \(side) \(speed) on “\(before.title)”: \(outcome.words)")
                    if case .moved = outcome { moved.insert(before.title) }
                    if judged {
                        XCTAssertEqual(outcome, side == .leading ? .moved : .asked, "\(screen) \(side) \(speed): \(outcome.words)")
                    }
                    if outcome == .asked {
                        snapshot("\(screen) \(side) \(speed): the question")
                        cancelQuestion()
                        XCTAssertTrue(app.staticTexts[Self.question(before.title)].waitForNonExistence(timeout: 5))
                        pause(0.8)
                        let after = row(titled: before.title)
                        XCTAssertTrue(after.exists, "\(screen): Cancel keeps “\(before.title)”")
                        // Back at rest: where it was, and no swipe button left showing.
                        XCTAssertEqual(after.frame.minX, before.frame.minX, accuracy: 2, "\(screen): the row is back at rest")
                        XCTAssertFalse(swipeButton("Delete").isHittable, "\(screen): no Delete left showing")
                    }
                    putAway()
                }
            }
        }
    }

    // MARK: Screens

    enum Screen: String, CaseIterable, CustomStringConvertible {
        case today, inbox, upcoming, group
        var description: String { self == .group ? "a Group (Work, from Browse)" : rawValue.capitalized }
    }

    private func open(_ screen: Screen) {
        switch screen {
        case .today, .inbox, .upcoming:
            let tab = app.buttons["tab-\(screen.rawValue)"]
            if isPad {
                // The iPad's sidebar, beside the list on its side: the row's title (the first, above the list's own).
                let row = app.staticTexts.matching(NSPredicate(format: "label == %@", screen.rawValue.capitalized))
                    .element(boundBy: 0)
                XCTAssertTrue(row.waitForExistence(timeout: 10), "\(screen) in the sidebar")
                row.tap()
                break
            }
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
            _ = tab.wait(for: \.isSelected, toEqual: true, timeout: 5)
        case .group:
            let browse = app.buttons["browseButton"].firstMatch
            XCTAssertTrue(browse.waitForExistence(timeout: 10))
            browse.tap()
            let work = app.collectionViews.firstMatch.buttons
                .matching(NSPredicate(format: "label == 'Work' OR label BEGINSWITH 'Work,'")).firstMatch
            XCTAssertTrue(work.waitForExistence(timeout: 5), "Work in Browse")
            work.tap()
            XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 5), "the Work Group")
        }
        pause(1.2)
    }

    /// Whether the screen is still the one the drag started on (no tab switched, no back gesture taken).
    private func stillOn(_ screen: Screen) -> Bool {
        switch screen {
        case .group: return app.navigationBars["Work"].exists
        default: return app.buttons["tab-\(screen.rawValue)"].isSelected
        }
    }

    // MARK: Rows

    private var rows: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "taskRow") }

    private func row(titled title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'taskRow' AND label == %@", title)).firstMatch
    }

    /// A row of yours mid-screen (clear of the title above and the island below) that a move to tomorrow visibly changes:
    /// no switch, no repeat, not already tomorrow's.
    private func pickRow(on screen: Screen, avoiding: Set<String>, forMove: Bool = true) -> XCUIElement? {
        let top: CGFloat = 140
        let bottom = app.frame.height - 170
        for candidate in rows.allElementsBoundByIndex where candidate.exists {
            let frame = candidate.frame
            guard frame.minY > top, frame.maxY < bottom, candidate.isHittable else { continue }
            let value = (candidate.value as? String) ?? ""
            guard !avoiding.contains(candidate.label), !value.contains("Flipboard switch"), !value.contains("Shared"),
                  !forMove || (!value.contains("repeats") && !value.hasPrefix("Tomorrow")) else { continue }
            return candidate
        }
        return nil
    }

    struct RowState {
        let title: String
        let value: String
        let frame: CGRect
        /// The day heading the row sits under ("Dec 2 · Tomorrow · Wednesday"), where the row itself hides its day.
        let heading: String?

        init(_ row: XCUIElement, in app: XCUIApplication) {
            title = row.label
            value = (row.value as? String) ?? ""
            frame = row.frame
            heading = RowSwipeUITests.heading(above: frame, in: app)
        }
    }

    /// The nearest day heading above `frame`: a line with " · " in it.
    static func heading(above frame: CGRect, in app: XCUIApplication) -> String? {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' · '")).allElementsBoundByIndex
            .filter { $0.exists && $0.frame.maxY <= frame.minY + 1 }
            .max { $0.frame.maxY < $1.frame.maxY }?.label
    }

    enum Side: CustomStringConvertible {
        case leading, trailing
        var description: String { self == .leading ? "leading (finger to the right)" : "trailing (finger to the left)" }
    }

    enum Speed: CustomStringConvertible {
        /// Across most of the row slowly or fast; `flick`: half the row, fast, as a thumb does; `short`: a quarter, slowly.
        case slow, fast, flick, short
        var description: String {
            switch self {
            case .slow: "slow, three quarters of the width"
            case .fast: "fast, three quarters of the width"
            case .flick: "a flick, half the width"
            case .short: "short"
            }
        }
    }

    /// A finger on the row, a fifth of the way in from the side it leaves (clear of the screen's edge, where the back
    /// gesture lives), dragged across to the far side; `.short` stops a quarter of the way.
    private func drag(_ row: XCUIElement, _ side: Side, _ speed: Speed) {
        // Across the row itself: on an iPhone that is the screen's width; on an iPad the list beside the sidebar.
        let width = isPad ? row.frame.width : app.frame.width
        let left = isPad ? row.frame.minX : 0
        let y = row.frame.midY
        let (from, to): (CGFloat, CGFloat)
        switch (side, speed) {
        case (.leading, .short): (from, to) = (width * 0.2, width * 0.45)
        case (.trailing, .short): (from, to) = (width * 0.8, width * 0.55)
        case (.leading, .flick): (from, to) = (width * 0.3, width * 0.8)
        case (.trailing, .flick): (from, to) = (width * 0.7, width * 0.2)
        case (.leading, _): (from, to) = (width * 0.05, width * 0.98)
        case (.trailing, _): (from, to) = (width * 0.95, width * 0.02)
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: left + from, dy: y))
        let end = origin.withOffset(CGVector(dx: left + to, dy: y))
        switch speed {
        case .slow, .short:
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.1)
        case .fast, .flick:
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(2500), thenHoldForDuration: 0.05)
        }
    }

    enum Outcome: Equatable {
        case moved, asked, deleted, hidden, revealed(String), nothing, leftScreen
        var words: String {
            switch self {
            case .moved: "the action ran: the task moved to tomorrow"
            case .asked: "the action ran: the delete question opened"
            case .deleted: "the row went without a question"
            case .hidden: "the row slid away and came back with no question"
            case .revealed(let button): "only the button was revealed (\(button)); a press is still needed"
            case .nothing: "the row did not move and nothing ran"
            case .leftScreen: "a tab or the back gesture took the drag"
            }
        }
    }

    private func observe(_ before: RowState, side: Side, on screen: Screen) -> Outcome {
        if !stillOn(screen) { return .leftScreen }
        if app.staticTexts[Self.question(before.title)].exists { return .asked }
        var now = row(titled: before.title)
        if !now.exists, side == .trailing {
            // A row slid away may come back once the list redraws: look again before calling it deleted.
            pause(2)
            if app.staticTexts[Self.question(before.title)].exists { return .asked }
            now = row(titled: before.title)
            if now.exists { return .hidden }
        }
        if !now.exists { return side == .leading ? .moved : .deleted }
        let value = (now.value as? String) ?? ""
        if value != before.value || abs(now.frame.midY - before.frame.midY) > 4
            || Self.heading(above: now.frame, in: app) != before.heading { return .moved }
        for button in ["Tomorrow", "Pick Date", "Delete"] where swipeButton(button).isHittable { return .revealed(button) }
        return .nothing
    }

    /// A swipe's button (not the question's, which is checked first).
    private func swipeButton(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    static func question(_ title: String) -> String { "Delete “\(title)”?" }

    private func cancelQuestion() {
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists, cancel.isHittable { cancel.tap(); return }
        let outside = app.otherElements["PopoverDismissRegion"].firstMatch
        if outside.exists { outside.tap() }
    }

    private func confirmQuestion() {
        // The question's own Delete: the last one (a swipe's Delete may still be laid out under it).
        let deletes = app.buttons.matching(NSPredicate(format: "label == 'Delete'")).allElementsBoundByIndex
        (deletes.last { $0.isHittable } ?? app.buttons["Delete"].firstMatch).tap()
    }

    /// Closes any swipe left open: a tap on the screen's title.
    /// Closes a swipe left open: a tap on the list (the system takes it to close the swipe, and opens nothing), at the
    /// row's height a third of the way in. A row left open would take the next drag to close itself.
    private func putAway() {
        for _ in 0..<3 where swipeShowing {
            let open = ["Tomorrow", "Delete", "Pick Date"].map(swipeButton).first { $0.isHittable }
            let y = open?.frame.midY ?? app.frame.midY
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * 0.33, dy: y)).tap()
            pause(0.8)
        }
        XCTAssertFalse(swipeShowing, "the swipe is put away")
    }

    private var swipeShowing: Bool {
        swipeButton("Tomorrow").isHittable || swipeButton("Delete").isHittable || swipeButton("Pick Date").isHittable
    }

    /// A menu's item by its words (not the tab of the same name).
    private func menuItem(_ words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'tab-')", words)).firstMatch
    }

    /// A long press on the row: its menu.
    private func openMenu(on row: XCUIElement) {
        row.press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["Reschedule"].waitForExistence(timeout: 5)
                          || app.buttons["Pick Date…"].waitForExistence(timeout: 1), "the row's menu")
    }

    /// The calendar's button for the day `daysFromNow` days on (the next month shown first if it is there).
    private func dayButton(daysFromNow: Int) -> XCUIElement? {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: daysFromNow, to: calendar.startOfDay(for: Date()))!
        let label = day.formatted(.dateTime.weekday(.wide).month(.wide).day())
        let button = app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        if !button.exists, calendar.component(.month, from: day) != calendar.component(.month, from: Date()) {
            app.buttons["Next month"].firstMatch.tap()
            pause()
        }
        return button.exists ? button : nil
    }

    /// A tap just outside the open popover, which its dismissal layer takes.
    private func dismissPopover() {
        let outside = app.otherElements["PopoverDismissRegion"].firstMatch
        if outside.exists { outside.tap(); return }
        let popover = app.popovers.firstMatch
        if popover.exists {
            let card = popover.frame
            let y = card.minY > 90 ? card.minY - 30 : min(card.maxY + 30, app.frame.height - 40)
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: card.midX, dy: y)).tap()
        }
    }

    // MARK: Helpers

    /// The row's value as VoiceOver reads it ("Tomorrow, Personal"), "" when it is not there.
    private func value(of title: String) -> String {
        let element = row(titled: title)
        return element.exists ? (element.value as? String) ?? "" : ""
    }

    /// Waits for `condition`, checking every fifth of a second.
    @discardableResult
    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }

    private func pause(_ seconds: TimeInterval = 0.6) { Thread.sleep(forTimeInterval: seconds) }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}

// MARK: - The review of brief 196: its attacks on the iPhone (R1 and R2 measure; R3 holds the calendars-only cap)

extension RowSwipeUITests {
    /// R1. Week layout → Overdue sheet: a day picked from each row's calendar until the list is empty. After the last one
    /// the sheet has nowhere to stand (its presenter, the Overdue button, goes when nothing is overdue): the app must be
    /// left usable, with no sheet or card behind.
    func testRev196R1TheOverdueSheetEmptiedFromTheCalendar() throws {
        launch(extra: ["-upcomingLayout", "week"])
        addTask("Pay the plumber yesterday p1")
        open(.upcoming)
        let overdue = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Overdue")).firstMatch
        XCTAssertTrue(overdue.waitForExistence(timeout: 10), "Overdue in the Week layout's header")
        print("REV196 R1 overdue button: \(overdue.label)")
        overdue.tap()
        let list = app.descendants(matching: .any)["weekOverdueList"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5), "the Overdue list")
        var moved = 0
        for pass in 1...8 {
            let rowsInList = list.descendants(matching: .any).matching(identifier: "taskRow").allElementsBoundByIndex
                .filter { $0.exists && $0.isHittable }
            guard let first = rowsInList.first else { break }
            let title = first.label
            print("REV196 R1 pass \(pass): \(rowsInList.count) rows, moving \(title)")
            first.press(forDuration: 1.0)
            guard app.buttons["Reschedule"].waitForExistence(timeout: 5) else {
                keep("R1 pass \(pass) no Reschedule for \(title)")
                print("REV196 R1 pass \(pass): no Reschedule in \(title)'s menu (a switch?)")
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
                break
            }
            app.buttons["Reschedule"].firstMatch.tap()
            XCTAssertTrue(menuItem("Pick Date…").waitForExistence(timeout: 3))
            menuItem("Pick Date…").tap()
            let card = app.descendants(matching: .any)["pickDateCard"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 6), "R1 pass \(pass): the calendar shows")
            pause(0.8)
            if pass == 1 { keep("R1 the calendar over the Overdue sheet") }
            guard let later = dayButton(daysFromNow: 2) else { XCTFail("a day two on"); break }
            later.tap()
            moved += 1
            pause(1.5)
            if !list.exists { break }
        }
        pause(2)
        keep("R1 after the last overdue task moved")
        print("REV196 R1 moved \(moved); list exists \(list.exists); overdue button exists \(overdue.exists); card exists \(app.descendants(matching: .any)["pickDateCard"].firstMatch.exists)")
        XCTAssertFalse(app.descendants(matching: .any)["pickDateCard"].firstMatch.exists, "no calendar left behind")
        XCTAssertTrue(waitUntil(5) { !list.exists }, "the emptied list has gone")
        // The app answers: Today's tab takes a tap, and Upcoming's again.
        let todayTab = app.buttons["tab-today"]
        XCTAssertTrue(todayTab.waitForExistence(timeout: 5) && todayTab.isHittable, "the tabs take a tap")
        todayTab.tap()
        XCTAssertTrue(todayTab.wait(for: \.isSelected, toEqual: true, timeout: 5), "Today opens")
        open(.upcoming)
        keep("R1 Upcoming again")
    }

    /// R2. The shared cap's reach: quick add's Reminder card at the third accessibility size. Prints the height of the
    /// card's first offset label; compared across builds (with and without the short cap) by the reviewer.
    func testRev196R2QuickAddsReminderCardAtAX3() throws {
        launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let island = app.buttons["quickAddButton"].firstMatch, toolbar = app.buttons["toolbarAddTask"].firstMatch
        XCTAssertTrue(island.waitForExistence(timeout: 10) || toolbar.exists, "the +")
        (island.exists ? island : toolbar).tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        app.typeText("Cap probe")
        for chipID in ["quickAddReminderChip", "quickAddGroupChip", "quickAddDateChip"] {
            let chip = app.descendants(matching: .any)[chipID].firstMatch
            guard chip.waitForExistence(timeout: 5) else { print("REV196 R2 \(chipID) not found"); continue }
            if !chip.isHittable { print("REV196 R2 \(chipID) not hittable"); continue }
            chip.tap()
            let card = app.descendants(matching: .any)["pickerCard"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 5), "\(chipID): its card")
            pause(1)
            keep("R2 \(chipID) at AX3")
            let texts = card.staticTexts.allElementsBoundByIndex.prefix(8).map { "\($0.label)=\(Int($0.frame.height))" }
            let buttons = card.buttons.allElementsBoundByIndex.prefix(8).map { "\($0.label)=\(Int($0.frame.height))" }
            print("REV196 R2 \(chipID) card \(card.frame) texts \(texts) buttons \(buttons)")
            dismissPopover()
            pause(1)
        }
    }

    /// R3. The same cards where the room is short (an iPhone on its side), at the third accessibility size: only a
    /// calendar stops at the short cap (`PickerKind.shortSizeCap`); quick add's Group and Reminder cards keep 0.9.21's
    /// text (the review measured 31 pt Group rows and 28 pt Reminder offsets there, 26–28 and 24 with the shared cap).
    func testRev196R3QuickAddsCardsOnItsSideAtAX3() throws {
        try XCTSkipIf(isPad, "an iPhone held on its side")
        let floors = ["quickAddGroupChip": CGFloat(30), "quickAddReminderChip": 27]
        launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        pause(1.5)
        let island = app.buttons["quickAddButton"].firstMatch, toolbar = app.buttons["toolbarAddTask"].firstMatch
        XCTAssertTrue(island.waitForExistence(timeout: 10) || toolbar.exists, "the +")
        (island.exists ? island : toolbar).tap()
        let title = app.descendants(matching: .any)["quickAddTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        app.typeText("Cap probe")
        for chipID in ["quickAddGroupChip", "quickAddReminderChip", "quickAddPriorityChip"] {
            let chip = app.descendants(matching: .any)[chipID].firstMatch
            guard chip.waitForExistence(timeout: 5), chip.isHittable else {
                XCTFail("R3: \(chipID) not reachable")
                continue
            }
            chip.tap()
            let card = app.descendants(matching: .any)["pickerCard"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 5), "\(chipID): its card")
            pause(1)
            keep("R3 \(chipID) on its side at AX3")
            let texts = card.staticTexts.allElementsBoundByIndex.prefix(6).map { "\($0.label)=\(Int($0.frame.height))" }
            let buttons = card.buttons.allElementsBoundByIndex.prefix(6).map { "\($0.label)=\(Int($0.frame.height))" }
            print("REV196 R3 \(chipID) card \(card.frame) texts \(texts) buttons \(buttons)")
            if let floor = floors[chipID] {
                let tallest = card.staticTexts.allElementsBoundByIndex.prefix(12).map(\.frame.height).max() ?? 0
                XCTAssertGreaterThanOrEqual(tallest, floor, "R3: \(chipID)'s text keeps 0.9.21's size (texts \(texts))")
            }
            dismissPopover()
            pause(1)
        }
    }
}
