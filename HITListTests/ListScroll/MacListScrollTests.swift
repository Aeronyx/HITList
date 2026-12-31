#if os(macOS)
import AppKit
import SwiftData
import SwiftUI
import XCTest
import HITListCore
@testable import HITList

/// The Mac's lists scroll like a Mac app (round 45, brief 241; George: "it stutters when moving upwards and downwards quickly, jumps around
/// at times … easy to scroll too far past the bottom point"). In the whole app on a long list. What a frame costs is measured on demand
/// (`MacListScrollMeasurements`); what makes it cheap is counted here.
@MainActor
final class MacListScrollTests: XCTestCase {
    private var stage: MacScrollStage!
    private static var kept: [ModelContainer] = []

    override func setUp() async throws { TaskTableRecord.goesByKeyboard = false }

    override func tearDown() async throws {
        TaskTableRecord.goesByKeyboard = nil
        stage?.close()
        stage = nil
    }

    private func open(_ page: MacScrollStage.Page, tasks: Int = 260) throws { stage = try MacScrollStage(page, tasks: tasks) }

    private var cells: [TaskTableCell] { MacListPage.all(stage.window.contentView!).compactMap { $0 as? TaskTableCell } }
    /// The tasks' rows that are live.
    private var live: [TaskTableCell] { cells.filter { if case .row? = $0.line { !$0.isInk } else { false } } }

    private func cell(at point: NSPoint) -> TaskTableCell? { cells.first { $0.convert($0.bounds, to: nil).contains(point) && !$0.visibleRect.isEmpty } }

    /// The content is as long as the page opens as it is once every row has been seen, and so is the thumb.
    func testTheEndIsTheEndFromTheStart() throws {
        for page in TestDepth.of([MacScrollStage.Page.today], whole: MacScrollStage.Page.allCases) {
            try open(page, tasks: TestDepth.of(260, whole: 3000))
            let first = stage.look()
            XCTAssertGreaterThan(first.length, 15_000)
            XCTAssertEqual(stage.seeAll(), first.length, accuracy: 0.5, "\(page)")
            XCTAssertEqual(stage.look().thumb, first.thumb, accuracy: 0.0001)
            XCTAssertEqual(TaskTableRecord.corrections, [], "no row was taller than it was reckoned")
            stage.close()
            stage = nil
        }
    }

    /// Fast down and up, over rows that nobody has seen yet, with the mouse over them: everything goes exactly as far as the fingers, and no
    /// live row is built on the way. Once the list rests the one under the mouse is live, and that one alone.
    func testNothingMovesThatNobodyAskedForAndNoRowIsBuiltOnTheWay() throws {
        try open(.today)
        stage.go(to: stage.look().length / 2)
        defer { MadeUpMouse.leave(); RowUnderTheMouse.clear() }
        MadeUpMouse.move(in: stage.window, to: stage.mouse)
        EventLoop.wait(0.3)
        let film = ScrollFilm(MacListScrollMeasurements.hurry(), on: stage)
        XCTAssertGreaterThan(film.built, 200, "the run brings hundreds of rows")
        XCTAssertEqual(film.jumps.filter { abs($0) > 0.5 }, [], "every row goes as far as the fingers")
        XCTAssertEqual(Set(film.looks.map(\.length)).count, 1, "the end stays where it is")
        // (On a Mac that is busy elsewhere the list may rest for a tenth of a second after each of the 18 flicks, and the row under the mouse is live.)
        XCTAssertLessThan(film.bodies, film.built / 20, "and what comes in is ink")
        EventLoop.wait(0.5)
        XCTAssertEqual(live.map(\.line), [cell(at: stage.mouse)?.line], "the row under the mouse")
        XCTAssertEqual(TaskTableRecord.corrections, [])
    }

    /// A flick that has more in it than there are rows left: the list stops at its end and stays there.
    func testAFlickPastTheFootStopsAtTheEnd() throws {
        try open(.inbox)
        let end = stage.look().length
        stage.go(to: end - 3000)
        EventLoop.wait(0.1)
        let film = ScrollFilm(ScrollPlayer.flick(170, held: 10, glides: 60, loss: 0.02), on: stage, rest: 0.5)
        XCTAssertLessThanOrEqual(film.looks.map { $0.beyond(end) }.max() ?? 0, 0.5, "never past it")
        XCTAssertEqual(film.looks.last!.beyond(end), 0, accuracy: 0.5, "and there at rest")
    }

    // MARK: A row in ink

    /// Before macOS 27, and on a screen of one pixel a point, the app has live rows alone.
    private func skipWhereNoRowIsInk() throws {
        try XCTSkipUnless(TaskRowPicture.isTheLiveRow(scale: stage.window.backingScaleFactor), "no row is ink on this macOS and screen")
    }

    /// The mouse comes to a row, and the live one with its two tools is there; it goes on, and stops where the list scrolls under it.
    func testTheRowUnderTheMouseIsLiveAndHovered() throws {
        try XCTSkipUnless(MadeUpMouse.isFelt, "SwiftUI's hover does not answer a made-up mouse on this macOS")
        try open(.inbox)
        try skipWhereNoRowIsInk()
        MadeUpMouse.leave()
        stage.go(to: 1500)
        EventLoop.wait(0.4)
        XCTAssertEqual(live.count, 0, "nobody needs one")
        defer { MadeUpMouse.leave(); RowUnderTheMouse.clear() }
        let rest = try XCTUnwrap(stage.picture())
        var places: [CGFloat] = []
        for y in [300.0, 420, 540] {
            let point = NSPoint(x: stage.mouse.x, y: y)
            MadeUpMouse.move(in: stage.window, to: point)
            EventLoop.wait(0.5)
            let row = try XCTUnwrap(cell(at: point))
            XCTAssertFalse(row.isInk, "at \(y)")
            let (place, pixels, _) = PixelDifference.between(rest, try XCTUnwrap(stage.picture()))
            XCTAssertGreaterThan(pixels, 100, "at \(y): the tools show")
            let frame = row.convert(row.bounds, to: nil), top = stage.window.frame.height
            XCTAssertGreaterThanOrEqual(place.minY, top - frame.maxY - 1, "at \(y): in that row alone")
            XCTAssertLessThanOrEqual(place.maxY, top - frame.minY + 1, "at \(y)")
            places.append(frame.minY)
        }
        XCTAssertEqual(Set(places).count, 3, "three rows")
        stage.go(to: 2600)
        EventLoop.wait(0.5)
        let row = try XCTUnwrap(cell(at: NSPoint(x: stage.mouse.x, y: 540)))
        XCTAssertFalse(row.isInk, "the one that the list has brought under a mouse at rest")
        XCTAssertEqual(live.count, 1)
    }

    /// A press finds the live row: one on the check circle completes the task.
    func testAPressOnARowInInk() throws {
        try open(.group)
        try skipWhereNoRowIsInk()
        stage.go(to: 2000)
        // One that does not repeat: that would only move to its next day.
        func repeats(_ cell: TaskTableCell) -> Bool {
            if case .row(let id)? = cell.line { TaskActions.task(withID: id, in: stage.container.mainContext)?.recurrence != nil } else { true }
        }
        let cell = try XCTUnwrap(cells.first { let y = $0.convert($0.bounds, to: nil).midY; return $0.isInk && y > 200 && y < 500 && !repeats($0) })
        guard case .row(let id)? = cell.line else { return XCTFail("a task's row") }
        let circle = cell.convert(NSPoint(x: 22, y: 20), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: circle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!, atStart: false)
        }
        EventLoop.turn(0.3)
        XCTAssertFalse(cell.isInk)
        let task = try XCTUnwrap(TaskActions.task(withID: id, in: stage.container.mainContext))
        XCTAssertTrue(task.isCompleted, "the check circle took the press")
    }

    /// The right button on a row in ink: the row's own menu, which the table is the first to have (it draws the ring round the row). Beside
    /// the row too. No menu is opened here: that would go on until somebody closes it.
    func testTheRightButtonOnARowInInk() throws {
        try open(.inbox)
        stage.go(to: 1500)
        let table = try XCTUnwrap(stage.table), root = try XCTUnwrap(stage.window.contentView?.superview)
        for x in [300.0, 4] {
            let cell = try XCTUnwrap(cells.first { let y = $0.convert($0.bounds, to: nil).midY; return $0.isInk && y > 200 && y < 500 }), row = table.row(for: cell)
            let place = table.convert(NSPoint(x: x, y: table.rect(ofRow: row).minY + 20), to: nil)
            let press = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: stage.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            for state in ["ink", "live"] {
                // As AppKit asks: whoever is under the mouse, then what that is in.
                var asked = root.hitTest(place), menu: NSMenu?
                while let view = asked, view !== table {
                    XCTAssertNil(view.menu(for: press), "\(type(of: view)), \(state) at \(x)")
                    asked = view.superview
                }
                XCTAssertTrue(asked === table)
                menu = table.menu(for: press)
                XCTAssertEqual(menu?.items.map(\.title).filter { !$0.isEmpty }, ["Priority", "Reschedule…", "Add to Calendar", "Delete"], "\(state) at \(x)")
                XCTAssertFalse(cell.isInk, "\(state) at \(x)")
            }
        }
    }

    /// The chosen row is live, for the key that may complete it: down the list with the arrow keys.
    func testTheChosenRowIsLive() throws {
        try open(.inbox)
        MadeUpMouse.leave()
        EventLoop.wait(0.3)
        let table = try XCTUnwrap(stage.table)
        stage.window.makeFirstResponder(table)
        for step in 1...4 {
            let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: stage.window.windowNumber, context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125))
            table.keyDown(with: down)
            EventLoop.wait(0.2)
            XCTAssertGreaterThanOrEqual(table.selectedRow, step - 1)
            let chosen = try XCTUnwrap(table.view(atColumn: 0, row: table.selectedRow, makeIfNecessary: false) as? TaskTableCell)
            XCTAssertFalse(chosen.isInk, "step \(step)")
        }
    }

    /// With Keyboard navigation on, Tab goes to the controls in the rows too: they are all live once the list rests, and ink on the way.
    func testEveryRowIsLiveAtRestForTheKeyboard() throws {
        TaskTableRecord.goesByKeyboard = true
        try open(.inbox)
        MadeUpMouse.leave()
        let film = ScrollFilm(ScrollPlayer.flick(90, glides: 40), on: stage)
        XCTAssertGreaterThan(film.built, 30)
        XCTAssertLessThan(film.bodies, 6)
        for _ in 0..<100 where cells.contains(where: \.isInk) { EventLoop.wait(0.02) }
        XCTAssertEqual(cells.count(where: \.isInk), 0)
    }

    /// VoiceOver asks a row what is in it: it is live from then on.
    func testAQuestionMakesARowLive() throws {
        try open(.inbox)
        stage.go(to: 1500)
        let asked = try XCTUnwrap(cells.first(where: \.isInk))
        XCTAssertGreaterThan(asked.accessibilityChildren()?.count ?? 0, 0)
        XCTAssertFalse(asked.isInk)
        XCTAssertNotNil(asked.host?.superview)
    }

    /// A task that changes is not drawn as it was, in ink neither: another title, longer, and a description.
    func testATaskThatChangesIsShownAsItIs() throws {
        try open(.inbox)
        MadeUpMouse.leave()
        stage.go(to: 1500)
        EventLoop.wait(0.3)
        let cell = try XCTUnwrap(cells.first { let y = $0.convert($0.bounds, to: nil).midY; return $0.isInk && y > 400 && y < 600 })
        guard case .row(let id)? = cell.line, let task = TaskActions.task(withID: id, in: stage.container.mainContext) else { return XCTFail("a task's row") }
        let before = cell.frame.height
        task.title = Array(repeating: "Another title that is a good deal longer than any other", count: 5).joined(separator: ", ")
        task.notes = "And a note"
        EventLoop.wait(0.2)
        let now = try XCTUnwrap(cells.first { $0.line == .row(id) })
        XCTAssertGreaterThan(now.frame.height, before, "the row is as tall as it needs")
        let picture = try XCTUnwrap(MacListPage.all(now).compactMap { $0 as? TaskRowPicture }.first)
        XCTAssertEqual(picture.facts?.title, task.title)
        XCTAssertEqual(picture.facts?.notes, "And a note")
        now.comesAlive(now)
        EventLoop.wait(0.1)
        XCTAssertEqual(TaskTableRecord.corrections, [], "the live row is just as tall")
    }

    /// Another theme: every picture on the page is drawn anew, in the colors that the live rows have.
    func testAnotherThemeIsInTheInkToo() throws {
        guard #available(macOS 27, *) else { throw XCTSkip("ink is not the live row to the pixel on this macOS, and no row is ink there") }
        let theme = ThemeStore.shared.palette
        defer { ThemeStore.shared.select(theme, persist: false) }
        try open(.inbox)
        MadeUpMouse.leave()
        stage.go(to: 1500)
        EventLoop.wait(0.3)
        for palette in [ThemePalette.mocha, .slate] where palette != ThemeStore.shared.palette {
            ThemeStore.shared.select(palette, persist: false)
            EventLoop.wait(0.4)
            XCTAssertEqual(live.count, 0)
            let ink = try XCTUnwrap(stage.picture())
            cells.filter(\.isInk).forEach { $0.comesAlive($0) }
            EventLoop.wait(0.3)
            let (place, pixels, most) = PixelDifference.between(ink, try XCTUnwrap(stage.picture()))
            XCTAssertEqual(pixels, 0, "\(palette.name): they differ in \(place), by up to \(most) of 255")
            stage.go(to: 4000)
            EventLoop.wait(0.3)
        }
    }

    /// In a list sorted by hand a row is let go between two others, and only live ones say where. All are ink as the drag begins, here or in
    /// another window; it lands where it is let go all the same.
    func testARowCarriedOverRowsInInkLandsBetweenThem() throws {
        AppGroup.defaults.set("manual", forKey: Preferences.inboxSort)
        defer { AppGroup.defaults.removeObject(forKey: Preferences.inboxSort) }
        for beginsHere in [true, false] {
            PagePlaces.shared = PagePlaces(defaults: UserDefaults(suiteName: "MacListScrollTests") ?? .standard, forgets: true)
            let container = ModelContainerFactory.preview(), context = container.mainContext, names = (1...30).map { "Task \($0)" }
            Self.kept.append(container)
            let tasks = names.enumerated().map { index, name in
                let task = TaskItem(title: name, dueDate: Calendar.current.startOfDay(for: Date()))
                task.createdAt = Date(timeIntervalSinceReferenceDate: Double(index))
                context.insert(task)
                return task
            }
            try context.save()
            let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "MacListScrollTests")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
            let page = HostedMacPage(NavigationStack { ListScreen(item: .inbox) }.environment(popouts).modelContainer(container))
            defer { page.close() }
            let table = page.table
            func ink() -> Int { HostedMacPage.all(table).count { ($0 as? TaskTableCell)?.isInk == true } }
            func place(_ row: Int, y: CGFloat) -> NSPoint { table.convert(NSPoint(x: 300, y: table.rect(ofRow: row).minY + y), to: nil) }
            XCTAssertGreaterThan(ink(), 7, "nobody needs one yet")
            XCTAssertNotNil(table.dataSource?.tableView?(table, pasteboardWriterForRow: 1))
            if beginsHere, let session = (NSClassFromString("NSDraggingSession") as? NSObject.Type)?.init() as? NSDraggingSession {
                table.dataSource?.tableView?(table, draggingSession: session, willBeginAt: .zero, forRowIndexes: [1])
                EventLoop.wait(0.4)
                XCTAssertEqual(ink(), 0, "all of them are live for the drag")
            }
            XCTAssertTrue(page.carry(over: [place(2, y: 10), place(4, y: 10), place(5, y: 8)], pause: 0.4).taken)
            var expected = names
            expected.insert(expected.remove(at: 1), at: 4)
            XCTAssertEqual(ManualOrder.ordered(tasks).map(\.title), expected, "the drag begins here: \(beginsHere)")
        }
    }

    // MARK: What comes and goes above

    /// Tasks that arrive, go and grow above what is on the screen (another device, a widget): nothing on it moves.
    func testWhatIsInSightStandsStillWhateverHappensAbove() throws {
        try open(.inbox)
        let context = stage.container.mainContext
        stage.go(to: 3000)
        EventLoop.wait(0.3)
        func seen() -> [String: CGFloat] {
            var places: [String: CGFloat] = [:]
            stage.table!.enumerateAvailableRowViews { view, _ in
                guard let cell = view.view(atColumn: 0) as? TaskTableCell, case .row(let id)? = cell.line, let task = TaskActions.task(withID: id, in: context) else { return }
                places[task.title] = view.convert(view.bounds, to: nil).maxY
            }
            return places
        }
        func assertStands(_ why: String, _ change: () throws -> Void) rethrows {
            let before = seen(), length = stage.look().length
            try change()
            EventLoop.wait(0.4)
            let after = seen()
            let both = before.keys.filter { after[$0] != nil && before[$0]! < 860 && before[$0]! > 60 }
            XCTAssertGreaterThan(both.count, 5, why)
            for title in both { XCTAssertEqual(after[title]!, before[title]!, accuracy: 0.5, "\(why): “\(title)”") }
            XCTAssertNotEqual(stage.look().length, length, why)
        }
        try assertStands("three arrive") {
            for index in 0..<3 { context.insert(TaskItem(title: "From the other device \(index)", priority: 1, dueDate: Date.distantPast)) }
            try context.save()
        }
        try assertStands("two go") {
            for task in try context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title.starts(with: "From the other") })).prefix(2) { context.delete(task) }
            try context.save()
        }
        try assertStands("one grows") {
            let task = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title.starts(with: "From the other") })).first)
            task.notes = "With a description now"
            try context.save()
        }
    }

    /// Tasks deleted under the eyes, in ink and live, one of them at the top of what is in sight, and others above it in the same moment: the
    /// rows that stay close up from where the first of them was.
    func testWhatIsDeletedInSightGoesAndTheRestClosesUp() throws {
        try open(.inbox)
        let context = stage.container.mainContext
        MadeUpMouse.leave()
        stage.go(to: 3000)
        EventLoop.wait(0.3)
        let table = try XCTUnwrap(stage.table), first = try XCTUnwrap(stage.first)
        func task(_ row: Int) throws -> TaskItem {
            guard case .row(let id)? = (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? TaskTableCell)?.line else { throw XCTSkip("no task's row") }
            return try XCTUnwrap(TaskActions.task(withID: id, in: context))
        }
        let live = try XCTUnwrap(table.view(atColumn: 0, row: first.row + 3, makeIfNecessary: false) as? TaskTableCell)
        live.comesAlive(live)
        let next = try task(first.row + 1).id, count = table.numberOfRows
        for row in [2, 5, first.row, first.row + 3, first.row + 4] { context.delete(try task(row)) }
        try context.save()
        EventLoop.wait(0.6)
        XCTAssertEqual(table.numberOfRows, count - 5)
        let row = try XCTUnwrap(cells.first { $0.line == .row(next) })
        XCTAssertEqual(stage.window.frame.height - row.convert(row.bounds, to: nil).maxY, first.y, accuracy: 0.5, "the next one stands where the first was")
        XCTAssertEqual(TaskTableRecord.corrections, [])
    }

    /// The window made narrower and wider again: the first row in sight keeps its place, and the end is right at once each time.
    func testAnotherWidthMovesNothingEither() throws {
        try open(.inbox)
        stage.go(to: 4000)
        EventLoop.wait(0.3)
        let first = try XCTUnwrap(stage.first)
        for width in [800.0, 1300, 1100] {
            stage.window.setFrame(NSRect(origin: stage.window.frame.origin, size: NSSize(width: width, height: 860)), display: true)
            EventLoop.wait(0.3)
            let now = try XCTUnwrap(stage.first)
            XCTAssertEqual(now.row, first.row, "\(width)")
            XCTAssertEqual(now.y, first.y, accuracy: 0.5, "\(width)")
        }
        // Drawn by hand: another width in every frame, and the rows in sight are as tall as they need at each.
        for step in 1...40 {
            stage.window.setFrame(NSRect(origin: stage.window.frame.origin, size: NSSize(width: 1100 - 8 * CGFloat(step), height: 860)), display: true)
            EventLoop.wait(0.004)
            let now = try XCTUnwrap(stage.first)
            XCTAssertEqual(now.row, first.row, "step \(step)")
            XCTAssertEqual(now.y, first.y, accuracy: 0.5, "step \(step)")
        }
        EventLoop.wait(0.5)
        XCTAssertEqual(try XCTUnwrap(stage.first).y, first.y, accuracy: 0.5, "and so it stands")
        // One width on the heels of another, the rows live: what one says of the width before is not heard.
        TaskTableRecord.isAlwaysLive = true
        defer { TaskTableRecord.isAlwaysLive = false }
        stage.go(to: 6000)
        EventLoop.wait(0.5)
        for width in [800.0, 1300, 780, 1240, 820, 1100] {
            stage.window.setFrame(NSRect(origin: stage.window.frame.origin, size: NSSize(width: width, height: 860)), display: true)
        }
        EventLoop.wait(0.5)
        stage.go(to: 4000)
        EventLoop.wait(0.3)
        let length = stage.look().length
        XCTAssertEqual(stage.seeAll(), length, accuracy: 0.5)
        XCTAssertEqual(TaskTableRecord.corrections, [])
    }

    // MARK: From one page to the next

    /// The arrow keys were the list's, and are the next page's list's too.
    func testTheKeysStayWithTheListFromPageToPage() throws {
        try open(.inbox)
        stage.window.makeKey()
        for item in [SidebarItem.today, .inbox, .today] {
            let before = try XCTUnwrap(stage.table)
            stage.window.makeFirstResponder(before)
            ProbeDriver.shared.send(.open(item))
            EventLoop.wait(0.5)
            XCTAssertFalse(stage.table === before)
            XCTAssertTrue(stage.window.firstResponder === stage.table, "\(item): the keys are \(String(describing: stage.window.firstResponder.map { type(of: $0) }))'s")
        }
    }

    /// Every picture of the page that goes to the screen as it opens has its rows and its place already: a list that was left in its middle,
    /// and one that is opened for the first time.
    func testAPageIsNotSeenToMoveAsItOpens() throws {
        try open(.inbox)
        MadeUpMouse.leave()
        stage.go(to: 3000)
        EventLoop.wait(0.5)
        let left = try XCTUnwrap(stage.first)
        /// The places that were drawn, one after the other, each once.
        func seen(opening item: SidebarItem) -> [String] {
            var places: [String] = []
            let old = stage.scroll
            // After Core Animation has sent what there is (order 2,000,000).
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { [unowned self] _, _ in
                MainActor.assumeIsolated {
                    guard let table = stage.table, table.enclosingScrollView !== old else { return }
                    let place = stage.first.map { "\($0.row) at \(Int($0.y.rounded()))" } ?? "no rows"
                    if places.last != place { places.append(place) }
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
            ProbeDriver.shared.send(.open(item))
            EventLoop.wait(1)
            return places
        }
        let today = seen(opening: .today), inbox = seen(opening: .inbox)
        XCTAssertEqual(today.filter { $0 != "no rows" }.count, 1, "Today, for the first time: \(today)")
        XCTAssertEqual(inbox.filter { $0 != "no rows" }, ["\(left.row) at \(Int(left.y.rounded()))"], "the Inbox, where it was left: \(inbox)")
    }

    /// Windows go with a list in them, which has the keys or not, at rest and in the middle of a scroll: closed, emptied first, or simply let
    /// go of. (On its way out nothing may take hold of a window, not even weakly: HITList ended there, and left no report of it.)
    func testWindowsCloseWithAListInThem() throws {
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        try MacScrollStage.fill(container.mainContext, with: 60, inOneGroup: false)
        var gone = 0
        final class Watch { let tell: () -> Void; init(_ tell: @escaping () -> Void) { self.tell = tell }; deinit { tell() } }
        var key = 0
        let ends = ["closed", "emptied", "let go of"], turns = TestDepth.of(1, whole: 4) * 24
        for turn in 0..<turns {
            try autoreleasepool {
                let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "MacListScrollTests")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
                let window = NSWindow(contentRect: NSRect(x: -6000, y: 200, width: 700, height: 500), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                objc_setAssociatedObject(window, &key, Watch { gone += 1 }, .OBJC_ASSOCIATION_RETAIN)
                let host = NSHostingView(rootView: ListScreen(item: turn % 2 == 0 ? .inbox : .today).environment(popouts).modelContainer(container))
                window.contentView = host
                window.orderFrontRegardless()
                EventLoop.wait(0.15)
                let table = try XCTUnwrap(MacListPage.all(host).compactMap { $0 as? NSTableView }.first)
                if turn % 4 < 2 { XCTAssertTrue(window.makeFirstResponder(table)) }
                if turn % 8 < 4 {
                    // Two fingers that are still on the trackpad.
                    let reports = Array(Rev219Trackpad.gesture(Array(repeating: (0, -30), count: 6)).dropLast())
                    Rev219Trackpad.play(reports, at: NSPoint(x: 300, y: 200), in: window, atOnce: true, rest: 0.02)
                }
                switch ends[turn / 8 % 3] {
                case "closed": window.close()
                case "emptied":
                    window.contentView = nil
                    window.close()
                default: window.orderOut(nil)
                }
            }
            EventLoop.wait(0.05)
        }
        EventLoop.wait(0.5)
        // (AppKit keeps one whose scroll nobody has ended.)
        XCTAssertGreaterThanOrEqual(gone, turns / 2, "the windows are gone, not kept somewhere")
    }

    /// The fingers are still down, or their glide goes on, as another list comes: it opens at its place and stays there.
    func testAScrollBegunOnOnePageNeverMovesTheNext() throws {
        try open(.inbox)
        let home = try XCTUnwrap(stage.container.mainContext.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.name == "Work" })).first)
        let before = stage.scroll
        func report(_ way: Int32, phase: Int64 = 0, momentum: Int64 = 0) {
            NSApp.sendEvent(Rev219ScrollTests.wheel(stage.window, at: stage.mouse, dx: 0, dy: -way, phase: phase, momentum: momentum))
        }
        for (phase, momentum) in [(Int64(2), Int64(0)), (0, 2)] {
            for item in [SidebarItem.today, .project(home.id), .inbox] {
                ProbeDriver.shared.send(.open(item))
                EventLoop.wait(0.4)
                XCTAssertFalse(stage.scroll === before, "a list of its own")
                let place = stage.look().offset
                for _ in 0..<12 { report(40, phase: phase, momentum: momentum); EventLoop.wait(0.008) }
                EventLoop.wait(0.2)
                XCTAssertEqual(stage.look().offset, place, accuracy: 0.5, "\(item): \(momentum == 0 ? "fingers" : "a glide")")
            }
        }
        report(40)
        EventLoop.wait(0.3)
        XCTAssertGreaterThan(stage.look().offset, 5, "a wheel's click is its own")
    }
}
#endif
