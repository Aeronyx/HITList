#if os(macOS)
import AppKit

/// The app's own loop, turned by a test that hosts a window. Its times are the app's own: a round that a busy Mac holds up counts
/// as a short one, so a window has had as many rounds to settle as on a quiet Mac. (Round 41: with other work going on the Mac
/// held the app for half a second in the middle of a swipe, and a test that watched the clock failed the release.)
@MainActor
enum EventLoop {
    /// The longest a round counts for.
    private static let round: TimeInterval = 0.02
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Lets the main run loop go round for `seconds`. Not for ever: half a minute more at the most.
    static func wait(_ seconds: TimeInterval) {
        var left = seconds
        let limit = now + seconds + 30
        while left > 0, now < limit {
            let start = now
            RunLoop.main.run(until: Date().addingTimeInterval(min(left, 0.005)))
            left -= min(now - start, round)
        }
    }

    /// Hands the app every event in its queue, however long that takes, then goes on for `seconds`.
    ///
    /// `allSent`: whether all that the test sends is in the queue by now. `hand`: what is done with an event.
    static func turn(_ seconds: TimeInterval, once allSent: () -> Bool = { true },
                     hand: @MainActor (NSEvent) -> Void = { NSApp.sendEvent($0) }) {
        var left = seconds
        var isEmpty = false
        let limit = now + seconds + 30
        while left > 0, now < limit {
            // Asked first: what is sent while the queue is waited for may be found only the next time.
            let isAllSent = allSent(), start = now
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.004), inMode: .default, dequeue: true) {
                hand(event)
            } else if isAllSent, !isEmpty {
                isEmpty = true
                continue
            }
            if isEmpty { left -= min(now - start, round) }
        }
    }

    /// A click in `window`, in its own coordinates; `count` 2 for the second of a double click.
    ///
    /// What is pressed may follow the button in a loop of its own until it comes up: a table, a field, and on macOS 26 more than on 27. So that event
    /// is in the queue before the press. (Sent after it, the press never returned, and a whole run stood still: GitHub, 2026-12-31.)
    static func click(_ point: NSPoint, in window: NSWindow, count: Int = 1, settle: TimeInterval = 0.04) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        NSApp.postEvent(event(.leftMouseUp), atStart: false)
        window.sendEvent(event(.leftMouseDown))
        turn(settle) { $0.windowNumber == window.windowNumber ? window.sendEvent($0) : NSApp.sendEvent($0) }
    }
}
#endif
