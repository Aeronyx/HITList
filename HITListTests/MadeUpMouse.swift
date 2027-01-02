import Foundation
#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import HITList
#endif

extension UserDefaults {
    /// A setting for this process alone, before all others; nil takes it back. The Mac's tests run in ten processes that have the app's settings in
    /// common: what one of them writes into `standard` is in all of them at once (before 1.0.5's release the error that `QuickAddHeightTests` gives
    /// its card stood for a second in another's, and "Add task" opened a line taller). So a test writes there with this.
    static func pretend(_ value: Any?, for key: String) {
        var own = standard.volatileDomain(forName: argumentDomain)
        own[key] = value
        standard.setVolatileDomain(own, forName: argumentDomain)
    }
}

/// Made once, as the test bundle loads (its principal class, `project.yml`).
@objc(HITListTestsStart) final class HITListTestsStart: NSObject {
    override init() {
        super.init()
        #if os(macOS)
        MainActor.assumeIsolated { MadeUpMouse.keepThePersonsOut() }
        keepThePersonsWordsOut()
        PromptWaits.start()
        #endif
    }
}

#if os(macOS)
/// On a Mac, XCTest waits for an `async` setUp, tearDown or test in rounds of the main run loop of up to a tenth of a second, and
/// looks between two rounds whether it has ended: with nothing going on in the app each of them took 0.1 s, so most tests took
/// 0.2 s at least and the suite four minutes more, all of it waiting (round 44). A round ends early when a source of the loop has
/// been handled, so one is handled every other thousandth of a second. It does nothing else.
private enum PromptWaits {
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?

    static func start() {
        guard timer == nil else { return }
        var context = CFRunLoopSourceContext()
        context.perform = { _ in }
        guard let loop = CFRunLoopGetMain(), let source = CFRunLoopSourceCreate(nil, 0, &context) else { return }
        CFRunLoopAddSource(loop, source, .defaultMode)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "tests.prompt-waits", qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .milliseconds(1))
        timer.setEventHandler { CFRunLoopSourceSignal(source); CFRunLoopWakeUp(loop) }
        timer.resume()
        self.timer = timer
    }
}
#endif

#if os(macOS)
/// macOS puts the person's own text replacements, and its corrections, quotes and dashes, into any text view while one types, a test's too. Before
/// 1.0.5's release "://" became the shrug of whoever sat there, in the middle of `NotesAnythingTests`. For this process alone they are off.
private func keepThePersonsWordsOut() {
    for what in ["SpellingCorrection", "QuoteSubstitution", "DashSubstitution", "PeriodSubstitution", "Capitalization"] {
        UserDefaults.pretend(false, for: "NSAutomatic\(what)Enabled")
    }
    // No setting says this one: a text view asks the checker as it is made.
    if let method = class_getClassMethod(NSSpellChecker.self, #selector(getter: NSSpellChecker.isAutomaticTextReplacementEnabled)) {
        let no: @convention(block) (AnyObject) -> Bool = { _ in false }
        method_setImplementation(method, imp_implementationWithBlock(no))
    }
}

/// The mouse of the Mac's tests.
///
/// They open windows on the screen of whoever runs them, and SwiftUI asks a window where the mouse is whenever it lays out,
/// also in an app that is not in front: the row under the person's own mouse was hovered. 1.0.1's release stopped on that
/// (`PickerTests`, Return and the "!" list), and a hovered sidebar row passes for an open card (`ProfileMenuTests`). So to the
/// tests that mouse is far from every window, and a test that needs one brings this.
@MainActor enum MadeUpMouse {
    private static weak var window: NSWindow?
    private static var place = NSPoint.zero
    private static let farAway = NSPoint(x: -100_000, y: -100_000)

    /// Every window of the test app says where the made-up mouse is, if it is in it, and else that it is far away.
    static func keepThePersonsOut() {
        guard let method = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.mouseLocationOutsideOfEventStream)) else { return }
        let answer: @convention(block) (NSWindow) -> NSPoint = { asked in
            MainActor.assumeIsolated { asked === window ? place : farAway }
        }
        method_setImplementation(method, imp_implementationWithBlock(answer))
        // The pointer is kept to what is under this mouse too, and nobody's buttons are pressed.
        PointerKeeper.mouse = { window.map { ($0, place) } }
        PointerKeeper.isPressed = { false }
    }

    static func leave() { window = nil }

    /// Moves to `point` of a hosting view (its own coordinates), as AppKit tells it: into its tracking area, then there. It
    /// stays there, and what opens under it later finds it at rest.
    static func move(over view: NSView, to point: NSPoint) {
        guard let window = view.window, let area = view.trackingAreas.first(where: { $0.owner === view }) else { return }
        let place = view.convert(point, to: nil), now = ProcessInfo.processInfo.systemUptime
        self.window = window
        self.place = place
        // The window finds the area of an "entered" event by this number: the area's own address, as real events have it
        // (macOS 27.2). An event without it reaches nobody.
        let number = Int(bitPattern: Unmanaged.passUnretained(area).toOpaque())
        if let entered = NSEvent.enterExitEvent(with: .mouseEntered, location: place, modifierFlags: [], timestamp: now,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                trackingNumber: number, userData: nil) {
            window.sendEvent(entered)
        }
        if let moved = NSEvent.mouseEvent(with: .mouseMoved, location: place, modifierFlags: [], timestamp: now,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            view.mouseMoved(with: moved)
        }
    }

    /// Moves to `point` of a window (its own coordinates), as AppKit tells it: every tracking area there hears of it, in every
    /// hosting view of the window and whatever is drawn over it. `move(over:to:)` tells one hosting view alone, which cannot show that
    /// another one goes on hovering under a card (round 44).
    static func move(in window: NSWindow, to point: NSPoint) {
        // From another window: that one hears it leave.
        if let old = self.window, old !== window { tell(old, from: place, to: farAway) }
        let before = self.window === window ? place : farAway
        self.window = window
        place = point
        tell(window, from: before, to: point)
    }

    private static func tell(_ window: NSWindow, from before: NSPoint, to point: NSPoint) {
        guard let root = window.contentView?.superview ?? window.contentView else { return }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let now = ProcessInfo.processInfo.systemUptime
        var left: [() -> Void] = [], entered: [() -> Void] = [], moved: [() -> Void] = []
        for view in all(root) where !view.isHiddenOrHasHiddenAncestor {
            // A text view makes its area for a window that is displayed and in front, which these are not.
            if view is NSTextView, view.trackingAreas.isEmpty { view.updateTrackingAreas() }
            for area in view.trackingAreas where area.owner === view {
                let rect = area.options.contains(.inVisibleRect) ? view.visibleRect : area.rect.intersection(view.visibleRect)
                let isIn = rect.contains(view.convert(point, from: nil)), wasIn = rect.contains(view.convert(before, from: nil))
                if isIn != wasIn, area.options.contains(.mouseEnteredAndExited),
                   let event = NSEvent.enterExitEvent(with: isIn ? .mouseEntered : .mouseExited, location: point, modifierFlags: [], timestamp: now,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                      trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil) {
                    if isIn { entered.append { view.mouseEntered(with: event) } } else { left.append { view.mouseExited(with: event) } }
                }
                if isIn, !wasIn, area.options.contains(.cursorUpdate),
                   let event = NSEvent.enterExitEvent(with: .cursorUpdate, location: point, modifierFlags: [], timestamp: now, windowNumber: window.windowNumber,
                                                      context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
                    entered.append { view.cursorUpdate(with: event) }
                }
                if isIn, area.options.contains(.mouseMoved),
                   let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: now,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                    moved.append { view.mouseMoved(with: event) }
                }
            }
        }
        (left + entered + moved).forEach { $0() }
    }

    /// The first thing in a test that cannot do without it.
    ///
    /// While somebody uses this Mac, SwiftUI's hover answers no made-up mouse, in no window of any app, for as long as they go on (a watcher beside
    /// the tests, 2027-01-02: eight tests of `TaskRowToolsTests` at once in the last look before 1.0.5's release). Such a moment is waited out, for
    /// a while. The test is skipped if it does not end, and what fails in the middle of it, as the mouse is lost, is excused.
    static func needed() throws {
        try XCTSkipUnless(isFelt, "no made-up mouse is felt: somebody uses this Mac, or its macOS gives no hover for a made-up event")
        wasLost = false
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        options.issueMatcher = { _ in MainActor.assumeIsolated { isLostNow() } }
        XCTExpectFailure("the made-up mouse was lost while this test ran", options: options)
    }

    /// Whether what just went wrong did so without a mouse; from then on all of the test did.
    static func isLostNow() -> Bool {
        if !wasLost { wasLost = !answers() }
        return wasLost
    }

    private static var wasLost = false
    /// For a test of this alone: as if somebody began to type.
    static var isLostForATest = false

    private static var isFelt: Bool {
        guard !isNeverFelt else { return false }
        let end = ProcessInfo.processInfo.systemUptime + 20
        repeat { if answers() { return true } } while ProcessInfo.processInfo.systemUptime < end
        // Not asked again in this process: it may be a macOS that never does.
        isNeverFelt = true
        return false
    }

    private static var isNeverFelt = false

    private static func answers() -> Bool {
        guard !isLostForATest else { return false }
        final class Heard { var it = false }
        let heard = Heard()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 80), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Color.clear.frame(width: 80, height: 80).contentShape(Rectangle())
            .onContinuousHover { if case .active = $0 { heard.it = true } })
        window.contentView = host
        window.orderFrontRegardless()
        defer { leave(); window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        heard.it = false
        for step in 0..<5 where !heard.it {
            move(over: host, to: NSPoint(x: 20 + 8 * step, y: 40))
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return heard.it
    }
}
#endif
