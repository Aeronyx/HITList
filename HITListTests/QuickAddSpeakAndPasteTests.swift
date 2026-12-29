import XCTest
import SwiftUI
import SwiftData
import HITListCore
@testable import HITList

/// Brief 237 (round 44): the card itself, spoken to and pasted into, with a pretend microphone and a clipboard of the test's own.
@MainActor
final class QuickAddSpeakAndPasteTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var defaults: UserDefaults!
    private var suite = ""
    private var popouts: PopoutController!
    private var road: (@MainActor ([String]) -> SpeechSource)!
    /// The pretend microphones the card opened, the last one last.
    private var heard: [SpeechListenerTests.HandSpeech] = []
    private var isSaved = 0
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        for model in try context.fetch(FetchDescriptor<TaskItem>()) { context.delete(model) }
        try context.save()
        suite = "speak-paste-\(UUID().uuidString)"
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
        close()
        SpeechListener.road = road
        QuickAddClipboard.name = .general
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
    }

    private func titles() throws -> [String] { try context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)])).map(\.title) }

    private func card(_ style: QuickAddPopout.Style, docked: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: docked ? QuickAddPopout.cardRadius : HITRadius.card, style: .continuous)
        return QuickAddPopout(context: .inbox, style: style, closesAfterSave: docked, onClose: {}, onSaved: { self.isSaved += 1 })
            .background(shape.fill(Theme.surface))
            .overlay(shape.strokeBorder(Theme.separator, lineWidth: 1).allowsHitTesting(false))
            .environment(popouts).modelContainer(container)
            .preferredColorScheme(.dark).tint(Theme.accent).font(HITType.body)
    }

    // MARK: The clipboard

    func testTheClipboardIsAskedAndRead() async {
        let isEmpty = await QuickAddClipboard.hasText()
        XCTAssertFalse(isEmpty)
        #if os(iOS)
        UIPasteboard(name: QuickAddClipboard.name, create: true)?.string = "Milk\nEggs"
        #else
        NSPasteboard(name: QuickAddClipboard.name).clearContents()
        NSPasteboard(name: QuickAddClipboard.name).setString("Milk\nEggs", forType: .string)
        #endif
        let hasText = await QuickAddClipboard.hasText(), text = await QuickAddClipboard.text()
        XCTAssertTrue(hasText)
        XCTAssertEqual(text, "Milk\nEggs")
        XCTAssertNotNil(QuickAddNotice.pasteRefused.settings)
    }

    // MARK: Words put in at the caret

    @Observable final class Field {
        var text = "Buy  for Sam"
        var insertion: HighlightInsertion?
        var asked: [String] = []
        var range = NSRange(location: NSNotFound, length: 0)
        var takesLines = true
    }

    private struct FieldHost: View {
        @Bindable var model: Field
        var body: some View {
            TokenHighlightField(placeholder: "Task Name", text: $model.text, tokens: [], priority: .p4, focus: .constant(false), bordered: false,
                                onLines: { lines, range in
                                    guard PastedTasks(lines) != nil else { return false }
                                    model.asked.append(lines)
                                    model.range = range
                                    return model.takesLines
                                }, insertion: model.insertion, onSubmit: {})
                .frame(width: 300)
        }
    }

    /// "Paste" puts one line in where the caret is, over a selection, and several lines ask.
    func testWordsGoInAtTheCaret() throws {
        let model = Field()
        let field = try open(FieldHost(model: model), size: CGSize(width: 340, height: 120))
        select(field, NSRange(location: 4, length: 0))
        model.insertion = HighlightInsertion(text: "milk\n", serial: 1)
        turn(0.3)
        XCTAssertEqual(model.text, "Buy milk for Sam", "a line and its end, and no second space")
        XCTAssertEqual(shown(field), model.text)
        XCTAssertEqual(model.asked, [], "one line is nothing to ask about")

        select(field, NSRange(location: 4, length: 4))
        model.insertion = HighlightInsertion(text: "eggs", serial: 2)
        turn(0.3)
        XCTAssertEqual(model.text, "Buy eggs for Sam", "over what is selected")
        model.insertion = HighlightInsertion(text: "eggs", serial: 2)
        turn(0.2)
        XCTAssertEqual(model.text, "Buy eggs for Sam", "once")

        select(field, NSRange(location: 9, length: 0))
        model.insertion = HighlightInsertion(text: "Milk\nEggs", serial: 3)
        turn(0.3)
        XCTAssertEqual(model.asked, ["Milk\nEggs"])
        XCTAssertEqual(model.range, NSRange(location: 9, length: 0))
        XCTAssertEqual(model.text, "Buy eggs for Sam", "nothing goes in while the question stands")
        model.insertion = HighlightInsertion(text: "Milk\nEggs", serial: 4, asksAboutLines: false)
        turn(0.3)
        XCTAssertEqual(model.text, "Buy eggs Milk Eggs for Sam", "Keep as one")
        XCTAssertEqual(model.asked.count, 1)
    }

    /// ⌘V and the keyboard's Paste come by the text view's own road.
    func testSeveralLinesPastedIntoTheFieldAskItsOwner() throws {
        let model = Field()
        let field = try open(FieldHost(model: model), size: CGSize(width: 340, height: 120))
        select(field, NSRange(location: 4, length: 0))
        paste(field, "Milk\nEggs")
        turn(0.2)
        XCTAssertEqual(model.asked, ["Milk\nEggs"])
        XCTAssertEqual(model.range, NSRange(location: 4, length: 0))
        XCTAssertEqual(model.text, "Buy  for Sam")
        model.takesLines = false
        paste(field, "Milk\nEggs")
        turn(0.2)
        XCTAssertEqual(model.text, "Buy Milk Eggs for Sam", "as ever, where the owner has nothing to ask")
    }

    // MARK: The card

    func testSeveralPastedLinesWaitForAnAnswer() throws {
        let field = try open(card(.inline, docked: false).frame(width: 560).padding(20), size: CGSize(width: 600, height: 300))
        paste(field, "- [ ] Milk tomorrow\n- [ ] Eggs\n- [x] Bread")
        turn(0.4)
        XCTAssertEqual(shown(field), "", "nothing in the title yet")
        XCTAssertEqual(try titles(), [], "and nothing added")
        // Typed on: the question goes, and what was typed stays.
        paste(field, "Call mom")
        turn(0.4)
        XCTAssertEqual(shown(field), "Call mom")
        #if os(macOS)
        press(field, "\r", 36)
        XCTAssertEqual(try titles(), ["Call mom"], "Return adds what was typed, not the lines")
        #endif
    }

    #if os(macOS)
    private var window: NSWindow?

    private func close() {
        window?.contentView = nil
        window?.close()
        window = nil
    }

    private func turn(_ seconds: TimeInterval) { EventLoop.wait(seconds) }

    private func open(_ view: some View, size: CGSize) throws -> HighlightNSTextView {
        close()
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: 200), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.background)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .top).background(Theme.background))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        self.window = window
        turn(0.6)
        let field = try XCTUnwrap(views(HighlightNSTextView.self, in: host).first)
        window.makeFirstResponder(field)
        turn(0.1)
        return field
    }

    private func views<V: NSView>(_ type: V.Type, in view: NSView) -> [V] {
        (view as? V).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    private func shown(_ field: HighlightNSTextView) -> String { field.string }
    private func select(_ field: HighlightNSTextView, _ range: NSRange) { field.setSelectedRange(range); turn(0.05) }
    private func paste(_ field: HighlightNSTextView, _ text: String) { field.insertText(text, replacementRange: field.selectedRange()) }

    private func press(_ field: HighlightNSTextView, _ key: String, _ code: UInt16) {
        field.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window?.windowNumber ?? 0, context: nil, characters: key,
                                             charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
        turn(0.4)
    }

    /// A click at a place of the card, counted from its right edge and its foot, as `QuickAddPopout.Metrics` lays it out.
    private func click(right: CGFloat, foot: CGFloat, settle: TimeInterval = 0.25) throws {
        let window = try XCTUnwrap(window), host = try XCTUnwrap(window.contentView)
        let shape = try cardFrame(in: host)
        let point = NSPoint(x: shape.maxX - right, y: shape.minY + foot)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                pressure: type == .leftMouseUp ? 0 : 1)!)
            turn(0.03)
        }
        turn(settle)
    }

    /// The card's frame in the window: its title's text view stands inside the padding, and its height is what the probe behind it says.
    private func cardFrame(in host: NSView) throws -> NSRect {
        let probe = try XCTUnwrap(views(CardProbe.ProbeView.self, in: host).first)
        return probe.convert(probe.bounds, to: nil)
    }

    private struct CardProbe: NSViewRepresentable {
        final class ProbeView: NSView {}
        func makeNSView(context: Context) -> ProbeView { ProbeView() }
        func updateNSView(_ view: ProbeView, context: Context) {}
    }

    private func openCard(_ style: QuickAddPopout.Style = .inline, width: CGFloat = 560) throws -> HighlightNSTextView {
        try open(card(style, docked: false).background(CardProbe()).frame(width: width).padding(20), size: CGSize(width: width + 40, height: 300))
    }

    /// The pill's middle.
    private func clickThePill(_ metrics: QuickAddPopout.Metrics = .inline, settle: TimeInterval = 0.25) throws {
        try click(right: metrics.sides + ConfirmPill.width / 2, foot: metrics.bottom + ConfirmPill.height / 2, settle: settle)
    }

    private func speech(_ count: Int, file: StaticString = #filePath, line: UInt = #line) throws -> SpeechListenerTests.HandSpeech {
        XCTAssertEqual(heard.count, count, "times the microphone was opened", file: file, line: line)
        return try XCTUnwrap(heard.last, file: file, line: line)
    }

    func testThePillListensWritesAndNeverAddsByItself() throws {
        for (style, width, metrics) in [(QuickAddPopout.Style.inline, 560, QuickAddPopout.Metrics.inline), (.floating, 560, .panel),
                                        (.compact, 246, .compact)] as [(QuickAddPopout.Style, CGFloat, QuickAddPopout.Metrics)] {
            heard = []
            let before = try titles().count
            let field = try openCard(style, width: width)
            try clickThePill(metrics)
            let speech = try speech(1)
            speech.out.yield(.listening)
            speech.out.yield(.words("Buy milk"))
            turn(0.3)
            XCTAssertEqual(shown(field), "Buy milk", "\(style)")
            speech.last = "Buy milk tomorrow at 4 PM"
            try clickThePill(metrics)
            XCTAssertEqual(speech.finishes, 1, "a second press stops it")
            XCTAssertEqual(shown(field), "Buy milk tomorrow at 4 PM")
            XCTAssertEqual(field.highlightLayout.runs.map(\.words), ["tomorrow at 4 PM"], "lit as if typed")
            XCTAssertEqual(try titles().count, before, "nothing is added by speaking")
            turn(0.8) // the arrow rests for a moment where "stop" was (`QuickAddPill.rest`)
            try clickThePill(metrics)
            XCTAssertEqual(try titles().count, before + 1, "the pill adds it")
            XCTAssertEqual(try titles().last, "Buy milk")
            XCTAssertEqual(shown(field), "")
            XCTAssertEqual(heard.count, 1)
        }
    }

    /// A double click on Add: the second lands on what has just become the microphone.
    func testADoubleClickOnAddDoesNotListen() throws {
        let field = try openCard()
        paste(field, "Buy milk")
        turn(0.2)
        try clickThePill(settle: 0.05)
        try clickThePill(settle: 0.05)
        XCTAssertEqual(try titles(), ["Buy milk"])
        XCTAssertEqual(heard.count, 0)
        turn(0.8)
        try clickThePill()
        XCTAssertEqual(heard.count, 1, "and a moment later it does")
    }

    func testTypingStopsTheMicrophone() throws {
        let field = try openCard()
        try clickThePill()
        let speech = try speech(1)
        speech.out.yield(.listening)
        speech.out.yield(.words("Buy milk"))
        turn(0.3)
        paste(field, "s")
        turn(0.2)
        XCTAssertGreaterThan(speech.finishes, 0)
        speech.out.yield(.words("Buy milk and eggs"))
        turn(0.2)
        XCTAssertEqual(shown(field), "Buy milks")
    }

    func testTheCardGoingStopsTheMicrophone() throws {
        _ = try openCard()
        try clickThePill()
        let speech = try speech(1)
        speech.out.yield(.listening)
        turn(0.2)
        close()
        turn(0.3)
        XCTAssertGreaterThan(speech.finishes, 0)
    }

    func testReturnAddsAllAndTheToastSaysSo() throws {
        let field = try openCard()
        paste(field, "- Milk tomorrow\n- Eggs\n- Bread")
        turn(0.4)
        press(field, "\r", 36)
        XCTAssertEqual(try titles(), ["Milk", "Eggs", "Bread"])
        XCTAssertEqual(popouts.addedToast?.message, "Added 3 tasks to Inbox")
        XCTAssertEqual(isSaved, 1)
        XCTAssertEqual(shown(field), "")
        XCTAssertEqual(heard.count, 0)
        popouts.open(try XCTUnwrap(popouts.addedToast).added, in: context)
        XCTAssertEqual(try titles(), [], "Undo")
    }

    /// The two buttons at the question's foot, right to left: Add 3 tasks, Keep as one.
    func testAddAndKeepAsOneByTheMouse() throws {
        var field = try openCard()
        let foot = QuickAddPopout.Metrics.inline.bottom + HITButtonStyle.Size.small.height / 2
        paste(field, "Milk\nEggs\nBread")
        turn(0.4)
        try click(right: QuickAddPopout.Metrics.inline.sides + 30, foot: foot)
        XCTAssertEqual(try titles(), ["Milk", "Eggs", "Bread"])

        field = try openCard()
        paste(field, "Milk\nEggs\nBread")
        turn(0.4)
        try click(right: QuickAddPopout.Metrics.inline.sides + 150, foot: foot)
        XCTAssertEqual(shown(field), "Milk Eggs Bread")
        XCTAssertEqual(try titles().count, 3)
        field.undoManager?.undo()
        turn(0.2)
        XCTAssertEqual(shown(field), "", "as typing is undone")
    }

    /// Pictures of every state, on demand (`TEST_RUNNER_HITLIST_MAC_PICTURES=1`).
    func testPictures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["HITLIST_MAC_PICTURES"] != nil, "on demand")
        let lines = "- [ ] Milk\n- [ ] Call the plumber about the kitchen sink, the one that has been dripping since the summer\n- [ ] Pay rent friday\n- [ ] Bread\n- [ ] Eggs\n- [ ] Paint\n- [ ] Soap\n- [x] Rice\n- [x] Beans"
        for (name, style, width, metrics) in [("inline", .inline, 560, .inline), ("panel", .floating, 560, .panel), ("board", .compact, 246, .compact)]
            as [(String, QuickAddPopout.Style, CGFloat, QuickAddPopout.Metrics)] {
            heard = []
            let field = try openCard(style, width: width)
            try picture("\(name) 1 resting")
            try clickThePill(metrics)
            let speech = try speech(1)
            try picture("\(name) 2 opening")
            speech.out.yield(.preparing)
            turn(0.2)
            try picture("\(name) 3 getting ready")
            speech.out.yield(.listening)
            speech.out.yield(.level(0.9))
            turn(0.3)
            try picture("\(name) 4 listening")
            speech.out.yield(.words("Buy milk tomorrow at 4 PM"))
            turn(0.3)
            try picture("\(name) 5 words")
            speech.last = "Buy milk tomorrow at 4 PM"
            try clickThePill(metrics)
            try picture("\(name) 6 stopped")
            field.setSelectedRange(NSRange(location: 0, length: field.string.utf16.count))
            field.insertText("", replacementRange: field.selectedRange())
            turn(0.9)
            try clickThePill(metrics)
            heard.last?.out.finish(throwing: SpeechTrouble.refused)
            turn(0.4)
            try picture("\(name) 7 refused")
            paste(field, lines)
            turn(0.5)
            try picture("\(name) 8 several")
        }
    }

    private func picture(_ name: String) throws {
        let view = try XCTUnwrap(window?.contentView)
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let attachment = XCTAttachment(data: try XCTUnwrap(rep.representation(using: .png, properties: [:])), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #else
    private var window: UIWindow?

    private func close() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    private func turn(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func open(_ view: some View, size: CGSize) throws -> HighlightUITextView {
        close()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: CGPoint(x: 0, y: 60), size: size)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        self.window = window
        turn(0.8)
        return try XCTUnwrap(views(HighlightUITextView.self, in: window).first)
    }

    private func views<V: UIView>(_ type: V.Type, in view: UIView) -> [V] {
        (view as? V).map { [$0] } ?? [] + view.subviews.flatMap { views(type, in: $0) }
    }

    private func shown(_ field: HighlightUITextView) -> String { field.text }
    private func select(_ field: HighlightUITextView, _ range: NSRange) { field.selectedRange = range; turn(0.05) }
    private func paste(_ field: HighlightUITextView, _ text: String) {
        if field.delegate?.textView?(field, shouldChangeTextIn: field.selectedRange, replacementText: text) ?? true { field.insertText(text) }
    }
    #endif
}
