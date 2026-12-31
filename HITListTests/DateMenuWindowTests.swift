#if os(macOS)
import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Brief 242 on the Mac, in the real app's window (`MacListStage`): the date menu opened as a person opens it, where it stands, its keys,
/// and its steps over one top edge.
@MainActor
final class DateMenuWindowTests: XCTestCase {
    private var stage: MacListStage!
    /// A sheet's page in a window of its own (Review Inbox), instead of the app's.
    private var page: HostedMacPage?
    private static var kept: [ModelContainer] = []

    override func tearDown() async throws {
        page?.close()
        page = nil
        stage?.close()
        stage = nil
        MadeUpMouse.leave()
    }

    private var window: NSWindow { page?.window ?? stage.window }
    private var layer: PickerLayerHost { PickerLayerHost.host(in: window)! }
    private var model: PickerLayerModel { layer.model }
    private var today: Date { Calendar.current.startOfDay(for: Date()) }
    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today)! }

    /// Today's list in a window `size`, and its first task open in the editor.
    @discardableResult
    private func openEditor(_ size: NSSize = NSSize(width: 1000, height: 680), title: String = "Water the plants", notes: String = "",
                            due: Date? = nil) throws -> TaskItem {
        stage?.close()
        stage = try MacListStage(tasks: 4, size: size) { context in
            context.insert(TaskItem(title: title, notes: notes, dueDate: due ?? Calendar.current.startOfDay(for: Date())))
        }
        let task = try XCTUnwrap(try stage.context.fetch(FetchDescriptor<TaskItem>()).first { $0.title == title })
        stage.popouts.open(task)
        stage.wait(0.8)
        return task
    }

    /// The title as it lies in the picker layer, whose y counts down.
    private func titleFrame() throws -> CGRect {
        let field = try XCTUnwrap(stage.views(HighlightNSTextView.self).first, "the title")
        return layer.convert(field.convert(field.bounds, to: nil), from: nil)
    }

    /// Clicks on the editor's date row: the second row under the title.
    private func openMenu() throws {
        let anchor = try dateRow()
        click(NSPoint(x: anchor.minX + 60, y: anchor.midY))
        waitForTheMenu()
    }

    private func waitForTheMenu(file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<40 where model.card == nil || model.cardFrame.height < 100 { EventLoop.wait(0.05) }
        EventLoop.wait(0.35)
        XCTAssertEqual(model.kind, .date, file: file, line: line)
        XCTAssertNotNil(model.card, "the date menu", file: file, line: line)
    }

    /// Clicks on quick add's Date chip: the first after the "+", under the title.
    private func openQuickAddsMenu() throws {
        let title = try titleFrame()
        click(NSPoint(x: title.minX + 68, y: title.maxY + 27))
        waitForTheMenu()
    }

    /// Where the date row is, in the layer's coordinates: under the title card's words, the Group row and a hairline.
    private func dateRow() throws -> CGRect {
        let title = try titleFrame()
        let notes = stage.views(NotesNSTextView.self).first.map { layer.convert($0.convert($0.bounds, to: nil), from: nil) }
        let top = max(title.maxY, notes?.maxY ?? 0) + HITSpacing.m + EditorMetrics.rowHeight + 1
        return CGRect(x: title.minX - EditorMetrics.iconColumn - EditorMetrics.gap, y: top, width: 300, height: EditorMetrics.rowHeight)
    }

    /// A click in the layer's coordinates, as the app gets one: the layer's own watch on clicks sees it first.
    private func click(_ point: NSPoint) {
        // An event of nobody's before it: a list asks after the last one the app took (`MacListStage.check`).
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                           context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        _ = NSApp.nextEvent(matching: .applicationDefined, until: Date(), inMode: .default, dequeue: true)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: layer.convert(point, to: nil), modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                               eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!)
            EventLoop.wait(0.03)
        }
    }

    private func send(_ characters: String, _ code: UInt16) {
        NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
    }

    private func press(_ characters: String, _ code: UInt16) {
        send(characters, code)
        EventLoop.wait(0.4)
    }

    private func pressDown() { press("\u{F701}", 125) }
    private func pressUp() { press("\u{F700}", 126) }
    private func pressRight() { press("\u{F703}", 124) }
    private func pressReturn() { press("\r", 36) }
    private func pressEscape() { press("\u{1b}", 53) }

    // MARK: Where it stands

    /// George: "it partially blocks the task title". In every window the app allows, from the smallest, the title stays in sight, whatever
    /// its length, through the calendar step too.
    func testItNeverCoversTheTitle() throws {
        let long = "Write to the landlord about the kitchen window, the hallway light and the bill for the second half of the year before the office closes"
        for (size, title, notes) in [(NSSize(width: 760, height: 560), "Water the plants", ""), (NSSize(width: 760, height: 560), long, ""),
                                     (NSSize(width: 860, height: 620), "Water the plants", "One\nTwo\nThree\nFour"),
                                     (NSSize(width: 1000, height: 680), long, ""), (NSSize(width: 1400, height: 900), "Water the plants", "")] {
            try openEditor(size, title: title, notes: notes)
            try openMenu()
            let words = try titleFrame(), menu = model.cardFrame, place = try XCTUnwrap(model.menuPlace)
            XCTAssertFalse(menu.intersects(words), "\(size): the menu \(menu) on the title \(words)")
            XCTAssertTrue(model.bounds.contains(menu), "\(size): \(menu) leaves the window \(model.bounds)")
            XCTAssertEqual(menu.width, DateMenuMetrics.width)
            print("DATEMENU \(Int(size.width))x\(Int(size.height)) \(place.edge): title \(words), menu \(menu), room \(place.room)")
            for _ in 0..<6 { pressDown() } // to "Pick a date…"
            pressRight()
            let calendar = model.cardFrame
            XCTAssertFalse(calendar.intersects(words), "\(size): the calendar \(calendar) on the title \(words)")
            XCTAssertEqual(calendar.minY, menu.minY, accuracy: 0.5, "\(size): over the same top edge")
            XCTAssertTrue(model.bounds.contains(calendar), "\(size): \(calendar)")
        }
    }

    /// The menu's symbols and words are right under the date row's, and its card begins where the row does.
    func testItHangsInTheEditorsColumns() throws {
        try openEditor()
        let row = try dateRow()
        try openMenu()
        XCTAssertEqual(model.menuPlace?.edge, .below)
        XCTAssertEqual(model.cardFrame.minX, row.minX - EditorMetrics.inset, accuracy: 0.5)
        XCTAssertEqual(model.cardFrame.minY, row.maxY + PickerPlacement.gap, accuracy: 0.5)
    }

    // MARK: Its keys

    func testTheLettersTakeTheirDays() throws {
        let parser = DateExpressionParser(calendar: .current, now: Date(), weekStart: Preferences.weekStartWeekday())
        for (letter, code, due) in [("m", 46, day(1)), ("t", 17, today), ("w", 13, parser.nextWeekday(7, after: parser.today, inclusive: false)),
                                    ("n", 45, parser.day(7, from: parser.startOfWeek(containing: Date())))] as [(String, UInt16, Date)] {
            let task = try openEditor(due: day(9))
            try openMenu()
            press(letter, code)
            XCTAssertEqual(task.dueDate, due, letter)
            XCTAssertNil(model.card, "\(letter): and the menu has gone")
            XCTAssertEqual(task.title, "Water the plants", "nothing of it in the title")
        }
    }

    /// ↓ and ↑ go along the rows, Return takes the one they are on; a letter that is no row's goes nowhere, least of all into the title.
    func testTheArrowsAndReturn() throws {
        let task = try openEditor()
        try openMenu()
        press("x", 7)
        pressReturn()
        XCTAssertNotNil(model.card, "Return with nothing highlighted does nothing, and does not confirm the editor")
        XCTAssertNotNil(stage.popouts.task)
        pressDown()
        pressDown()
        pressDown()
        pressUp()
        pressReturn()
        XCTAssertEqual(task.dueDate, day(1), "Tomorrow")
        XCTAssertNil(model.card)
        XCTAssertEqual(try XCTUnwrap(stage.views(HighlightNSTextView.self).first).string, "Water the plants")
        XCTAssertNotNil(stage.popouts.task, "the editor stays open")
    }

    /// Escape goes back a step, then closes the menu, and the editor only after that.
    func testEscapeGoesBackAStep() throws {
        try openEditor()
        try openMenu()
        let choices = model.cardFrame
        for _ in 0..<6 { pressDown() }
        pressReturn()
        XCTAssertNotNil(model.keys.escape, "in the calendar")
        // The arrows are the calendar's now.
        pressRight()
        pressEscape()
        XCTAssertNotNil(model.card, "back on the choices")
        XCTAssertNil(model.keys.escape)
        XCTAssertEqual(model.cardFrame, choices)
        pressEscape()
        XCTAssertNil(model.card, "the menu")
        XCTAssertNotNil(stage.popouts.task, "not the editor")
    }

    /// In the calendar the arrows move the day, from the task's, and Return takes it, its time staying.
    func testTheCalendarsKeys() throws {
        let nine = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: today)!
        let task = try openEditor(due: nine)
        task.hasDueTime = true
        try stage.context.save()
        try openMenu()
        for _ in 0..<6 { pressDown() }
        pressReturn()
        pressDown()
        pressDown()
        pressRight()
        pressReturn()
        XCTAssertEqual(task.dueDate, Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day(15)), "two weeks and a day on, at nine still")
        XCTAssertTrue(task.hasDueTime)
        XCTAssertNil(model.card)
    }

    /// The time step has the keyboard at once: a time is typed and Return takes it; the title gets the keyboard back.
    func testATimeIsTyped() throws {
        let task = try openEditor()
        let title = try XCTUnwrap(stage.views(HighlightNSTextView.self).first)
        stage.window.makeFirstResponder(title)
        try openMenu()
        for _ in 0..<7 { pressDown() }
        pressReturn()
        for _ in 0..<20 where !(stage.window.firstResponder is NSText) || stage.window.firstResponder === title { stage.wait(0.05) }
        XCTAssertFalse(stage.window.firstResponder === title, "the field has the keyboard")
        let editor = try XCTUnwrap(stage.window.firstResponder as? NSTextView, "the field's editor")
        editor.insertText("5:30pm", replacementRange: NSRange(location: NSNotFound, length: 0))
        stage.wait(0.1)
        pressReturn()
        XCTAssertEqual(task.dueDate, Calendar.current.date(bySettingHour: 17, minute: 30, second: 0, of: today))
        XCTAssertNil(model.card)
        XCTAssertTrue(stage.window.firstResponder === title, "and the title has it back")
    }

    // MARK: A click beside it, and the rows of a list

    func testAClickBesideItClosesItAlone() throws {
        let task = try openEditor()
        try openMenu()
        click(NSPoint(x: model.cardFrame.maxX + 40, y: model.cardFrame.maxY - 10))
        stage.wait(0.3)
        XCTAssertNil(model.card)
        XCTAssertNotNil(stage.popouts.task)
        XCTAssertEqual(task.dueDate, today)
    }

    /// A row's calendar button: the menu under the row, ending where the row does, and a day moves the task.
    func testARowsMenuHangsUnderTheRow() throws {
        try XCTSkipUnless(MadeUpMouse.isFelt, "this macOS gives SwiftUI no hover for a made-up event")
        stage = try MacListStage(tasks: 5, size: NSSize(width: 1000, height: 680))
        let row = try XCTUnwrap((0..<stage.table.numberOfRows).compactMap { stage.rowView($0) }.filter { $0.frame.height > 30 }.dropFirst().first)
        let place = row.convert(row.bounds, to: nil)
        // The calendar is the second of the two buttons at the row's end, beside its title.
        let button = NSPoint(x: place.maxX - 44, y: place.maxY - 19)
        MadeUpMouse.move(in: stage.window, to: button)
        stage.wait(0.4)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: button, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                               pressure: type == .leftMouseUp ? 0 : 1)!)
            stage.wait(0.03)
        }
        for _ in 0..<30 where model.card == nil || model.cardFrame.height < 100 { stage.wait(0.05) }
        stage.wait(0.3)
        XCTAssertNotNil(model.card, "the row's date menu")
        let frame = layer.convert(place, from: nil), menu = model.cardFrame
        XCTAssertGreaterThanOrEqual(menu.minY, frame.maxY - ListMetrics.rowTopInset - 1, "under the row: \(menu), \(frame)")
        XCTAssertEqual(menu.width, DateMenuMetrics.width)
        XCTAssertLessThanOrEqual(menu.maxX, frame.maxX)
        press("m", 46)
        XCTAssertNil(model.card)
        let moved = try stage.context.fetch(FetchDescriptor<TaskItem>()).filter { $0.dueDate == day(1) }
        XCTAssertEqual(moved.count, 1, "one task, to tomorrow")
    }

    // MARK: Quick add

    /// ⌘N's panel and the card at the foot of a list: the menu under the chip, or on the card's title where there is no room under it.
    func testQuickAddsTitleStaysInSight() throws {
        for size in [NSSize(width: 760, height: 560), NSSize(width: 1000, height: 680)] {
            stage?.close()
            stage = try MacListStage(tasks: 14, size: size)
            stage.popouts.openQuickAdd(.today)
            stage.wait(0.7)
            try stage.type("Water the plants")
            try openQuickAddsMenu()
            let words = try titleFrame()
            XCTAssertFalse(model.cardFrame.intersects(words), "\(size): the panel's title \(words) under \(model.cardFrame)")
            XCTAssertTrue(model.bounds.contains(model.cardFrame))
            try keep("mac quick add \(Int(size.width))")
            press("m", 46)
            XCTAssertNil(model.card)
            let written = try stage.title().string
            XCTAssertTrue(written.contains("tomorrow"), written)
            stage.popouts.closeAll()
            stage.wait(0.4)

            // The last row of the list, open in its place.
            stage.scrollToTheFoot()
            let row = try XCTUnwrap(stage.addRow), place = row.convert(row.bounds, to: nil)
            stage.click(CGPoint(x: place.minX + 60, y: stage.content.bounds.height - place.maxY + 18))
            for _ in 0..<30 where stage.views(HighlightNSTextView.self).isEmpty { stage.wait(0.1) }
            stage.wait(0.8)
            try stage.type("Water the plants")
            try openQuickAddsMenu()
            let title = try titleFrame()
            XCTAssertFalse(model.cardFrame.intersects(title), "\(size): the card's title \(title) under \(model.cardFrame), \(String(describing: model.menuPlace?.edge))")
            XCTAssertTrue(model.bounds.contains(model.cardFrame))
            try keep("mac quick add in a list \(Int(size.width))")
            pressEscape()
            XCTAssertNil(model.card)
        }
    }

    // MARK: The board and Review Inbox

    private func open(_ view: some View, size: NSSize, tasks: [TaskItem]) throws -> ModelContext {
        let container = ModelContainerFactory.preview(), context = container.mainContext
        Self.kept.append(container)
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        for task in tasks { context.insert(task) }
        try context.save()
        // A window with a title bar: a borderless one never has the keyboard, and swallows the first click.
        page = HostedMacPage(view.modelContainer(container), size: size, whole: true)
        window.makeKeyAndOrderFront(nil)
        EventLoop.wait(0.8)
        return context
    }

    /// Clicks in the page, counted from under its title bar.
    private func clickInThePage(_ x: CGFloat, _ y: CGFloat) { click(NSPoint(x: x, y: model.bounds.minY + y)) }

    /// The board's overdue tasks, all at once: under Reschedule in their column's header.
    func testTheBoardsOverdueTasks() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "DateMenuWindowTests")!, sharedRows: SharedRows(store: { nil }))
        let context = try open(NavigationStack { ListScreen(item: .upcoming) }.environment(popouts), size: NSSize(width: 1000, height: 640),
                               tasks: [TaskItem(title: "Pay the plumber", dueDate: day(-2)), TaskItem(title: "Book the ferry", dueDate: day(-3))])
        clickInThePage(240, 63)
        waitForTheMenu()
        try keep("mac board")
        XCTAssertTrue(model.bounds.contains(model.cardFrame))
        press("t", 17)
        XCTAssertNil(model.card)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.dueDate), [today, today], "both of them")
    }

    /// Review Inbox's tasks have no date to take away, and the menu keeps off the title there too.
    func testReviewInbox() throws {
        let context = try open(InboxProcessView(selectedTask: .constant(nil)), size: NSSize(width: 560, height: 688),
                               tasks: [TaskItem(title: "Water the plants"), TaskItem(title: "Buy stamps")])
        // The first of the three tiles.
        clickInThePage(103, 540)
        waitForTheMenu()
        try keep("mac review")
        let title = try XCTUnwrap(model.title, "the title says where it is")
        XCTAssertFalse(model.cardFrame.intersects(title), "\(model.cardFrame) on \(title)")
        XCTAssertEqual(model.menuPlace?.edge, .above, "on its tile, not over the ones beside it")
        XCTAssertTrue(model.bounds.contains(model.cardFrame), "\(model.cardFrame) in \(model.bounds)")
        let first = try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).first
        press("m", 46)
        XCTAssertNil(model.card)
        XCTAssertEqual(first?.dueDate, day(1))
    }

    // MARK: Pictures

    /// The menu on the Mac, each step, in the app's window (`TEST_RUNNER_HITLIST_MAC_PICTURES=1`). Drawn without glass, which only a screen shows.
    func testPictures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MAC_PICTURES"] != nil, "on demand")
        let calm = AppGroup.defaults.object(forKey: Preferences.reduceEffects)
        AppGroup.defaults.set(true, forKey: Preferences.reduceEffects)
        defer { AppGroup.defaults.set(calm, forKey: Preferences.reduceEffects) }
        for (name, size, title) in [("mac", NSSize(width: 1000, height: 700), "Water the plants"), ("mac smallest window", NSSize(width: 760, height: 560), "Water the plants")] {
            try openEditor(size, title: title)
            try openMenu()
            try keep("\(name) 1 choices")
            pressDown()
            pressDown()
            try keep("\(name) 2 a row highlighted")
            for _ in 0..<4 { pressDown() }
            pressReturn()
            try keep("\(name) 3 calendar")
            pressEscape()
            for _ in 0..<7 { pressDown() }
            pressReturn()
            try keep("\(name) 4 time")
            pressEscape()
            for _ in 0..<8 { pressDown() }
            pressReturn()
            try keep("\(name) 5 repeat")
            for _ in 0..<8 { pressDown() }
            pressReturn()
            try keep("\(name) 6 custom")
        }
    }

    /// The ways from step to step, frame by frame on one sheet each (`TEST_RUNNER_HITLIST_MAC_PICTURES=1`): what grows, and what fades over it.
    func testTheMotion() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MAC_PICTURES"] != nil, "pictures on demand")
        try openEditor(NSSize(width: 1000, height: 700), due: day(2))
        let row = try dateRow()
        let place = NSRect(x: row.minX - 40, y: row.minY - 10, width: 380, height: 380)
        try film("motion 1 opens", place) { click(NSPoint(x: row.minX + 60, y: row.midY)) }
        for _ in 0..<6 { pressDown() }
        try film("motion 2 to the calendar", place) { send("\r", 36) }
        try film("motion 3 back to the choices", place) { send("\u{1b}", 53) }
        for _ in 0..<7 { pressDown() }
        try film("motion 4 to the time", place) { send("\r", 36) }
        try film("motion 5 back to the choices", place) { send("\u{1b}", 53) }
        try film("motion 6 a day is picked", place) { send("m", 46) }
    }

    /// What the layer shows from `act` on, for half a second, in cells from left to right, each with its time in milliseconds.
    private func film(_ name: String, _ place: NSRect, _ act: () -> Void) throws {
        let start = ProcessInfo.processInfo.systemUptime
        var frames: [(at: Int, image: NSBitmapImageRep)] = []
        act()
        while ProcessInfo.processInfo.systemUptime - start < 0.55 {
            let rep = try XCTUnwrap(layer.bitmapImageRepForCachingDisplay(in: place))
            layer.cacheDisplay(in: place, to: rep)
            frames.append((Int((ProcessInfo.processInfo.systemUptime - start) * 1000), rep))
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
        }
        let columns = 8, cell = NSSize(width: place.width * 0.6, height: place.height * 0.6), rows = (frames.count + columns - 1) / columns
        let sheet = NSImage(size: NSSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows)), flipped: true) { _ in
            NSColor.darkGray.setFill()
            NSRect(origin: .zero, size: NSSize(width: cell.width * CGFloat(columns), height: cell.height * CGFloat(rows))).fill()
            for (index, frame) in frames.enumerated() {
                let at = NSRect(x: CGFloat(index % columns) * cell.width, y: CGFloat(index / columns) * cell.height, width: cell.width, height: cell.height).insetBy(dx: 2, dy: 2)
                frame.image.draw(in: at, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                NSAttributedString(string: "\(frame.at)", attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 11)]).draw(at: NSPoint(x: at.minX + 4, y: at.minY + 2))
            }
            return true
        }
        let attachment = XCTAttachment(image: sheet)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        EventLoop.wait(0.3)
    }

    /// The same on the screen itself, each step held for a few seconds so that `scripts/window-shot.sh` can take it with its glass
    /// (`TEST_RUNNER_HITLIST_MAC_SCREEN=1`).
    func testOnTheScreen() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MAC_SCREEN"] != nil, "on demand")
        try openEditor(NSSize(width: 1000, height: 700))
        stage.window.setFrameOrigin(NSPoint(x: 120, y: 120))
        stage.window.orderFrontRegardless()
        stage.wait(1)
        try openMenu()
        stage.wait(5)
        pressDown()
        pressDown()
        stage.wait(4)
        for _ in 0..<4 { pressDown() }
        pressReturn()
        stage.wait(5)
        pressEscape()
        for _ in 0..<7 { pressDown() }
        pressReturn()
        stage.wait(5)
    }

    private func keep(_ name: String) throws {
        guard ProcessInfo.processInfo.environment["HITLIST_MAC_PICTURES"] != nil else { return }
        let frame = try XCTUnwrap(window.contentView?.superview)
        frame.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
        frame.cacheDisplay(in: frame.bounds, to: rep)
        let attachment = XCTAttachment(data: try XCTUnwrap(rep.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
