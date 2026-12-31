import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Round 44, brief 233: a page opens where it was left, Today at today, and nobody sees the list move there. In the app's own pages,
/// in a window; read from the collection view or the table (`PlaceStage`). GitHub runs them on macOS 26 and iOS 26.
@MainActor
final class ListPlaceKeeperTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var stage: PlaceStage!
    private var defaults: UserDefaults!
    private var suite = ""
    private var later: TimeInterval = 0
    private let calendar = CalendarEvents.shared

    override func setUp() async throws {
        suite = "ListPlaceKeeperTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        container = ModelContainerFactory.preview()
        stage = PlaceStage(container)
        AppGroup.defaults.removeObject(forKey: Preferences.todaySort)
        AppGroup.defaults.removeObject(forKey: Preferences.inboxSort)
        AppGroup.defaults.removeObject(forKey: UpcomingLayout.key)
        launch()
    }

    override func tearDown() async throws {
        stage.close()
        AppGroup.defaults.removeObject(forKey: Preferences.todaySort)
        AppGroup.defaults.removeObject(forKey: Preferences.inboxSort)
        PagePlaces.shared = PagePlaces(defaults: AppGroup.defaults, forgets: true)
        CalendarEvents.shared = calendar
        defaults.removePersistentDomain(forName: suite)
        container = nil
    }

    /// The app's places as a launch finds them.
    private func launch() { PagePlaces.shared = PagePlaces(defaults: defaults) { [self] in Date().addingTimeInterval(later) } }

    /// Closes the page and opens `item` as after a restart.
    private func restart(on item: SidebarItem) {
        PagePlaces.shared.keepLive()
        PagePlaces.shared.save()
        stage.close()
        launch()
        stage = PlaceStage(container)
        stage.show(item)
        stage.wait(0.6)
    }

    // MARK: - Tasks

    private var today: Date { Calendar.current.startOfDay(for: Date()) }

    /// Rows of one to three lines' height, as a person's are.
    private func seed(overdue: Int = 0, today count: Int = 0, inbox: Int = 0, group: Project? = nil, inGroup: Int = 0) throws {
        let long = " with a title so long that it takes a second line of the row and on a phone perhaps a third one as well"
        let yesterday = Calendar.current.date(byAdding: .day, value: -3, to: today)!
        for n in 0..<overdue { context.insert(TaskItem(title: "Overdue \(n)" + (n % 7 == 3 ? long : ""), notes: n % 3 == 0 ? "Words" : "", dueDate: yesterday)) }
        for n in 0..<count { context.insert(TaskItem(title: "Today \(n)" + (n % 5 == 2 ? long : ""), dueDate: today)) }
        for n in 0..<inbox { context.insert(TaskItem(title: "Someday \(n)" + (n % 4 == 1 ? long : ""), priority: 1 + n % 4)) }
        for n in 0..<inGroup { context.insert(TaskItem(title: "In the Group \(n)" + (n % 6 == 1 ? long : ""), project: group)) }
        try context.save()
    }

    /// Today's day, below `overdue` overdue tasks in one section.
    private func day(below overdue: Int) -> PlaceStage.Section { .init(index: 1, headers: 2, rowsBefore: overdue) }

    /// The day's header is at the top of the page, or at least in sight at the list's end, in every frame from the page's first.
    private func assertOpensAtTheDay(_ day: PlaceStage.Section, atTheTop: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let drops = stage.everyFrame(for: 0.8, { [stage] in stage!.drop(headerOf: day) }) { stage.show(.today) }
        XCTAssertFalse(drops.isEmpty, message, file: file, line: line)
        let last = drops.last ?? .nan
        if atTheTop {
            XCTAssertEqual(last, 0, accuracy: 0.5, message, file: file, line: line)
        } else {
            XCTAssertGreaterThan(last, 0, message, file: file, line: line)
            XCTAssertEqual(stage.top, stage.lowestTop, accuracy: 0.5, "\(message): the list's end is in view", file: file, line: line)
        }
        for drop in drops { XCTAssertEqual(drop, last, accuracy: 0.5, "\(message): it is not seen to move: \(drops)", file: file, line: line) }
    }

    // MARK: - Today opens at today

    func testTodayOpensAtTodaysTasksWhereTheyFillThePage() throws {
        try seed(overdue: 60, today: 30)
        assertOpensAtTheDay(day(below: 60), atTheTop: true, "sixty overdue, thirty today")
    }

    func testTodayOpensAtTheListsEndWhereTheyDoNot() throws {
        try seed(overdue: 60, today: 3)
        assertOpensAtTheDay(day(below: 60), atTheTop: false, "sixty overdue, three today")
    }

    func testTodayOpensAtAnEmptyDay() throws {
        try seed(overdue: 60)
        assertOpensAtTheDay(day(below: 60), atTheTop: false, "sixty overdue, none today")
    }

    func testTodayOpensAtItsVeryTopWithNothingOverdue() throws {
        try seed(today: 40)
        stage.show(.today)
        stage.wait(0.8)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5)
        #if os(iOS)
        XCTAssertGreaterThan(stage.barHeight, 80, "the large title in full")
        #endif
    }

    func testTodayByGroupOpensAtTheDayToo() throws {
        AppGroup.defaults.set(ListSort.group.rawValue, forKey: Preferences.todaySort)
        let home = Project(name: "Home")
        context.insert(home)
        try seed(overdue: 40, today: 20)
        for (n, task) in try context.fetch(FetchDescriptor<TaskItem>()).enumerated() where n % 2 == 0 { task.project = home }
        try context.save()
        // Two overdue sections (Home, Ungrouped), then the day's two.
        assertOpensAtTheDay(.init(index: 2, headers: 3, rowsBefore: 40), atTheTop: true, "by Group")
    }

    /// The calendar's events stand between what is overdue and the day, and Today opens at them; they come a moment after the page.
    func testTodayOpensAtTheDaysEvents() throws {
        try seed(overdue: 40, today: 30)
        CalendarEvents.shared = CalendarEvents(source: DemoEventSource(), onForTheRun: true)
        stage.show(.today)
        stage.wait { CalendarEvents.shared.loads > 0 && self.stage.keeper?.drawsWhatItNames == true }
        stage.wait(0.5)
        let events = CalendarEvents.shared.events(on: Date())
        XCTAssertGreaterThan(events.count, 1)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: .init(index: 1, headers: 2, rowsBefore: 40))), 0, accuracy: 0.5, "the events' header at the top")
        let day = PlaceStage.Section(index: 2, headers: 3, rowsBefore: 40 + events.count)
        XCTAssertGreaterThan(try XCTUnwrap(stage.drop(headerOf: day)), 60, "the day under them")
        XCTAssertEqual(stage.keeper?.drawsWhatItNames, true)
        PagePlaces.shared.pressedAgain()
        stage.wait(1.2)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "from there to the top")
    }

    #if os(macOS)
    /// The calendar answers a moment after the page has opened, as at a launch or on a busy Mac: the page stands at the day, the events come
    /// above it, and it goes up to them. (The Mac's table keeps in its place what is in sight, and that was taken for somebody's scroll.)
    func testTodayGoesUpToEventsThatComeLate() throws {
        try seed(overdue: 40, today: 30)
        let source = LateEvents(after: 0.8)
        CalendarEvents.shared = CalendarEvents(source: source, onForTheRun: true)
        stage.show(.today)
        stage.wait(0.4)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day(below: 40))), 0, accuracy: 0.5, "the day, while there are no events")
        stage.wait { CalendarEvents.shared.loads > 0 && !CalendarEvents.shared.events(on: Date()).isEmpty && self.stage.keeper?.drawsWhatItNames == true }
        stage.wait(0.5)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: .init(index: 1, headers: 2, rowsBefore: 40))), 0, accuracy: 0.5, "the events' header at the top")
    }
    #endif

    /// The rows that come into sight are only then measured, and the list grows: it stays under the person's hand all the same.
    func testAScrollRightAfterThePageOpenedIsNotUndone() throws {
        try seed(overdue: 60, today: 30)
        stage.show(.today)
        stage.wait(0.3)
        stage.scrollTo(300)
        stage.wait(0.05)
        let there = try XCTUnwrap(stage.first)
        stage.wait(0.8)
        XCTAssertEqual(stage.first?.path, there.path)
        XCTAssertLessThan(there.path.last ?? 99, 40, "up in Overdue")
    }

    // MARK: - A page is left and opened again

    func testAPageComesBackToTheRowItWasLeftAt() throws {
        try seed(overdue: 50, today: 40, inbox: 60)
        let day = day(below: 50)
        stage.show(.today)
        stage.wait(0.6)
        stage.scrollTo(stage.top + 517.5)
        stage.wait(0.1)
        let left = try XCTUnwrap(stage.drop(row: 12, of: day))
        PagePlaces.shared.keepLive() // as the tab bar and the sidebar do
        stage.show(.inbox)
        stage.wait(0.6)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "the Inbox, never opened before, is at its top")
        stage.scrollTo(733)
        stage.wait(0.6) // read once it has come to rest
        let inInbox = try XCTUnwrap(stage.first), rowsOfTheInbox = stage.rowCounts

        var drops = stage.everyFrame(for: 0.8, { [stage] in stage!.drop(row: 12, of: day) }) { stage.show(.today) }
        XCTAssertGreaterThan(drops.count, 0)
        for drop in drops { XCTAssertEqual(drop, left, accuracy: 0.5, "Today: \(drops)") }
        drops = stage.everyFrame(for: 0.8, { [stage] in stage!.rowCounts == rowsOfTheInbox && stage!.first?.path == inInbox.path ? stage!.first?.drop : nil }) { stage.show(.inbox) }
        XCTAssertGreaterThan(drops.count, 0)
        for drop in drops { XCTAssertEqual(drop, inInbox.drop, accuracy: 0.5, "the Inbox: \(drops)") }
        XCTAssertEqual(stage.first?.path, inInbox.path)

        restart(on: .today)
        XCTAssertEqual(try XCTUnwrap(stage.drop(row: 12, of: day)), left, accuracy: 0.5, "and after a restart")
    }

    /// Whether the Mac's table has a row for a header that isn't there: of the list on show, which has so many `rows` of its own.
    private func emptyHeaders(rows: Int) -> Int {
        #if os(macOS)
        (stage.table?.numberOfRows ?? 0) > rows ? 1 : 0
        #else
        0
        #endif
    }

    /// What was completed or added above meanwhile moves nothing; a row that is gone leaves the place to the next one.
    func testThePlaceIsTheRowsNotSoManyPoints() throws {
        try seed(inbox: 60)
        stage.show(.inbox)
        stage.wait(0.6)
        stage.scrollTo(900)
        stage.wait(0.5)
        let inbox = PlaceStage.Section(index: 0, headers: emptyHeaders(rows: 61), rowsBefore: 0)
        let first = try XCTUnwrap((0..<60).first { (stage.drop(row: $0, of: inbox) ?? -1) >= 0 })
        let drops = [first, first + 1].map { stage.drop(row: $0, of: inbox)! }
        let rows = TaskOrdering.sorted(TaskOrdering.inbox(try context.fetch(FetchDescriptor<TaskItem>()), includeCompleted: false, now: Date()), now: Date())
        stage.show(.today)
        stage.wait(0.4)
        for row in [0, 1, 2, first - 1] { context.delete(rows[row]) }
        try context.save()
        let left = rows.indices.filter { ![0, 1, 2, first - 1].contains($0) }.map { rows[$0] }
        stage.show(.inbox)
        stage.wait(0.6)
        XCTAssertEqual(try XCTUnwrap(stage.drop(row: first - 4, of: inbox)), drops[0], accuracy: 0.5, "three above and the one half in sight are gone")
        stage.show(.today)
        stage.wait(0.4)
        for row in [first - 5, first - 4] { context.delete(left[row]) } // the two at the top now
        try context.save()
        stage.show(.inbox)
        stage.wait(0.6)
        XCTAssertEqual(try XCTUnwrap(stage.drop(row: first - 5, of: inbox)), drops[1], accuracy: 0.5, "the next one is where it was")
    }

    func testUpInOverdueIsKeptForFiveMinutesOnly() throws {
        try seed(overdue: 60, today: 30)
        let day = day(below: 60)
        func look(at top: CGFloat) -> PlaceStage.First {
            stage.show(.today)
            stage.wait(0.6)
            stage.scrollTo(top)
            stage.wait(0.5)
            let first = stage.first!
            stage.show(.inbox)
            stage.wait(0.4)
            return first
        }
        let left = look(at: 400)
        later += 4 * 60
        stage.show(.today)
        stage.wait(0.6)
        XCTAssertEqual(stage.first?.path, left.path, "four minutes")
        XCTAssertEqual(try XCTUnwrap(stage.first).drop, left.drop, accuracy: 0.5)
        _ = look(at: 400)
        later += 5 * 60 + 1
        stage.show(.today)
        stage.wait(0.6)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day)), 0, accuracy: 0.5, "after five minutes at today")
        _ = look(at: 400)
        restart(on: .today)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day)), 0, accuracy: 0.5, "after a restart at today")
    }

    /// The iPhone in the pocket for a while, Today still on its screen: to the person the app opens again.
    func testTodayLeftOpenUpInOverdueOpensAnewAfterAWhileAway() throws {
        try seed(overdue: 60, today: 30)
        stage.show(.today)
        stage.wait(0.6)
        stage.scrollTo(400)
        stage.wait(0.5)
        let there = try XCTUnwrap(stage.first), keeper = try XCTUnwrap(stage.keeper)
        PagePlaces.shared.keepLive() // the app is left
        later += 4 * 60
        keeper.cameBack()
        stage.wait(0.2)
        XCTAssertEqual(stage.first?.path, there.path, "four minutes")
        later += 2 * 60
        keeper.cameBack()
        stage.wait(0.2)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day(below: 60))), 0, accuracy: 0.5, "six")
    }

    func testAnotherListOpensAtItsOwnPlace() throws {
        let group = Project(name: "Errands")
        context.insert(group)
        for n in 0..<50 {
            let done = TaskItem(title: "Done \(n)")
            (done.isCompleted, done.completedAt) = (true, Date().addingTimeInterval(-Double(n) * 60))
            context.insert(done)
        }
        try seed(overdue: 40, today: 40, group: group, inGroup: 50)
        let item = SidebarItem.project(group.id)
        stage.show(.today)
        stage.wait(0.6)
        stage.scrollTo(stage.top + 300)
        stage.wait(0.1)
        let left = try XCTUnwrap(stage.first)
        PagePlaces.shared.keepLive()
        stage.show(item)
        stage.wait(0.6)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "a Group opens at its top, not as far down as Today was")
        stage.scrollTo(420)
        stage.wait(0.5)
        let inGroup = try XCTUnwrap(stage.first)
        stage.show(.today)
        stage.wait(0.6)
        XCTAssertEqual(stage.first?.path, left.path, "Today as it was left")
        XCTAssertEqual(try XCTUnwrap(stage.first).drop, left.drop, accuracy: 0.5)
        stage.show(item)
        stage.wait(0.6)
        #if os(macOS)
        XCTAssertEqual(stage.first?.path, inGroup.path, "the sidebar's lists keep their places while the app runs")
        XCTAssertEqual(try XCTUnwrap(stage.first).drop, inGroup.drop, accuracy: 0.5)
        #else
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "a list pushed from Browse opens at its top (George, 2026-11-07)")
        #endif
        stage.show(.completed)
        stage.wait(0.6)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "and Completed, which has a scroll of its own, opens at its top")
    }

    /// The Flipboard has no rows: so many points down, across a restart too, though its tiles know their width only a moment after.
    func testTheFlipboardComesBackWhereItWasLeft() throws {
        for n in 0..<40 { try Flipboard.createSwitch(title: "Switch \(n)", rule: .daily, in: context) }
        stage.show(.flipboard)
        stage.wait(0.8)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), 0, accuracy: 0.5)
        stage.scrollPage(to: 640)
        stage.wait(0.5)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), 640, accuracy: 0.5)
        stage.show(.inbox)
        stage.wait(0.4)
        stage.show(.flipboard)
        stage.wait(0.6)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), 640, accuracy: 0.5)
        restart(on: .flipboard)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), 640, accuracy: 0.5, "after a restart")
        PagePlaces.shared.pressedAgain()
        stage.wait(1.2)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), 0, accuracy: 0.5, "pressed again, at its top")
    }

    /// Upcoming's Week layout keeps its hours while the app runs; a launch, or a second press, shows the present hour.
    func testTheWeekKeepsItsHoursWhileTheAppRuns() throws {
        AppGroup.defaults.set(UpcomingLayout.week.rawValue, forKey: UpcomingLayout.key)
        defer { AppGroup.defaults.removeObject(forKey: UpcomingLayout.key) }
        try seed(today: 5)
        stage.show(.upcoming)
        stage.wait(0.8)
        let opened = try XCTUnwrap(stage.pageTop)
        if Calendar.current.component(.hour, from: Date()) > 2 { XCTAssertGreaterThan(opened, 100, "it opens at the present hour") }
        let other: CGFloat = opened > 300 ? 90 : 480
        stage.scrollPage(to: other)
        stage.wait(0.5)
        stage.show(.inbox)
        stage.wait(0.4)
        stage.show(.upcoming)
        stage.wait(0.8)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), other, accuracy: 0.5, "the hours it was left at")
        PagePlaces.shared.pressedAgain()
        stage.wait(1.2)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), opened, accuracy: 60, "pressed again, at the present hour")
        stage.scrollPage(to: other)
        stage.wait(0.5)
        restart(on: .upcoming)
        XCTAssertEqual(try XCTUnwrap(stage.pageTop), opened, accuracy: 60, "after a restart, the present hour")
    }

    #if os(iOS)
    /// Upcoming's list grows as it is scrolled: it comes back as long as it was, and the week strip over it does not slide there.
    func testUpcomingComesBackToADayFarOff() throws {
        try seed(overdue: 4, today: 6)
        for n in 0..<40 { context.insert(TaskItem(title: "Later \(n)", dueDate: Calendar.current.date(byAdding: .day, value: n * 2, to: today))) }
        try context.save()
        stage.show(.upcoming)
        stage.wait(0.8)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5)
        let short = stage.rowCounts.count, now = try XCTUnwrap(stage.strip).at
        for _ in 0..<2 { // to the list's end, where the next month comes in
            stage.scrollTo(stage.lowestTop)
            stage.wait(0.6)
        }
        stage.scrollTo(stage.lowestTop - 900)
        stage.wait(1)
        let left = try XCTUnwrap(stage.first), strip = try XCTUnwrap(stage.strip).at, long = stage.rowCounts.count
        XCTAssertGreaterThan(long, short, "the list has grown")
        XCTAssertGreaterThan(strip, now + 1000, "and the strip is weeks on")
        stage.show(.inbox)
        stage.wait(0.4)
        var strips: [CGFloat] = []
        let drops = stage.everyFrame(for: 1, { [stage] in
            guard let stage, stage.first?.path.section ?? 0 > 0, let strip = stage.strip, strip.length > 10_000 else { return nil }
            strips.append(strip.at)
            return stage.first?.drop
        }) { stage.show(.upcoming) }
        XCTAssertEqual(stage.first?.path, left.path)
        XCTAssertGreaterThan(drops.count, 0)
        for drop in drops { XCTAssertEqual(drop, left.drop, accuracy: 0.5, "in place in every frame: \(drops)") }
        for at in strips { XCTAssertEqual(at, strip, accuracy: 0.5, "the strip too: \(strips)") }
        PagePlaces.shared.pressedAgain()
        stage.wait(1.2)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "pressed again, at today")
    }
    #endif

    #if os(iOS)
    private func openBrowse() {
        stage.close()
        stage = PlaceStage(container)
        stage.open(NavigationStack { BrowseView() }.environment(stage.popouts).modelContainer(container))
        stage.wait { self.stage.keeper?.drawsWhatItNames == true }
        stage.wait(0.3)
    }

    /// Browse is a page of the bar (round 45) and keeps its place as the others do. It names what it draws, with nothing in it and with
    /// Groups, labels and filters.
    func testBrowseComesBackWhereItWasLeft() throws {
        openBrowse()
        XCTAssertEqual(stage.rowCounts, [0, 1, 2, 1, 2], "the filters' chips, the Flipboard, the Inbox and Shared Tasks, no label yet, the last two")
        XCTAssertEqual(stage.keeper?.drawsWhatItNames, true, "empty")
        for n in 0..<14 { context.insert(Project(name: "Group \(n)")) }
        for n in 0..<25 { context.insert(TaskLabel(name: "label \(n)")) }
        context.insert(SavedFilter(name: "Urgent", query: "p1"))
        try context.save()
        stage.wait { self.stage.rowCounts == [0, 1, 16, 25, 2] }
        XCTAssertEqual(stage.rowCounts, [0, 1, 16, 25, 2])
        XCTAssertEqual(stage.keeper?.drawsWhatItNames, true, "with Groups and labels")

        openBrowse()
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "never left anywhere else, it opens at its top")
        stage.scrollTo(700)
        stage.wait(0.5)
        let left = try XCTUnwrap(stage.first)
        XCTAssertGreaterThan(left.path.section, 1, "down among the Groups or labels")
        for how in ["opened again", "after a restart"] {
            PagePlaces.shared.keepLive()
            if how == "after a restart" {
                PagePlaces.shared.save()
                launch()
            }
            openBrowse()
            XCTAssertEqual(stage.first?.path, left.path, how)
            XCTAssertEqual(try XCTUnwrap(stage.first).drop, left.drop, accuracy: 0.5, how)
        }
    }
    #endif

    #if os(macOS)
    /// Not by the sidebar's row, which reads the place first, but by Siri, a link or a menu, before the list has come to rest.
    func testAListLeftRightAfterAScrollIsReadAllTheSame() throws {
        let group = Project(name: "Errands")
        context.insert(group)
        try seed(overdue: 40, today: 40, group: group, inGroup: 30)
        stage.show(.today)
        stage.wait(0.6)
        stage.scrollTo(stage.top + 500)
        let left = try XCTUnwrap(stage.first)
        stage.show(.project(group.id))
        stage.wait(0.6)
        stage.show(.today)
        stage.wait(0.6)
        XCTAssertEqual(stage.first?.path, left.path)
    }
    #endif

    // MARK: - Pressed again

    func testASecondPressGoesToTodayAndAThirdToTheTop() throws {
        try seed(overdue: 60, today: 30)
        let day = day(below: 60)
        stage.show(.today)
        stage.wait(0.6)
        stage.scrollTo(200)
        stage.wait(0.4)
        PagePlaces.shared.pressedAgain()
        stage.wait(1)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day)), 0, accuracy: 0.5, "from up in Overdue to the day")
        stage.scrollTo(stage.top + 350)
        stage.wait(0.4)
        PagePlaces.shared.pressedAgain()
        stage.wait(1)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day)), 0, accuracy: 0.5, "and from below it")
        PagePlaces.shared.pressedAgain()
        stage.wait(1.2)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5, "from the day to the very top")
        #if os(iOS)
        XCTAssertGreaterThan(stage.barHeight, 80, "with the large title in full")
        #endif
        PagePlaces.shared.pressedAgain()
        stage.wait(1)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day)), 0, accuracy: 0.5, "and round again")
    }

    func testASecondPressTakesTheInboxToItsTop() throws {
        try seed(inbox: 60)
        stage.show(.inbox)
        stage.wait(0.6)
        stage.scrollTo(1200)
        stage.wait(0.4)
        PagePlaces.shared.pressedAgain()
        stage.wait(1.2)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5)
    }

    // MARK: - What the keeper leaves alone

    /// A list says every section and row it draws; the keeper does nothing otherwise, and would open a page at its top without a word.
    func testEveryPageNamesTheRowsItDraws() throws {
        let home = Project(name: "Home"), errand = TaskLabel(name: "errand"), filter = SavedFilter(name: "Urgent", query: "p1 | p2")
        context.insert(home)
        context.insert(errand)
        context.insert(filter)
        try seed(overdue: 6, today: 5, inbox: 8, group: home, inGroup: 7)
        for (n, task) in try context.fetch(FetchDescriptor<TaskItem>()).enumerated() {
            if n % 3 == 0 { task.labels = [errand] }
            if n % 4 == 0 { task.priority = 1 }
            if n % 5 == 0 { task.project = home }
        }
        for n in 0..<120 {
            let done = TaskItem(title: "Done \(n)", dueDate: today, project: n % 2 == 0 ? home : nil)
            (done.isCompleted, done.completedAt) = (true, Date().addingTimeInterval(-Double(n) * 60))
            context.insert(done)
        }
        try context.save()
        func check(_ item: SidebarItem, _ how: String) {
            stage.close()
            stage = PlaceStage(container)
            stage.show(item)
            stage.wait(0.4)
            XCTAssertEqual(stage.keeper?.drawsWhatItNames, true, "\(item), \(how): draws \(stage.rowCounts), names \(stage.keeper?.keeper.sections?().map(\.rows.count) ?? [])")
            ProbeDriver.shared.send(.showCompleted(true))
            stage.wait(0.4)
            XCTAssertEqual(stage.keeper?.drawsWhatItNames, true, "\(item), \(how), with completed tasks: draws \(stage.rowCounts), names \(stage.keeper?.keeper.sections?().map(\.rows.count) ?? [])")
            ProbeDriver.shared.send(.showCompleted(false))
            stage.wait(0.2)
        }
        for sort in ListSort.inbox {
            AppGroup.defaults.set(sort.rawValue, forKey: Preferences.inboxSort)
            check(.inbox, "by \(sort)")
        }
        for sort in ListSort.today {
            AppGroup.defaults.set(sort.rawValue, forKey: Preferences.todaySort)
            check(.today, "by \(sort)")
        }
        for item in [SidebarItem.project(home.id), .label(errand.id), .filter(filter.id), .completed] { check(item, "as it is") }
        #if os(iOS)
        check(.upcoming, "as a list")
        #endif
    }

    /// Rows that are not the ones on the screen: the list is left as it is, and no place is made up.
    func testTheKeeperDoesNothingWithRowsItWasNotToldOf() throws {
        PagePlaces.shared.keep(.rows([.init(row: "row 30", drop: 0)]), of: .inbox)
        stage.open(Rows(page: .inbox, count: 50, named: 49))
        stage.wait(0.4)
        XCTAssertEqual(stage.top, 0, accuracy: 0.5)
        stage.scrollTo(300)
        stage.wait(0.5)
        PagePlaces.shared.keepLive()
        XCTAssertEqual(PagePlaces.shared.place(of: .inbox)?.spot, .rows([.init(row: "row 30", drop: 0)]))
        stage.close()
        stage.open(Rows(page: .inbox, count: 50, named: 50))
        stage.wait(0.4)
        XCTAssertGreaterThan(stage.top, 500, "told the truth, it opens at row 30")
    }

    /// A list of its own, for what a page of the app can't be made to do.
    private struct Rows: View {
        let page: PlacePage
        let count: Int
        let named: Int
        var now = Date()
        var opening = PageOpening.top

        var body: some View {
            NavigationStack {
                List {
                    Section { ForEach(0..<count, id: \.self) { Text("Row \($0)").frame(height: 30 + CGFloat($0 % 3) * 11) } }
                    Section { ForEach(0..<30, id: \.self) { Text("Day \($0)").frame(height: 44) } } header: { Text("The day") }
                }
                #if os(iOS)
                .listStyle(.plain)
                #else
                .listStyle(.inset)
                #endif
                .keepsPlace(page, now: now, opening: opening) {
                    [PlaceSection(id: "rows", hasHeader: false, rows: (0..<named).map { "row \($0)" }),
                     PlaceSection(id: "day", rows: (0..<30).map { "day \($0)" })]
                }
                .navigationTitle("Rows")
            }
        }
    }

    @MainActor @Observable
    final class Clock { var now = Date() }

    private struct RowsByTheClock: View {
        let clock: Clock
        var body: some View { Rows(page: .today, count: 50, named: 50, now: clock.now, opening: .section("day")) }
    }

    /// Left open past midnight, Today opens anew.
    func testANewDayBringsTheDayBackToTheTop() throws {
        let clock = Clock()
        stage.open(RowsByTheClock(clock: clock))
        stage.wait(0.5)
        let day = PlaceStage.Section(index: 1, headers: 1 + emptyHeaders(rows: 81), rowsBefore: 50)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day)), 0, accuracy: 0.5)
        stage.scrollTo(100)
        stage.wait(0.5)
        clock.now += 60
        stage.wait(0.3)
        XCTAssertEqual(stage.top, 100, accuracy: 0.5, "the same day: it stays where it is")
        clock.now += 86_400
        later += 86_400
        stage.wait(0.3)
        XCTAssertEqual(try XCTUnwrap(stage.drop(headerOf: day)), 0, accuracy: 0.5, "the next day")
    }

    /// Read once after a scroll, and then nothing more is on its way.
    func testAScrolledListIsReadOnceAndThenRests() throws {
        try seed(inbox: 60)
        stage.show(.inbox)
        stage.wait(0.8)
        let keeper = try XCTUnwrap(stage.keeper), before = keeper.reads
        XCTAssertFalse(keeper.isWaiting, "opened, it rests")
        for step in 1...30 {
            stage.scrollTo(CGFloat(step) * 20)
            stage.wait(0.01)
        }
        XCTAssertTrue(keeper.isWaiting)
        XCTAssertEqual(keeper.reads, before, "not while it moves")
        stage.wait(1)
        XCTAssertEqual(keeper.reads, before + 1)
        XCTAssertFalse(keeper.isWaiting)
        guard case .rows(let rows)? = PagePlaces.shared.place(of: .inbox)?.spot else { return XCTFail("the place is kept") }
        XCTAssertTrue((2...12).contains(rows.count))
        stage.wait(1)
        XCTAssertEqual(keeper.reads, before + 1, "and never by itself")
    }
}

#if os(macOS)
/// The demo's calendar, which takes its time.
private final class LateEvents: CalendarEventSource, @unchecked Sendable {
    private let demo = DemoEventSource(), after: TimeInterval

    init(after: TimeInterval) { self.after = after }

    func access() -> CalendarAccess { demo.access() }
    func requestAccess() async -> CalendarAccess { await demo.requestAccess() }
    func calendars() -> [CalendarInfo] { demo.calendars() }
    func events(from start: Date, to end: Date) -> [CalendarEvent] {
        Thread.sleep(forTimeInterval: after)
        return demo.events(from: start, to: end)
    }
    func observeChanges(_ onChange: @escaping @Sendable () -> Void) { demo.observeChanges(onChange) }
    func requestWriteAccess() async -> CalendarAccess { await demo.requestWriteAccess() }
    func add(_ draft: CalendarDay.EventDraft, calendarID: String?) throws -> AddedCalendarEvent { try demo.add(draft, calendarID: calendarID) }
    func remove(eventID: String) throws { try demo.remove(eventID: eventID) }
    func defaultCalendarID() -> String? { demo.defaultCalendarID() }
}
#endif
