#if os(macOS)
import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// The Mac's "Add task" row, its card, and how the list moves (round 44, brief 228), in the whole app and seen from moment to moment
/// (`MacListStage`). George: "the task box pops up hidden beneath the bottom until you scroll", "a bit too jumpy when adding/completing
/// tasks".
@MainActor
final class InlineAddRoomTests: XCTestCase {
    private var stage: MacListStage!

    override func tearDown() async throws {
        stage?.close()
        stage = nil
    }

    private func open(tasks count: Int, reducesMotion: Bool = false, prepare: (ModelContext) throws -> Void = { _ in }) throws {
        stage = try MacListStage(tasks: count, reducesMotion: reducesMotion, prepare: prepare)
    }

    private func picture(_ name: String) {
        guard let png = stage.picture() else { return }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The card in its row, which has 13 pt above it and under it, and the room.
    private func card() throws -> (top: CGFloat, bottom: CGFloat) {
        let row = try XCTUnwrap(stage.seen(stage.addRow), "the Add task row is on screen")
        return (row.top + 13, row.bottom - 13 - ListMetrics.addRowRoom)
    }

    private var windowHeight: CGFloat { stage.content.bounds.height }

    private func openCard() {
        // As the row's click does it (`InlineAddRow.open`); a list's row in a window that is not key takes no click.
        withAnimation(HITMotion.enter) { stage.popouts.openQuickAdd(.today, placement: .inline("list")) }
    }

    private func assertStands(_ name: String, in film: [ListMoment], within points: CGFloat = 1, _ why: String, line: UInt = #line) {
        let tops = film.tops(name)
        XCTAssertGreaterThan(tops.count, 2, "\(name) was seen", line: line)
        XCTAssertLessThanOrEqual((tops.max() ?? 0) - (tops.min() ?? 0), points, "\(why): \(name) went \(tops.min() ?? 0)…\(tops.max() ?? 0)", line: line)
    }

    // MARK: Room

    func testEveryListWithAnAddRowHasRoomUnderIt() throws {
        stage = try MacListStage(tasks: 40) { context in
            let home = Project(name: "Home")
            context.insert(home)
            for index in 0..<40 { context.insert(TaskItem(title: "At home \(index)", project: home)) }
            for index in 0..<40 {
                let done = TaskItem(title: "Done \(index)")
                (done.isCompleted, done.completedAt) = (true, Date())
                context.insert(done)
            }
        }
        let home = try XCTUnwrap(stage.context.fetch(FetchDescriptor<Project>()).first)
        // "Add task" is 34 pt; Completed ends with a task.
        for (item, last) in [(SidebarItem.today, 34 + ListMetrics.addRowRoom), (.project(home.id), 34 + ListMetrics.addRowRoom),
                             (.inbox, 34 + ListMetrics.addRowRoom), (.completed, 58.5)] {
            let window = NSWindow(contentRect: NSRect(x: -6000, y: 200, width: 700, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: NavigationStack { ListScreen(item: item) }.environment(PopoutController()).modelContainer(stage.container))
            window.contentView = host
            window.orderFront(nil)
            stage.wait(0.6)
            let table = try XCTUnwrap(stage.views(NSTableView.self, in: host).first, "\(item)"), list = try XCTUnwrap(table.enclosingScrollView)
            for _ in 0..<5 {
                list.contentView.scroll(to: NSPoint(x: 0, y: table.frame.height - list.contentView.bounds.height))
                list.reflectScrolledClipView(list.contentView)
                stage.wait(0.2)
            }
            XCTAssertEqual(table.rect(ofRow: table.numberOfRows - 1).height, last, accuracy: 1.5, "\(item)")
            XCTAssertEqual(list.contentInsets.bottom, 0, "\(item): room of the list's own takes the clicks from what is under it")
            window.contentView = nil
            window.close()
        }
        stage.scrollToTheFoot()
        picture("228 the foot of a long list")
    }

    /// The window's lowest row takes a click as every other does.
    func testTheLowestRowInTheWindowTakesAClick() throws {
        try open(tasks: 40)
        let lowest = try XCTUnwrap((0..<stage.table.numberOfRows).compactMap { stage.rowView($0) }.last { (stage.seen($0)?.top ?? 1000) + 30 < windowHeight })
        XCTAssertGreaterThan(try XCTUnwrap(stage.seen(lowest)).top + 19, windowHeight - 60)
        try stage.check(lowest)
        stage.wait(0.3)
        XCTAssertEqual(try stage.context.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted })), 1)
    }

    /// The card that opened at the foot, its buttons near the window's edge: + adds, and then × closes.
    func testTheButtonsOfTheCardAtTheFootTakeClicks() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        openCard()
        stage.wait(0.5)
        // From the card's own edge: with scroll bars that always show, as on a Mac with a mouse, the list is narrower.
        let right = try XCTUnwrap(stage.popouts.inlineCard).maxX - 16
        for index in 1...2 {
            try stage.type("New \(index)")
            stage.click(CGPoint(x: right - 28, y: try card().bottom - 12 - 17))
            stage.wait(0.6)
            XCTAssertEqual(try stage.context.fetchCount(FetchDescriptor<TaskItem>()), 40 + index)
        }
        let close = CGPoint(x: right - 56 - 8 - 14, y: try card().bottom - 12 - 17), height = stage.content.bounds.height
        let under = stage.window.contentView?.superview?.hitTest(NSPoint(x: close.x, y: height - close.y))
        let there = sequence(first: under, next: { $0?.superview }).prefix(5).map { $0.map { "\(type(of: $0))".prefix(60) + " \($0.convert($0.bounds, to: nil))" } ?? "nobody" }
        let before = stage.popouts.inlineCard, stood = try card()
        stage.click(close)
        stage.wait(0.6)
        XCTAssertFalse(stage.popouts.state.isInlineOpen("list"), "a click at \(close), the card \(stood), told as \(String(describing: before)) of \(height), typed “\(stage.views(HighlightNSTextView.self).first?.string ?? "nothing")”, toast \(String(describing: stage.popouts.addedToast?.message)); under it \(there); the keys are \(String(describing: stage.window.firstResponder.map { type(of: $0) }))'s")
    }

    // MARK: Opening and closing

    func testOpeningAtTheFootMovesNothing() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        let last = stage.table.numberOfRows, before = stage.offset
        let film = stage.film(["row": stage.addRow, "task": stage.rowView(last - 3), "above": stage.rowView(last - 6)]) { openCard() }
        for name in ["row", "task", "above"] { assertStands(name, in: film, within: 0.5, "opening the card") }
        XCTAssertEqual(film.map(\.offset).filter { abs($0 - before) > 0.5 }, [], "the list was not moved")
        stage.wait(0.3)
        XCTAssertLessThanOrEqual(try card().bottom, windowHeight - HITSpacing.l, "the whole card, clear of the window's edge")
        XCTAssertEqual(try card().bottom - card().top, 87, accuracy: 1, "its title and one line")
        picture("228 the card at the foot of a long list")
        // Closed again, everything is where it was.
        stage.pressEscape()
        stage.wait(0.8)
        XCTAssertFalse(stage.popouts.state.isInlineOpen("list"))
        XCTAssertEqual(stage.offset, before, accuracy: 0.5)
    }

    /// The card fades and is gone: no strip of it is left in the row it leaves, and it does not come back for a moment.
    func testTheClosingCardIsSeenToGoOnce() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        openCard()
        stage.wait(0.5)
        // In the card, right of its words and over its chips: in the row's part that stays, and in the part that goes.
        let stays = CGPoint(x: 700, y: try card().top + 10), goes = CGPoint(x: 700, y: try card().top + 75)
        let ground = try XCTUnwrap(stage.brightness(at: CGPoint(x: 700, y: windowHeight - 6)))
        XCTAssertGreaterThan(try XCTUnwrap(stage.brightness(at: stays)), ground + 0.01, "the card is lighter than the list")
        for point in [stays, goes] {
            if !stage.popouts.state.isInlineOpen("list") { openCard(); stage.wait(0.5) }
            var seen: [Double] = []
            _ = stage.film([:], for: 0.8, each: { [stage] _ in seen.append(stage?.brightness(at: point) ?? 1) }) { stage.pressEscape() }
            let gone = try XCTUnwrap(seen.firstIndex { $0 < ground + 0.004 }, "\(seen)")
            // (The last of the fade may go up by one step of one color, 0.0013, as on macOS 26: nobody sees that. The card itself is 0.03 lighter.)
            XCTAssertLessThan(seen[gone...].max() ?? 1, ground + 0.008, "it came back: \(seen.map { ($0 * 1000).rounded() })")
        }
    }

    /// A little above the foot the card has too little room: the list moves by what is missing, in one go.
    func testOpeningFurtherUpMovesTheListByWhatIsMissing() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        stage.clip.scroll(to: NSPoint(x: stage.clip.bounds.minX, y: stage.offset - 60))
        stage.scroll.reflectScrolledClipView(stage.clip)
        stage.wait(0.3)
        let film = stage.film(["row": stage.addRow]) { openCard() }
        stage.wait(0.3)
        XCTAssertEqual(try card().bottom, windowHeight - HITSpacing.l, accuracy: 1)
        let tops = film.tops("row")
        for (one, next) in zip(tops, tops.dropFirst()) { XCTAssertLessThanOrEqual(next, one + 0.5, "only ever up: \(tops)") }
    }

    /// Discard asking and a title of several lines make the card taller: it stays whole. Closed, it leaves a list that ends at its foot.
    func testTheCardStaysWholeAsItGrows() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        openCard()
        stage.wait(0.5)
        let one = try card()
        try stage.type(String(repeating: "Call the plumber about the kitchen and ask when they can come ", count: 5))
        stage.wait(0.5)
        XCTAssertGreaterThan(try card().bottom - card().top, one.bottom - one.top + 15, "it has grown a line or more")
        XCTAssertLessThanOrEqual(try card().bottom, windowHeight - HITSpacing.l + 1)
        picture("228 a long title at the foot")
        stage.pressEscape()
        stage.wait(0.6)
        XCTAssertTrue(stage.popouts.state.isInlineOpen("list"), "it asks first")
        XCTAssertLessThanOrEqual(try card().bottom, windowHeight - HITSpacing.l + 1)
        picture("228 the card asks at the foot")
        let film = stage.film(["row": stage.addRow], for: 0.9) { stage.pressEscape() }
        XCTAssertFalse(stage.popouts.state.isInlineOpen("list"))
        XCTAssertEqual(stage.offset, stage.lastOffset, accuracy: 0.5, "the list ends where it can stay")
        // It goes there, it does not jump.
        let tops = film.tops("row"), way = (tops.last ?? 0) - (tops.first ?? 0)
        XCTAssertGreaterThan(way, 30)
        if film.isSmooth { XCTAssertFalse(tops.filter { $0 > tops[0] + 4 && $0 < tops[0] + way - 4 }.isEmpty, "\(tops)") }
        picture("228 closed again at the foot")
    }

    /// With Reduce Motion the list is where it goes at once.
    func testWithReduceMotionTheListIsThereAtOnce() throws {
        try open(tasks: 40, reducesMotion: true)
        stage.scrollToTheFoot()
        stage.clip.scroll(to: NSPoint(x: stage.clip.bounds.minX, y: stage.offset - 60))
        stage.scroll.reflectScrolledClipView(stage.clip)
        stage.wait(0.3)
        let tops = stage.film(["row": stage.addRow]) { openCard() }.tops("row")
        let from = try XCTUnwrap(tops.first), to = try XCTUnwrap(tops.last)
        XCTAssertGreaterThan(from - to, 30, "the list makes room: \(tops)")
        XCTAssertEqual(tops.filter { $0 < from - 0.5 && $0 > to + 0.5 }, [], "it was seen on its way")
    }

    // MARK: Adding

    func testAddingAtTheFootTheCardStandsStillAndTheRowsRise() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        openCard()
        stage.wait(0.5)
        for index in 0..<3 {
            try stage.type("New \(index)")
            let last = stage.table.numberOfRows, above = stage.rowView(last - 5), start = try XCTUnwrap(stage.seen(above)).top
            let film = try stage.film(["card": stage.addRow, "above": above], until: { stage.table.numberOfRows > last }) { try stage.pressReturn() }
            assertStands("card", in: film, "added \(index + 1)")
            XCTAssertEqual(stage.table.numberOfRows, last + 1)
            stage.wait(0.4) // a Mac that is busy elsewhere has drawn little of it by now
            let new = try XCTUnwrap(stage.rowView(last - 2)), row = try XCTUnwrap(stage.seen(new))
            XCTAssertEqual(try XCTUnwrap(stage.seen(above)).top, start - (row.bottom - row.top), accuracy: 1, "the rows above have risen by one")
            // It slides: some of the moments are on the way.
            if film.isSmooth { XCTAssertFalse(film.tops("above").filter { $0 < start - 4 && $0 > start - 54 }.isEmpty, "the rows were never seen between their places") }
        }
        picture("228 three added at the foot")
    }

    func testAddingInAShortListOnlyTheCardMoves() throws {
        try open(tasks: 3)
        openCard()
        stage.wait(0.5)
        let before = stage.offset
        for index in 0..<2 {
            try stage.type("New \(index)")
            let start = try card().top, last = stage.table.numberOfRows
            let film = try stage.film(["card": stage.addRow, "first": stage.rowView(1), "task": stage.rowView(last - 3)],
                                      until: { stage.table.numberOfRows > last }) { try stage.pressReturn() }
            assertStands("first", in: film, within: 0.5, "added \(index + 1)")
            assertStands("task", in: film, within: 0.5, "added \(index + 1)")
            XCTAssertEqual(try card().top - start, 58.5, accuracy: 1, "down by one row")
            // macOS 26 gives the row of the card no way of its own at the second add in a short list, with and without Reduce Motion (2027-01-02):
            // it is at its place at once. At the foot of a long one it is the list that slides, there too.
            var slides = index == 0
            if #available(macOS 27, *) { slides = true }
            if slides, film.isSmooth { XCTAssertFalse(film.tops("card").filter { $0 > start - 13 + 4 && $0 < start - 13 + 54 }.isEmpty, "it slides there") }
            XCTAssertEqual(stage.offset, before)
        }
        picture("228 two added in a short list")
    }

    /// While the person scrolls, the list is theirs.
    func testAnAddWhileThePersonScrollsMovesNothing() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        openCard()
        stage.wait(0.5)
        try stage.type("New")
        let before = stage.offset
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: stage.scroll)
        try stage.pressReturn()
        stage.wait(0.6)
        XCTAssertEqual(stage.offset, before)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: stage.scroll)
    }

    // MARK: Completing

    /// At the foot of a list the rows under the gap have nowhere to go: they stand still, to the pixel. (They trembled by up to 3 pt.)
    func testCompletingAtTheFootTheRowsBelowStandStill() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        let last = stage.table.numberOfRows
        let gone = stage.rowView(last - 5)
        let film = try stage.film(["next": stage.rowView(last - 4), "row": stage.addRow, "above": stage.rowView(last - 6)],
                                  until: { stage.table.numberOfRows < last }) { try stage.check(gone) }
        XCTAssertEqual(stage.table.numberOfRows, last - 1)
        assertStands("next", in: film, within: 0.5, "completing")
        assertStands("row", in: film, within: 0.5, "completing")
        XCTAssertEqual(stage.offset, stage.lastOffset, accuracy: 0.5)
        XCTAssertNotNil(film.setsOut("above"), "the rows above come down")
    }

    /// Three checked one after another: nothing moves until the last one's check has been seen, and then they all go at once.
    func testThreeCheckedQuicklyLeaveTogether() throws {
        try open(tasks: 40)
        for attempt in 1...4 {
            stage.waitForRows()
            let rows = (1...3).map { stage.rowView($0 + 1) }, height = stage.table.rect(ofRow: 2).height, start = CACurrentMediaTime()
            var taps: [TimeInterval] = []
            let count = stage.table.numberOfRows
            let film = try stage.film(["under": stage.rowView(8)], for: 1, until: { stage.table.numberOfRows <= count - 3 }) {
                for row in rows {
                    try stage.check(row)
                    taps.append(CACurrentMediaTime() - start)
                    stage.wait(0.08)
                }
            }
            let from = try XCTUnwrap(film.first?.tops["under"]), to = try XCTUnwrap(film.last?.tops["under"])
            XCTAssertEqual(from - to, 3 * height, accuracy: 1, "three rows have gone")
            // A Mac with too much to do let the first one go before the next was checked: again. (The film's first step is the three checks.)
            let after = Array(film.dropFirst()), longest = zip(after, after.dropFirst()).map { $1.time - $0.time }.max() ?? 0
            if zip(taps, taps.dropFirst()).contains(where: { $1 - $0 > 0.3 }) || (attempt < 4 && !after.isSmooth) { continue }
            let setsOut = try XCTUnwrap(film.setsOut("under")).time
            XCTAssertGreaterThan(setsOut, taps[2] + 0.36, "the list moved before the last check was seen: \(taps)")
            XCTAssertLessThan(try XCTUnwrap(film.first { abs(($0.tops["under"] ?? 0) - to) < 0.5 }).time - setsOut, 0.45 + longest, "in one movement")
            return
        }
        throw XCTSkip("this Mac was too busy to check three in a row")
    }

    // MARK: The last task, and the toast

    func testTheLastTaskLeavesTheOpenCardWithItsText() throws {
        try open(tasks: 1)
        openCard()
        stage.wait(0.5)
        try stage.type("Call the plumber")
        try stage.check(stage.rowView(1))
        stage.wait(1.4)
        XCTAssertTrue(stage.popouts.state.isInlineOpen("list"))
        XCTAssertEqual(try stage.context.fetchCount(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isCompleted })), 0)
        XCTAssertEqual(try stage.title().string, "Call the plumber")
        picture("228 the last task completed under an open card")
        try stage.pressReturn()
        stage.wait(0.6)
        XCTAssertTrue(try stage.context.fetch(FetchDescriptor<TaskItem>()).contains { $0.title == "Call the plumber" })
    }

    func testTheCompletionToastKeepsClearOfTheOpenCard() throws {
        try open(tasks: 40)
        stage.scrollToTheFoot()
        openCard()
        stage.wait(0.5)
        // The card stands still for it, as for a task added.
        let gone = stage.rowView(stage.table.numberOfRows - 4)
        let count = stage.table.numberOfRows
        let film = try stage.film(["card": stage.addRow], until: { stage.table.numberOfRows < count }) { try stage.check(gone) }
        assertStands("card", in: film, "a task completed above it")
        let reader = try XCTUnwrap(stage.views(TrackpadSwipeView.self).last, "a toast is up")
        let foot = windowHeight - reader.convert(reader.bounds, to: nil).minY
        XCTAssertLessThanOrEqual(foot, try card().top, "the toast's foot is above the card")
        picture("228 the completion toast over the open card")
    }

    // MARK: Upcoming's board

    private struct Board: View {
        let items: [UpcomingView.Entry]
        @State private var window = UpcomingWindow()
        var body: some View {
            UpcomingBoard(board: UpcomingBoardModel(items: items, window: window, now: Date(), showOverdue: false), window: $window, now: Date())
        }
    }

    /// A day's card at the foot of its long column: the column does not move for it as it opens; it does, by what is missing, for the
    /// question the card asks; and the card stands clear of the board's edge each time.
    func testABoardsColumnHasRoomForItsCard() throws {
        let container = ModelContainerFactory.preview(), today = Calendar.current.startOfDay(for: Date())
        let items = (0..<14).map { index in
            let task = TaskItem(title: "Task \(index)", dueDate: today)
            container.mainContext.insert(task)
            return UpcomingView.Entry(.own(task))
        }
        try container.mainContext.save()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "InlineAddRoomTests-board"))
        defer { defaults.removePersistentDomain(forName: "InlineAddRoomTests-board") }
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        let window = NSWindow(contentRect: NSRect(x: -6000, y: 200, width: 880, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Board(items: items).popoutHost(popouts, style: .panel).environment(popouts).modelContainer(container).preferredColorScheme(.dark))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { popouts.closeAll(); window.contentView = nil; window.close(); Self.kept.append(container) }
        EventLoop.wait(0.8)
        func scrolls(in view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? [] + view.subviews.flatMap(scrolls) }
        let outer = scrolls(in: host), all = outer + outer.flatMap { $0.subviews.flatMap(scrolls) }
        let column = try XCTUnwrap(all.first { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 100 })
        let clip = column.contentView
        clip.scroll(to: NSPoint(x: 0, y: column.documentView!.frame.height - clip.bounds.height))
        column.reflectScrolledClipView(clip)
        EventLoop.wait(0.4)
        let before = clip.bounds.minY

        popouts.openQuickAdd(.day(today), placement: .inline(BoardInlineAdd.key(for: today)))
        EventLoop.wait(0.8)
        XCTAssertEqual(clip.bounds.minY, before, accuracy: 0.5, "the column has not moved")
        let card = try XCTUnwrap(popouts.inlineCard)
        XCTAssertEqual(card.height, 127, accuracy: 1)
        /// The board's foot as SwiftUI counts, which begins at the window's top, over its title bar.
        let foot = window.frame.height
        XCTAssertLessThanOrEqual(card.maxY, foot - UpcomingBoard.addCardMargin + 0.5, "the whole card, clear of the board's edge")
        picture(of: host, "228 the board's card at the foot of its column")

        let title = try XCTUnwrap(stageless(NSTextView.self, in: host).first)
        title.insertText("Call the plumber", replacementRange: title.selectedRange())
        EventLoop.wait(0.3)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                      isARepeat: false, keyCode: 53)!
        if !window.performKeyEquivalent(with: escape) { window.sendEvent(escape) }
        EventLoop.wait(0.8)
        let asking = try XCTUnwrap(popouts.inlineCard)
        XCTAssertGreaterThan(asking.height, card.height + 60, "it asks")
        XCTAssertLessThanOrEqual(asking.maxY, foot - UpcomingBoard.addCardMargin + 0.5, "with its question")
        picture(of: host, "228 the board's card asks")
    }

    private static var kept: [ModelContainer] = []

    private func stageless<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { stageless(type, in: $0) }
    }

    private func picture(of host: NSView, _ name: String) {
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
