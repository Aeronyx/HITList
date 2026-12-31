#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SwiftData
import SQLite3
import HITListCore
@testable import HITList

/// Brief 247c in the Mac's own window: a spoken task on its way as its card goes, a save that fails under the card, and the row of a task
/// whose card was closed.
@MainActor
final class Review247cMacTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var defaults: UserDefaults!
    private var suite = ""
    private var popouts: PopoutController!
    private var road: (@MainActor ([String]) -> SpeechSource)!
    private var heard: [SpeechListenerTests.HandSpeech] = []
    private var window: NSWindow?
    private var folder: URL?
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        try context.save()
        suite = "review-247c-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.soloLifetime = .seconds(60)
        road = SpeechListener.road
        SpeechListener.road = { [unowned self] _ in
            let speech = SpeechListenerTests.HandSpeech()
            self.heard.append(speech)
            return speech
        }
    }

    override func tearDown() async throws {
        popouts.closeAll()
        window?.contentView = nil
        window?.close()
        window = nil
        SpeechListener.road = road
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        (view as? V).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    private struct CardProbe: NSViewRepresentable {
        final class ProbeView: NSView {}
        func makeNSView(context: Context) -> ProbeView { ProbeView() }
        func updateNSView(_ view: ProbeView, context: Context) {}
    }

    /// A list's "Add task", its card open.
    private func openCard() throws -> HighlightNSTextView {
        popouts.openQuickAdd(.inbox, placement: .inline("list"))
        let size = CGSize(width: 700, height: 400)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: 200), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        let list = VStack {
            InlineAddRow(context: .inbox, key: "list").fixedSize(horizontal: false, vertical: true).background(CardProbe()).frame(width: 560)
            Spacer()
        }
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

    private func pressReturn() {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window?.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window?.windowNumber ?? 0, context: nil, characters: "\r",
                                               charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        }
    }

    private func speak(_ words: String) throws -> SpeechListenerTests.HandSpeech {
        let window = try XCTUnwrap(window), probe = try XCTUnwrap(views(CardProbe.ProbeView.self, in: XCTUnwrap(window.contentView)).first)
        let card = probe.convert(probe.bounds, to: nil).insetBy(dx: 0, dy: HITSpacing.xs), metrics = QuickAddPopout.Metrics.inline
        let pill = NSPoint(x: card.maxX - metrics.sides - ConfirmPill.width / 2, y: card.minY + metrics.bottom + ConfirmPill.height / 2)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: pill, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                pressure: type == .leftMouseUp ? 0 : 1)!)
            EventLoop.wait(0.03)
        }
        EventLoop.wait(0.1)
        let speech = try XCTUnwrap(heard.last, "the pill was not hit")
        speech.out.yield(.listening)
        speech.out.yield(.words(words))
        EventLoop.wait(0.3)
        return speech
    }

    private func tasks() throws -> [TaskItem] { try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])) }

    // MARK: Words on their way

    /// Said, Return pressed, and on to another list before the last words are there: a typed task is in by then, and so is a spoken one.
    func testReturnThenTheCardGoesWithTheList() throws {
        let field = try openCard()
        _ = try speak("Buy milk")
        XCTAssertEqual(field.string, "Buy milk")
        pressReturn()
        EventLoop.wait(0.05)
        popouts.closeAll() // what a click in the sidebar does (`ContentView`)
        EventLoop.wait(2.5)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
    }

    /// The next task begun before the last words of this one are there: they are part of it all the same.
    func testReturnThenTheNextTaskTypedLosesNoWords() throws {
        let field = try openCard()
        let speech = try speak("Buy milk")
        pressReturn()
        EventLoop.wait(0.05)
        for letter in ["E", "g"] { field.insertText(letter, replacementRange: field.selectedRange()) }
        EventLoop.wait(0.05)
        speech.out.yield(.words("Buy milk tomorrow at 5 PM"))
        speech.out.finish()
        EventLoop.wait(0.3)
        for letter in ["g", "s"] { field.insertText(letter, replacementRange: field.selectedRange()) }
        EventLoop.wait(0.3)
        let added = try tasks()
        XCTAssertEqual(added.map(\.title), ["Buy milk"])
        XCTAssertEqual(added.first?.hasDueTime, true, "“tomorrow at 5 PM” was said before Return was pressed")
        XCTAssertEqual(field.string, "Eggs")
    }

    /// And the next one asked for as well before they come: both are added, and neither twice.
    func testReturnTheNextTaskAndReturnAgain() throws {
        let field = try openCard(), speech = try speak("Buy milk")
        pressReturn()
        EventLoop.wait(0.05)
        field.insertText("Eggs", replacementRange: field.selectedRange())
        EventLoop.wait(0.05)
        pressReturn()
        EventLoop.wait(0.1)
        speech.out.yield(.words("Buy milk"))
        speech.out.finish()
        EventLoop.wait(0.4)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk", "Eggs"])
        XCTAssertEqual(field.string, "")
    }

    /// Return before the first word is on the screen, and the next task typed at once.
    func testReturnBeforeAnyWordHasCome() throws {
        let field = try openCard()
        let speech = try speak("")
        XCTAssertEqual(field.string, "")
        pressReturn()
        EventLoop.wait(0.05)
        field.insertText("Eggs", replacementRange: field.selectedRange())
        EventLoop.wait(0.05)
        speech.out.yield(.words("Buy milk"))
        speech.out.finish()
        EventLoop.wait(0.4)
        XCTAssertEqual(try tasks().map(\.title), ["Buy milk"])
        XCTAssertEqual(field.string, "Eggs")
    }

    // MARK: A way into the app while a task is half typed

    /// The window with quick add's panel and `router`'s way in, as `ContentView` puts them round the lists.
    private func openPanel(_ router: IntentRouter) throws {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: 200, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Color.black.intentRouting(selection: .constant(nil), router: router)
            .popoutHost(popouts, style: .panel).environment(popouts).modelContainer(container).frame(width: 900, height: 600))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        EventLoop.wait(0.8)
    }

    private func title() throws -> HighlightNSTextView {
        try XCTUnwrap(views(HighlightNSTextView.self, in: XCTUnwrap(window?.contentView)).first, "quick add's title")
    }

    /// A tap on the Lock Screen's task, on a reminder or on a widget opens that task. With another half typed in quick add its words stay,
    /// and the task opens once they are added or discarded.
    func testATaskOpenedFromOutsideWaitsForTheWordsInQuickAdd() throws {
        let other = TaskItem(title: "Haircut"), router = IntentRouter()
        context.insert(other)
        try context.save()
        try openPanel(router)
        popouts.openQuickAdd(.inbox)
        EventLoop.wait(0.6)
        let field = try title()
        field.insertText("Buy mi", replacementRange: field.selectedRange())
        EventLoop.wait(0.2)
        router.open(task: other.id)
        EventLoop.wait(0.4)
        XCTAssertNil(popouts.task)
        XCTAssertEqual(try title().string, "Buy mi")
        popouts.closeQuickAdd()
        EventLoop.wait(1.2)
        XCTAssertEqual(popouts.task?.id, other.id, "asked for, and not forgotten")
        popouts.closeTask()
        EventLoop.wait(0.4)

        // With nothing typed there is nothing to wait for.
        popouts.openQuickAdd(.inbox)
        EventLoop.wait(0.6)
        router.open(task: other.id)
        EventLoop.wait(0.4)
        XCTAssertEqual(popouts.task?.id, other.id)
    }

    /// A reminder's banner tapped in the middle of a sentence in another task's card.
    func testATaskOpenedFromOutsideWaitsForTheWordsInAnEditor() throws {
        let trip = TaskItem(title: "Trip"), other = TaskItem(title: "Haircut"), router = IntentRouter()
        for task in [trip, other] { context.insert(task) }
        try context.save()
        try openPanel(router)
        popouts.open(trip)
        EventLoop.wait(0.8)
        let field = try title()
        field.insertText("Pack for the ", replacementRange: NSRange(location: 0, length: 0))
        EventLoop.wait(0.3)
        router.open(task: trip.id)
        EventLoop.wait(0.3)
        XCTAssertNil(router.request, "its own card is up")
        router.open(task: other.id)
        EventLoop.wait(0.5)
        XCTAssertEqual(popouts.task?.id, trip.id)
        XCTAssertEqual(try title().string, "Pack for the Trip")
        popouts.closeTask()
        EventLoop.wait(1.2)
        XCTAssertEqual(popouts.task?.id, other.id)
        // Nothing typed in this one.
        router.open(task: trip.id)
        EventLoop.wait(0.5)
        XCTAssertEqual(popouts.task?.id, trip.id)
    }

    /// The card somebody opens meanwhile is what they want now: what waited comes once no card is up, and never in that one's place.
    func testWhatWaitedNeverTakesThePlaceOfTheNextCard() throws {
        let trip = TaskItem(title: "Trip"), bread = TaskItem(title: "Bread"), other = TaskItem(title: "Haircut"), router = IntentRouter()
        for task in [trip, bread, other] { context.insert(task) }
        try context.save()
        try openPanel(router)
        popouts.open(trip)
        EventLoop.wait(0.8)
        try title().insertText("Pack for the ", replacementRange: NSRange(location: 0, length: 0))
        EventLoop.wait(0.3)
        router.open(task: other.id)
        EventLoop.wait(0.3)
        popouts.open(bread)
        EventLoop.wait(1.2)
        XCTAssertEqual(popouts.task?.id, bread.id)
        router.open(task: other.id)
        EventLoop.wait(0.3)
        XCTAssertEqual(popouts.task?.id, other.id, "asked for now, with nothing typed")

        popouts.open(trip)
        EventLoop.wait(0.8)
        try title().insertText("Pack for the ", replacementRange: NSRange(location: 0, length: 0))
        EventLoop.wait(0.3)
        router.open(task: other.id)
        EventLoop.wait(0.3)
        popouts.openQuickAdd(.inbox)
        EventLoop.wait(1.2)
        XCTAssertTrue(popouts.state.isQuickAddOpen)
        XCTAssertNil(popouts.task)
        // Another one right after it, while the first is still on its way out.
        popouts.closeQuickAdd()
        EventLoop.wait(0.1)
        popouts.open(bread)
        EventLoop.wait(1.2)
        XCTAssertEqual(popouts.task?.id, bread.id)
        popouts.closeTask()
        EventLoop.wait(1.2)
        XCTAssertEqual(popouts.task?.id, other.id)
    }

    /// The same when iOS has ended the app meanwhile: the card comes back first, with its words.
    func testATaskOpenedAtALaunchWaitsForTheCardThatComesBack() throws {
        let other = TaskItem(title: "Haircut"), router = IntentRouter()
        context.insert(other)
        try context.save()
        QuickAddDraftStore.save(QuickAddDraft(context: .inbox, text: "Buy mi"), card: UUID(), to: defaults)
        router.open(task: other.id)
        try openPanel(router)
        EventLoop.wait(0.4)
        XCTAssertNil(popouts.task)
        XCTAssertEqual(try title().string, "Buy mi")
        popouts.closeQuickAdd()
        EventLoop.wait(1.2)
        XCTAssertEqual(popouts.task?.id, other.id)
    }

    // MARK: A save that fails

    /// The card says that the task can't be saved and keeps its words. Return again, with room: one task.
    func testATaskThatCouldNotBeSavedIsAddedOnceAfterwards() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Review247cMac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        let file = folder.appending(path: "HITList.store")
        container = ModelContainerFactory.open(schema: HITListSchema.schema, url: file, useCloudKit: false).container
        func sql(_ words: String) {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_exec(db, words, nil, nil, nil), SQLITE_OK, words)
        }
        context.insert(TaskItem(title: "Kept"))
        try context.save()
        let field = try openCard()
        sql("create trigger no_insert before insert on ZTASKITEM begin select abs(-9223372036854775807 - 1); end;")
        field.insertText("Buy milk", replacementRange: field.selectedRange())
        EventLoop.wait(0.3)
        pressReturn()
        EventLoop.wait(0.4)
        XCTAssertEqual(field.string, "Buy milk", "it stays in the card")
        XCTAssertEqual(try tasks().map(\.title), ["Kept"], "a task that is not saved is not in the list")
        sql("drop trigger no_insert;")
        pressReturn()
        EventLoop.wait(0.4)
        XCTAssertEqual(field.string, "")
        XCTAssertEqual(try tasks().map(\.title), ["Kept", "Buy milk"])
    }
}
#endif
