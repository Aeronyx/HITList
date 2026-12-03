import XCTest
import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif
@testable import HITList

/// Review of brief 213 (round 40): sequences that try to break "Delete always asks" and the move's toast with Undo. A
/// test that fails here is a finding (named in the reviewer's report).
@MainActor
final class Rev213ReviewTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private let calendar = Calendar.current
    private let now = Date()
    private var today: Date { calendar.startOfDay(for: now) }
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        Self.kept.append(container)
        container = nil
        context = nil
    }

    private func controller(rows: SharedRows? = nil) -> PopoutController {
        PopoutController(draftDefaults: UserDefaults(suiteName: "Rev213ReviewTests-\(UUID())")!, center: NotificationCenter(),
                         sharedRows: rows ?? SharedRows(store: { nil }))
    }

    private func task(_ title: String, due: Date? = nil, hasTime: Bool = false) -> TaskItem {
        let task = TaskItem(title: title)
        task.dueDate = due
        task.hasDueTime = hasTime
        context.insert(task)
        try? context.save()
        return task
    }

    // MARK: Finding: a shared task's time is lost by the Undo of "No date"

    /// A shared task due today at 9:00; its row's calendar → No date ("Removed the date · Undo"); Undo. It must be back
    /// at 9:00 with its time, as a task of yours is (`MoveUndoTests.testUndoPutsBackEveryStoredField`'s "Date removed").
    func testUndoOfASharedTasksNoDateKeepsItsTime() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Trip")
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today)!
        let shared = try store.addTask(to: list.id, title: "Book the cabin", notes: "", priority: 4,
                                       due: SharedDue(date: nine, hasTime: true))
        let rows = SharedRows(store: { store })
        let popouts = controller(rows: rows)
        try popouts.moveShared(try XCTUnwrap(rows.row(shared.id)), to: nil, now: now)
        XCTAssertEqual(popouts.moveToast?.message, "Removed the date")
        XCTAssertNil(rows.row(shared.id)?.task.due.value)
        popouts.undoMove(in: context)
        XCTAssertEqual(rows.row(shared.id)?.task.due.value, SharedDue(date: nine, hasTime: true),
                       "Undo puts back the day and its time")
    }

    /// Second reading: a timed shared task moved to Tomorrow, then its time changed by someone else (its card, another
    /// member) before the Undo: the Undo does nothing. And moved, undone, then No date and undone again: back each time.
    func testSharedUndoAfterTheTimeChangedDoesNothing() throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Trip")
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today)!
        let shared = try store.addTask(to: list.id, title: "Book the cabin", notes: "", priority: 4,
                                       due: SharedDue(date: nine, hasTime: true))
        let rows = SharedRows(store: { store })
        let popouts = controller(rows: rows)
        try popouts.moveShared(try XCTUnwrap(rows.row(shared.id)), to: day(1), now: now)
        try rows.setTime(try XCTUnwrap(rows.row(shared.id)), hour: 15, minute: 0, now: now)
        let changed = rows.row(shared.id)?.task.due.value
        popouts.undoMove(in: context)
        XCTAssertEqual(rows.row(shared.id)?.task.due.value, changed, "the later time stays: the Undo no longer applies")

        // Moved twice through No date and back, each undone.
        try popouts.moveShared(try XCTUnwrap(rows.row(shared.id)), to: nil, now: now)
        popouts.undoMove(in: context)
        XCTAssertEqual(rows.row(shared.id)?.task.due.value, changed)
        try popouts.moveShared(try XCTUnwrap(rows.row(shared.id)), to: day(5), now: now)
        popouts.undoMove(in: context)
        XCTAssertEqual(rows.row(shared.id)?.task.due.value, changed)
    }

    // MARK: Reschedule all of 200 on a store of 5,000, and its Undo: the cost

    func testRescheduleAllOf200AndItsUndoOnA5000Store() throws {
        for index in 0..<4800 {
            let done = TaskItem(title: "Done \(index)")
            done.isCompleted = true
            done.completedAt = now.addingTimeInterval(-Double(index) * 600)
            context.insert(done)
        }
        var late: [TaskItem] = []
        for index in 0..<200 {
            let overdue = TaskItem(title: "Late \(index)")
            overdue.dueDate = calendar.date(byAdding: .day, value: -(index % 9 + 1), to: today)
            context.insert(overdue)
            late.append(overdue)
        }
        try context.save()
        let before = late.map(\.dueDate)
        let popouts = controller()
        let clock = ContinuousClock()
        var moves: [TaskActions.Move] = []
        let moveTime = clock.measure {
            moves = TaskRescheduling.reschedule(late, to: today, in: context)
            popouts.showMoves(moves, now: now)
        }
        XCTAssertEqual(moves.count, 200)
        XCTAssertEqual(popouts.moveToast?.message, "Moved 200 tasks to Today")
        let undoTime = clock.measure { popouts.undoMove(in: context) }
        XCTAssertEqual(late.map(\.dueDate), before, "all 200 back")
        print("REV213 reschedule all 200 of 5000: move \(moveTime), undo \(undoTime)")
    }

    #if os(macOS)
    // MARK: Finding: ⌘Z while a text field has focus

    /// A move's toast shows; a text field in the same window has focus and has typing to undo; ⌘Z. The window's key
    /// equivalents come before the menu's Edit → Undo in AppKit, so if the toast's button takes ⌘Z here the field's
    /// own undo never runs and the move is undone instead.
    func testCommandZInATextFieldIsTheFieldsUndo() throws {
        let popouts = controller()
        let moved = task("Moved on the Mac", due: today)
        let root = Color.clear.frame(width: 700, height: 500)
            .popoutHost(popouts, style: .panel)
            .environment(popouts)
            .modelContainer(container)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        let field = NSTextField(frame: NSRect(x: 20, y: 20, width: 200, height: 24))
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        content.addSubview(host)
        content.addSubview(field)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 700, height: 500), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        defer {
            window.contentView = nil
            window.close()
        }
        spin(0.3)
        popouts.move(moved, to: day(1), in: context, now: now)
        spin(0.6)
        XCTAssertTrue(window.makeFirstResponder(field))
        field.currentEditor()?.insertText("Call mom tomorow")
        let z = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, characters: "z",
                                               charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
        let taken = window.performKeyEquivalent(with: z)
        spin(0.3)
        XCTAssertFalse(taken, "⌘Z in a text field is the field's (Edit → Undo), not the toast's")
        XCTAssertEqual(moved.dueDate, day(1), "the move was not undone behind the typing")
    }

    // MARK: Second reading: `commandZ`

    private func keyZ(_ window: NSWindow, _ flags: NSEvent.ModifierFlags, _ characters: String = "z") throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, characters: characters,
                                       charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 6))
    }

    /// A window with the popouts' host (a move's toast in it) and, beside it, `extra` (a field, a table).
    private func hostWindow(_ popouts: PopoutController, extra: NSView?) -> NSWindow {
        let root = Color.clear.frame(width: 700, height: 500)
            .popoutHost(popouts, style: .panel)
            .environment(popouts)
            .modelContainer(container)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 500))
        content.addSubview(host)
        if let extra { content.addSubview(extra) }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 700, height: 500), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        return window
    }

    /// No text focused: ⌘Z is the toast's. ⌘⇧Z and ⌘⌥Z are not. ⌘Z with Caps Lock on is still ⌘Z (SwiftUI's
    /// `keyboardShortcut` and the menu's Undo take it). Once the toast has gone, ⌘Z is no longer taken.
    func testCommandZVariants() throws {
        let popouts = controller()
        let moved = task("Moved", due: today)
        let window = hostWindow(popouts, extra: nil)
        defer { window.contentView = nil; window.close() }
        spin(0.3)
        popouts.move(moved, to: day(1), in: context, now: now)
        spin(0.6)
        XCTAssertFalse(window.performKeyEquivalent(with: try keyZ(window, [.command, .shift], "Z")), "⌘⇧Z is Redo's")
        XCTAssertFalse(window.performKeyEquivalent(with: try keyZ(window, [.command, .option])), "⌘⌥Z is not ⌘Z")
        XCTAssertEqual(moved.dueDate, day(1))
        let capsTaken = window.performKeyEquivalent(with: try keyZ(window, [.command, .capsLock]))
        spin(0.3)
        XCTAssertTrue(capsTaken, "⌘Z with Caps Lock on undoes the move too")
        if !capsTaken { XCTAssertTrue(window.performKeyEquivalent(with: try keyZ(window, .command))) }
        spin(0.5)
        XCTAssertEqual(moved.dueDate, today, "undone")
        XCTAssertNil(popouts.moveToast)
        XCTAssertFalse(window.performKeyEquivalent(with: try keyZ(window, .command)), "the toast gone: ⌘Z is the menu's")
    }

    /// A secure field focused: not the toast's. A table (a list) focused: the toast's.
    func testCommandZWithASecureFieldAndATable() throws {
        let popouts = controller()
        let moved = task("Moved", due: today)
        let secure = NSSecureTextField(frame: NSRect(x: 20, y: 20, width: 200, height: 24))
        let table = NSTableView(frame: NSRect(x: 300, y: 20, width: 200, height: 100))
        let both = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 200))
        both.addSubview(secure)
        both.addSubview(table)
        let window = hostWindow(popouts, extra: both)
        defer { window.contentView = nil; window.close() }
        spin(0.3)
        popouts.move(moved, to: day(1), in: context, now: now)
        spin(0.6)
        XCTAssertTrue(window.makeFirstResponder(secure))
        XCTAssertFalse(window.performKeyEquivalent(with: try keyZ(window, .command)), "a secure field's ⌘Z is its own")
        XCTAssertEqual(moved.dueDate, day(1))
        XCTAssertTrue(window.makeFirstResponder(table))
        XCTAssertTrue(window.performKeyEquivalent(with: try keyZ(window, .command)), "a list focused: the toast's")
        spin(0.3)
        XCTAssertEqual(moved.dueDate, today)
    }

    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    #endif
}
