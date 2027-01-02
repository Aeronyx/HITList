#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SwiftData
import SQLite3
import HITListCore
@testable import HITList

/// The review of brief 248: adding from the Mac's card, whose answer (the empty title) now comes before the save. On a store in a file that can be
/// made to refuse, as a full disk does.
@MainActor
final class Review248AddTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var popouts: PopoutController!
    private var defaults: UserDefaults!
    private var suite = ""
    private var folder: URL!
    private var window: NSWindow!
    private var observers: [NSObjectProtocol] = []
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "Review248Add-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        container = ModelContainerFactory.open(schema: HITListSchema.schema, url: folder.appending(path: "HITList.store"), useCloudKit: false).container
        context.insert(TaskItem(title: "Kept"))
        try context.save()
        suite = "review-248-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
    }

    override func tearDown() async throws {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        popouts.closeAll()
        window?.contentView = nil
        window?.close()
        window = nil
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func sql(_ words: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(folder.appending(path: "HITList.store").path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, words, nil, nil, nil), SQLITE_OK, words)
    }
    private func refuse() { sql("create trigger no_insert before insert on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;") }
    private func allow() { sql("drop trigger no_insert;") }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { (view as? V).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) } }

    private func openCard() throws -> HighlightNSTextView {
        popouts.openQuickAdd(.inbox, placement: .inline("list"))
        let size = CGSize(width: 700, height: 500)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: 200), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let list = VStack { InlineAddRow(context: .inbox, key: "list").fixedSize(horizontal: false, vertical: true).frame(width: 560); Spacer() }
        window.contentView = NSHostingView(rootView: list.popoutHost(popouts, style: .panel).environment(popouts).modelContainer(container)
            .preferredColorScheme(.dark).frame(width: size.width, height: size.height))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        EventLoop.wait(0.8)
        let field = try XCTUnwrap(views(HighlightNSTextView.self, in: XCTUnwrap(window.contentView)).first)
        window.makeFirstResponder(field)
        EventLoop.wait(0.1)
        return field
    }

    private func key(_ characters: String, code: UInt16, repeats: Bool = false) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                              context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeats && type == .keyDown, keyCode: code)!)
        }
    }
    private func pressReturn(repeats: Bool = false) { key("\r", code: 36, repeats: repeats) }

    private func titles() throws -> [String] { try context.fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted() }

    /// Return held down, and pressed twice: one task. The next task's letters, typed before the screen has been drawn again, are the next one's.
    func testReturnHeldAndLettersOnItsHeels() throws {
        let field = try openCard()
        field.insertText("Buy milk", replacementRange: field.selectedRange())
        EventLoop.wait(0.2)
        pressReturn()
        for _ in 0..<12 { pressReturn(repeats: true) }
        field.insertText("E", replacementRange: field.selectedRange())
        field.insertText("g", replacementRange: field.selectedRange())
        EventLoop.wait(0.05)
        field.insertText("gs", replacementRange: field.selectedRange())
        EventLoop.wait(0.5)
        XCTAssertEqual(try titles(), ["Buy milk", "Kept"])
        XCTAssertEqual(field.string, "Eggs")
        XCTAssertEqual(QuickAddDraftStore.load(from: defaults)?.draft.text, "Eggs")
        pressReturn()
        EventLoop.wait(0.5)
        XCTAssertEqual(try titles(), ["Buy milk", "Eggs", "Kept"])
        XCTAssertNil(QuickAddDraftStore.load(from: defaults))
    }

    /// What is there if the app is ended at any moment: before the store has the task its words are stored, and the field is empty already.
    func testWhatIsThereAtEachMomentOfTheSave() throws {
        let field = try openCard(), defaults = try XCTUnwrap(defaults), container = try XCTUnwrap(container)
        field.insertText("Buy milk p1", replacementRange: field.selectedRange())
        EventLoop.wait(0.3)
        var moments: [String] = []
        func look(_ name: String) {
            let stored = (try? ModelContext(container).fetch(FetchDescriptor<TaskItem>()).map(\.title).sorted()) ?? []
            moments.append("\(name): field “\(field.string)”, card “\(QuickAddDraftStore.load(from: defaults)?.draft.text ?? "")”, store \(stored)")
        }
        for (name, words) in [(ModelContext.willSave, "will save"), (ModelContext.didSave, "did save")] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated { if (note.object as? ModelContext) === container.mainContext { look(words) } }
            })
        }
        pressReturn()
        look("pressed")
        XCTAssertEqual(moments, ["will save: field “”, card “Buy milk p1”, store [\"Kept\"]", "did save: field “”, card “Buy milk p1”, store [\"Buy milk\", \"Kept\"]",
                                 "pressed: field “”, card “”, store [\"Buy milk\", \"Kept\"]"])
    }

    /// Refused, and refused once more by an impatient second Return: the words are there as they were, with what had been picked, and with room one task.
    func testRefusedTwiceThenAdded() throws {
        let field = try openCard()
        field.insertText("Buy milk tomorrow p2", replacementRange: field.selectedRange())
        EventLoop.wait(0.3)
        refuse()
        pressReturn()
        pressReturn()
        EventLoop.wait(0.4)
        XCTAssertEqual(field.string, "Buy milk tomorrow p2")
        XCTAssertEqual(QuickAddDraftStore.load(from: defaults)?.draft.text, "Buy milk tomorrow p2")
        XCTAssertEqual(try titles(), ["Kept"])
        field.insertText(" @shop", replacementRange: field.selectedRange())
        EventLoop.wait(0.2)
        XCTAssertEqual(field.string, "Buy milk tomorrow p2 @shop", "the caret is at the end, as it was")
        allow()
        pressReturn()
        EventLoop.wait(0.5)
        XCTAssertEqual(try titles(), ["Buy milk", "Kept"])
        XCTAssertEqual(field.string, "")
        let milk = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == "Buy milk" })).first)
        XCTAssertEqual(milk.priority, 2)
        XCTAssertEqual(milk.labels?.map(\.name), ["shop"])
        XCTAssertEqual(popouts.addedToast?.added, .task(milk.id))
    }

    /// Several pasted lines that can't be saved: the question stays, and is answered once with room.
    func testPastedLinesRefusedThenAdded() throws {
        let field = try openCard()
        let board = NSPasteboard(name: .init("Review248-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        // By the road of ⌘V: the field asks its owner about lines.
        XCTAssertEqual(field.coordinator?.parent.onLines?("Milk\nEggs\nBread", NSRange(location: 0, length: 0)), true)
        EventLoop.wait(0.4)
        refuse()
        pressReturn()
        EventLoop.wait(0.4)
        XCTAssertEqual(try titles(), ["Kept"])
        allow()
        pressReturn()
        pressReturn()
        EventLoop.wait(0.5)
        XCTAssertEqual(try titles(), ["Bread", "Eggs", "Kept", "Milk"])
        pressReturn()
        EventLoop.wait(0.3)
        XCTAssertEqual(try titles().count, 4)
    }

    /// The list goes (a click in the sidebar) in the same moment as Return: the task is added, once, and the next card is empty.
    func testTheCardGoesWithReturn() throws {
        let field = try openCard()
        field.insertText("Buy milk", replacementRange: field.selectedRange())
        EventLoop.wait(0.2)
        pressReturn()
        popouts.closeAll()
        popouts.openQuickAdd(.today)
        EventLoop.wait(1)
        XCTAssertEqual(try titles(), ["Buy milk", "Kept"])
        XCTAssertTrue(popouts.state.isQuickAddOpen, "the next card stays")
        let next = try XCTUnwrap(views(HighlightNSTextView.self, in: XCTUnwrap(window.contentView)).first)
        XCTAssertEqual(next.string, "")
        XCTAssertNil(QuickAddDraftStore.load(from: defaults))
    }
}
#endif
