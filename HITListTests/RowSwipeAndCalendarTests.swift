import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Brief 183's rules that need no screen: which swipe asks, the row menu's Reschedule, and what a move does.
/// `RowSwipeUITests` drives the same on the iPhone simulator.
@MainActor
final class RowSwipeAndCalendarTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        Self.kept.append(container)
        container = nil
        context = nil
    }

    /// Views hosted elsewhere in the run may keep a query on a container; keep them alive (as `UpcomingBoardTests`).
    private static var kept: [ModelContainer] = []

    private func task(_ title: String, due: Date? = nil, hasTime: Bool = false) -> TaskItem {
        let task = TaskItem(title: title)
        task.dueDate = due
        task.hasDueTime = hasTime
        context.insert(task)
        try? context.save()
        return task
    }

    // MARK: The question on a swipe (round 38's ruling)

    /// A swipe's Delete always asks, whatever Settings → General → Confirm before deleting says, a task of yours and a
    /// shared one alike; Cancel keeps it, Delete removes it.
    func testASwipesDeleteAlwaysAsks() {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "RowSwipeAndCalendarTests")!)
        for setting in [false, true] {
            popouts.asksBeforeDeleting = { setting }
            let doomed = task("Swiped \(setting)")
            var deleted = 0
            popouts.requestSwipeDelete(doomed) { deleted += 1 }
            XCTAssertEqual(deleted, 0, "setting \(setting): nothing goes before the answer")
            XCTAssertEqual(popouts.pendingDelete?.title, "Swiped \(setting)", "setting \(setting): the one question")
            popouts.cancelPendingDelete()
            XCTAssertEqual(deleted, 0, "Cancel keeps it")
            popouts.requestSwipeDelete(doomed) { deleted += 1 }
            popouts.confirmPendingDelete()
            XCTAssertEqual(deleted, 1, "Delete removes it")

            popouts.requestSwipeDelete(title: "Shared one") { deleted += 1 }
            XCTAssertEqual(popouts.pendingDelete?.title, "Shared one", "setting \(setting): a shared task's swipe asks too")
            popouts.cancelPendingDelete()
            XCTAssertEqual(deleted, 1)
        }
    }

    /// The row menu's Delete follows the setting, as in 0.9.20: off, the task goes at once; on, it asks first.
    func testTheMenusDeleteFollowsTheSetting() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "RowSwipeAndCalendarTests")!)
        popouts.asksBeforeDeleting = { false }
        let quick = task("From the menu, setting off")
        var cleared = 0
        TaskRow.deleteFromMenu(quick, popouts: popouts, in: context) { cleared += 1 }
        XCTAssertNil(popouts.pendingDelete, "off: no question")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 0, "and the task is gone")
        XCTAssertEqual(cleared, 1, "the list's own tidy-up ran (Upcoming's selection)")

        popouts.asksBeforeDeleting = { true }
        let asked = task("From the menu, setting on")
        TaskRow.deleteFromMenu(asked, popouts: popouts, in: context) { cleared += 1 }
        XCTAssertEqual(popouts.pendingDelete?.title, "From the menu, setting on", "on: it asks")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 1, "nothing goes before the answer")
        popouts.confirmPendingDelete()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TaskItem>()), 0)
        XCTAssertEqual(cleared, 2)
    }

    #if os(macOS)
    // MARK: The row menu on the Mac, yours and a shared task's

    /// The right-click menu of a row, as the Mac builds it: top-level titles, and Reschedule's.
    private func menu<V: View>(of view: V) throws -> (top: [String], reschedule: [String]) {
        let host = NSHostingView(rootView: view.frame(width: 420).modelContainer(container))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let point = NSPoint(x: 200, y: host.bounds.midY)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: host.convert(point, to: nil),
                                                     modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(host.menu(for: event), "the row has a menu")
        let top = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
        let reschedule = menu.items.first { $0.title == "Reschedule" }?.submenu?.items.map(\.title) ?? []
        return (top, reschedule)
    }

    /// Yours: Priority, Reschedule (Today, Tomorrow, Next Week, Pick Date…), Add to Calendar, Delete; no Remove Date.
    func testTheMacRowMenu() throws {
        let dated = task("Dated", due: Calendar.current.startOfDay(for: Date()))
        let own = try menu(of: TaskRow(task: dated, now: Date(), onToggleCompletion: {}))
        XCTAssertEqual(own.top, ["Priority", "Reschedule", "Add to Calendar", "—", "Delete"])
        XCTAssertEqual(own.reschedule, ["Today", "Tomorrow", "Next Week", "Pick Date…"])
    }

    /// A shared task you may write: the same Reschedule (no Add to Calendar there, as in 0.9.20).
    func testASharedRowCarriesTheSameReschedule() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Trip")
        let shared = try store.addTask(to: list.id, title: "Book the cabin", notes: "", priority: 4,
                                       due: SharedDue(date: Calendar.current.startOfDay(for: Date()), hasTime: false))
        let row = SharedRow(task: shared, list: try XCTUnwrap(store.list(list.id)))
        XCTAssertTrue(row.canWrite)
        let theirs = try menu(of: SharedTaskListRow(row: row, now: Date(), onToggleCompletion: {}))
        XCTAssertEqual(theirs.top, ["Priority", "Reschedule", "—", "Delete"])
        XCTAssertEqual(theirs.reschedule, ["Today", "Tomorrow", "Next Week", "Pick Date…"])
    }
    #endif

    // MARK: Reschedule ends in a calendar

    /// One Reschedule for every task row: Today, Tomorrow, Next Week, Pick Date…, in that order, never Remove Date.
    func testRescheduleEndsInPickDate() {
        XCTAssertEqual(TaskRescheduling.menuChoices.map(\.title), ["Today", "Tomorrow", "Next Week", "Pick Date…"])
        XCTAssertFalse(TaskRescheduling.menuChoices.map(\.title).contains("Remove Date"))
        XCTAssertEqual(TaskRescheduling.menuChoices.last?.symbol, "calendar")
    }

    // MARK: What moving does

    /// The swipe's Tomorrow is the menu's: the start of tomorrow; a timed task keeps its time.
    func testTomorrowKeepsTheTime() throws {
        let cal = Calendar.current
        let now = Date()
        let tomorrow = TaskRescheduling.QuickDate.tomorrow.date(now: now)
        XCTAssertEqual(tomorrow, cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)))

        let timed = task("Timed", due: cal.date(bySettingHour: 18, minute: 30, second: 0, of: now), hasTime: true)
        TaskActions.reschedule(timed, to: tomorrow, in: context)
        let due = try XCTUnwrap(timed.dueDate)
        XCTAssertEqual(cal.startOfDay(for: due), tomorrow)
        XCTAssertEqual(cal.component(.hour, from: due), 18)
        XCTAssertEqual(cal.component(.minute, from: due), 30)
    }

    /// One rule for every row's move (brief 183, item 5): `TaskActions.reschedule` saves, and a save is what plans the
    /// reminders again (`NotificationScheduler.triggers`), so no row calls the scheduler itself. A move leaves the task's
    /// own reminder moment alone, as the editor's date does; `settleReminder` is a roll-over's, not a move's.
    func testAMovesSaveIsWhatPlansTheRemindersAgain() {
        XCTAssertTrue(NotificationScheduler.triggers.contains { $0.name == ModelContext.didSave },
                      "a local save replans the reminders")
        let cal = Calendar.current
        let reminder = Date().addingTimeInterval(3600)
        let moving = task("Moving", due: cal.startOfDay(for: Date()))
        moving.reminderDate = reminder
        try? context.save()
        let saved = expectation(forNotification: ModelContext.didSave, object: nil)
        TaskActions.reschedule(moving, to: TaskRescheduling.QuickDate.tomorrow.date(now: Date()), in: context)
        wait(for: [saved], timeout: 2)
        XCTAssertEqual(moving.reminderDate, reminder, "its own reminder moment stays")
    }

    // MARK: A Flipboard switch's row moves no date (brief 196)

    /// A switch, red or green, moves no date from its row; every other task does, a repeating one and one that only
    /// carries the flipboard label without a repeat (not a switch) included.
    func testOnlyASwitchsDateStaysPut() throws {
        let red = try Flipboard.createSwitch(title: "Red switch", rule: .weekly, in: context)
        XCTAssertEqual(Flipboard.side(of: red), .red)
        XCTAssertFalse(TaskRescheduling.movesDate(of: red), "a red switch")
        let green = try Flipboard.createSwitch(title: "Green switch", rule: .weekly, in: context)
        Flipboard.flip(green, in: context)
        XCTAssertEqual(Flipboard.side(of: green), .green)
        XCTAssertFalse(TaskRescheduling.movesDate(of: green), "a green switch: a move would change when it turns red")

        XCTAssertTrue(TaskRescheduling.movesDate(of: task("Plain", due: Date())), "an ordinary task")
        let repeating = task("Repeating", due: Date())
        repeating.recurrenceRule = .weekly
        XCTAssertTrue(TaskRescheduling.movesDate(of: repeating), "a repeating task that is not a switch")
        let labelled = task("Labelled, no repeat", due: Date())
        labelled.labels = [try Flipboard.label(in: context)]
        XCTAssertFalse(Flipboard.isMember(labelled))
        XCTAssertTrue(TaskRescheduling.movesDate(of: labelled), "the label without a repeat is no switch")
    }

    /// Upcoming's other ways to move a day's tasks (a card dropped on a day on the Mac, Reschedule all to today) leave a
    /// switch where it is and move the rest as before.
    func testUpcomingsDropAndRescheduleAllLeaveASwitch() throws {
        let now = Date()
        let cal = Calendar.current
        let red = try Flipboard.createSwitch(title: "Red switch", rule: .weekly, in: context)
        let switchDue = red.dueDate
        let plain = task("Plain", due: cal.startOfDay(for: now))
        let later = cal.date(byAdding: .day, value: 3, to: cal.startOfDay(for: now))!
        let moved = TaskRescheduling.drop([red.id.uuidString, plain.id.uuidString], on: later, among: [red, plain],
                                          now: now, in: context)
        XCTAssertEqual(moved.map(\.title), ["Plain"])
        XCTAssertEqual(red.dueDate, switchDue, "the switch stays")
        XCTAssertEqual(plain.dueDate, later)

        // Another day than the switch's own (it is due today), so a Reschedule all that moved it would show (the review of
        // brief 196, finding 2: to today, it stayed either way).
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        TaskRescheduling.reschedule([red, plain], to: tomorrow, in: context)
        XCTAssertEqual(red.dueDate, switchDue, "the switch stays")
        XCTAssertEqual(plain.dueDate, tomorrow)
    }

    // MARK: The short-room text cap is the calendars' (the review of brief 196, finding 1)

    /// A card short of room stops at the largest standard size only where it is a calendar (the date and deadline cards,
    /// whose 28 pt short-layout days held no two figures at the first accessibility size). Every other card keeps
    /// `HITType.controlSizeCap` in any room, as in 0.9.21: on an iPhone on its side at the third accessibility size the
    /// shared cap had shrunk quick add's Group rows from 31 pt to 26–28 and Reminder's from 28 to 24.
    func testOnlyTheCalendarsStopAtTheShortCap() {
        let short: CGFloat = 120
        for kind in PickerKind.allCases {
            XCTAssertEqual(kind.sizeCap(room: nil), HITType.controlSizeCap, "\(kind), no room given")
            XCTAssertEqual(kind.sizeCap(room: 2000), HITType.controlSizeCap, "\(kind), all the room it needs")
            let calendar = kind == .date || kind == .deadline
            XCTAssertEqual(kind.sizeCap(room: short), calendar ? PickerKind.shortSizeCap : HITType.controlSizeCap,
                           "\(kind), short of room")
        }
    }

    // MARK: ⌘← / ⌘→ and the editor's "A day earlier / later" leave a switch (the review of brief 196, finding 5)

    /// A switch moves only when it is flipped: the editor's day shift (⌘←, ⌘→, its … menu) leaves it where it is; an
    /// ordinary task still moves (`PopoutTests` holds the rest).
    func testTheEditorsDayShiftLeavesASwitch() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "RowSwipeAndCalendarTests")!)
        let red = try Flipboard.createSwitch(title: "Red switch", rule: .weekly, in: context)
        let due = red.dueDate
        popouts.shiftDay(red, by: 1, in: context)
        XCTAssertEqual(red.dueDate, due, "⌘→ leaves the switch")
        popouts.shiftDay(red, by: -1, in: context)
        XCTAssertEqual(red.dueDate, due, "⌘← leaves the switch")
    }

    /// The swipes by side: an ordinary row's Tomorrow (and Upcoming's Pick Date); nothing on the leading side of a
    /// switch's row; Delete on the trailing side of both; nothing where the row may not be written.
    func testTheSwipesOfASwitchsRow() {
        typealias B = TaskRowSwipeButton
        XCTAssertEqual(B.leading(canWrite: true, movesDate: true, hasPickDate: false), [.tomorrow], "an ordinary row")
        XCTAssertEqual(B.leading(canWrite: true, movesDate: true, hasPickDate: true), [.tomorrow, .pickDate], "Upcoming's")
        XCTAssertEqual(B.leading(canWrite: true, movesDate: false, hasPickDate: false), [], "a switch's row")
        XCTAssertEqual(B.leading(canWrite: true, movesDate: false, hasPickDate: true), [], "a switch's row in Upcoming")
        XCTAssertEqual(B.leading(canWrite: false, movesDate: true, hasPickDate: true), [], "a shared task you may only read")
        XCTAssertEqual(B.trailing(canWrite: true), [.delete], "Delete on every row you may write, a switch's too")
        XCTAssertEqual(B.trailing(canWrite: false), [])
        XCTAssertTrue(TaskRowMovesDateKey.defaultValue, "a row that says nothing (a shared task's) moves its date")
    }

    #if os(macOS)
    /// A switch's right-click menu: Priority, Add to Calendar and Delete; no Reschedule. An ordinary row's is unchanged
    /// (`testTheMacRowMenu`).
    func testTheMacMenuOfASwitchsRow() throws {
        let red = try Flipboard.createSwitch(title: "Water the plants", rule: .weekly, in: context)
        let menu = try menu(of: TaskRow(task: red, now: Date(), onToggleCompletion: {}))
        XCTAssertEqual(menu.top, ["Priority", "Add to Calendar", "—", "Delete"])
        XCTAssertEqual(menu.reschedule, [])
    }
    #endif

    // MARK: The row's calendar fits (brief 196)

    #if os(iOS)
    /// The room a row's calendar gets on the short screens, from the editor's own placement (`PhonePickerPlacement`): no
    /// wider than the screen less the popover's margins, on the side of the row with more room, and short (its compact
    /// layout, scrolling inside the card) wherever that side holds less than the regular 313 pt card.
    func testTheRowsCalendarTakesTheRoomItHas() {
        let card = PickerKind.date.width
        func check(_ name: String, area: CGRect, row: CGRect, short: Bool, narrower: Bool) {
            let placed = PhonePickerPlacement.place(anchor: row, area: area)
            let width = min(card, placed.width ?? .infinity)
            XCTAssertLessThanOrEqual(width, area.width - 2 * PhonePickerPlacement.margin, name)
            XCTAssertEqual(width < card, narrower, "\(name): narrower than the card (\(width))")
            XCTAssertGreaterThan(placed.room, 0, name)
            XCTAssertEqual(DatePickerCardLayout(room: placed.room, hasFoot: false).isShort, short, "\(name): room \(placed.room)")
        }
        // An iPhone 16 upright: a row in the middle of Today has the whole card's room on either side.
        check("iPhone 16 upright", area: CGRect(x: 0, y: 59, width: 393, height: 852 - 59 - 34),
              row: CGRect(x: 0, y: 300, width: 393, height: 64), short: false, narrower: false)
        // On its side: 852 × 393 inside a 59 pt safe area on either side and 21 below; a row mid-list has under 313 pt.
        check("iPhone 16 on its side", area: CGRect(x: 59, y: 15, width: 852 - 118, height: 393 - 15 - 21),
              row: CGRect(x: 59, y: 170, width: 734, height: 56), short: true, narrower: false)
        // The Duo's outer display upright: 376 pt beside the bar column, so the 360 pt card is 356 at most.
        check("the Duo's outer display upright", area: CGRect(x: 0, y: 15, width: 376, height: 648),
              row: CGRect(x: 0, y: 300, width: 376, height: 64), short: true, narrower: true)
        // On its side: 678 × 466 less the column, a row in the middle has about 170 pt either side.
        check("the Duo's outer display on its side", area: CGRect(x: 0, y: 15, width: 588, height: 436),
              row: CGRect(x: 0, y: 200, width: 588, height: 64), short: true, narrower: false)
    }
    #endif

    // MARK: Pick Date… cannot stick (brief 196)

    /// A flag as a row's `@State` is, recording each value it is given; `onAsk` runs as each ask sets it.
    private final class Flag {
        var value = false
        var asks = 0
        var onAsk: ((Int) -> Void)?
        var binding: Binding<Bool> {
            Binding(get: { self.value }, set: { new in
                self.value = new
                if new { self.asks += 1; self.onAsk?(self.asks) }
            })
        }
    }

    private func opener() -> RowCalendarOpener {
        let opener = RowCalendarOpener()
        opener.sleep = { _ in await Task.yield() }
        return opener
    }

    /// The calendar shows at the first ask: one ask, the flag set, nothing taken back.
    func testPickDateAsksOnceWhenTheCalendarShows() async {
        let opener = opener(), flag = Flag()
        XCTAssertFalse(opener.armed, "a row carries no anchor probe until it is to open its calendar")
        flag.onAsk = { _ in
            XCTAssertTrue(opener.armed, "the probe is in place before the calendar is asked for")
            opener.cardAppeared()
        }
        opener.open(flag.binding)
        XCTAssertTrue(opener.armed)
        await opener.asking?.value
        XCTAssertEqual(flag.asks, 1)
        XCTAssertTrue(flag.value)
    }

    /// The menu is still closing at the first two asks (no calendar): each is taken back and made again, and the third
    /// shows it.
    func testPickDateAsksAgainUntilTheCalendarShows() async {
        let opener = opener(), flag = Flag()
        flag.onAsk = { ask in if ask == 3 { opener.cardAppeared() } }
        opener.open(flag.binding)
        await opener.asking?.value
        XCTAssertEqual(flag.asks, 3)
        XCTAssertTrue(flag.value)
    }

    /// A calendar that never shows: a few asks, then the flag left cleared, so Pick Date… chosen again is a change and
    /// opens it (the review's finding 7: the flag stayed set and a second Pick Date… did nothing).
    func testAFlagNeverSticks() async {
        let opener = opener(), flag = Flag()
        opener.open(flag.binding)
        await opener.asking?.value
        XCTAssertEqual(flag.asks, RowCalendarOpener.tries)
        XCTAssertFalse(flag.value, "no calendar: the flag says so")

        flag.onAsk = { _ in opener.cardAppeared() }
        opener.open(flag.binding)
        await opener.asking?.value
        XCTAssertTrue(flag.value, "Pick Date… again opens it")
    }

    /// A flag left set with no calendar showing (Upcoming's swipe sets it directly) is cleared before the ask, so the ask
    /// is a change SwiftUI acts on.
    func testAStaleFlagIsClearedBeforeTheAsk() async {
        let opener = opener(), flag = Flag()
        flag.value = true
        var seen: [Bool] = []
        flag.onAsk = { _ in opener.cardAppeared() }
        let recording = Binding(get: { flag.value }, set: { seen.append($0); flag.binding.wrappedValue = $0 })
        opener.open(recording)
        await opener.asking?.value
        XCTAssertEqual(seen, [false, true])
    }

    /// Shown and then closed at once (a tap outside before the opener looked): never opened again unasked.
    func testAClosedCalendarIsNotOpenedAgain() async {
        let opener = opener(), flag = Flag()
        flag.onAsk = { _ in
            opener.cardAppeared()
            flag.value = false
            opener.cardDisappeared(flag.binding)
        }
        opener.open(flag.binding)
        await opener.asking?.value
        XCTAssertEqual(flag.asks, 1)
        XCTAssertFalse(flag.value)
    }

    /// A card drawn again while it is still presented (it leaves and comes straight back, as the Week layout's Overdue
    /// sheet made it) keeps its flag: clearing it at the leaving closed the calendar as it opened (found on the iPhone
    /// simulator, brief 196's item 4).
    func testACardDrawnAgainStaysOpen() async {
        let opener = RowCalendarOpener()
        var waits = 0
        // The comeback lands during the wait, as it does on a device.
        opener.sleep = { _ in waits += 1; if waits == 1 { opener.cardAppeared() }; await Task.yield() }
        let flag = Flag()
        flag.value = true
        opener.cardAppeared()
        opener.cardDisappeared(flag.binding)
        await opener.settling?.value
        XCTAssertTrue(flag.value, "still open")
        XCTAssertTrue(opener.isShowing)
    }

    /// However the calendar goes, the flag goes: the card gone, or the row gone (the task moved or completed, the list
    /// closed); a row that has gone is not asked for a calendar, and a flag left set never brings one back with it.
    func testTheFlagGoesWithTheCalendarAndTheRow() async {
        let opener = opener(), flag = Flag()
        flag.value = true
        opener.cardAppeared()
        opener.cardDisappeared(flag.binding)
        await opener.settling?.value
        XCTAssertFalse(flag.value, "the card gone")

        flag.value = true
        opener.rowDisappeared(flag.binding)
        XCTAssertFalse(flag.value, "the row gone, no calendar showing")
        opener.open(flag.binding)
        await opener.asking?.value
        XCTAssertEqual(flag.asks, 0, "a row that is not in its list is never asked")
        XCTAssertFalse(flag.value)

        opener.rowAppeared()
        flag.onAsk = { _ in opener.cardAppeared() }
        opener.open(flag.binding)
        await opener.asking?.value
        XCTAssertTrue(flag.value, "back in its list, it opens")
    }
}

// MARK: - The review of brief 196: attacks on RowCalendarOpener with a clock the test drives (finding 3, A1 to A4)

/// A clock for `RowCalendarOpener.sleep`: every sleep waits until the test runs time past its deadline.
@MainActor
final class Rev196Clock {
    private(set) var now = 0
    private var waiters: [(deadline: Int, seq: Int, go: CheckedContinuation<Void, Never>)] = []
    private var seq = 0

    func sleep(_ d: Duration) async {
        let ms = Int(d.components.seconds) * 1000 + Int(d.components.attoseconds / 1_000_000_000_000_000)
        await withCheckedContinuation { go in
            seq += 1
            waiters.append((now + ms, seq, go))
        }
    }

    func settle() async { for _ in 0..<50 { await Task.yield() } }

    /// Runs time to `t`, waking each sleeper in deadline order and letting it run until it sleeps again.
    func run(to t: Int) async {
        await settle()
        while let next = waiters.filter({ $0.deadline <= t }).min(by: { ($0.deadline, $0.seq) < ($1.deadline, $1.seq) }) {
            waiters.removeAll { $0.seq == next.seq }
            now = next.deadline
            next.go.resume()
            await settle()
        }
        now = t
    }
}

@MainActor
final class Rev196OpenerAttackTests: XCTestCase {
    private final class Flag {
        var value = false
        var log: [String] = []
        var binding: Binding<Bool> {
            Binding(get: { self.value }, set: { self.value = $0; self.log.append($0 ? "on" : "off") })
        }
    }

    private func opener(_ clock: Rev196Clock) -> RowCalendarOpener {
        let opener = RowCalendarOpener()
        opener.sleep = { await clock.sleep($0) }
        return opener
    }

    /// A1. A close (tap outside) leaves a 300 ms settle running; Pick Date… again inside it: the new ask is set at +150
    /// ms and the old settle clears it at +300 if the card has not appeared yet (presentation slower than 150 ms).
    func testA1ASettleFromTheLastCloseTakesBackTheNextAsk() async {
        let clock = Rev196Clock(), flag = Flag(), opener = opener(clock)
        opener.open(flag.binding)
        await clock.run(to: 150)
        opener.cardAppeared()                       // shown
        await clock.run(to: 1000)
        flag.value = false                          // SwiftUI: a tap outside
        opener.cardDisappeared(flag.binding)        // settle until 1300
        await clock.run(to: 1100)
        opener.open(flag.binding)                   // Pick Date… again: asks at 1250
        await clock.run(to: 1260)
        XCTAssertTrue(flag.value, "asked at 1250")
        await clock.run(to: 1310)                   // the card has not appeared yet (slow presentation)
        XCTAssertTrue(flag.value, "A1: the old settle must not take back the new ask (log: \(flag.log))")
    }

    /// A2. Upcoming shares one flag between rows (`pickingDateFor == id`). Row A's ask is not answered at once (its menu
    /// closing slowly); row B's calendar is asked for meanwhile and shows. A's next try must not take B's away.
    func testA2OneRowsRetryTakesAnotherRowsCalendar() async {
        let clock = Rev196Clock()
        var pickingDateFor: String?
        func binding(_ id: String) -> Binding<Bool> {
            Binding(get: { pickingDateFor == id },
                    set: { open in if open { pickingDateFor = id } else if pickingDateFor == id { pickingDateFor = nil } })
        }
        let a = opener(clock), b = opener(clock)
        a.open(binding("A"))                        // asks at 150, unanswered
        await clock.run(to: 200)
        b.open(binding("B"))                        // asks at 350
        await clock.run(to: 360)
        XCTAssertEqual(pickingDateFor, "B")
        b.cardAppeared()                            // B's calendar shows
        await clock.run(to: 3000)
        XCTAssertEqual(pickingDateFor, "B", "A2: B's calendar stays open; A's retries must not steal it")
    }

    /// A3. A row that leaves its list while its ask is still trying (scrolled away within the 2.7 s, or a tab switched)
    /// and comes back inside that window: the calendar opens on it then, unasked again.
    func testA3ARowBackInItsListGetsALateCalendar() async {
        let clock = Rev196Clock(), flag = Flag(), opener = opener(clock)
        opener.open(flag.binding)                   // first ask at 150 does not show
        await clock.run(to: 300)
        opener.rowDisappeared(flag.binding)         // scrolled away / another tab
        await clock.run(to: 1500)
        opener.rowAppeared()                        // back
        await clock.run(to: 1800)
        XCTAssertFalse(flag.value, "A3: a row that left its list should not get a calendar when it comes back (log: \(flag.log))")
    }

    /// A4. The settle after a card goes holds its opener only while it sleeps: a row whose opener is gone (the row left
    /// its list while its calendar showed) leaves a list-owned flag (Upcoming's `pickingDateFor`) set for good, and the
    /// swipe's Pick Date on that task is then no change.
    func testA4AGoneRowLeavesAListsFlagSet() async {
        let clock = Rev196Clock()
        var pickingDateFor: String? = "A"
        let binding = Binding(get: { pickingDateFor == "A" },
                              set: { open in if open { pickingDateFor = "A" } else if pickingDateFor == "A" { pickingDateFor = nil } })
        weak var gone: RowCalendarOpener?
        do {
            let row = opener(clock)
            gone = row
            row.cardAppeared()
            row.rowDisappeared(binding)             // the row leaves while its calendar shows: kept (isShowing)
            row.cardDisappeared(binding)            // the popover goes with it: settle until 300
        }
        await clock.run(to: 1000)
        _ = gone
        XCTAssertNil(pickingDateFor, "A4: the list's flag should not stay set after the row and its calendar have gone")
    }
}
