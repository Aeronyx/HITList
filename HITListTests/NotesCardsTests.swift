import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

#if os(macOS)
import AppKit

/// The description where people meet it on the Mac: the whole app in a window of the test, its cards opened, keys handed to that window
/// (round 44, brief 232). George's own case first: Return in a description is a new line, and nothing else.
@MainActor
final class NotesCardsTests: XCTestCase {
    private var container: ModelContainer!
    private var window: NSWindow!
    private var controllers: [PopoutController] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try container.mainContext.fetch(FetchDescriptor<TaskItem>()) { container.mainContext.delete(model) }
        try container.mainContext.save()
        let before = Set(PopoutController.live.map(ObjectIdentifier.init))
        let controller = NSHostingController(rootView: ContentView().preferredColorScheme(.dark).font(HITType.body).modelContainer(container))
        controller.sizingOptions = []
        window = NSWindow(contentRect: NSRect(x: -6000, y: 200, width: 1120, height: 740), styleMask: [.titled, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setFrame(NSRect(x: -6000, y: 200, width: 1120, height: 740), display: true)
        window.makeKeyAndOrderFront(nil)
        EventLoop.wait(0.8)
        controllers = PopoutController.live.filter { !before.contains(ObjectIdentifier($0)) }
    }

    override func tearDown() async throws {
        controllers.forEach { $0.closeAll() }
        EventLoop.wait(0.3)
        window?.contentViewController = nil
        window?.orderOut(nil)
        window?.close()
        window = nil
        container = nil
        controllers = []
    }

    private func wait(_ seconds: TimeInterval, until done: () -> Bool) {
        for _ in 0..<Int(seconds / 0.05) where !done() { EventLoop.wait(0.05) }
    }

    private func field() throws -> NotesNSTextView {
        func first(in view: NSView) -> NotesNSTextView? { (view as? NotesNSTextView) ?? view.subviews.lazy.compactMap { first(in: $0) }.first }
        var found: NotesNSTextView?
        wait(3) { found = window.contentView.flatMap(first); return found != nil }
        return try XCTUnwrap(found, "the description")
    }

    private func press(_ characters: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                     isARepeat: false, keyCode: code)!
        if !(flags.contains(.command) && window.performKeyEquivalent(with: event)) { window.sendEvent(event) }
        EventLoop.wait(0.01)
    }

    private func type(_ words: String) { for letter in words { press(String(letter)) } }

    func testTheEditorsDescription() throws {
        let task = TaskItem(title: "Pack for the trip", notes: "Bring:")
        container.mainContext.insert(task)
        try container.mainContext.save()
        controllers.forEach { $0.open(task) }
        let field = try field()
        window.makeFirstResponder(field)
        press("\r", code: 36)
        type("- milk")
        press("\r", code: 36)
        EventLoop.wait(0.2)
        XCTAssertEqual(field.string, "Bring:\n•\tmilk\n•\t")
        XCTAssertEqual(field.selectedRange().length, 0, "nothing is highlighted")
        XCTAssertTrue(window.firstResponder === field)
        XCTAssertEqual(task.notes, "Bring:", "typing waits for Confirm")
        XCTAssertTrue(controllers.allSatisfy(\.state.isTaskOpen), "and the card is open")
        press("\r", code: 36, .command)
        wait(3) { task.notes != "Bring:" }
        XCTAssertEqual(task.notes, "Bring:\n- milk", "⌘Return saves, without the empty item")
    }

    /// Esc as the keyboard sends it to the description, and nothing else that might hear it (the ×'s own shortcut is asked before the text, in a
    /// window as in the tests that try it): the card asks before it drops what was typed, then closes; with nothing typed it closes at once.
    func testEscapeFromTheDescriptionIsTheCards() throws {
        let task = TaskItem(title: "Pack for the trip", notes: "Bring:")
        container.mainContext.insert(task)
        try container.mainContext.save()
        for typing in [" milk", ""] {
            controllers.forEach { $0.open(task) }
            EventLoop.wait(0.5)
            window.makeFirstResponder(try field())
            type(typing)
            EventLoop.wait(0.2)
            press("\u{1B}", code: 53)
            EventLoop.wait(0.5)
            if !typing.isEmpty {
                XCTAssertTrue(controllers.allSatisfy(\.state.isTaskOpen), "it asks first")
                press("\u{1B}", code: 53)
            }
            wait(2) { controllers.contains { !$0.state.isTaskOpen } }
            XCTAssertTrue(controllers.contains { !$0.state.isTaskOpen }, "\(typing.debugDescription): closed")
            XCTAssertEqual(task.notes, "Bring:", "and what was typed is dropped")
            controllers.forEach { $0.closeAll() }
            EventLoop.wait(0.5)
        }
    }

    func testQuickAddsDescription() throws {
        for popouts in controllers {
            popouts.openQuickAdd(.inbox)
            var draft = QuickAddDraft(context: .inbox, text: "Walk")
            draft.reveal(.description)
            popouts.state.quickAdd.map { QuickAddDraftStore.save(draft, card: $0.id, to: popouts.draftDefaults) }
            EventLoop.wait(0.8)
        }
        let field = try field()
        window.makeFirstResponder(field)
        type("one")
        press("\r", code: 36)
        type("two")
        press("b", code: 11, .command)
        type("bold")
        EventLoop.wait(0.2)
        XCTAssertEqual(field.string, "one\ntwobold")
        func tasks() -> [TaskItem] { (try? container.mainContext.fetch(FetchDescriptor<TaskItem>())) ?? [] }
        XCTAssertEqual(tasks().count, 0, "Return adds nothing from here")
        press("\r", code: 36, .command)
        wait(3) { !tasks().isEmpty }
        XCTAssertEqual(tasks().map(\.title), ["Walk"])
        XCTAssertEqual(tasks().first?.notes, "one\ntwo**bold**")
    }
}
#endif
