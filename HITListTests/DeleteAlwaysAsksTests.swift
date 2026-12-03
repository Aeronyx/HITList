import XCTest
import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif
@testable import HITList

/// Brief 213, part 1 (George, 2026-12-03: "always ask/confirm before outright deleting a task"): every Delete of a task
/// asks first, once, with the one dialog `PopoutHost` draws; the setting "Confirm before deleting" is gone and its stored
/// value is read nowhere.
@MainActor
final class DeleteAlwaysAsksTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    /// The key the removed setting stored under, spelled out: nothing in the app names it now.
    private let removedKey = "pref.confirmDelete"

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        context = container.mainContext
    }

    override func tearDown() async throws {
        AppGroup.defaults.removeObject(forKey: removedKey)
        Self.kept.append(container)
        container = nil
        context = nil
    }

    /// Views hosted in a test may keep a query on a container; keep them alive (as `RowSwipeAndCalendarTests`).
    private static var kept: [ModelContainer] = []

    private func controller() -> PopoutController {
        PopoutController(draftDefaults: UserDefaults(suiteName: "DeleteAlwaysAsksTests-\(UUID())")!, center: NotificationCenter())
    }

    private func task(_ title: String) -> TaskItem {
        let task = TaskItem(title: title)
        context.insert(task)
        try? context.save()
        return task
    }

    private var count: Int { (try? context.fetchCount(FetchDescriptor<TaskItem>())) ?? -1 }

    // MARK: Item 1: every Delete asks

    /// A row's menu (the Mac's right-click, the iPhone's long press): it asks, whatever was stored for the old setting;
    /// Cancel keeps the task and runs nothing; Delete runs the list's tidy-up and deletes.
    func testTheRowMenusDeleteAlwaysAsks() {
        let popouts = controller()
        for stored in [nil, false, true] as [Bool?] {
            if let stored { AppGroup.defaults.set(stored, forKey: removedKey) } else { AppGroup.defaults.removeObject(forKey: removedKey) }
            let doomed = task("From the menu \(String(describing: stored))")
            let before = count
            var tidied = 0
            TaskRow.deleteFromMenu(doomed, popouts: popouts, in: context) { tidied += 1 }
            XCTAssertEqual(popouts.pendingDelete?.title, doomed.title, "stored \(String(describing: stored)): it asks")
            XCTAssertEqual(count, before, "nothing goes before the answer")
            XCTAssertEqual(tidied, 0)
            popouts.cancelPendingDelete()
            XCTAssertEqual(count, before, "Cancel keeps it")
            XCTAssertEqual(tidied, 0, "and runs nothing")

            TaskRow.deleteFromMenu(doomed, popouts: popouts, in: context) { tidied += 1 }
            popouts.confirmPendingDelete()
            XCTAssertEqual(count, before - 1, "Delete removes it")
            XCTAssertEqual(tidied, 1, "after the list's tidy-up (Upcoming's selection)")
            XCTAssertNil(popouts.pendingDelete)
        }
    }

    /// A shared task's row menu and a Flipboard switch's menu go through the same question.
    func testASharedRowsAndASwitchsMenuAsk() throws {
        let popouts = controller()
        AppGroup.defaults.set(false, forKey: removedKey)
        var deleted = 0
        popouts.requestDelete(title: "Book the cabin") { deleted += 1 }
        XCTAssertEqual(popouts.pendingDelete?.title, "Book the cabin")
        XCTAssertEqual(deleted, 0)
        popouts.confirmPendingDelete()
        XCTAssertEqual(deleted, 1)

        let red = try Flipboard.createSwitch(title: "Water plants", rule: .weekly, in: context)
        popouts.requestDelete(red, undoable: true) { deleted += 1 }
        XCTAssertEqual(popouts.pendingDelete?.title, "Water plants")
        XCTAssertEqual(deleted, 1, "nothing goes before the answer")
        popouts.cancelPendingDelete()
        XCTAssertEqual(deleted, 1)
    }

    // MARK: Item 2: once

    /// The task card's Delete has asked with its own dialog ("Delete this task?"): what runs on its answer asks nothing
    /// more, closes the card, and deletes the task once the card has gone.
    func testTheCardsDeleteAsksOnce() async throws {
        let popouts = controller()
        AppGroup.defaults.set(true, forKey: removedKey) // the old setting on: 0.9.22 asked a second time here
        let doomed = task("From the card")
        popouts.open(doomed)
        TaskPopout.deleteAnswered(taskID: doomed.id, popouts: popouts, in: context, wait: .milliseconds(10)) {}
        XCTAssertNil(popouts.pendingDelete, "no second question")
        XCTAssertFalse(popouts.state.isTaskOpen, "the card closes at once")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(count, 0, "and the task goes")
    }

    /// The shared card's Delete likewise asks once (its own "Delete this task?").
    func testTheSharedCardsDeleteAsksOnce() async throws {
        let store = SharedTasksStore(persistence: .memory)
        store.setMe("_me000000000000000000000000000000")
        let list = try store.createList(title: "Trip")
        let shared = try store.addTask(to: list.id, title: "Book the cabin", notes: "", priority: 4, due: nil)
        let row = SharedRow(task: shared, list: try XCTUnwrap(store.list(list.id)))
        let popouts = controller()
        AppGroup.defaults.set(true, forKey: removedKey) // the old setting on: 0.9.22 asked a second time here
        popouts.openShared(SharedTaskRef(row))
        var deleted = 0
        SharedTaskPopout.deleteAnswered(popouts: popouts, wait: .milliseconds(10)) { deleted += 1 }
        XCTAssertNil(popouts.pendingDelete, "no second question")
        XCTAssertNil(popouts.state.sharedTask, "the card closes at once")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(deleted, 1, "and the task goes")
    }

    // MARK: Item 3: the setting goes

    /// The stored value of the old setting changes nothing: a swipe, a row's menu and a shared task's menu ask with it
    /// on, off and never set. (The row has left Settings → General: `SettingsTests.testWhatsNewPathsNameRealHomes`.)
    func testTheOldSettingIsReadNowhere() {
        let popouts = controller()
        for stored in [nil, false, true] as [Bool?] {
            if let stored { AppGroup.defaults.set(stored, forKey: removedKey) } else { AppGroup.defaults.removeObject(forKey: removedKey) }
            let doomed = task("Stored \(String(describing: stored))")
            popouts.requestDelete(doomed) {}
            XCTAssertNotNil(popouts.pendingDelete)
            popouts.cancelPendingDelete()
            popouts.requestSwipeDelete(doomed) {}
            XCTAssertNotNil(popouts.pendingDelete)
            popouts.cancelPendingDelete()
            popouts.requestDelete(title: "Shared") {}
            XCTAssertNotNil(popouts.pendingDelete)
            popouts.cancelPendingDelete()
        }
        // Left where it lies: nothing removes a stored value.
        AppGroup.defaults.set(true, forKey: removedKey)
        _ = controller()
        XCTAssertEqual(AppGroup.defaults.object(forKey: removedKey) as? Bool, true)
    }

    // MARK: Item 4: the dialog says what is true

    /// A task's delete can't be undone, and its dialog says so; a Flipboard switch's delete shows a toast with Undo, and
    /// its dialog says that instead.
    func testTheDialogsWordsAreTrue() throws {
        let popouts = controller()
        let plain = task("Plain")
        popouts.requestDelete(plain) {}
        XCTAssertEqual(popouts.pendingDelete?.message, "This can’t be undone.")
        popouts.cancelPendingDelete()

        let red = try Flipboard.createSwitch(title: "Water plants", rule: .weekly, in: context)
        popouts.requestDelete(red, undoable: true) {}
        XCTAssertEqual(popouts.pendingDelete?.message, "You can undo this for a few seconds after.")
        popouts.cancelPendingDelete()
        try TaskActions.addSubtask("Fern", to: red, in: context)
        try TaskActions.addSubtask("Cactus", to: red, in: context)
        popouts.requestDelete(red, undoable: true) {}
        XCTAssertEqual(popouts.pendingDelete?.message, "Its 2 sub-tasks go with it. You can undo this for a few seconds after.")
        popouts.cancelPendingDelete()

        for (subtasks, words) in [(0, "This can’t be undone."), (1, "Its sub-task goes with it. This can’t be undone."),
                                  (3, "Its 3 sub-tasks go with it. This can’t be undone.")] {
            XCTAssertEqual(PopoutController.PendingDelete.message(subtasks: subtasks), words)
            XCTAssertFalse(PopoutController.PendingDelete.message(subtasks: subtasks, undoable: true).contains("can’t"))
        }
    }

    #if os(macOS)
    // MARK: The Mac: the right-click menu's Delete

    /// The row's right-click menu, as the Mac builds it, and its Delete chosen: the question, nothing deleted.
    func testTheMacRightClickDeleteAsks() throws {
        let popouts = controller()
        AppGroup.defaults.set(false, forKey: removedKey)
        let doomed = task("Right-clicked")
        let host = NSHostingView(rootView: TaskRow(task: doomed, now: Date(), onToggleCompletion: {})
            .frame(width: 420).environment(popouts).modelContainer(container))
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
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "Delete" })
        menu.performActionForItem(at: index)
        XCTAssertEqual(popouts.pendingDelete?.title, "Right-clicked", "the right-click's Delete asks")
        XCTAssertEqual(count, 1, "nothing goes before the answer")
        popouts.confirmPendingDelete()
        XCTAssertEqual(count, 0)
    }

    /// Item 6: the one dialog on the Mac, as `PopoutHost` presents it in a window (off every screen): its buttons and the
    /// keys they take: Escape is Cancel's, and no button is the default, so Return does nothing (a delete is never one key
    /// away). The swipe's question is this same dialog, so it takes the same keys as before brief 213.
    func testTheMacDialogsKeys() throws {
        let popouts = controller()
        let root = Color.clear.frame(width: 700, height: 500)
            .popoutHost(popouts, style: .panel)
            .environment(popouts)
            .modelContainer(container)
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setFrame(NSRect(x: -4000, y: -4000, width: 700, height: 520), display: true)
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }
        func spin(_ seconds: TimeInterval) {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        spin(0.3)
        var deleted = 0
        let doomed = task("Asked on the Mac")
        TaskRow.deleteFromMenu(doomed, popouts: popouts, in: context) { deleted += 1 }
        spin(1.0)
        let sheet = try XCTUnwrap(window.attachedSheet ?? NSApp.windows.first { $0.sheetParent === window },
                                  "the dialog is a sheet on the window")
        func buttons(in view: NSView?) -> [NSButton] {
            guard let view else { return [] }
            return (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
        }
        let found = buttons(in: sheet.contentView).filter { !$0.title.isEmpty }
        let keys = Dictionary(found.map { ($0.title, $0.keyEquivalent) }, uniquingKeysWith: { a, _ in a })
        print("The Mac's delete dialog: " + found.map { "\($0.title) [\($0.keyEquivalent.debugDescription)]" }.joined(separator: ", "))
        XCTAssertEqual(Set(keys.keys), ["Delete", "Cancel"], "Delete and Cancel")
        XCTAssertEqual(keys["Cancel"], "\u{1b}", "Escape is Cancel")
        XCTAssertEqual(keys["Delete"], "", "Delete takes no key: Return never deletes")
        XCTAssertFalse(keys.values.contains("\r"), "no default button: Return does nothing")
        XCTAssertNil(sheet.defaultButtonCell?.title, "no default button cell")
        XCTAssertEqual(deleted, 0)
    }
    #endif
}
