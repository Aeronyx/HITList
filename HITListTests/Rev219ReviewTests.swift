import XCTest
import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif
@testable import HITList

/// Review of brief 219 (round 41): orders of events that try to break the toasts' swipe and "Added to … · Open". A test
/// that fails here is a finding (named in the reviewer's report).
@MainActor
final class Rev219ReviewTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var suite = ""
    private static var kept: [ModelContainer] = []

    override func setUp() async throws {
        container = ModelContainerFactory.preview()
        suite = "rev219-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        Self.kept.append(container)
        container = nil
    }

    private var context: ModelContext { container.mainContext }

    private func controller(center: NotificationCenter = NotificationCenter(), rows: SharedRows? = nil) -> PopoutController {
        PopoutController(draftDefaults: defaults, center: center, sharedRows: rows ?? SharedRows(store: { nil }))
    }

    private func task(_ title: String) -> TaskItem {
        let task = TaskItem(title: title)
        context.insert(task)
        try? context.save()
        return task
    }

    // MARK: The iPhone's wait for the card to go (0.3 s)

    /// `testOneThatWaitsGivesWay` says a completion in that moment means the new task's toast never shows. A move does; a
    /// completion's toast (`showToast`, and a list's, which calls `dismissSoloToast`) finds nothing to dismiss, and the new
    /// task's then shows on top of it: two toasts in one place.
    func testACompletionWhileItWaitsLeavesOneToast() async throws {
        let popouts = controller()
        let a = task("A"), b = task("B")
        popouts.showAdded(.task(a.id), to: "Inbox", after: .milliseconds(80))
        popouts.showToast(CompletedTask(id: b.id, title: "B", revert: .uncomplete))
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(popouts.toast.isVisible, "the completion's toast is there, with its Undo")
        XCTAssertNil(popouts.addedToast, "one toast at a time: the one that was waiting gives way")
    }

    /// The next card opened in that moment (⌘N from a keyboard; the "+" comes back as the card goes).
    func testTheNextCardWhileItWaitsTakesItDown() async throws {
        let popouts = controller()
        popouts.showAdded(.task(task("A").id), to: "Inbox", after: .milliseconds(80))
        popouts.openQuickAdd(.inbox)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(popouts.state.isFloatingQuickAddOpen)
        XCTAssertNil(popouts.addedToast, "the next card is up: the last one's toast does not come up over it")
    }

    /// Another person's account takes the device in that moment: the first one's Group must not come up.
    func testAnotherAccountWhileItWaitsTakesItDown() async throws {
        let popouts = controller()
        popouts.showAdded(.task(task("A").id), to: "Private Group", after: .milliseconds(80))
        popouts.accountDidSwitch()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(popouts.addedToast)
    }

    #if os(iOS)
    // MARK: Its words beside the "+"

    /// "Added to Inbox · Open", the shortest thing the new toast says and what it says most, has to fit beside the "+" of an
    /// iPhone 16 (393 pt) at every ordinary text size; the accessibility sizes have two lines.
    func testAddedToInboxIsWholeBesideThePlusAtEveryOrdinarySize() {
        let insets = PopoutHost.phoneToastInsets
        let room = 393 - insets.leading - insets.trailing
        for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .xxxLarge] {
            let toast = CompletionToast(message: "Added to Inbox", symbol: "plus.circle.fill", action: "Open", onUndo: {})
                .fixedSize().environment(\.dynamicTypeSize, size)
            let width = UIHostingController(rootView: toast).sizeThatFits(in: CGSize(width: 2000, height: 200)).width
            XCTAssertLessThanOrEqual(width, room, "\(size): \(width) pt of words in \(room): cut to \"Added to In…\"")
        }
    }
    #endif

    #if os(macOS)
    // MARK: The Mac's windows

    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// A window that answers as the key window does: the test host is never the active app. (A `TapGesture` hears nothing in a
    /// hosted window all the same, so "keep editing" is tested on the iPad: `Rev219ToastUITests`.)
    final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        override var canBecomeKey: Bool { true }
    }

    private func keyWindow<V: View>(_ root: V, size: CGSize = CGSize(width: 900, height: 600)) -> (NSWindow, NSHostingView<V>) {
        let window = KeyWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.titled],
                               backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        spin(0.3)
        return (window, host)
    }

    private func close(_ window: NSWindow) {
        window.contentView = nil
        spin(0.05)
        window.orderOut(nil)
        window.close()
    }

    /// `point` from the top left of `host`.
    private func location(_ host: NSView, _ point: CGPoint) -> NSPoint {
        host.convert(host.isFlipped ? point : CGPoint(x: point.x, y: host.bounds.height - point.y), to: nil)
    }

    private func mouse(_ type: NSEvent.EventType, _ window: NSWindow, _ host: NSView, _ point: CGPoint) {
        let event = NSEvent.mouseEvent(with: type, location: location(host, point), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        window.sendEvent(event)
        spin(0.02)
    }

    private func click(_ window: NSWindow, _ host: NSView, _ point: CGPoint) {
        mouse(.leftMouseDown, window, host, point)
        mouse(.leftMouseUp, window, host, point)
        spin(0.2)
    }

    private func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        for sub in view.subviews { if let found = textView(in: sub) { return found } }
        return nil
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// The toast's middle, from the top left: its trackpad reader has the pill's frame.
    private func toastCentre(in host: NSView) throws -> CGPoint {
        let reader = try XCTUnwrap(views(TrackpadSwipeView.self, in: host).last, "a toast is up")
        let frame = reader.convert(reader.bounds, to: host)
        return CGPoint(x: frame.midX, y: host.isFlipped ? frame.midY : host.bounds.height - frame.midY)
    }

    // MARK: A card with something typed in it is never closed by one tap

    private func type(_ words: String, _ window: NSWindow, _ host: NSView, return submits: Bool = false) throws {
        let title = try XCTUnwrap(textView(in: host))
        title.insertText(words, replacementRange: title.selectedRange())
        spin(0.2)
        guard submits else { return }
        window.makeFirstResponder(title)
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: window.windowNumber, context: nil, characters: "\r",
                                          charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        spin(0.5)
    }

    /// Adds "Buy milk" in the open card with Return, types the next task, clicks the toast. What is left of the typing.
    private func addTypeAndOpen(_ window: NSWindow, _ host: NSView, _ popouts: PopoutController) throws -> String? {
        try type("Buy milk", window, host, return: true)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TaskItem>()).map(\.title), ["Buy milk"], "added")
        XCTAssertEqual(popouts.addedToast?.message, "Added to Inbox", "and its toast is up")
        try type("Call the plumber about the leak", window, host)
        let card = try XCTUnwrap(popouts.state.quickAdd?.id)
        XCTAssertEqual(QuickAddDraftStore.draft(for: card, from: defaults)?.text, "Call the plumber about the leak")
        click(window, host, try toastCentre(in: host))
        spin(0.4)
        return QuickAddDraftStore.draft(for: card, from: defaults)?.text
    }

    /// A list's inline "Add task" card (the Mac): a task added from it, the next one typed, then Open on the toast. The
    /// panel asks Discard first; this card is closed at once and what was typed is gone.
    func testOpenAsksBeforeLosingWhatIsTypedInAListsCard() throws {
        let popouts = controller()
        let key = "list"
        popouts.openQuickAdd(.inbox, placement: .inline(key))
        let (window, host) = keyWindow(List { InlineAddRow(context: .inbox, key: key) }
            .popoutHost(popouts, style: .panel)
            .environment(popouts).modelContainer(container).preferredColorScheme(.dark))
        defer { popouts.closeAll(); close(window) }
        spin(0.4)
        XCTAssertEqual(try addTypeAndOpen(window, host, popouts), "Call the plumber about the leak",
                       "one click on Open must not throw the next task's typing away")
        XCTAssertTrue(popouts.state.isInlineOpen(key), "the card stays and asks; instead \(popouts.task?.title ?? "nothing") is open")
    }

    /// The same on Upcoming's board, whose own rule is that a click elsewhere with something typed asks first.
    func testOpenAsksBeforeLosingWhatIsTypedInTheBoardsCard() throws {
        let popouts = controller()
        let today = Calendar.current.startOfDay(for: Date())
        let key = BoardInlineAdd.key(for: today)
        popouts.openQuickAdd(.day(today), placement: .inline(key))
        let board = UpcomingBoardModel<UpcomingView.Entry>(items: [], window: UpcomingWindow(), now: Date(), showOverdue: false)
        let (window, host) = keyWindow(UpcomingBoard(board: board, window: .constant(UpcomingWindow()), now: Date())
            .popoutHost(popouts, style: .panel)
            .environment(popouts).modelContainer(container).preferredColorScheme(.dark))
        defer { popouts.closeAll(); close(window) }
        spin(0.4)
        XCTAssertEqual(try addTypeAndOpen(window, host, popouts), "Call the plumber about the leak",
                       "one click on Open must not throw the next task's typing away")
        XCTAssertTrue(popouts.state.isInlineOpen(key), "the card stays and asks; instead \(popouts.task?.title ?? "nothing") is open")
    }

    /// The panel, for comparison: Open asks and keeps the typing.
    func testThePanelAsksAndKeepsTheTyping() throws {
        let popouts = controller()
        let (window, host) = panel(popouts)
        defer { popouts.closeAll(); close(window) }
        XCTAssertEqual(try addTypeAndOpen(window, host, popouts), "Call the plumber about the leak")
        XCTAssertTrue(popouts.state.isFloatingQuickAddOpen, "the panel stays and asks")
        XCTAssertNil(popouts.task)
    }

    private func panel(_ popouts: PopoutController) -> (NSWindow, NSView) {
        popouts.openQuickAdd(.inbox)
        let (window, host) = keyWindow(Color.clear.frame(width: 900, height: 600)
            .popoutHost(popouts, style: .panel)
            .environment(popouts).modelContainer(container).preferredColorScheme(.dark))
        spin(0.4)
        return (window, host)
    }

    private func escape(_ window: NSWindow) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                     charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
        spin(0.4)
    }

    /// The panel's "Discard" hangs over its top edge, in its middle.
    private var discard: CGPoint { CGPoint(x: 450, y: 600 * 0.18 - 10 - 30) }

    /// Open, then Discard: the first task opens and the typing is gone.
    func testDiscardAfterOpenOpensTheTask() throws {
        let popouts = controller()
        let (window, host) = panel(popouts)
        defer { popouts.closeAll(); close(window) }
        _ = try addTypeAndOpen(window, host, popouts)
        XCTAssertNil(popouts.task, "it asks first")
        click(window, host, discard)
        spin(0.4)
        XCTAssertEqual(popouts.task?.title, "Buy milk")
        XCTAssertFalse(popouts.state.isQuickAddOpen)
        XCTAssertNil(QuickAddDraftStore.load(from: defaults), "nothing left to come back at the next launch")
    }

    /// Open, then Escape at the question, as one cancels a question: the typing is not thrown away by that one key (or, if
    /// Escape means Discard here as it does after ×, the task that was asked for opens, as it does on Discard).
    func testEscapeAtOpensQuestionDoesNotLoseBoth() throws {
        let popouts = controller()
        let (window, host) = panel(popouts)
        defer { popouts.closeAll(); close(window) }
        _ = try addTypeAndOpen(window, host, popouts)
        XCTAssertTrue(popouts.state.isFloatingQuickAddOpen, "it asks")
        spin(0.4)
        escape(window)
        XCTAssertTrue(popouts.state.isFloatingQuickAddOpen || popouts.task != nil,
                      "one Escape threw the typing away and opened nothing")
    }

    /// "Added to Inbox" must be where the task is. A Flipboard switch typed in the card is not in the Inbox: it is on the
    /// Flipboard and in no list.
    func testTheToastNamesWhereTheTaskIs() throws {
        let popouts = controller()
        let (window, host) = panel(popouts)
        defer { popouts.closeAll(); close(window) }
        try type("Floss every day @Flipboard", window, host, return: true)
        let made = try XCTUnwrap(try context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertTrue(Flipboard.isMember(made), "a switch")
        XCTAssertFalse(TaskOrdering.isInInbox(made), "and in no list")
        XCTAssertNotEqual(popouts.addedToast?.message, "Added to Inbox", "it is not in the Inbox")
    }

    // MARK: The keyboard after a swipe

    /// The panel stays open for the next task: a click-drag on the toast sends it away and the title keeps the keyboard.
    func testTheTitleKeepsTheKeyboardAfterTheToastIsDraggedAway() throws {
        let popouts = controller()
        let milk = task("Buy milk")
        let (window, host) = panel(popouts)
        defer { popouts.closeAll(); close(window) }
        spin(0.2)
        let title = try XCTUnwrap(textView(in: host))
        XCTAssertTrue(window.firstResponder === title, "\(String(describing: window.firstResponder))")
        popouts.showAdded(.task(milk.id), to: "Inbox")
        spin(0.5)
        let centre = try toastCentre(in: host)
        mouse(.leftMouseDown, window, host, centre)
        for step in 1...8 { mouse(.leftMouseDragged, window, host, CGPoint(x: centre.x - CGFloat(step) * 14, y: centre.y)) }
        mouse(.leftMouseUp, window, host, CGPoint(x: centre.x - 112, y: centre.y))
        spin(0.4)
        XCTAssertNil(popouts.addedToast, "sent away")
        XCTAssertNil(popouts.task, "and nothing opened")
        XCTAssertTrue(popouts.state.isFloatingQuickAddOpen, "the panel is still there")
        XCTAssertTrue(window.firstResponder === textView(in: host), "the title still has the keyboard: \(String(describing: window.firstResponder))")
    }

    // MARK: Two fingers on the trackpad

    /// A scroll event as the trackpad sends it.
    final class Scroll: NSEvent {
        var inWindow: NSWindow?
        var at = NSPoint.zero
        var part: NSEvent.Phase = []
        var glide: NSEvent.Phase = []
        var dx: CGFloat = 0, dy: CGFloat = 0
        var time: TimeInterval = 0
        override var type: NSEvent.EventType { .scrollWheel }
        override var window: NSWindow? { inWindow }
        override var locationInWindow: NSPoint { at }
        override var phase: NSEvent.Phase { part }
        override var momentumPhase: NSEvent.Phase { glide }
        override var scrollingDeltaX: CGFloat { dx }
        override var scrollingDeltaY: CGFloat { dy }
        override var hasPreciseScrollingDeltas: Bool { true }
        override var isDirectionInvertedFromDevice: Bool { true }
        override var timestamp: TimeInterval { time }
    }

    private func scroll(_ window: NSWindow, at point: NSPoint, _ phase: NSEvent.Phase, _ dx: CGFloat, _ dy: CGFloat,
                        time: TimeInterval, momentum: NSEvent.Phase = []) -> Scroll {
        let event = Scroll()
        event.inWindow = window
        event.at = point
        event.part = phase
        event.glide = momentum
        event.dx = dx
        event.dy = dy
        event.time = time
        return event
    }

    private final class Heard { var moved: [CGSize] = [], ended = 0, cancelled = 0 }

    private func reader() -> (NSWindow, TrackpadSwipeView, Heard) {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = TrackpadSwipeView(frame: NSRect(x: 380, y: 16, width: 200, height: 48))
        let heard = Heard()
        view.onChange = { heard.moved.append($0) }
        view.onEnd = { _, _ in heard.ended += 1 }
        view.onCancel = { heard.cancelled += 1 }
        window.contentView?.addSubview(view)
        return (window, view, heard)
    }

    /// A short slow swipe over the toast that comes back (the fingers stopped before they lifted, so no momentum follows). The
    /// toast goes on calling itself the owner of whatever comes next, wherever it began: two fingers over anything that is
    /// not a scroll view of AppKit's (which follows a gesture itself once it has its first event), and every wheel click.
    func testAfterASwipeThatCameBackAScrollElsewhereIsNotTheToasts() {
        let (window, view, heard) = reader()
        defer { window.close() }
        let over = NSPoint(x: 480, y: 40), elsewhere = NSPoint(x: 150, y: 250)
        XCTAssertTrue(view.takes(scroll(window, at: over, .began, 3, 0, time: 1)))
        XCTAssertTrue(view.takes(scroll(window, at: over, .changed, 9, 0, time: 1.1)))
        XCTAssertTrue(view.takes(scroll(window, at: over, .ended, 0, 0, time: 1.6)))
        XCTAssertEqual(heard.ended, 1)
        let moves = heard.moved.count

        XCTAssertFalse(view.takes(scroll(window, at: elsewhere, .began, 0, -6, time: 2)), "a new scroll, begun elsewhere")
        XCTAssertFalse(view.takes(scroll(window, at: elsewhere, .changed, 0, -30, time: 2.02)), "not the toast's")
        XCTAssertFalse(view.takes(scroll(window, at: elsewhere, .ended, 0, 0, time: 2.06)))
        XCTAssertFalse(view.takes(scroll(window, at: elsewhere, [], 0, -30, time: 3)), "a wheel's click")
        XCTAssertEqual(heard.moved.count, moves, "the toast does not move for a scroll elsewhere")
        XCTAssertEqual(heard.ended, 1, "nor is it sent away by one")
    }

    /// Two fingers put down on the toast and lifted, having slipped two points: that is no swipe. (The first event's speed is
    /// its movement over 4 ms, whatever the time was, so 2 points read as 500 a second and carry 90.)
    func testABrushOfTwoPointsIsNotASwipe() {
        for slipped in [2.0, 3.0] {
            var swipe = TrackpadSwipe()
            _ = swipe.handle(phase: .began, momentum: [], delta: CGSize(width: slipped, height: 0), time: 1)
            guard case .ended(let translation, let predicted) = swipe.handle(phase: .ended, momentum: [], delta: .zero, time: 1.05)
            else { return XCTFail("ended") }
            XCTAssertEqual(CompletionMotion.toastSwipe(translation: translation, predicted: predicted), .stay,
                           "\(slipped) pt in 50 ms is about \(Int(slipped / 0.05)) pt a second; it was read as \(Int((predicted.width - translation.width) / TrackpadSwipe.carry))")
        }
    }
    #endif
}

#if os(macOS)
/// The Mac's real windows under real scroll events (brief 219's review): what reaches the list and the board beneath a
/// toast, and what is left behind when it has gone.
@MainActor
final class Rev219ScrollTests: XCTestCase {
    private static var kept: [ModelContainer] = []

    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private func keyWindow<V: View>(_ root: V, size: CGSize) -> (NSWindow, NSHostingView<V>) {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFront(nil)
        spin(0.4)
        return (window, host)
    }

    private func close(_ window: NSWindow) {
        window.contentView = nil
        spin(0.05)
        window.orderOut(nil)
        window.close()
    }

    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    /// A pixel scroll as the window server sends it. `phase`: 1 began, 2 changed, 4 ended; `momentum`: 1 begin, 2 continue,
    /// 3 end.
    static func wheel(_ window: NSWindow, at point: NSPoint, dx: Int32, dy: Int32, phase: Int64 = 0, momentum: Int64 = 0) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
        let screen = window.convertPoint(toScreen: point)
        cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.height ?? 0) - screen.y)
        cg.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1_000_000_000)
        cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        cg.setIntegerValueField(CGEventField(rawValue: 51)!, value: Int64(window.windowNumber))
        // The place in the window, which the window server writes beside the one on the screen (from its top left).
        typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") {
            unsafeBitCast(symbol, to: SetWindowLocation.self)(cg, CGPoint(x: point.x, y: window.frame.height - point.y))
        }
        return NSEvent(cgEvent: cg)!
    }

    private func wheel(_ window: NSWindow, at point: NSPoint, dx: Int32, dy: Int32, phase: Int64 = 0, momentum: Int64 = 0) -> NSEvent {
        Self.wheel(window, at: point, dx: dx, dy: dy, phase: phase, momentum: momentum)
    }

    private func post(_ event: NSEvent) { NSApp.postEvent(event, atStart: false) }

    /// Turns the app's own event loop.
    private func pump(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    @Observable final class Model {
        var message: String?
        var undone = 0
        var dismissed = 0
    }

    private struct ListProbe: View {
        let model: Model
        var body: some View {
            List(0..<200, id: \.self) { Text("Row \($0)") }
                .completionToast(model.message, onUndo: { model.undone += 1; model.message = nil },
                                 onDismiss: { model.dismissed += 1; withAnimation(HITMotion.exit) { model.message = nil } })
        }
    }

    /// What a synthetic event looks like once AppKit has it: the ground the tests below stand on.
    func testTheSyntheticScrollIsWhatATrackpadSends() throws {
        let (window, _) = keyWindow(Color.clear.frame(width: 300, height: 200), size: CGSize(width: 300, height: 200))
        defer { close(window) }
        let event = wheel(window, at: NSPoint(x: 40, y: 50), dx: 12, dy: 0, phase: 1)
        XCTAssertEqual(event.locationInWindow.x, 40, accuracy: 1)
        XCTAssertEqual(event.locationInWindow.y, 50, accuracy: 1)
        XCTAssertEqual(event.phase, .began)
        XCTAssertEqual(event.scrollingDeltaX, 12, accuracy: 0.01)
        XCTAssertTrue(event.window === window)
        XCTAssertEqual(event.timestamp, ProcessInfo.processInfo.systemUptime, accuracy: 1)
        var heard = 0
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { heard += 1; return $0 }
        NSApp.sendEvent(event)
        NSEvent.removeMonitor(monitor!)
        XCTAssertEqual(heard, 1, "a local monitor hears what NSApp sends")
    }

    /// "A scroll up or down over a toast still scrolls the list under it": with a wheel's clicks and with two fingers.
    func testAScrollOverTheToastMovesTheList() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let size = CGSize(width: 640, height: 420)
        let (window, host) = keyWindow(ListProbe(model: model).environment(popouts).frame(width: 640, height: 420), size: size)
        defer { close(window) }
        let scroll = try XCTUnwrap(views(NSScrollView.self, in: host).first)
        func y() -> CGFloat { scroll.contentView.bounds.origin.y }
        /// How far the list goes for five wheel clicks at `point`, and for one two-finger scroll there.
        func moves(at point: NSPoint) -> (wheel: CGFloat, fingers: CGFloat) {
            let start = y()
            for _ in 0..<5 { NSApp.sendEvent(wheel(window, at: point, dx: 0, dy: -20)); spin(0.03) }
            spin(0.3)
            let middle = y()
            // Through the app's queue: a scroll view follows two fingers by taking the events that follow the first itself.
            post(wheel(window, at: point, dx: 0, dy: -6, phase: 1))
            for _ in 0..<8 { post(wheel(window, at: point, dx: 0, dy: -20, phase: 2)) }
            post(wheel(window, at: point, dx: 0, dy: 0, phase: 4))
            pump(0.4)
            return (middle - start, y() - middle)
        }
        // Where the toast will be, before it is.
        let place = NSPoint(x: 540, y: 40)
        let without = moves(at: place)
        XCTAssertGreaterThan(without.wheel, 50, "the harness scrolls the list")
        XCTAssertGreaterThan(without.fingers, 50, "the harness scrolls the list")

        model.message = "Completed ‘Water the plants’"
        spin(0.6)
        let reader = try XCTUnwrap(views(TrackpadSwipeView.self, in: host).first, "the toast is up")
        XCTAssertTrue(reader.convert(reader.bounds, to: nil).contains(place), "the toast is there")
        let over = moves(at: place)
        XCTAssertGreaterThan(over.wheel, 50, "a wheel over the toast scrolls the list under it")
        XCTAssertGreaterThan(over.fingers, 50, "two fingers up over the toast scroll the list under it")
        XCTAssertNotNil(model.message, "and the toast stays")
    }

    /// That is not new: the released toast's shape (0.9.23), a button with a drag on it and nothing listening, held a scroll too.
    func testTheReleasedToastHeldAScrollToo() throws {
        struct Old: View {
            let shown: Bool
            var body: some View {
                List(0..<200, id: \.self) { Text("Row \($0)") }
                    .overlay(alignment: .bottomTrailing) {
                        if shown {
                            Button {} label: {
                                Text("Completed ‘Water the plants’ · Undo").padding(.horizontal, 18).frame(height: 48)
                                    .background(Color.gray, in: Capsule()).contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .highPriorityGesture(DragGesture(minimumDistance: 8))
                            .padding(16)
                        }
                    }
            }
        }
        let size = CGSize(width: 640, height: 420)
        let (window, host) = keyWindow(Old(shown: true).frame(width: 640, height: 420), size: size)
        defer { close(window) }
        let scroll = try XCTUnwrap(views(NSScrollView.self, in: host).first)
        let start = scroll.contentView.bounds.origin.y
        for _ in 0..<5 { NSApp.sendEvent(wheel(window, at: NSPoint(x: 540, y: 40), dx: 0, dy: -20)); spin(0.03) }
        spin(0.3)
        XCTAssertEqual(scroll.contentView.bounds.origin.y, start, accuracy: 0.5)
    }

    /// A short swipe on the toast that comes back (the fingers stopped before they lifted, so no glide follows).
    private func shortSwipe(_ window: NSWindow, at over: NSPoint) {
        NSApp.sendEvent(wheel(window, at: over, dx: 3, dy: 0, phase: 1)); spin(0.1)
        NSApp.sendEvent(wheel(window, at: over, dx: 6, dy: 0, phase: 2)); spin(0.4)
        NSApp.sendEvent(wheel(window, at: over, dx: 0, dy: 0, phase: 4)); spin(0.4)
    }

    /// After it, two fingers up the list's rows scroll the list (its scroll view follows the fingers itself, so the toast's
    /// monitor never hears the rest) and the toast stays.
    func testTwoFingersScrollTheListAfterAShortSwipeOnTheToast() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let (window, host) = keyWindow(ListProbe(model: model).environment(popouts).frame(width: 640, height: 420),
                                       size: CGSize(width: 640, height: 420))
        defer { close(window) }
        model.message = "Completed ‘Water the plants’"
        spin(0.6)
        let scroll = try XCTUnwrap(views(NSScrollView.self, in: host).first)
        shortSwipe(window, at: NSPoint(x: 540, y: 40))
        XCTAssertNotNil(model.message, "too short: the toast came back")
        let start = scroll.contentView.bounds.origin.y, rows = NSPoint(x: 200, y: 250)
        post(wheel(window, at: rows, dx: 0, dy: -6, phase: 1))
        for _ in 0..<8 { post(wheel(window, at: rows, dx: 0, dy: -20, phase: 2)) }
        post(wheel(window, at: rows, dx: 0, dy: 0, phase: 4))
        pump(0.4)
        XCTAssertGreaterThan(scroll.contentView.bounds.origin.y - start, 50)
        XCTAssertNotNil(model.message)
    }

    /// After it, a mouse's wheel over the rows: "a wheel's clicks … are always the list's".
    func testAWheelScrollsTheListAfterAShortSwipeOnTheToast() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let (window, host) = keyWindow(ListProbe(model: model).environment(popouts).frame(width: 640, height: 420),
                                       size: CGSize(width: 640, height: 420))
        defer { close(window) }
        model.message = "Completed ‘Water the plants’"
        spin(0.6)
        let scroll = try XCTUnwrap(views(NSScrollView.self, in: host).first)
        shortSwipe(window, at: NSPoint(x: 540, y: 40))
        XCTAssertNotNil(model.message, "too short: the toast came back")
        let start = scroll.contentView.bounds.origin.y
        for _ in 0..<5 { NSApp.sendEvent(wheel(window, at: NSPoint(x: 200, y: 250), dx: 0, dy: -20)); spin(0.03) }
        spin(0.3)
        XCTAssertGreaterThan(scroll.contentView.bounds.origin.y - start, 50, "the wheel moved the list \(scroll.contentView.bounds.origin.y - start)")
    }

    private struct BoardProbe: View {
        let model: Model
        var body: some View {
            ScrollView(.horizontal) {
                HStack { ForEach(0..<60, id: \.self) { Text("Day \($0)").frame(width: 120, height: 380).border(.gray) } }
            }
            .completionToast(model.message, onUndo: { model.undone += 1; model.message = nil },
                             onDismiss: { model.dismissed += 1; withAnimation(HITMotion.exit) { model.message = nil } })
        }
    }

    /// A flick sideways on the toast over something that scrolls sideways (Upcoming's board): the toast goes, and the glide
    /// that follows the fingers for the next second is not the board's.
    func testTheGlideAfterAFlickDoesNotScrollTheBoard() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let size = CGSize(width: 640, height: 420)
        let (window, host) = keyWindow(BoardProbe(model: model).environment(popouts).frame(width: 640, height: 420), size: size)
        defer { close(window) }
        model.message = "Completed ‘Water the plants’"
        spin(0.6)
        let scroll = try XCTUnwrap(views(NSScrollView.self, in: host).first)
        let reader = try XCTUnwrap(views(TrackpadSwipeView.self, in: host).first, "the toast is up")
        let over = reader.convert(NSPoint(x: reader.bounds.midX, y: reader.bounds.midY), to: nil)
        func x() -> CGFloat { scroll.contentView.bounds.origin.x }
        let start = x()
        NSApp.sendEvent(wheel(window, at: over, dx: -8, dy: 0, phase: 1)); spin(0.012)
        for _ in 0..<5 { NSApp.sendEvent(wheel(window, at: over, dx: -24, dy: 0, phase: 2)); spin(0.012) }
        NSApp.sendEvent(wheel(window, at: over, dx: 0, dy: 0, phase: 4)); spin(0.012)
        XCTAssertEqual(model.dismissed, 1, "the flick sent it away")
        XCTAssertEqual(x(), start, accuracy: 0.5, "and the board did not move")
        var glide: Int32 = -40
        NSApp.sendEvent(wheel(window, at: over, dx: glide, dy: 0, momentum: 1))
        for _ in 0..<60 {
            spin(0.012)
            glide = Int32(Double(glide) * 0.95)
            NSApp.sendEvent(wheel(window, at: over, dx: min(glide, -1), dy: 0, momentum: 2))
        }
        NSApp.sendEvent(wheel(window, at: over, dx: 0, dy: 0, momentum: 3))
        spin(0.3)
        XCTAssertEqual(x(), start, accuracy: 1, "the board stands still for the toast's glide")
    }

    /// Nothing is left listening once the toast has gone: by its time, by a swipe, with its window.
    func testNoMonitorOutlivesTheToast() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        let size = CGSize(width: 640, height: 420)
        let (window, host) = keyWindow(ListProbe(model: model).environment(popouts).frame(width: 640, height: 420), size: size)
        XCTAssertTrue(views(TrackpadSwipeView.self, in: host).isEmpty, "none before")
        model.message = "Completed ‘Water the plants’"
        spin(0.6)
        weak var first = views(TrackpadSwipeView.self, in: host).first
        XCTAssertNotNil(first)
        func listens(_ view: TrackpadSwipeView?) -> Bool {
            guard let view else { return false }
            return Mirror(reflecting: view).children.first { $0.label == "monitor" }.map { "\($0.value)" != "nil" } ?? true
        }
        XCTAssertTrue(listens(first))
        model.message = nil
        spin(0.8)
        XCTAssertTrue(views(TrackpadSwipeView.self, in: host).isEmpty)
        XCTAssertFalse(listens(first), "the monitor went with the toast")
        model.message = "Completed ‘Call Sam’"
        spin(0.6)
        weak var second = views(TrackpadSwipeView.self, in: host).first
        XCTAssertTrue(listens(second))
        close(window)
        spin(0.3)
        XCTAssertFalse(listens(second), "and with its window")
    }

    // MARK: Every monitor put up is taken down

    /// Counts `NSEvent`'s local monitors as they are put up and taken down, by standing in for the two class methods.
    private final class Monitors {
        nonisolated(unsafe) static var up = 0
        nonisolated(unsafe) static var down = 0

        static func counting(_ body: () throws -> Void) rethrows {
            let type: AnyClass = object_getClass(NSEvent.self)!
            let add = class_getInstanceMethod(type, NSSelectorFromString("addLocalMonitorForEventsMatchingMask:handler:"))!
            let remove = class_getInstanceMethod(type, NSSelectorFromString("removeMonitor:"))!
            typealias Add = @convention(c) (AnyObject, Selector, UInt64, Any) -> Any?
            typealias Remove = @convention(c) (AnyObject, Selector, Any) -> Void
            let oldAdd = method_getImplementation(add), oldRemove = method_getImplementation(remove)
            let callAdd = unsafeBitCast(oldAdd, to: Add.self), callRemove = unsafeBitCast(oldRemove, to: Remove.self)
            let newAdd: @convention(block) (AnyObject, UInt64, Any) -> Any? = { me, mask, handler in
                if mask == NSEvent.EventTypeMask.scrollWheel.rawValue { up += 1 }
                return callAdd(me, NSSelectorFromString("addLocalMonitorForEventsMatchingMask:handler:"), mask, handler)
            }
            let newRemove: @convention(block) (AnyObject, Any) -> Void = { me, monitor in
                down += 1
                callRemove(me, NSSelectorFromString("removeMonitor:"), monitor)
            }
            method_setImplementation(add, imp_implementationWithBlock(newAdd))
            method_setImplementation(remove, imp_implementationWithBlock(newRemove))
            defer {
                method_setImplementation(add, oldAdd)
                method_setImplementation(remove, oldRemove)
            }
            up = 0
            down = 0
            try body()
        }
    }

    /// Add to Calendar's toast on the Mac lives in a panel of its own, which is ordered out and let go with the toast still
    /// in it (`CalendarNoticeWindow.hide`).
    func testTheCalendarPanelTakesItsMonitorWithIt() throws {
        Monitors.counting {
            autoreleasepool {
                let toast = CalendarNoticeToast(notice: .init(id: 1, kind: .added(eventID: "x"), message: "Added to Work"), onUndo: {}, onDismiss: {})
                    .padding(16)
                var panel: NSPanel? = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                let host = NSHostingView(rootView: toast)
                panel?.contentView = host
                panel?.setFrame(NSRect(x: -4000, y: -4000, width: host.fittingSize.width, height: host.fittingSize.height), display: true)
                panel?.orderFront(nil)
                spin(0.4)
                XCTAssertEqual(Monitors.up, 1, "the toast listens")
                // As `hide` does.
                panel?.orderOut(nil)
                panel = nil
            }
            spin(0.6)
        }
        XCTAssertEqual(Monitors.down, Monitors.up, "its monitor went with it")
    }

    /// A window closed with a toast up.
    func testAClosedWindowTakesItsMonitorWithIt() throws {
        let popouts = PopoutController(draftDefaults: UserDefaults(suiteName: "rev219-\(UUID())")!, center: NotificationCenter())
        let model = Model()
        Monitors.counting {
            autoreleasepool {
                var window: NSWindow? = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 420), styleMask: [.titled, .closable],
                                                 backing: .buffered, defer: false)
                window?.isReleasedWhenClosed = false
                window?.contentView = NSHostingView(rootView: ListProbe(model: model).environment(popouts))
                window?.orderFront(nil)
                spin(0.3)
                model.message = "Completed ‘Water the plants’"
                spin(0.6)
                window?.close()
                window = nil
            }
            spin(0.6)
        }
        XCTAssertGreaterThan(Monitors.up, 0)
        // AppKit takes one of its own down with a window, so at least as many.
        XCTAssertGreaterThanOrEqual(Monitors.down, Monitors.up, "its monitor went with it")
    }
}
#endif

#if os(macOS)
/// Review Inbox on the Mac with its new toast (brief 219's review): what a swipe, a click, ⌘Z and a quick second delete do
/// to the tasks.
@MainActor
final class Rev219InboxReviewTests: XCTestCase {
    private var container: ModelContainer!
    private static var kept: [ModelContainer] = []
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws { container = ModelContainerFactory.preview() }
    override func tearDown() async throws { Self.kept.append(container); container = nil }

    private func spin(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
    }

    private func titles() -> [String] {
        ((try? context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []).map(\.title)
    }

    private func open(_ names: [String]) throws -> (NSWindow, NSView) {
        let start = Date().addingTimeInterval(-1000)
        for (index, name) in names.enumerated() {
            let task = TaskItem(title: name)
            task.createdAt = start.addingTimeInterval(Double(index))
            context.insert(task)
        }
        try context.save()
        let size = CGSize(width: 560, height: 660)
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: InboxProcessView(selectedTask: .constant(nil)).modelContainer(container)
            .preferredColorScheme(.dark))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        spin(0.5)
        return (window, host)
    }

    private func close(_ window: NSWindow) {
        window.contentView = nil
        spin(0.05)
        window.orderOut(nil)
        window.close()
    }

    private func key(_ window: NSWindow, _ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: window.windowNumber, context: nil, characters: characters,
                                     charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        XCTAssertTrue(window.performKeyEquivalent(with: event), "the review takes the key")
    }

    private func backspace(_ window: NSWindow) { key(window, "\u{8}", 51) }

    private func readers(in view: NSView) -> [TrackpadSwipeView] {
        (view as? TrackpadSwipeView).map { [$0] } ?? view.subviews.flatMap { readers(in: $0) }
    }

    private func mouse(_ type: NSEvent.EventType, _ window: NSWindow, _ point: NSPoint) {
        window.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                            pressure: type == .leftMouseUp ? 0 : 1)!)
        spin(0.015)
    }

    private func middle(_ reader: TrackpadSwipeView) -> NSPoint {
        reader.convert(NSPoint(x: reader.bounds.midX, y: reader.bounds.midY), to: nil)
    }

    func testCommandZAndAClickAnywhereOnThePillBringItBack() throws {
        let (window, host) = try open(["Alpha", "Beta", "Gamma"])
        defer { close(window) }
        backspace(window)
        spin(0.6)
        XCTAssertEqual(readers(in: host).count, 1, "the toast")
        key(window, "z", 6, .command)
        spin(0.6)
        XCTAssertEqual(readers(in: host).count, 0, "⌘Z: the toast is done")
        spin(5.2)
        XCTAssertEqual(titles(), ["Alpha", "Beta", "Gamma"], "nothing deleted")
        backspace(window)
        spin(0.6)
        let reader = try XCTUnwrap(readers(in: host).first)
        let frame = reader.convert(reader.bounds, to: nil)
        // Its left end, on the trash can: until 0.9.23 only the word Undo took a click.
        mouse(.leftMouseDown, window, NSPoint(x: frame.minX + 24, y: frame.midY))
        mouse(.leftMouseUp, window, NSPoint(x: frame.minX + 24, y: frame.midY))
        spin(5.4)
        XCTAssertEqual(titles(), ["Alpha", "Beta", "Gamma"], "nothing deleted")
    }

    /// A drag on the toast makes that delete at once, and only that one.
    func testADragMakesThatDeleteAndNoOther() throws {
        let (window, host) = try open(["Alpha", "Beta", "Gamma"])
        defer { close(window) }
        backspace(window)
        spin(0.6)
        XCTAssertEqual(titles(), ["Alpha", "Beta", "Gamma"], "not yet")
        let point = middle(try XCTUnwrap(readers(in: host).first))
        mouse(.leftMouseDown, window, point)
        for step in 1...8 { mouse(.leftMouseDragged, window, NSPoint(x: point.x + CGFloat(step) * 14, y: point.y)) }
        mouse(.leftMouseUp, window, NSPoint(x: point.x + 112, y: point.y))
        spin(0.5)
        XCTAssertEqual(titles(), ["Beta", "Gamma"], "made at once")
        XCTAssertTrue(readers(in: host).isEmpty)
        spin(5.4)
        XCTAssertEqual(titles(), ["Beta", "Gamma"], "and nothing more")
    }

    /// Deleting the next one while the toast is in the hand: whose toast is sent away on letting go?
    func testLettingGoAfterTheNextDeleteKeepsTheNextOnesUndo() throws {
        let (window, host) = try open(["Alpha", "Beta", "Gamma"])
        defer { close(window) }
        backspace(window)
        spin(0.6)
        let point = middle(try XCTUnwrap(readers(in: host).first))
        mouse(.leftMouseDown, window, point)
        for step in 1...8 { mouse(.leftMouseDragged, window, NSPoint(x: point.x + CGFloat(step) * 14, y: point.y)) }
        backspace(window)
        spin(0.3)
        XCTAssertEqual(titles(), ["Beta", "Gamma"], "the first is made, the second waits")
        mouse(.leftMouseUp, window, NSPoint(x: point.x + 112, y: point.y))
        spin(0.5)
        XCTAssertEqual(titles(), ["Beta", "Gamma"], "Beta's Undo was never seen, let alone sent away")
    }

    /// The window's picture, and how much of the accent blue ("Undo") is in it.
    private func picture(_ window: NSWindow, _ host: NSView, _ name: String) throws -> Int {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        var found = 0
        // The bottom 90 points, where only the toast has any.
        let top = rep.pixelsHigh - Int(90 * CGFloat(rep.pixelsHigh) / host.bounds.height)
        for y in stride(from: top, to: rep.pixelsHigh, by: 1) {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if c.blueComponent > 0.75, c.blueComponent - c.redComponent > 0.3 { found += 1 }
            }
        }
        return found
    }

    /// The next delete right after a toast was sent away (while it is still flying off): its own toast must be seen.
    func testTheNextDeletesToastIsSeenAfterOneWasSentAway() throws {
        let (window, host) = try open((1...16).map { "Task \($0)" })
        defer { close(window) }
        for wait in [0.0, 0.05, 0.1, 0.15, 0.2, 0.3, 0.45] {
            // Each time from the beginning: no toast up.
            spin(0.3)
            backspace(window)
            spin(0.7)
            let usual = try picture(window, host, "219 mac review toast")
            XCTAssertGreaterThan(usual, 30, "the word Undo")
            let left = titles().count
            let point = middle(try XCTUnwrap(readers(in: host).last))
            mouse(.leftMouseDown, window, point)
            for step in 1...6 { mouse(.leftMouseDragged, window, NSPoint(x: point.x + CGFloat(step) * 20, y: point.y)) }
            window.sendEvent(NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: point.x + 120, y: point.y), modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!)
            if wait > 0 { spin(wait) }
            XCTAssertEqual(titles().count, left - 1, "sent away: that delete is made")
            backspace(window)
            spin(0.8)
            let seen = try picture(window, host, "219 mac review toast after \(Int(wait * 1000)) ms")
            XCTAssertGreaterThan(seen, usual / 2, "\(wait) s after one was sent away, the next one's Undo can be seen")
            spin(5)
            XCTAssertTrue(readers(in: host).isEmpty)
        }
    }

    // MARK: Two fingers

    /// A pixel scroll as the window server sends it (`Rev219ScrollTests.wheel`).
    private func fingers(_ window: NSWindow, at point: NSPoint, dx: Int32, dy: Int32, phase: Int64) {
        NSApp.sendEvent(Rev219ScrollTests.wheel(window, at: point, dx: dx, dy: dy, phase: phase))
    }

    /// A short swipe on the toast that comes back, then two fingers over the card above it (which scrolls nothing): the delete
    /// still waits, and can be undone.
    func testTwoFingersOverTheCardAfterAShortSwipeDoNotMakeTheDelete() throws {
        let (window, host) = try open(["Alpha", "Beta", "Gamma"])
        defer { close(window) }
        backspace(window)
        spin(0.6)
        let point = middle(try XCTUnwrap(readers(in: host).first))
        fingers(window, at: point, dx: 3, dy: 0, phase: 1); spin(0.1)
        fingers(window, at: point, dx: 6, dy: 0, phase: 2); spin(0.4)
        fingers(window, at: point, dx: 0, dy: 0, phase: 4); spin(0.4)
        XCTAssertEqual(titles(), ["Alpha", "Beta", "Gamma"], "too short: it came back and the delete still waits")
        XCTAssertEqual(readers(in: host).count, 1)

        let card = NSPoint(x: 280, y: 400)
        fingers(window, at: card, dx: 0, dy: -8, phase: 1); spin(0.016)
        for _ in 0..<4 { fingers(window, at: card, dx: 0, dy: -24, phase: 2); spin(0.016) }
        fingers(window, at: card, dx: 0, dy: 0, phase: 4)
        spin(0.5)
        XCTAssertEqual(titles(), ["Alpha", "Beta", "Gamma"], "two fingers over the card must not delete Alpha for good")
        XCTAssertEqual(readers(in: host).count, 1, "nor take its Undo away")
    }

    /// Two fingers set down on the toast that slip two points and lift: no swipe, no delete.
    func testABrushOfTwoFingersDoesNotMakeTheDelete() throws {
        let (window, host) = try open(["Alpha", "Beta"])
        defer { close(window) }
        backspace(window)
        spin(0.6)
        let point = middle(try XCTUnwrap(readers(in: host).first))
        fingers(window, at: point, dx: 2, dy: 0, phase: 1); spin(0.04)
        fingers(window, at: point, dx: 0, dy: 0, phase: 4)
        spin(0.5)
        XCTAssertEqual(titles(), ["Alpha", "Beta"], "two points of slip deleted Alpha for good")
        XCTAssertEqual(readers(in: host).count, 1, "and took its Undo away")
    }
}
#endif
