import XCTest
import SwiftUI
import SwiftData
import HITListCore
#if os(macOS)
import AppKit
#endif
@testable import HITList

/// Brief 219 (George, 2026-12-26): "adding a task should pop up a small toast like the one in the screenshot in case the
/// user wants to edit it shortly after adding it", and "a tap/click should trigger the undo, but a swipe outwards should
/// just send it away".
@MainActor
final class AddedToastTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        container = try ModelContainerFactory.preview()
        suite = "added-toast-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        container = nil
    }

    private var context: ModelContext { container.mainContext }

    private func controller(lifetime: Duration = .seconds(30)) -> PopoutController {
        let popouts = PopoutController(draftDefaults: defaults, center: NotificationCenter())
        popouts.soloLifetime = lifetime
        return popouts
    }

    private func task(_ title: String) -> TaskItem {
        let task = TaskItem(title: title)
        context.insert(task)
        try? context.save()
        return task
    }

    private func wait(_ seconds: TimeInterval = 3, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testAddedToItsGroupAndOpenOpensIt() async throws {
        let popouts = controller()
        let milk = task("Buy milk")
        popouts.showAdded(.task(milk.id), to: "Groceries")
        await wait { popouts.addedToast != nil }
        let shown = try XCTUnwrap(popouts.addedToast)
        XCTAssertEqual(shown.message, "Added to Groceries")
        popouts.open(shown.added, in: context)
        XCTAssertEqual(popouts.task?.id, milk.id, "its editor")
        XCTAssertNil(popouts.addedToast, "and the toast is done")
    }

    /// A window closed with a card open and the toast up: its controller goes with it, or Update and Restart would wait for a
    /// card nobody can see (`PopoutController.isAnyCardOpen`).
    func testAWindowClosedUnderItsToastIsLetGo() async throws {
        var popouts: PopoutController? = controller()
        popouts?.showAdded(.task(task("Buy milk").id), to: "Inbox")
        await wait { popouts?.addedToast != nil }
        let left: () -> PopoutController? = { [weak popouts] in popouts }
        popouts = nil
        await wait { left() == nil }
        XCTAssertNil(left())
    }

    func testItGoesByItselfAndByASwipe() async throws {
        let popouts = controller(lifetime: .milliseconds(120))
        popouts.showAdded(.task(task("A").id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        XCTAssertNotNil(popouts.addedToast)
        await wait { popouts.addedToast == nil }
        XCTAssertNil(popouts.addedToast, "gone after its lifetime")

        let other = controller()
        other.showAdded(.task(task("B").id), to: "Inbox")
        await wait { other.addedToast != nil }
        other.dismissSoloToast()
        XCTAssertNil(other.addedToast)
        XCTAssertNil(other.task, "a swipe opens nothing")
    }

    /// The next task's toast takes the last one's place, and stays its whole time.
    func testTwoInARowShowTheSecond() async throws {
        let popouts = controller(lifetime: .milliseconds(400))
        let a = task("A"), b = task("B")
        popouts.showAdded(.task(a.id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        try? await Task.sleep(for: .milliseconds(250))
        // Its own time is longer than the test: on a busy Mac a quarter of a second can take a whole one.
        popouts.soloLifetime = .seconds(60)
        popouts.showAdded(.task(b.id), to: "Inbox")
        await wait { popouts.addedToast?.added == .task(b.id) }
        XCTAssertEqual(popouts.addedToast?.added, .task(b.id))
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(popouts.addedToast?.added, .task(b.id), "the first one's timer does not take the second one down")
    }

    /// One toast at a time, both ways round, a move's and a completion's.
    func testOneToastAtATime() async throws {
        let popouts = controller()
        let a = task("A")
        popouts.showToast(CompletedTask(id: a.id, title: "A", revert: .uncomplete))
        let lists = popouts.soloGeneration
        popouts.showAdded(.task(a.id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        XCTAssertFalse(popouts.toast.isVisible, "the completion's went")
        XCTAssertGreaterThan(popouts.soloGeneration, lists, "and the lists hear of it")
        popouts.showToast(CompletedTask(id: a.id, title: "A", revert: .uncomplete))
        XCTAssertNil(popouts.addedToast)

        popouts.showAdded(.task(a.id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        XCTAssertNotNil(popouts.move(a, to: Date().addingTimeInterval(86_400), in: context))
        XCTAssertNotNil(popouts.moveToast)
        XCTAssertNil(popouts.addedToast)
        popouts.showAdded(.task(a.id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        XCTAssertNil(popouts.moveToast)
    }

    /// iPhone: it waits for the card to go. Something else happening meanwhile (a completion, the next card) means it
    /// never shows.
    func testOneThatWaitsGivesWay() async throws {
        let popouts = controller()
        let a = task("A")
        popouts.showAdded(.task(a.id), to: "Inbox", after: .milliseconds(80))
        XCTAssertNil(popouts.addedToast, "not yet")
        _ = popouts.move(a, to: Date().addingTimeInterval(86_400), in: context)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(popouts.addedToast)
        XCTAssertNotNil(popouts.moveToast)

        popouts.showAdded(.task(a.id), to: "Inbox", after: .milliseconds(80))
        popouts.openQuickAdd(.inbox)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(popouts.addedToast, "never over the next card")

        popouts.showAdded(.task(a.id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        popouts.openQuickAdd(.inbox)
        XCTAssertNil(popouts.addedToast, "the next card takes the last one's toast down")
    }

    /// Opened from its own row, or another task opened: the toast has nothing left to offer.
    func testAnyEditorTakesItDown() async throws {
        let popouts = controller()
        let a = task("A"), b = task("B")
        popouts.showAdded(.task(a.id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        popouts.open(b)
        XCTAssertNil(popouts.addedToast)
        XCTAssertEqual(popouts.task?.id, b.id)
    }

    // MARK: The next task begun (the Mac's card stays open)

    /// Something typed or picked in the card, or a chip's card open: the last task's toast goes, and one still waiting never
    /// shows. So Open never has a card with typing in it to close.
    func testTheNextTaskTakesItDown() async throws {
        for placement in [PopoutState.Placement.floating, .inline("list"), .inline("board-1")] {
            let popouts = controller()
            let a = task("A"), b = task("B")
            popouts.openQuickAdd(.inbox, placement: placement)
            let card = try XCTUnwrap(popouts.state.quickAdd?.id)
            popouts.showAdded(.task(a.id), to: "Inbox")
            await wait { popouts.addedToast != nil }
            popouts.nextTask(isBegun: false)
            XCTAssertNotNil(popouts.addedToast, "\(placement): the empty card leaves it")
            popouts.nextTask(isBegun: true)
            XCTAssertNil(popouts.addedToast, "\(placement): the first letter takes it down")

            popouts.open(.task(a.id), in: context)
            XCTAssertNil(popouts.task, "\(placement): a card with the next task begun is not closed for it")
            XCTAssertEqual(popouts.state.quickAdd?.id, card)

            popouts.showAdded(.task(b.id), to: "Inbox")
            await wait { popouts.addedToast != nil }
            XCTAssertNotNil(popouts.addedToast, "\(placement): that one added too, its own toast")
            popouts.showAdded(.task(b.id), to: "Inbox", after: .milliseconds(60))
            popouts.nextTask(isBegun: true)
            try? await Task.sleep(for: .milliseconds(200))
            XCTAssertNil(popouts.addedToast, "\(placement): begun while it waited")
            popouts.closeAll()
        }
    }

    func testOpenWithAnEmptyCardJustOpens() async throws {
        let popouts = controller()
        let a = task("A")
        popouts.openQuickAdd(.inbox)
        popouts.open(.task(a.id), in: context)
        XCTAssertEqual(popouts.task?.id, a.id)
        XCTAssertNil(popouts.state.quickAdd, "the empty card gives way")
    }

    // MARK: Clear of the inline card

    /// At the foot of a long list the inline card reaches into the toast's corner: the toast stands above it. Anywhere else it
    /// keeps its place.
    func testItStandsAboveACardInItsCorner() {
        let toast = CGRect(x: 800, y: 576, width: 184, height: 48)
        XCTAssertEqual(KeepsClearOfCard.lift(toast, over: nil), 0)
        XCTAssertEqual(KeepsClearOfCard.lift(toast, over: CGRect(x: 268, y: 200, width: 704, height: 150)), 0, "a card higher up")
        XCTAssertEqual(KeepsClearOfCard.lift(toast, over: CGRect(x: 268, y: 466, width: 500, height: 150)), 0, "a card beside it")
        let card = CGRect(x: 268, y: 466, width: 704, height: 150)
        let lift = KeepsClearOfCard.lift(toast, over: card)
        XCTAssertEqual(toast.offsetBy(dx: 0, dy: -lift).maxY, card.minY - HITSpacing.s, "a gap above the card")
        let tall = KeepsClearOfCard.lift(toast, over: CGRect(x: 268, y: 40, width: 704, height: 560))
        XCTAssertEqual(toast.minY - tall, KeepsClearOfCard.top, "never into the window's top")
        XCTAssertEqual(KeepsClearOfCard.lift(.zero, over: card), 0, "not measured yet")
    }

    func testATaskGoneMeanwhileOpensNothing() async throws {
        let popouts = controller()
        let a = task("A"), id = a.id
        popouts.showAdded(.task(id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        context.delete(a)
        try context.save()
        popouts.open(.task(id), in: context)
        XCTAssertNil(popouts.task)
        XCTAssertNil(popouts.addedToast)
    }

    func testAnotherPersonsAccountTakesItDown() async throws {
        let popouts = controller()
        popouts.showAdded(.task(task("Private thing").id), to: "Inbox")
        await wait { popouts.addedToast != nil }
        popouts.accountDidSwitch()
        XCTAssertNil(popouts.addedToast)
    }

    #if os(macOS)
    // MARK: Two fingers on the trackpad

    private func run(_ swipe: inout TrackpadSwipe, _ steps: [(NSEvent.Phase, CGFloat, CGFloat)], dt: TimeInterval = 0.016) -> [TrackpadSwipe.Step] {
        var time = 0.0
        return steps.map { phase, x, y in
            time += dt
            return swipe.handle(phase: phase, momentum: [], delta: CGSize(width: x, height: y), time: time)
        }
    }

    func testASwipeSidewaysIsTheToasts() {
        var swipe = TrackpadSwipe()
        let steps = run(&swipe, [(.began, 3, 0), (.changed, 20, 1), (.changed, 40, 2), (.ended, 0, 0)])
        XCTAssertEqual(steps[0], .hold, "three points say nothing yet")
        XCTAssertEqual(steps[1], .moved(CGSize(width: 23, height: 1)), "and none of them is lost")
        XCTAssertEqual(steps[2], .moved(CGSize(width: 63, height: 3)))
        guard case .ended(let translation, let predicted) = steps[3] else { return XCTFail("ended") }
        XCTAssertEqual(translation, CGSize(width: 63, height: 3))
        XCTAssertGreaterThan(predicted.width, 200, "still fast as it left: it carries")
        XCTAssertFalse(swipe.isTracking, "the fingers have gone")
        guard case .away(let fling) = CompletionMotion.toastSwipe(translation: translation, predicted: predicted) else { return XCTFail("away") }
        XCTAssertGreaterThan(fling.width, 0, "the way the fingers went")
        // The momentum that follows is the toast's too, so the list never moves for it.
        XCTAssertEqual(swipe.handle(phase: [], momentum: .began, delta: CGSize(width: 30, height: 0), time: 1), .swallow)
        XCTAssertEqual(swipe.handle(phase: [], momentum: .ended, delta: .zero, time: 1.1), .swallow)
        XCTAssertEqual(swipe.handle(phase: [], momentum: .changed, delta: .zero, time: 1.2), .pass)
    }

    func testAScrollUpOrDownIsTheLists() {
        var swipe = TrackpadSwipe()
        let steps = run(&swipe, [(.began, 1, -4), (.changed, 30, -20), (.changed, 60, -10), (.ended, 0, 0)])
        XCTAssertEqual(steps, [.hold, .pass, .pass, .pass], "it set out upwards: the list scrolls, whatever it does next")
        XCTAssertEqual(run(&swipe, [(.began, 1, 0), (.changed, 0, -12), (.changed, 0, -16), (.ended, 0, 0)]), [.hold, .pass, .pass, .pass],
                       "a point aside in the first report is not a direction")
        XCTAssertEqual(run(&swipe, [(.began, 0, -2), (.ended, 0, 0)]), [.hold, .pass], "put down and lifted")
        XCTAssertEqual(swipe.handle(phase: [], momentum: [], delta: CGSize(width: 0, height: 10), time: 2), .pass, "a wheel's click")
    }

    func testASlowShortSwipeComesBack() {
        var swipe = TrackpadSwipe()
        let steps = run(&swipe, [(.began, -2, 0), (.changed, -8, 0), (.changed, -6, 0), (.ended, 0, 0)], dt: 0.2)
        guard case .ended(let translation, let predicted) = steps[3] else { return XCTFail("ended") }
        XCTAssertEqual(CompletionMotion.toastSwipe(translation: translation, predicted: predicted), .stay)
        var other = TrackpadSwipe()
        XCTAssertEqual(run(&other, [(.began, 5, 0), (.cancelled, 0, 0)]).last, .cancelled)
    }

    /// The toast in a window: a click does what it says, a click and drag sends it away.
    func testAClickActsAndADragSendsAway() throws {
        final class Taps { var acted = 0, dismissed = 0 }
        let taps = Taps()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 420, height: 160), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CompletionToast(message: "Added to Inbox", symbol: "plus.circle.fill", action: "Open",
                                                                     answersCommandZ: false,
                                                                     onUndo: { taps.acted += 1 }, onDismiss: { taps.dismissed += 1 })
            .frame(width: 420, height: 160))
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.orderOut(nil); window.close() }
        func spin(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        spin(0.3)
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
            spin(0.02)
        }
        mouse(.leftMouseDown, 210, 80)
        mouse(.leftMouseUp, 210, 80)
        spin(0.2)
        XCTAssertEqual(taps.acted, 1, "a click opens")
        XCTAssertEqual(taps.dismissed, 0)
        mouse(.leftMouseDown, 210, 80)
        for x in stride(from: 215.0, through: 330, by: 12) { mouse(.leftMouseDragged, x, 80) }
        mouse(.leftMouseUp, 330, 80)
        spin(0.3)
        XCTAssertEqual(taps.dismissed, 1, "a drag sends it away")
        XCTAssertEqual(taps.acted, 1, "and does nothing else")
    }
    #endif
}
