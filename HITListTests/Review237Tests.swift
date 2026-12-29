#if os(macOS)
import XCTest
import AppKit
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// The review of brief 237 (round 44): what a person can still do to a spoken and a pasted task. Each test failed on fd84c90c.
@MainActor
final class Review237Tests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var defaults: UserDefaults!
    private var suite = ""
    private var popouts: PopoutController!
    private var road: (@MainActor ([String]) -> SpeechSource)!
    private var heard: [SpeechListenerTests.HandSpeech] = []
    private var window: NSWindow?
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        try context.save()
        suite = "review-237-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter(), sharedRows: SharedRows(store: { nil }))
        popouts.soloLifetime = .seconds(60)
        road = SpeechListener.road
        SpeechListener.road = { [unowned self] _ in
            let speech = SpeechListenerTests.HandSpeech()
            self.heard.append(speech)
            return speech
        }
        QuickAddClipboard.name = .init("hitlist-tests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        popouts.closeAll()
        window?.contentView = nil
        window?.close()
        window = nil
        SpeechListener.road = road
        QuickAddClipboard.name = .general
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
    }

    // MARK: The window

    private func open(_ view: some View, size: CGSize) throws -> HighlightNSTextView {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: 200), size: size), styleMask: [.titled], backing: .buffered,
                              defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: view.environment(popouts).modelContainer(container).preferredColorScheme(.dark)
            .frame(width: size.width, height: size.height))
        window.makeKeyAndOrderFront(nil)
        self.window = window
        EventLoop.wait(0.8)
        let field = try field()
        window.makeFirstResponder(field)
        EventLoop.wait(0.1)
        return field
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        (view as? V).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    private func field() throws -> HighlightNSTextView {
        try XCTUnwrap(views(HighlightNSTextView.self, in: XCTUnwrap(window?.contentView)).first)
    }

    /// The panel of ⌘N over an empty window.
    private func openPanel() throws -> HighlightNSTextView {
        popouts.openQuickAdd(.inbox)
        return try open(Color.black.popoutHost(popouts, style: .panel), size: CGSize(width: 900, height: 600))
    }

    private func type(_ text: String, in field: HighlightNSTextView) { field.insertText(text, replacementRange: field.selectedRange()) }

    private func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window?.sendEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
        }
    }

    private func click(at point: NSPoint) {
        guard let window else { return }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                pressure: type == .leftMouseUp ? 0 : 1)!)
            EventLoop.wait(0.03)
        }
    }

    private func titles() throws -> [String] { try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).map(\.title) }

    /// Listens by the road of the pill, without looking for it: the card's listener is its own, so the pill is clicked.
    private func clickThePill(_ metrics: QuickAddPopout.Metrics, card: NSRect) {
        click(at: NSPoint(x: card.maxX - metrics.sides - ConfirmPill.width / 2, y: card.minY + metrics.bottom + ConfirmPill.height / 2))
    }

    private struct CardProbe: NSViewRepresentable {
        final class ProbeView: NSView {}
        func makeNSView(context: Context) -> ProbeView { ProbeView() }
        func updateNSView(_ view: ProbeView, context: Context) {}
    }

    /// A card alone, spoken to.
    private func openCard(onDraftChange: @escaping (Bool) -> Void = { _ in }) throws -> HighlightNSTextView {
        try open(QuickAddPopout(context: .inbox, style: .inline, onClose: {}, onDraftChange: onDraftChange)
            .background(CardProbe()).frame(width: 560).padding(20)
            .frame(maxHeight: .infinity, alignment: .top), size: CGSize(width: 600, height: 300))
    }

    private func speak(_ words: String) throws -> SpeechListenerTests.HandSpeech {
        let probe = try XCTUnwrap(views(CardProbe.ProbeView.self, in: XCTUnwrap(window?.contentView)).first)
        clickThePill(.inline, card: probe.convert(probe.bounds, to: nil))
        EventLoop.wait(0.1)
        let speech = try XCTUnwrap(heard.last, "the pill was not hit")
        speech.out.yield(.listening)
        speech.out.yield(.words(words))
        EventLoop.wait(0.3)
        return speech
    }

    // MARK: Pasted lines are something in the card

    /// Three lines wait for an answer, and whoever holds the card is told that it is empty: a click or a tap beside it, or × of the card
    /// around it, puts it away with the lines and no question.
    func testPastedLinesAreContentOfTheCard() throws {
        var told: [Bool] = []
        let field = try openCard { told.append($0) }
        XCTAssertEqual(told.last, false)
        type("Milk\nEggs\nBread", in: field)
        EventLoop.wait(0.5)
        XCTAssertEqual(field.string, "", "the lines wait for an answer")
        XCTAssertEqual(told.last, true, "“tapping away asks Discard whenever the card has any content”")
    }

    // MARK: Words on their way

    /// Return while it listens, and the next task begun before the last words are there.
    func testReturnThenTheNextTaskTyped() throws {
        let field = try openCard()
        let speech = try speak("Buy milk")
        XCTAssertEqual(field.string, "Buy milk")
        key("\r", 36)
        EventLoop.wait(0.1)
        type("E", in: field)
        type("ggs", in: field)
        EventLoop.wait(0.1)
        speech.out.yield(.words("Buy milk"))
        speech.out.finish()
        EventLoop.wait(0.5)
        XCTAssertEqual(try titles(), ["Buy milk"], "Return adds the task")
        XCTAssertEqual(field.string, "Eggs")
    }

    /// Return while it listens and Escape after it, as after a typed task: the task is added and an empty card asks "Discard this task?".
    func testReturnThenEscapeAsksNothing() throws {
        popouts.openQuickAdd(.inbox, placement: .inline("list"))
        let field = try open(VStack { InlineAddRow(context: .inbox, key: "list").fixedSize(horizontal: false, vertical: true).background(CardProbe()).frame(width: 560); Spacer() }
            .popoutHost(popouts, style: .panel), size: CGSize(width: 700, height: 400))
        let probe = try XCTUnwrap(views(CardProbe.ProbeView.self, in: XCTUnwrap(window?.contentView)).first)
        var card = probe.convert(probe.bounds, to: nil)
        card = card.insetBy(dx: 0, dy: HITSpacing.xs)
        clickThePill(.inline, card: card)
        EventLoop.wait(0.1)
        let speech = try XCTUnwrap(heard.last, "the pill was not hit")
        speech.out.yield(.listening)
        speech.out.yield(.words("Buy milk"))
        EventLoop.wait(0.3)
        let height = probe.bounds.height
        key("\r", 36)
        EventLoop.wait(0.05)
        key("\u{1b}", 53)
        EventLoop.wait(0.2)
        speech.out.finish()
        EventLoop.wait(1)
        XCTAssertEqual(try titles(), ["Buy milk"])
        XCTAssertEqual(field.string, "")
        if popouts.state.quickAdd != nil {
            XCTAssertEqual(probe.bounds.height, height, accuracy: 1, "an empty card asks “Discard this task?”")
        }
    }

    /// A list pasted while it listens: the question comes, and the last words take it away again.
    func testTheLastWordsLeaveTheQuestion() throws {
        var hasQuestion: [Bool] = []
        let field = try openCard()
        let probe = try XCTUnwrap(views(CardProbe.ProbeView.self, in: XCTUnwrap(window?.contentView)).first)
        let resting = probe.bounds.height
        let speech = try speak("Groceries")
        type("Milk\nEggs\nBread", in: field)
        EventLoop.wait(0.4)
        hasQuestion.append(probe.bounds.height > resting + 20)
        speech.out.yield(.words("Groceries for Sam"))
        speech.out.finish()
        EventLoop.wait(0.5)
        hasQuestion.append(probe.bounds.height > resting + 20)
        XCTAssertEqual(hasQuestion, [true, true], "the pasted lines are gone without an answer, and the title says “\(field.string)”")
    }

    /// A double click on stop: "speaking never adds the task by itself".
    func testADoubleClickOnStopDoesNotAdd() throws {
        _ = try openCard()
        let speech = try speak("Buy milk")
        let probe = try XCTUnwrap(views(CardProbe.ProbeView.self, in: XCTUnwrap(window?.contentView)).first)
        let card = probe.convert(probe.bounds, to: nil)
        clickThePill(.inline, card: card)
        EventLoop.wait(0.05)
        clickThePill(.inline, card: card)
        EventLoop.wait(0.1)
        speech.out.yield(.words("Buy milk tomorrow"))
        speech.out.finish()
        EventLoop.wait(0.5)
        XCTAssertEqual(try titles(), [])
    }

    // MARK: ⌘Z

    /// The toast offers "Undo (⌘Z)" beside a card that keeps the keyboard.
    func testCommandZTakesPastedTasksBack() throws {
        let field = try openPanel()
        type("Milk\nEggs\nBread", in: field)
        EventLoop.wait(0.4)
        key("\r", 36)
        EventLoop.wait(0.5)
        XCTAssertEqual(try titles().count, 3)
        XCTAssertNotNil(popouts.addedToast)
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window?.windowNumber ?? 0, context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                     isARepeat: false, keyCode: 6)!
        _ = window?.performKeyEquivalent(with: event)
        EventLoop.wait(0.4)
        XCTAssertEqual(try titles(), [])
    }
}
#endif
