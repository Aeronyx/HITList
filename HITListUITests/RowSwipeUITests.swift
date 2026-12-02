import XCTest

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
    }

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

    private func launch(confirmDelete: Bool? = nil, extra: [String] = []) {
        app.terminate()
        app.launchEnvironment["HITLIST_STORE_SUFFIX"] = "r183-\(UUID().uuidString.prefix(8))"
        app.launchArguments = ["-disableCloudKit", "YES", "-hideTips", "YES", "-seedDemoData", "YES",
                               "-voiceOverRows", "YES"] + extra
        // Settings → General → Confirm before deleting, as a property-list Bool (the setting is read `as? Bool`, and
        // "YES" on the command line arrives as a string).
        if let confirmDelete { app.launchArguments += ["-pref.confirmDelete", confirmDelete ? "<true/>" : "<false/>"] }
        app.launch()
        XCTAssertTrue(app.buttons["tab-inbox"].waitForExistence(timeout: 30), "the app is up")
        pause(1.5)
    }

    // MARK: 1. What a swipe carried through does (item 1 of the brief: the test that failed first)

    /// On Today, Inbox, Upcoming and a Group pushed from Browse, each side dragged slowly and fast across three quarters
    /// of the row, and flicked across half of it. Every line of what happened is kept; then each drag across three
    /// quarters must have done its action: the trailing side asked to delete (and Cancel kept the row, at rest), the
    /// leading side moved the task to tomorrow. The half-width flick is recorded, not judged: how far is far enough is
    /// the system's own swipe's to say (about half the row on the simulator, sometimes more).
    func test1AFullSwipeDoesItsAction() throws {
        // Four screens, six drags each, a fresh launch per screen: about a quarter of an hour on a simulator.
        executionTimeAllowance = 1800
        for screen in Screen.allCases {
            launch(confirmDelete: true)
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

    // MARK: 2. A short swipe still shows the buttons, and they work

    func test2AShortSwipeShowsTheButtons() throws {
        launch(confirmDelete: true)
        open(.today)
        let leading = try XCTUnwrap(pickRow(on: .today, avoiding: []))
        let title = RowState(leading, in: app).title
        drag(leading, .leading, .short)
        let tomorrow = swipeButton("Tomorrow")
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 3), "a short swipe shows Tomorrow")
        XCTAssertTrue(row(titled: title).exists, "and moves nothing by itself")
        snapshot("Today, half swiped toward Tomorrow")
        tomorrow.tap()
        XCTAssertTrue(row(titled: title).waitForNonExistence(timeout: 5), "Tomorrow moves it out of Today")

        let trailing = try XCTUnwrap(pickRow(on: .today, avoiding: [title]))
        let other = RowState(trailing, in: app).title
        drag(trailing, .trailing, .short)
        let delete = swipeButton("Delete")
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "a short swipe shows Delete")
        XCTAssertFalse(app.staticTexts[Self.question(other)].exists, "and asks nothing by itself")
        snapshot("Today, half swiped toward Delete")
        delete.tap()
        XCTAssertTrue(app.staticTexts[Self.question(other)].waitForExistence(timeout: 5), "Delete asks first")
        confirmQuestion()
        XCTAssertTrue(row(titled: other).waitForNonExistence(timeout: 5), "and deletes on its yes")
    }

    // MARK: 3. A full swipe deletes on the question's yes

    func test3AFullSwipeDeletesOnYes() throws {
        launch(confirmDelete: true)
        open(.inbox)
        let target = try XCTUnwrap(pickRow(on: .inbox, avoiding: []))
        let title = RowState(target, in: app).title
        drag(target, .trailing, .fast)
        XCTAssertTrue(app.staticTexts[Self.question(title)].waitForExistence(timeout: 5), "a full swipe asks first")
        XCTAssertTrue(row(titled: title).exists, "nothing goes before the answer")
        confirmQuestion()
        XCTAssertTrue(row(titled: title).waitForNonExistence(timeout: 5), "the task goes on Delete")
    }

    // MARK: 4. Reschedule ends in a calendar, on every list

    /// The row's menu on Today, Inbox, Upcoming and a Group: Priority, Reschedule (Today, Tomorrow, Next Week, Pick
    /// Date…; no Remove Date), and Pick Date… opens the app's calendar on the row with the task's day ringed. On Today a
    /// tap on a day moves the task there (it leaves Today).
    func test4RescheduleEndsInACalendar() throws {
        launch(confirmDelete: true)
        for screen in Screen.allCases {
            open(screen)
            let target = try XCTUnwrap(pickRow(on: screen, avoiding: []), "\(screen): a row")
            let title = RowState(target, in: app).title
            openMenu(on: target)
            XCTAssertTrue(app.buttons["Priority"].exists, "\(screen): Priority in the menu")
            XCTAssertFalse(app.buttons["Remove Date"].exists, "\(screen): no Remove Date in the menu")
            XCTAssertFalse(app.buttons["Pick Date…"].exists, "\(screen): the dates are under Reschedule, not loose in the menu")
            let reschedule = app.buttons["Reschedule"].firstMatch
            XCTAssertTrue(reschedule.waitForExistence(timeout: 3), "\(screen): Reschedule in the menu")
            reschedule.tap()
            let words = ["Today", "Tomorrow", "Next Week", "Pick Date…"]
            for word in words {
                XCTAssertTrue(menuItem(word).waitForExistence(timeout: 3), "\(screen): \(word) under Reschedule")
            }
            XCTAssertFalse(app.buttons["Remove Date"].exists, "\(screen): no Remove Date under Reschedule")
            // In that order, top to bottom (a "Today" elsewhere on screen, a heading or the tab, is not the menu's).
            let tomorrowY = menuItem("Tomorrow").frame.midY
            let todayY = app.buttons.matching(NSPredicate(format: "label == 'Today'")).allElementsBoundByIndex
                .map(\.frame.midY).filter { $0 < tomorrowY && tomorrowY - $0 < 80 }.max()
            XCTAssertNotNil(todayY, "\(screen): Today just above Tomorrow")
            let ys = ["Tomorrow", "Next Week", "Pick Date…"].map { menuItem($0).frame.midY }
            XCTAssertEqual(ys, ys.sorted(), "\(screen): Tomorrow, Next Week, Pick Date… in order")
            if screen == .today { snapshot("Today, the row's menu with Reschedule open") }
            menuItem("Pick Date…").tap()
            let card = app.descendants(matching: .any)["pickDateCard"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 5), "\(screen): Pick Date… opens our calendar")
            pause()
            XCTAssertFalse(app.datePickers.firstMatch.exists, "\(screen): never the system's date picker")
            snapshot("\(screen): the calendar on a row")
            if screen == .today {
                // The task's day ringed (selected), then a tap on a day two days on moves it there: out of Today.
                let today = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', Today'")).firstMatch
                XCTAssertTrue(today.exists, "today in the calendar")
                XCTAssertTrue(today.isSelected, "the task's day (today) is ringed")
                let later = try XCTUnwrap(dayButton(daysFromNow: 2), "a day two days on")
                later.tap()
                XCTAssertTrue(card.waitForNonExistence(timeout: 5), "a day applies at once")
                XCTAssertTrue(row(titled: title).waitForNonExistence(timeout: 5), "the task moved off Today")
            } else {
                dismissPopover()
                XCTAssertTrue(card.waitForNonExistence(timeout: 5))
            }
            if screen == .group { app.navigationBars.buttons.firstMatch.tap(); pause() }
        }
    }

    // MARK: 5. The swipe's Delete always asks, however it is reached (round 38's ruling)

    /// The three ways a finger reaches the swipe's Delete, each with Confirm before deleting off and on: the question
    /// shows; Cancel leaves the row at rest and the task in place; Delete removes that task and no other. The third way
    /// is the review's finding 1: a touch that begins on the system's red button, dragged on across the row.
    func test5TheSwipesDeleteAlwaysAsks() throws {
        executionTimeAllowance = 1200 // two launches, twelve questions: about nine minutes on a simulator
        for confirm in [false, true] {
            launch(confirmDelete: confirm)
            open(.inbox)
            for way in DeleteWay.allCases {
                let setting = "setting \(confirm ? "on" : "off"), \(way)"
                let target = try XCTUnwrap(pickRow(on: .inbox, avoiding: [], forMove: false), setting)
                let before = RowState(target, in: app)
                let titles = Set(rows.allElementsBoundByIndex.map(\.label))

                reach(target, way)
                XCTAssertTrue(app.staticTexts[Self.question(before.title)].waitForExistence(timeout: 5), "\(setting): it asks")
                XCTAssertTrue(row(titled: before.title).exists, "\(setting): nothing goes before the answer")
                if way == .dragTheButton { snapshot("\(setting): the question") }
                cancelQuestion()
                XCTAssertTrue(app.staticTexts[Self.question(before.title)].waitForNonExistence(timeout: 5))
                pause(0.8)
                putAway()
                let kept = row(titled: before.title)
                XCTAssertTrue(kept.exists, "\(setting): Cancel keeps the task")
                XCTAssertEqual(kept.frame.minX, before.frame.minX, accuracy: 2, "\(setting): the row is back at rest")
                XCTAssertTrue(titles.isSubset(of: Set(rows.allElementsBoundByIndex.map(\.label))), "\(setting): every task still there")

                reach(row(titled: before.title), way)
                XCTAssertTrue(app.staticTexts[Self.question(before.title)].waitForExistence(timeout: 5), "\(setting): it asks again")
                confirmQuestion()
                XCTAssertTrue(row(titled: before.title).waitForNonExistence(timeout: 5), "\(setting): Delete removes it")
                pause(0.8)
                let after = Set(rows.allElementsBoundByIndex.map(\.label))
                XCTAssertFalse(after.contains(before.title), "\(setting): that task is gone")
                XCTAssertTrue(titles.subtracting([before.title]).isSubset(of: after), "\(setting): and no other")
                putAway()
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
            pause(1.0)
            if way == .revealThenTap {
                delete.tap()
            } else {
                let origin = app.coordinate(withNormalizedOffset: .zero)
                origin.withOffset(CGVector(dx: delete.frame.midX, dy: y))
                    .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.width * 0.03, dy: y)),
                           withVelocity: XCUIGestureVelocity(1200), thenHoldForDuration: 0.05)
            }
        }
        pause(0.6)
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
        rows.matching(NSPredicate(format: "label == %@", title)).firstMatch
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
        let width = app.frame.width
        let y = row.frame.midY
        let (from, to): (CGFloat, CGFloat)
        switch (side, speed) {
        case (.leading, .short): (from, to) = (width * 0.2, width * 0.45)
        case (.trailing, .short): (from, to) = (width * 0.8, width * 0.55)
        case (.leading, .flick): (from, to) = (width * 0.3, width * 0.8)
        case (.trailing, .flick): (from, to) = (width * 0.7, width * 0.2)
        case (.leading, _): (from, to) = (width * 0.2, width * 0.97)
        case (.trailing, _): (from, to) = (width * 0.8, width * 0.03)
        }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: from, dy: y))
        let end = origin.withOffset(CGVector(dx: to, dy: y))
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

    private func pause(_ seconds: TimeInterval = 0.6) { Thread.sleep(forTimeInterval: seconds) }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
