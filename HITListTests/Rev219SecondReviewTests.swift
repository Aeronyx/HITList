import XCTest
import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif
@testable import HITList

/// Second reading of brief 219 (round 41), of the mends alone: orders of events that try to break the new task's toast. Half of
/// its tests broke the question Open put to a card with the next task typed in it; the toast yields to the next task now, there is
/// no question, and those tests became `testTheNextTaskTakesItDown` and the three `testTheToastGoesAsTheNextTaskIsTyped…`.
@MainActor
final class Rev219SecondReviewTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var suite = ""
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        suite = "rev219b-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
    }

    private var context: ModelContext { container.mainContext }

    private func controller() -> PopoutController {
        PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
    }

    private func task(_ title: String) -> TaskItem {
        let task = TaskItem(title: title)
        context.insert(task)
        try? context.save()
        return task
    }

    // MARK: What held

    func testTwoAddedWithinASecondAndTheSecondOpens() async throws {
        let popouts = controller()
        let a = task("A"), b = task("B")
        popouts.showAdded(.task(a.id), to: "Inbox", after: .milliseconds(120))
        popouts.showAdded(.task(b.id), to: "Home", after: .milliseconds(120))
        try? await Task.sleep(for: .milliseconds(400))
        let shown = try XCTUnwrap(popouts.addedToast)
        XCTAssertEqual(shown.message, "Added to Home")
        popouts.open(shown.added, in: context)
        XCTAssertEqual(popouts.task?.id, b.id)
        XCTAssertNil(popouts.addedToast)
    }

    /// Completed by another device before Open: its editor, still.
    func testACompletedTaskStillOpens() throws {
        let popouts = controller()
        let milk = task("Buy milk")
        TaskActions.toggleCompletion(milk, in: context)
        popouts.open(.task(milk.id), in: context)
        XCTAssertEqual(popouts.task?.id, milk.id)
    }

    /// A completion and a new task in the same moment, either way round: one toast, never none.
    func testACompletionAndANewTaskAtOnceLeaveOneToast() async throws {
        let popouts = controller()
        let a = task("A"), b = task("B")
        popouts.showAdded(.task(a.id), to: "Inbox")
        popouts.showToast(CompletedTask(id: b.id, title: "B", revert: .uncomplete))
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(popouts.toast.isVisible)
        XCTAssertNil(popouts.addedToast)
        popouts.showToast(CompletedTask(id: b.id, title: "B", revert: .uncomplete))
        popouts.showAdded(.task(a.id), to: "Inbox")
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(popouts.toast.isVisible)
        XCTAssertNotNil(popouts.addedToast)
    }
}

#if os(macOS)
/// The whole Mac app's window (`ContentView`, as `MacPicturesTests` hosts it), clicked and scrolled through the app's own
/// events.
@MainActor
final class Rev219WholeAppTests: XCTestCase {
    private var container: ModelContainer!
    private var window: NSWindow!
    private var popouts: PopoutController!
    private static var kept: [ModelContainer] = []
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for model in try context.fetch(FetchDescriptor<Project>()) { context.delete(model) }
        try context.save()
        // Today opens at its top, not where another test has left it: at the foot there is nowhere for a scroll to go.
        PagePlaces.shared = PagePlaces(defaults: UserDefaults(suiteName: "Rev219") ?? .standard, forgets: true)
    }

    override func tearDown() async throws {
        popouts?.closeAll()
        window?.contentViewController = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        popouts = nil
        Self.kept.append(container)
        container = nil
    }

    private func spin(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    /// Today's list of `count` tasks in the whole app; a new task's toast stays longer than any test.
    private func open(tasks count: Int, size: NSSize = NSSize(width: 1000, height: 640)) throws {
        let today = Calendar.current.startOfDay(for: Date())
        for index in 0..<count {
            let task = TaskItem(title: "Task \(index)")
            task.dueDate = today
            context.insert(task)
        }
        try context.save()
        let host = NSHostingController(rootView: ContentView().preferredColorScheme(.dark).tint(Theme.accent).modelContainer(container))
        host.sceneBridgingOptions = [.toolbars, .title]
        host.sizingOptions = []
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setFrame(NSRect(origin: NSPoint(x: -6000, y: 200), size: size), display: true)
        window.makeKeyAndOrderFront(nil)
        spin(1.2)
        // This window's controller: the one whose panel comes up in it (others may be alive from earlier windows).
        for candidate in PopoutController.live where popouts == nil {
            guard candidate.state.showsAddButton else { continue }
            candidate.openQuickAdd(.inbox)
            spin(0.4)
            if views(NSTextView.self, in: content).contains(where: { !$0.isFieldEditor }) { popouts = candidate }
            candidate.closeAll()
            spin(0.3)
        }
        XCTAssertNotNil(popouts, "the window's popouts")
        popouts?.soloLifetime = .seconds(120)
    }

    private var content: NSView { window.contentView! }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    private func picture(_ name: String) {
        guard let frame = content.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The title being typed in (the sidebar's search is a text field, not this); a list may be a moment drawing its row.
    private func title() throws -> NSTextView {
        for _ in 0..<20 {
            if let found = views(NSTextView.self, in: content).first(where: { !$0.isFieldEditor }) { return found }
            spin(0.1)
        }
        return try XCTUnwrap(nil, "the card's title")
    }

    private func type(_ words: String, return submits: Bool = false) throws {
        let field = try title()
        field.insertText(words, replacementRange: field.selectedRange())
        spin(0.2)
        guard submits else { return }
        window.makeFirstResponder(field)
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, characters: "\r",
                                          charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        spin(0.5)
    }

    private func toastCentre() throws -> NSPoint {
        let reader = try XCTUnwrap(views(TrackpadSwipeView.self, in: content).last, "a toast is up")
        return reader.convert(NSPoint(x: reader.bounds.midX, y: reader.bounds.midY), to: nil)
    }

    private func click(_ point: NSPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                pressure: type == .leftMouseUp ? 0 : 1)!)
            spin(0.03)
        }
        spin(0.3)
    }

    /// The list's scroll view: the widest one in the window.
    private func list() throws -> NSScrollView {
        try XCTUnwrap(views(NSScrollView.self, in: content).filter { $0.documentView != nil }
            .max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height })
    }

    /// The inline card at the foot of Today's list, "Buy milk" added from it, the next one begun.
    private func addAndBeginTheNext() throws -> UUID {
        popouts.openQuickAdd(.today, placement: .inline("list"))
        spin(0.5)
        try type("Buy milk", return: true)
        XCTAssertEqual(popouts.addedToast?.message, "Added to Inbox")
        try type("Call the plumber")
        XCTAssertNil(popouts.addedToast, "gone as the next one is typed")
        return try XCTUnwrap(popouts.state.quickAdd?.id)
    }

    /// Gone to another list with the next task begun: nothing comes up by itself.
    func testGoingElsewhereWithTheNextTaskBegunOpensNothing() throws {
        try open(tasks: 3)
        _ = try addAndBeginTheNext()
        // The sidebar's own Settings, at its foot (a click on a list's row is a tap gesture, which a hosted window does not hear).
        click(NSPoint(x: 70, y: 22))
        spin(0.4)
        XCTAssertNil(popouts.task)
    }

    /// To the foot of the list (sideways it stays where it is: the list runs under the sidebar).
    private func scroll(_ list: NSScrollView, toTheFoot: Bool) {
        let clip = list.contentView
        // The list measures its rows as they come: again until its length stands.
        for _ in 0..<6 {
            let length = list.documentView?.frame.height ?? 0
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: toTheFoot ? length - clip.bounds.height : -list.contentInsets.top))
            list.reflectScrolledClipView(clip)
            spin(0.3)
            if list.documentView?.frame.height == length { break }
        }
    }

    /// From the row's foot to the card's: the row has the list's room under it.
    private let cardFoot: CGFloat = 13.5 + ListMetrics.addRowRoom

    /// The inline card's row in the window.
    private func cardRow() throws -> NSRect {
        let table = try XCTUnwrap(views(NSTableView.self, in: content).first)
        let field = try title()
        let row = table.row(for: field)
        XCTAssertGreaterThanOrEqual(row, 0)
        return table.convert(table.rect(ofRow: row), to: nil)
    }

    /// At the foot of a list longer than the window, where "+ Add task" is.
    private func addAtTheFootOfALongList() throws -> NSScrollView {
        try open(tasks: 60)
        let scrolling = try list()
        scroll(scrolling, toTheFoot: true)
        // The list is where the card is whole and stays there (`InlineAddRoomTests`): it needs no scrolling.
        popouts.openQuickAdd(.today, placement: .inline("list"))
        spin(0.5)
        try type("Buy milk", return: true)
        XCTAssertEqual(popouts.addedToast?.message, "Added to Inbox")
        return scrolling
    }

    /// The next task is typed in the inline card and its Add pill clicked, within the toast's five seconds.
    func testTheToastDoesNotLieOverTheInlineCardsAdd() throws {
        _ = try addAtTheFootOfALongList()
        try type("Call the plumber")
        picture("219b the toast over the inline card")
        let row = try cardRow()
        // The Add pill's middle: 16 pt and half its 56 in from the card's right edge, 12 and half its 34 up from its foot.
        click(NSPoint(x: row.maxX - 28.5 - 44, y: row.minY + cardFoot + 29))
        spin(0.4)
        picture("219b after a click on Add")
        let titles = try context.fetch(FetchDescriptor<TaskItem>()).map(\.title)
        XCTAssertTrue(titles.contains("Call the plumber"), "the click on Add went to the last task's toast")
    }

    /// Before the next task is begun the empty card stands in the toast's corner too: the toast is above it, whole, inside the
    /// window, and a click on the card's × closes the card.
    func testTheToastStandsAboveTheEmptyInlineCard() throws {
        _ = try addAtTheFootOfALongList()
        spin(0.4)
        picture("219c the toast above the inline card")
        let row = try cardRow(), reader = try XCTUnwrap(views(TrackpadSwipeView.self, in: content).last)
        let pill = reader.convert(reader.bounds, to: nil)
        XCTAssertGreaterThanOrEqual(pill.minY, row.maxY - cardFoot, "clear of the card: \(pill) over \(row)")
        XCTAssertLessThan(pill.maxY, content.bounds.height - 40, "inside the window")
        // The ×: left of the Add pill.
        click(NSPoint(x: row.maxX - 28.5 - 94, y: row.minY + cardFoot + 29))
        spin(0.5)
        XCTAssertNil(popouts.task, "the click on × went to the toast")
        XCTAssertFalse(popouts.state.isInlineOpen("list"), "the empty card closes")
    }

    // MARK: ⌘Z with each toast

    private func commandZ() -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: "z",
                                     charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
        let taken = window.performKeyEquivalent(with: event)
        spin(0.4)
        return taken
    }

    /// A completion's and a move's toast answer ⌘Z; the new task's does not, and what it replaced can no longer be undone.
    func testCommandZWithEachToast() throws {
        try open(tasks: 3)
        let tasks = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.title)]))
        popouts.complete(tasks[0], in: context)
        spin(0.4)
        XCTAssertTrue(commandZ())
        XCTAssertFalse(tasks[0].isCompleted, "undone")

        let before = tasks[1].dueDate
        popouts.move(tasks[1], to: Date().addingTimeInterval(3 * 86_400), in: context)
        spin(0.4)
        XCTAssertTrue(commandZ())
        XCTAssertEqual(tasks[1].dueDate, before, "undone")

        popouts.complete(tasks[2], in: context)
        spin(0.3)
        popouts.showAdded(.task(tasks[0].id), to: "Inbox")
        spin(0.4)
        XCTAssertFalse(popouts.toast.isVisible)
        _ = commandZ()
        XCTAssertTrue(tasks[2].isCompleted, "its toast has gone: ⌘Z does not reach it")
        XCTAssertNotNil(popouts.addedToast, "and the new task's toast has no undo")
        XCTAssertNil(popouts.task)
    }

    // MARK: Upcoming's board

    @Observable final class BoardWindow { var window = UpcomingWindow() }

    private struct Board: View {
        let shown: BoardWindow
        let items: [UpcomingView.Entry]
        var body: some View {
            @Bindable var shown = shown
            UpcomingBoard(board: UpcomingBoardModel(items: items, window: shown.window, now: Date(), showOverdue: false),
                          window: $shown.window, now: Date())
        }
    }

    /// The start of the day `offset` days from now.
    private func day(_ offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date()))!
    }

    private func openBoard(tasks count: Int, on offset: Int = 0, size: NSSize) throws -> BoardWindow {
        let today = day(offset)
        var items: [UpcomingView.Entry] = []
        for index in 0..<count {
            let task = TaskItem(title: "Task \(index)")
            task.dueDate = today
            context.insert(task)
            items.append(UpcomingView.Entry(.own(task)))
        }
        try context.save()
        popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.soloLifetime = .seconds(120)
        let shown = BoardWindow()
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: 200), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Board(shown: shown, items: items).popoutHost(popouts, style: .panel).environment(popouts)
            .modelContainer(container).preferredColorScheme(.dark))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        spin(0.6)
        return shown
    }

    private func addOnTheBoard(_ offset: Int = 0) throws {
        let today = day(offset)
        popouts.openQuickAdd(.day(today), placement: .inline(BoardInlineAdd.key(for: today)))
        spin(0.7)
        try type("Buy milk", return: true)
        XCTAssertEqual(popouts.addedToast?.message, "Added to Inbox")
        spin(0.5)
    }

    /// A long day in the board's third column, as wide as the board is in the app's own window: its card stands at the foot,
    /// and so does the toast.
    func testTheToastDoesNotLieOverTheBoardCardsAdd() throws {
        _ = try openBoard(tasks: 14, on: 2, size: NSSize(width: 880, height: 640))
        try addOnTheBoard(2)
        picture("219c the toast above the board's card")
        let card = try XCTUnwrap(popouts.inlineCard), reader = try XCTUnwrap(views(TrackpadSwipeView.self, in: content).last)
        let pill = content.convert(reader.convert(reader.bounds, to: content), to: nil)
        let top = content.bounds.height - card.minY
        XCTAssertGreaterThanOrEqual(pill.minY, top, "above the card, whose top is at \(top): \(pill)")
        try type("Call the plumber")
        spin(0.2)
        // The Add pill's middle: 12 pt and half its 56 in from the card's right edge (854); under the title 8 pt, the chips' 32, 8 more
        // and half its 34.
        let field = try title()
        let words = field.convert(field.bounds, to: nil)
        click(NSPoint(x: 854 - 12 - 28, y: words.minY - 8 - 32 - 8 - 17))
        spin(0.3)
        picture("219b after a click on the board card's Add")
        XCTAssertTrue(try context.fetch(FetchDescriptor<TaskItem>()).contains { $0.title == "Call the plumber" },
                      "the click on Add went to the last task's toast")
    }

    // MARK: Two fingers and the wheel

    private func wheel(_ point: NSPoint, dx: Int32 = 0, dy: Int32, phase: Int64 = 0, momentum: Int64 = 0) {
        NSApp.sendEvent(Rev219ScrollTests.wheel(window, at: point, dx: dx, dy: dy, phase: phase, momentum: momentum))
    }

    /// The panel is up over the dimmed window: the list behind it is out of reach, for a wheel over the dim and for one over
    /// the toast alike.
    func testAWheelOverTheToastLeavesTheListBehindThePanelAlone() throws {
        try open(tasks: 60)
        popouts.openQuickAdd(.today)
        spin(0.5)
        try type("Buy milk", return: true)
        XCTAssertNotNil(popouts.addedToast)
        let scrolling = try list()
        let start = scrolling.contentView.bounds.origin.y
        for _ in 0..<5 { wheel(NSPoint(x: 300, y: 60), dy: -20); spin(0.03) }
        spin(0.2)
        let dim = scrolling.contentView.bounds.origin.y - start
        for _ in 0..<5 { wheel(try toastCentre(), dy: -20); spin(0.03) }
        spin(0.2)
        let toast = scrolling.contentView.bounds.origin.y - start - dim
        XCTAssertEqual(toast, dim, accuracy: 1, "the list behind the dimmed window moved for a wheel over the toast")
    }

    /// A picker card open over the toast (the panel's Group list, in a small window): the wheel is the card's.
    func testAWheelOverAPickerCardIsTheCards() throws {
        for index in 0..<30 { context.insert(Project(name: "Group \(index)", colorHex: "#4F8EF7", sortOrder: index)) }
        try open(tasks: 60, size: NSSize(width: 760, height: 560))
        popouts.openQuickAdd(.today)
        spin(0.5)
        try type("Buy milk", return: true)
        XCTAssertNotNil(popouts.addedToast)
        let field = try title()
        let words = field.convert(field.bounds, to: nil)
        // The Group chip: on the chips' row under the title.
        let layer = { self.content.superview?.subviews.compactMap { $0 as? PickerLayerHost }.first }
        for x in stride(from: words.minX + 300, to: words.maxX, by: 20) where layer()?.model.card == nil {
            click(NSPoint(x: x, y: words.minY - 28))
        }
        let shown = try XCTUnwrap(layer())
        XCTAssertEqual(shown.model.kind, .group)
        XCTAssertNil(popouts.addedToast, "a chip's card is the next task begun")
        // A completion's toast, which nothing in the card sends away.
        popouts.showToast(CompletedTask(id: UUID(), title: "Task 1, with a long name, to reach under the card", revert: .uncomplete))
        spin(0.6)
        picture("219b small window, picker over the toast")
        let card = shown.convert(shown.model.cardFrame, to: nil)
        let toast = try XCTUnwrap(views(TrackpadSwipeView.self, in: content).last)
        let both = card.intersection(toast.convert(toast.bounds, to: nil))
        XCTAssertFalse(both.isNull, "the card lies over the toast")
        let groups = try XCTUnwrap(views(NSScrollView.self, in: shown).first { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 1 })
        let behind = try list()
        func moved(at point: NSPoint) -> (card: CGFloat, behind: CGFloat) {
            let a = groups.contentView.bounds.origin.y, b = behind.contentView.bounds.origin.y
            for _ in 0..<3 { wheel(point, dy: -20); spin(0.03) }
            spin(0.2)
            return (groups.contentView.bounds.origin.y - a, behind.contentView.bounds.origin.y - b)
        }
        let beside = moved(at: NSPoint(x: card.minX + 60, y: card.midY))
        XCTAssertGreaterThan(beside.card, 30, "the harness scrolls the card's list")
        let over = moved(at: NSPoint(x: both.midX, y: max(both.midY, card.minY + 20)))
        XCTAssertGreaterThan(over.card, 30, "over the toast hidden beneath it, the wheel moved the card's list \(over.card) and the list behind the dimmed window \(over.behind)")
    }

    // MARK: A swipe

    /// Two fingers as the app gets them, through its queue: a scroll view follows a gesture by taking its events from there
    /// itself, so they are all in it. All of one moment: with the time it took the test to make them between them, a few milliseconds on a busy
    /// Mac, AppKit saw a flick in them now and then, and the list glided on for 2,000 points.
    private func fingers(at point: NSPoint, first: (dx: Int32, dy: Int32), then steps: [(dx: Int32, dy: Int32)]) {
        let now = ProcessInfo.processInfo.systemUptime
        func post(_ dx: Int32, _ dy: Int32, _ phase: Int64) {
            NSApp.postEvent(Rev219ScrollTests.wheel(window, at: point, dx: dx, dy: dy, phase: phase, time: now), atStart: false)
        }
        post(first.dx, first.dy, 1)
        for step in steps { post(step.dx, step.dy, 2) }
        post(0, 0, 4)
        EventLoop.turn(0.4)
    }

    private func showToast() throws {
        let milk = TaskItem(title: "Buy milk")
        context.insert(milk)
        try context.save()
        popouts.showAdded(.task(milk.id), to: "Inbox")
        spin(0.5)
    }

    /// Two fingers up the list with the pointer over the toast: the list's, also when the first report slipped a point or three
    /// sideways, as fingers do before they have a direction. The list does what it does with no toast there: it goes as far as the
    /// fingers, and macOS itself holds it still for a gesture whose first report was sideways. And the toast stays.
    ///
    /// Measured against the fingers' own way. A list with no toast over it is the yardstick on macOS 27 alone: on GitHub's macOS 26
    /// it went 2,467, 610 and -6 points for the first three of these, where the toast's went 161, 161 and 0 as here (2026-12-27).
    func testAScrollWhoseFirstReportSlipsSidewaysIsStillTheLists() throws {
        try open(tasks: 60)
        let scrolling = try list()
        let up = Array(repeating: (dx: Int32(0), dy: Int32(-20)), count: 8)
        let firsts: [(dx: Int32, dy: Int32)] = [(0, -1), (1, -1), (1, 0), (3, -1)]
        func moved(at point: NSPoint, _ first: (dx: Int32, dy: Int32)) -> CGFloat {
            let start = scrolling.contentView.bounds.origin.y
            fingers(at: point, first: first, then: up)
            return scrolling.contentView.bounds.origin.y - start
        }
        let travel: [CGFloat] = [161, 161, 0, 0]
        let top = scrolling.contentView.bounds.origin
        let plain = firsts.map { moved(at: NSPoint(x: 600, y: 200), $0) }
        let again = firsts.map { moved(at: NSPoint(x: 600, y: 200), $0) }
        print("a list with no toast over it: \(plain), then \(again), of \(scrolling.documentView?.frame.height ?? 0) points")
        XCTAssertGreaterThan(plain[0], 100, "the harness scrolls the list")
        if #available(macOS 27, *) { XCTAssertEqual(plain, travel, "with no toast there") }
        // Back up, with room to go down again wherever that left it.
        scrolling.contentView.scroll(to: top)
        scrolling.reflectScrolledClipView(scrolling.contentView)
        EventLoop.turn(0.4)
        for (first, way) in zip(firsts, travel) {
            try showToast()
            XCTAssertEqual(moved(at: try toastCentre(), first), way, accuracy: 1, "first report \(first): as with no toast there")
            XCTAssertNotNil(popouts.addedToast, "first report \(first): and the toast stays")
        }
    }
}

/// The trackpad's and the mouse's swipe, by themselves (second reading).
@MainActor
final class Rev219SwipeEndsTests: XCTestCase {
    private static var kept: [ModelContainer] = []

    private func spin(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    private func event(_ window: NSWindow, _ point: NSPoint, _ phase: NSEvent.Phase, _ dx: CGFloat, _ dy: CGFloat, _ time: TimeInterval) -> NSEvent {
        let event = Rev219ReviewTests.Scroll()
        event.inWindow = window
        event.at = point
        event.part = phase
        event.dx = dx
        event.dy = dy
        event.time = time
        return event
    }

    /// A swipe whose end never comes (the app hidden in the middle of it), then another gesture elsewhere: the toast it had
    /// pushed aside goes back to its place.
    func testASwipeWithoutAnEndPutsTheToastBack() {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = TrackpadSwipeView(frame: NSRect(x: 380, y: 16, width: 200, height: 48))
        var place = CGSize.zero
        view.onChange = { place = $0 }
        view.onEnd = { _, _ in place = .zero }
        view.onCancel = { place = .zero }
        window.contentView?.addSubview(view)
        _ = view.takes(event(window, NSPoint(x: 480, y: 40), .began, 4, 0, 1))
        _ = view.takes(event(window, NSPoint(x: 480, y: 40), .changed, 46, 0, 1.02))
        XCTAssertEqual(place.width, 50)
        _ = view.takes(event(window, NSPoint(x: 100, y: 300), .began, 0, -6, 3))
        XCTAssertEqual(place, .zero, "it stands \(place.width) pt aside, faded, for the rest of its time")
    }

    @Observable final class Model {
        var message: String?
        var dismissed = 0
    }

    private struct Probe: View {
        let model: Model
        var body: some View {
            Color.black.frame(width: 640, height: 420)
                .completionToast(model.message, onUndo: { model.message = nil },
                                 onDismiss: { model.dismissed += 1; withAnimation(HITMotion.exit) { model.message = nil } })
        }
    }

    private func list(_ body: (Model, NSWindow, NSView) throws -> Void) rethrows {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Probe(model: model).environment(popouts))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        window.contentView = host
        window.orderFront(nil)
        defer { window.contentView = nil; window.orderOut(nil); window.close() }
        spin(0.3)
        try body(model, window, host)
    }

    private func mouse(_ window: NSWindow, _ type: NSEvent.EventType, _ x: CGFloat) {
        window.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 40), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                            pressure: type == .leftMouseUp ? 0 : 1)!)
        spin(0.015)
    }

    /// "A swipe ends with its toast": the next completion lands while the last one's toast is in the hand. Letting go sent
    /// away that one's toast; the new one's Undo was never seen.
    func testLettingGoOfAToastDoesNotSendTheNextOneAway() throws {
        list { model, window, _ in
            model.message = "Completed ‘One’"
            spin(0.6)
            mouse(window, .leftMouseDown, 540)
            for step in 1...4 { mouse(window, .leftMouseDragged, 540 - CGFloat(step) * 20) }
            model.message = "2 completed"
            spin(0.1)
            for step in 5...6 { mouse(window, .leftMouseDragged, 540 - CGFloat(step) * 20) }
            mouse(window, .leftMouseUp, 420)
            spin(0.4)
            XCTAssertEqual(model.dismissed, 0, "the new toast went with the old one's swipe")
            XCTAssertEqual(model.message, "2 completed")
        }
    }

    /// How much accent blue ("Undo") is in the bottom 90 points.
    private func blue(_ host: NSView) -> Int {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
        host.cacheDisplay(in: host.bounds, to: rep)
        var found = 0
        for y in (rep.pixelsHigh - Int(90 * CGFloat(rep.pixelsHigh) / host.bounds.height))..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.blueComponent > 0.75, c.blueComponent - c.redComponent > 0.3 { found += 1 }
            }
        }
        return found
    }

    /// Two toasts with the same words, one after the other ("Moved to Tomorrow" twice): the second is in its place.
    func testTheNextToastWithTheSameWordsIsInItsPlace() throws {
        list { model, window, host in
            for wait in TestDepth.of([0.0, 0.12], whole: [0.0, 0.05, 0.12, 0.3]) {
                model.message = "Moved to Tomorrow"
                spin(0.6)
                let usual = blue(host)
                XCTAssertGreaterThan(usual, 30)
                mouse(window, .leftMouseDown, 540)
                for step in 1...6 { mouse(window, .leftMouseDragged, 540 - CGFloat(step) * 20) }
                mouse(window, .leftMouseUp, 420)
                if wait > 0 { spin(wait) }
                for _ in 0..<50 where model.message != nil { spin(0.02) }
                XCTAssertNil(model.message)
                model.message = "Moved to Tomorrow"
                spin(0.6)
                XCTAssertGreaterThan(blue(host), usual / 2, "\(wait) s after")
                model.message = nil
                spin(0.6)
            }
        }
    }

    /// Review Inbox, "Deleted ‘Alpha’ · Undo" up and the pointer over it: two fingers straight up or down, the first report
    /// having slipped a point sideways, must not make the delete final.
    func testAScrollOverReviewInboxsToastDoesNotMakeTheDelete() throws {
        let container = ModelContainerFactory.preview()
        Self.kept.append(container)
        let context = container.mainContext
        for (index, name) in ["Alpha", "Beta"].enumerated() {
            let task = TaskItem(title: name)
            task.createdAt = Date().addingTimeInterval(Double(index) - 1000)
            context.insert(task)
        }
        try context.save()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 560, height: 660), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: InboxProcessView(selectedTask: .constant(nil)).modelContainer(container).preferredColorScheme(.dark))
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 660)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; spin(0.05); window.orderOut(nil); window.close() }
        spin(0.5)
        let backspace = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: "\u{8}",
                                         charactersIgnoringModifiers: "\u{8}", isARepeat: false, keyCode: 51)!
        let deleted = Date()
        XCTAssertTrue(window.performKeyEquivalent(with: backspace))
        spin(0.6)
        func reader(in view: NSView) -> TrackpadSwipeView? {
            if let found = view as? TrackpadSwipeView { return found }
            for child in view.subviews { if let found = reader(in: child) { return found } }
            return nil
        }
        let toast = try XCTUnwrap(reader(in: host))
        let over = toast.convert(NSPoint(x: toast.bounds.midX, y: toast.bounds.midY), to: nil)
        for (dx, dy, phase) in [(1, 0, 1), (0, -12, 2), (0, -16, 2), (0, -16, 2), (0, -14, 2), (0, 0, 4)] as [(Int32, Int32, Int64)] {
            NSApp.sendEvent(Rev219ScrollTests.wheel(window, at: over, dx: dx, dy: dy, phase: phase))
            spin(0.012)
        }
        spin(0.5)
        let left = try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted()
        // The delete is made when the toast's five seconds are up, which a very busy Mac can reach here.
        try XCTSkipIf(Date().timeIntervalSince(deleted) > 4.9, "the toast's own time was up")
        XCTAssertEqual(left, ["Alpha", "Beta"], "a scroll deleted Alpha for good, and took its Undo away")
    }
}
#endif
